#!/usr/bin/env bash
# lib/helpers.sh — Utility functions
# Sourced by break_glass_copy.sh

# Ask a yes/no question. Returns 0 for yes, 1 for no — never exits, so callers
# can offer a fallback instead of tearing down the whole run.
ask_yes_no() {
    local prompt="${1:-Proceed?}" choice
    echo ""
    read -rp "$(echo -e "${YELLOW}${prompt} [y/N]: ${NC}")" choice
    [[ "$choice" =~ ^[Yy]$ ]]
}

# Ask a yes/no question and abort the run on "no". Exits 130 so an automated
# caller can tell an operator abort apart from a successful run.
confirm_proceed() {
    ask_yes_no "${1:-Proceed?}" || { warn "Aborted by user."; exit 130; }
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

# Remove every trailing slash. Removing only one leaves "prefix//" as "prefix/",
# and appending a separator to that targets a different S3 key.
strip_trailing_slash() {
    local s="$1"
    while [[ "$s" == */ ]]; do s="${s%/}"; done
    printf '%s\n' "$s"
}

get_bucket_name() {
    local rest="${1#s3://}"
    printf '%s\n' "${rest%%/*}"
}

# Key prefix of an S3 URI; empty for a bucket-root URI.
get_key_prefix() {
    local rest="${1#s3://}"
    if [[ "$rest" == */* ]]; then printf '%s\n' "${rest#*/}"; else printf '%s\n' ""; fi
}

# Accept only well-formed S3 URIs: valid bucket name, no empty path segment
# (a "//" typo silently targets a different key), and no character that could
# escape the single quotes used to build commands for the pod.
validate_s3_uri() {
    [[ "$1" =~ ^s3://[a-z0-9][a-z0-9.-]{1,61}[a-z0-9](/[A-Za-z0-9._~@=+:,%-]+)*/?$ ]]
}

validate_ticket_id() {
    [[ "$1" =~ ^[A-Z][A-Z0-9]*-[0-9]+$ ]]
}

# Object key relative to a prefix: no absolute path, no "..", and no character
# that could escape the single quotes used to build commands for the pod.
validate_object_key() {
    [[ "$1" =~ ^[A-Za-z0-9._~@=+:,%-]+(/[A-Za-z0-9._~@=+:,%-]+)*$ ]] && [[ "$1" != *..* ]]
}

# True when two S3 URIs are the same location, or one contains the other.
uri_overlaps() {
    [[ "$1" == "$2" || "$1" == "$2"/* || "$2" == "$1"/* ]]
}

# True when a URI or environment name looks like production.
looks_like_prod() {
    [[ "$1" =~ (^|[-._/])(prod|prd|production)([-._/]|$) ]]
}

# Lowercase DNS-1123-safe fragment for Kubernetes object names.
dns_safe() {
    local out
    out=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]\{1,\}/-/g; s/^-*//; s/-*$//')
    out="${out:0:${2:-24}}"
    printf '%s\n' "${out%-}"
}

# Line count of a captured string. Unlike `echo "$var" | wc -l`, an empty
# string counts as 0 rather than 1.
count_lines() {
    if [[ -z "$1" ]]; then printf '0\n'; else printf '%s\n' "$1" | wc -l | tr -d '[:space:]'; fi
}

# Escape a value for embedding in a JSON string.
json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\n'/\\n}"
    printf '%s\n' "$s"
}

should_skip_phase() {
    local phase_num="$1"
    (( phase_num < START_PHASE ))
}
