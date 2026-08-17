#!/usr/bin/env bash
# phases/phase_01_aws_login.sh — AWS SSO Login

run_phase_01() {
    if should_skip_phase 1; then
        skip "Phase 1: AWS SSO Login (checkpoint)"
        return
    fi

    header "Phase 1: AWS SSO Login"

    AWS_CONFIG="${HOME}/.aws/config"
    if [[ ! -f "$AWS_CONFIG" ]]; then
        error "AWS config file not found at $AWS_CONFIG"
        exit 1
    fi

    mapfile -t PROFILES < <(grep -oP '(?<=\[profile ).*(?=\])' "$AWS_CONFIG" 2>/dev/null || true)
    if [[ ${#PROFILES[@]} -eq 0 ]]; then
        error "No SSO profiles found in $AWS_CONFIG"
        exit 1
    fi

    select_option "Select AWS SSO Profile:" "${PROFILES[@]}"
    AWS_PROFILE="$SELECTED_VALUE"
    info "Selected profile: ${BOLD}$AWS_PROFILE${NC}"

    echo ""
    info "Running SSO login..."
    run_cmd aws sso login --profile "$AWS_PROFILE"

    echo ""
    info "Verifying caller identity..."
    CALLER_IDENTITY=$(run_cmd aws sts get-caller-identity --profile "$AWS_PROFILE" 2>&1) || {
        error "SSO login verification failed. Ensure JIT access is active."
        echo "$CALLER_IDENTITY"
        exit 1
    }
    success "Authenticated successfully:"
    echo "$CALLER_IDENTITY"

    save_checkpoint 1
}
