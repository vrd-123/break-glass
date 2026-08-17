#!/usr/bin/env bash
###############################################################################
# break_glass_copy.sh  v3.1 (Modular)
#
# Interactive break-glass pod S3 copy/sync script.
# Follows the Confluence runbook:
#   "Using Break-Glass Pod for S3 Copy/Sync Using AWS CLI"
#   (ES space, Sections 3–13)
#
# v3.1 — Correctness, safety and audit fixes:
#   - Transfers run detached inside the pod, so a dropped kubectl session,
#     VPN drop or host sleep no longer kills a long copy
#   - Pod cleanup on any exit path (trap), unique pod names, Kubernetes-enforced
#     pod deadline
#   - Success/failure decided by exit status instead of matching output text
#   - ticket_vars.sh and checkpoints are parsed as data, never sourced
#   - S3 URIs, ticket ids and object keys validated before use
#   - Overlapping source/destination and production destinations gated
#   - Audit logs require an explicit log bucket and KMS key
#
# Directory structure:
#   break_glass_copy.sh          ← This file (orchestrator)
#   lib/colors.sh                ← Colors, formatting, host command echo
#   lib/helpers.sh               ← Utility and validation functions
#   lib/pod.sh                   ← Pod exec, detached jobs, cleanup trap
#   lib/checkpoint.sh            ← Checkpoint save/load/resume system
#   lib/import_vars.sh           ← Bot-generated ticket_vars.sh import
#   phases/phase_00_preflight.sh ← Pre-flight checks
#   phases/phase_01_aws_login.sh ← AWS SSO login
#   phases/phase_02_eks_setup.sh ← EKS cluster & kubectl context
#   phases/phase_03_collect_inputs.sh ← Collect inputs (import or manual)
#   phases/phase_04_confirm.sh   ← Confirmation summary & safety gates
#   phases/phase_05_launch_pod.sh← Create break-glass pod
#   phases/phase_06_verify_identity.sh ← Verify AWS identity inside pod
#   phases/phase_07_baseline.sh  ← Baseline checks (before copy)
#   phases/phase_08_dryrun.sh    ← Dry-run (mandatory safety gate)
#   phases/phase_09_execute.sh   ← Execute copy
#   phases/phase_10_monitoring.sh← Monitoring tip (printed before the copy)
#   phases/phase_11_post_validation.sh ← Post-validation
#   phases/phase_12_cleanup.sh   ← S3 log upload & pod cleanup
#   phases/phase_13_summary.sh   ← Run summary & Jira comment
#
# Usage:
#   ./break_glass_copy.sh                    # Normal run
#   ./break_glass_copy.sh --resume TICKET    # Resume a specific ticket
#   ./break_glass_copy.sh --resume           # List & pick a checkpoint
#   ./break_glass_copy.sh --fresh            # Ignore checkpoints
#   ./break_glass_copy.sh --quiet            # Suppress [CMD] echo on screen
#   ./break_glass_copy.sh --log-bucket s3://audit-bucket/prefix \
#                         --log-kms-key-id arn:aws:kms:...
#   ./break_glass_copy.sh --clear-checkpoints
#   ./break_glass_copy.sh --import ticket_vars.sh  # Import vars + run
#
# Prerequisites: JIT access for the target client/account.
# Dependencies:  aws CLI, kubectl, jq (optional but recommended)
###############################################################################
set -euo pipefail

# ─── Resolve script directory ────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ─── Configuration ───────────────────────────────────────────────────────────
CHECKPOINT_DIR="${HOME}/.break_glass/checkpoints"
CHECKPOINT_MAX_AGE_DAYS=7
S3_LOG_BUCKET="${S3_LOG_BUCKET:-}"
S3_LOG_KMS_KEY_ID="${S3_LOG_KMS_KEY_ID:-}"
# Pin to a digest from internal ECR where Docker Hub is unreachable or runs
# must be reproducible for audit.
POD_IMAGE="${BREAK_GLASS_IMAGE:-amazon/aws-cli:latest}"
# Upper bound on pod lifetime, enforced by Kubernetes as well as by the sleep.
POD_TTL_SECONDS="${POD_TTL_SECONDS:-86400}"
POLL_INTERVAL="${POLL_INTERVAL:-10}"
VERBOSE=true

# ─── CLI Argument Parsing ────────────────────────────────────────────────────
CLI_RESUME=""
CLI_RESUME_TICKET=""
CLI_FRESH=false
CLI_CLEAR_CHECKPOINTS=false
CLI_IMPORT_FILE=""
START_PHASE=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --resume)
            CLI_RESUME=true
            if [[ -n "${2:-}" && ! "$2" =~ ^-- ]]; then
                CLI_RESUME_TICKET="$2"; shift
            fi
            ;;
        --fresh)       CLI_FRESH=true ;;
        --quiet|-q)    VERBOSE=false ;;
        --log-bucket)
            if [[ -n "${2:-}" ]]; then S3_LOG_BUCKET="$2"; shift
            else echo "ERROR: --log-bucket requires a value"; exit 1; fi
            ;;
        --log-kms-key-id)
            if [[ -n "${2:-}" ]]; then S3_LOG_KMS_KEY_ID="$2"; shift
            else echo "ERROR: --log-kms-key-id requires a value"; exit 1; fi
            ;;
        --pod-image)
            if [[ -n "${2:-}" ]]; then POD_IMAGE="$2"; shift
            else echo "ERROR: --pod-image requires a value"; exit 1; fi
            ;;
        --import)
            if [[ -n "${2:-}" ]]; then CLI_IMPORT_FILE="$2"; shift
            else echo "ERROR: --import requires a file path"; exit 1; fi
            ;;
        --clear-checkpoints) CLI_CLEAR_CHECKPOINTS=true ;;
        -h|--help)
            cat <<HELP
Usage: $(basename "$0") [OPTIONS]
Options:
  --resume [TICKET]       Resume from checkpoint (optional ticket ID)
  --fresh                 Ignore checkpoints, start from Phase 0
  --quiet, -q             Suppress [CMD] echo on screen (still logged)
  --log-bucket S3_URI     Dedicated audit bucket for run logs (bucket + prefix)
  --log-kms-key-id ID     KMS key for the log upload (required to upload)
  --pod-image IMAGE       Break-glass pod image (default: ${POD_IMAGE})
  --import FILE           Import bot-generated ticket_vars.sh (skip manual input)
  --clear-checkpoints     Delete all saved checkpoint files
  -h, --help              Show this help
HELP
            exit 0
            ;;
        *) echo "Unknown option: $1. Use --help for usage."; exit 1 ;;
    esac
    shift
done

# ─── Source Libraries ────────────────────────────────────────────────────────
source "${SCRIPT_DIR}/lib/colors.sh"
source "${SCRIPT_DIR}/lib/helpers.sh"
source "${SCRIPT_DIR}/lib/pod.sh"
source "${SCRIPT_DIR}/lib/checkpoint.sh"
source "${SCRIPT_DIR}/lib/import_vars.sh"

# ─── Source Phase Scripts ────────────────────────────────────────────────────
for phase_file in "${SCRIPT_DIR}"/phases/phase_*.sh; do
    # shellcheck disable=SC1090
    source "$phase_file"
done

# ─── Logging ─────────────────────────────────────────────────────────────────
# Set up before the resume prompts so the audit log records which checkpoint
# was resumed and which phase was jumped to.
LOG_DIR="/tmp/break_glass_logs"
mkdir -p "$LOG_DIR"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOG_FILE="${LOG_DIR}/run_${TIMESTAMP}.log"
exec {STDOUT_FD}>&1 {STDERR_FD}>&2
exec > >(tee -a "$LOG_FILE") 2>&1
TEE_PID=$!
# Separate handle so [CMD] lines still reach the log under --quiet.
exec {LOG_FD}>>"$LOG_FILE"
info "Logging to: $LOG_FILE"

# ─── Run state ───────────────────────────────────────────────────────────────
POD_CREATED=false
CLEANUP_DONE=false
POD_NAME=""
NAMESPACE="break-glass"
DEST_S3_URIS=()
DEST_ENVS=()
FILES_LIST=()
FAILED_OBJECTS=()
POD_OUT=""
RUN_OUT=""

trap 'cleanup_on_exit' EXIT
trap 'cleanup_on_exit INT' INT
trap 'cleanup_on_exit TERM' TERM

# ─── Handle --clear-checkpoints ─────────────────────────────────────────────
if [[ "$CLI_CLEAR_CHECKPOINTS" == true ]]; then
    handle_clear_checkpoints
fi

# ─── Handle --resume / auto-checkpoint detection ────────────────────────────
clean_old_checkpoints

if [[ "$CLI_RESUME" == true ]]; then
    handle_resume
elif [[ "$CLI_FRESH" != true ]]; then
    handle_auto_checkpoint
fi

# ─── Handle --import (auto-import mode) ─────────────────────────────────────
# If --import was passed, pre-load the variables so Phase 3 can skip prompts
INPUTS_IMPORTED=false
if [[ -n "$CLI_IMPORT_FILE" ]]; then
    info "Auto-import mode: loading $CLI_IMPORT_FILE"
    if ! import_ticket_vars "$CLI_IMPORT_FILE"; then
        error "Failed to import $CLI_IMPORT_FILE. Exiting."
        exit 1
    fi
    INPUTS_IMPORTED=true
fi

###############################################################################
# EXECUTE PHASES
###############################################################################

run_phase_00    # Pre-flight Checks
run_phase_01    # AWS SSO Login
run_phase_02    # EKS Cluster & Kubectl Context Setup
run_phase_03    # Collect Copy Task Inputs (import or manual)
run_phase_04    # Confirmation Summary & Safety Gates
run_phase_05    # Launch Break-Glass Pod
run_phase_06    # Verify AWS Identity Inside Pod
run_phase_07    # Baseline Checks (Before Copy)
run_phase_08    # Dry-Run (Mandatory Safety Gate)
run_phase_10    # Monitoring Tip — before the copy, while it is still useful
run_phase_09    # Execute Copy
run_phase_11    # Post-Validation
run_phase_12    # S3 Log Upload & Cleanup
run_phase_13    # Run Summary & Jira Comment
