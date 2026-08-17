#!/usr/bin/env bash
# phases/phase_00_preflight.sh — Pre-flight checks

run_phase_00() {
    if should_skip_phase 0; then
        skip "Phase 0: Pre-flight Checks (checkpoint)"
        return
    fi

    header "Phase 0: Pre-flight Checks"

    for cmd in aws kubectl; do
        if ! command -v "$cmd" &>/dev/null; then
            error "'$cmd' is not installed or not in PATH."
            exit 1
        fi
        success "$cmd found: $(command -v "$cmd")"
    done

    if command -v jq &>/dev/null; then
        success "jq found (optional, enables richer output)"
    else
        warn "jq not found — script will work but some output may be raw JSON"
    fi

    if [[ "${TERM_PROGRAM:-}" == "vscode" ]] || [[ "${PSModulePath:-}" != "" ]]; then
        warn "Detected possible PowerShell/VDI environment."
        warn "If you encounter 'error: Invalid JSON Patch', re-run in Git Bash."
    fi
}
