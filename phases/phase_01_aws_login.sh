#!/usr/bin/env bash
# phases/phase_01_aws_login.sh — AWS SSO Login

run_phase_01() {
    if should_skip_phase 1; then
        skip "Phase 1: AWS SSO Login (checkpoint)"
        return
    fi

    header "Phase 1: AWS SSO Login"

    mapfile -t PROFILES < <(aws configure list-profiles 2>/dev/null || true)
    if [[ ${#PROFILES[@]} -eq 0 ]]; then
        # Older AWS CLI without `configure list-profiles`: read the config file.
        AWS_CONFIG="${HOME}/.aws/config"
        if [[ ! -f "$AWS_CONFIG" ]]; then
            error "AWS config file not found at $AWS_CONFIG"
            exit 1
        fi
        mapfile -t PROFILES < <(sed -n \
            -e 's/^[[:space:]]*\[profile[[:space:]]\{1,\}\([^]]*\)\][[:space:]]*$/\1/p' \
            -e 's/^[[:space:]]*\[\(default\)\][[:space:]]*$/\1/p' "$AWS_CONFIG")
    fi
    if [[ ${#PROFILES[@]} -eq 0 ]]; then
        error "No AWS profiles found. Configure one with 'aws configure sso'."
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
    if ! run_capture aws sts get-caller-identity --profile "$AWS_PROFILE"; then
        error "SSO login verification failed. Ensure JIT access is active."
        echo "$RUN_OUT"
        exit 1
    fi
    CALLER_IDENTITY="$RUN_OUT"
    success "Authenticated successfully:"
    echo "$CALLER_IDENTITY"

    save_checkpoint 1
}
