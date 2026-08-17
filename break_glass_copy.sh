#!/usr/bin/env bash
###############################################################################
# break_glass_copy.sh  v3.0 (Modular)
#
# Interactive break-glass pod S3 copy/sync script.
# Follows the Confluence runbook:
#   "Using Break-Glass Pod for S3 Copy/Sync Using AWS CLI"
#   (ES space, Sections 3–13)
#
# v3.0 — Modular rewrite:
#   - Split into lib/ (shared functions) and phases/ (one file per phase)
#   - NEW: lib/import_vars.sh — import bot-generated ticket_vars.sh
#   - Phase 3 now offers "Import from file" or "Enter manually"
#   - All v2.1 fixes preserved (stderr show_cmd, host-side log upload, etc.)
#
# Directory structure:
#   break_glass_copy.sh          ← This file (orchestrator)
#   lib/colors.sh                ← Colors, formatting, command echo
#   lib/helpers.sh               ← Utility functions
#   lib/checkpoint.sh            ← Checkpoint save/load/resume system
#   lib/import_vars.sh           ← Bot-generated ticket_vars.sh import
#   phases/phase_00_preflight.sh ← Pre-flight checks
#   phases/phase_01_aws_login.sh ← AWS SSO login
#   phases/phase_02_eks_setup.sh ← EKS cluster & kubectl context
#   phases/phase_03_collect_inputs.sh ← Collect inputs (import or manual)
#   phases/phase_04_confirm.sh   ← Confirmation summary
#   phases/phase_05_launch_pod.sh← Create break-glass pod
#   phases/phase_06_verify_identity.sh ← Verify AWS identity inside pod
#   phases/phase_07_baseline.sh  ← Baseline checks (before copy)
#   phases/phase_08_dryrun.sh    ← Dry-run (mandatory safety gate)
#   phases/phase_09_execute.sh   ← Execute copy
#   phases/phase_10_monitoring.sh← Monitoring tip
#   phases/phase_11_post_validation.sh ← Post-validation
#   phases/phase_12_cleanup.sh   ← S3 log upload & pod cleanup
#   phases/phase_13_summary.sh   ← Run summary & Jira comment
#
# Usage:
#   ./break_glass_copy.sh                    # Normal run
#   ./break_glass_copy.sh --resume TICKET    # Resume a specific ticket
#   ./break_glass_copy.sh --resume           # List & pick a checkpoint
#   ./break_glass_copy.sh --fresh            # Ignore checkpoints
#   ./break_glass_copy.sh --quiet            # Suppress [CMD] echo
#   ./break_glass_copy.sh --log-bucket s3://bucket/prefix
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
  --quiet, -q             Suppress [CMD] command echo lines
  --log-bucket S3_URI     Override S3 bucket for log upload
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
source "${SCRIPT_DIR}/lib/checkpoint.sh"
source "${SCRIPT_DIR}/lib/import_vars.sh"

# ─── Source Phase Scripts ────────────────────────────────────────────────────
for phase_file in "${SCRIPT_DIR}"/phases/phase_*.sh; do
    # shellcheck disable=SC1090
    source "$phase_file"
done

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

# ─── Logging ─────────────────────────────────────────────────────────────────
LOG_DIR="/tmp/break_glass_logs"
mkdir -p "$LOG_DIR"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOG_FILE="${LOG_DIR}/run_${TIMESTAMP}.log"
exec > >(tee -a "$LOG_FILE") 2> >(tee -a "$LOG_FILE" >&2)
info "Logging to: $LOG_FILE"

# ─── Handle --import (auto-import mode) ─────────────────────────────────────
# If --import was passed, pre-load the variables so Phase 3 can skip prompts
if [[ -n "$CLI_IMPORT_FILE" ]]; then
    info "Auto-import mode: loading $CLI_IMPORT_FILE"
    if ! import_ticket_vars "$CLI_IMPORT_FILE"; then
        error "Failed to import $CLI_IMPORT_FILE. Exiting."
        exit 1
    fi
    # Mark that Phase 3 inputs are already loaded
    INPUTS_IMPORTED=true
else
    INPUTS_IMPORTED=false
fi

###############################################################################
# EXECUTE PHASES
###############################################################################

run_phase_00    # Pre-flight Checks
run_phase_01    # AWS SSO Login
run_phase_02    # EKS Cluster & Kubectl Context Setup

# Phase 3: If --import was used, skip interactive collection
if [[ "$INPUTS_IMPORTED" == true ]]; then
    if ! should_skip_phase 3; then
        header "Phase 3: Collect Copy Task Inputs (auto-imported)"
        success "Variables loaded from: $CLI_IMPORT_FILE"

        # Still need pod lifecycle mode
        echo ""
        select_option "Pod lifecycle mode (Confluence Section 4):" \
            "Option A — Interactive + auto-cleanup (--rm, recommended for quick tasks)" \
            "Option B — Keep pod running (delete manually later, for long transfers)"
        POD_MODE_INDEX=$SELECTED_INDEX

        save_checkpoint 3
    else
        skip "Phase 3: Collect Copy Task Inputs (checkpoint)"
    fi
else
    run_phase_03    # Collect Copy Task Inputs (import or manual)
fi

run_phase_04    # Confirmation Summary
run_phase_05    # Launch Break-Glass Pod
run_phase_06    # Verify AWS Identity Inside Pod
run_phase_07    # Baseline Checks (Before Copy)
run_phase_08    # Dry-Run (Mandatory Safety Gate)
run_phase_09    # Execute Copy
run_phase_10    # Monitoring Tip
run_phase_11    # Post-Validation
run_phase_12    # S3 Log Upload & Cleanup
run_phase_13    # Run Summary & Jira Comment
