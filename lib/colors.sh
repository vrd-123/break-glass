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

# Command echo. The executed commands are the audit trail, so --quiet only
# suppresses the terminal copy — the log file always gets one.
show_cmd() {
    if [[ "$VERBOSE" == true ]]; then
        echo -e "${MAGENTA}[CMD]${NC} $*" >&2
    elif [[ -n "${LOG_FD:-}" ]]; then
        echo "[CMD] $*" >&"$LOG_FD"
    fi
}

# Run a host-side command with echo
run_cmd() {
    show_cmd "$@"
    "$@"
}

# Run a host-side command, capturing its combined output in RUN_OUT and
# returning its real exit status. The [CMD] echo is emitted before the capture
# starts, so it cannot leak into RUN_OUT.
run_capture() {
    local status=0
    show_cmd "$@"
    RUN_OUT=$("$@" 2>&1) || status=$?
    return "$status"
}
