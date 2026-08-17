#!/usr/bin/env bash
# lib/helpers.sh — Utility functions
# Sourced by break_glass_copy.sh

confirm_proceed() {
    local prompt="${1:-Proceed?}"
    echo ""
    read -rp "$(echo -e "${YELLOW}${prompt} [y/N]: ${NC}")" choice
    [[ "$choice" =~ ^[Yy]$ ]] || { warn "Aborted by user."; exit 0; }
}

select_option() {
    local prompt="$1"
    shift
    local options=("$@")
    echo -e "\n${BOLD}${prompt}${NC}"
    for i in "${!options[@]}"; do
        echo -e "  ${CYAN}$((i+1)))${NC} ${options[$i]}"
    done
    echo ""
    while true; do
        read -rp "Select [1-${#options[@]}]: " sel
        if [[ "$sel" =~ ^[0-9]+$ ]] && (( sel >= 1 && sel <= ${#options[@]} )); then
            SELECTED_INDEX=$((sel - 1))
            SELECTED_VALUE="${options[$SELECTED_INDEX]}"
            return
        fi
        echo "  Invalid selection. Try again."
    done
}

strip_trailing_slash() { echo "${1%/}"; }

get_bucket_name() { echo "$1" | sed 's|s3://||' | cut -d'/' -f1; }

should_skip_phase() {
    local phase_num="$1"
    (( phase_num < START_PHASE ))
}
