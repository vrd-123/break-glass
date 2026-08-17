#!/usr/bin/env bash
# lib/colors.sh — Colors, formatting, and display helpers
# Sourced by break_glass_copy.sh

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; MAGENTA='\033[0;35m'; BOLD='\033[1m'; NC='\033[0m'

info()    { echo -e "${CYAN}[INFO]${NC} $*"; }
success() { echo -e "${GREEN}[OK]${NC} $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*"; }
skip()    { echo -e "${MAGENTA}[SKIP]${NC} $*"; }

header() {
    echo -e "\n${BOLD}═══════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}  $*${NC}"
    echo -e "${BOLD}═══════════════════════════════════════════════════════════════${NC}"
}

divider() { echo -e "${CYAN}───────────────────────────────────────────────────────────────${NC}"; }

# Command echo — writes to stderr so [CMD] lines don't leak into $() captures
show_cmd() {
    if [[ "$VERBOSE" == true ]]; then
        echo -e "${MAGENTA}[CMD]${NC} $*" >&2
    fi
}

# Run a host-side command with echo
run_cmd() {
    show_cmd "$@"
    "$@"
}

# Run a command inside the break-glass pod with echo
pod_exec() {
    local cmd_string="$1"
    show_cmd "kubectl exec --context ${KUBE_CONTEXT_ALIAS} -n ${NAMESPACE} ${POD_NAME} -- sh -c \"${cmd_string}\""
    kubectl exec --context "$KUBE_CONTEXT_ALIAS" -n "$NAMESPACE" "$POD_NAME" -- sh -c "$cmd_string"
}
