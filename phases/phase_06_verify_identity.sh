#!/usr/bin/env bash
# phases/phase_06_verify_identity.sh — Verify AWS Identity Inside Pod

run_phase_06() {
    if should_skip_phase 6; then
        skip "Phase 6: Verify AWS Identity (checkpoint)"
        return
    fi

    header "Phase 6: Verify AWS Identity Inside Pod (Mandatory)"

    info "Running: aws sts get-caller-identity"
    if ! pod_capture "aws sts get-caller-identity"; then
        error "Failed to verify AWS identity inside pod. IRSA may not be configured."
        echo "$POD_OUT"
        exit 1
    fi
    POD_IDENTITY="$POD_OUT"
    success "Pod AWS Identity:"
    echo "$POD_IDENTITY"

    if ! pod_capture "aws sts get-caller-identity --query Arn --output text"; then
        POD_IDENTITY_ARN="unknown"
    else
        POD_IDENTITY_ARN="$POD_OUT"
    fi

    echo ""
    divider
    info "Running IAM access pre-check against source and destination buckets..."
    echo ""

    ACCESS_OK=true

    _check_bucket_access "source" "$SOURCE_S3_URI" || ACCESS_OK=false
    for dest in "${DEST_S3_URIS[@]}"; do
        _check_bucket_access "destination" "$dest" || ACCESS_OK=false
    done

    echo ""
    if [[ "$ACCESS_OK" == false ]]; then
        error "═══════════════════════════════════════════════════════════════"
        error "  IAM ACCESS CHECK FAILED"
        error "═══════════════════════════════════════════════════════════════"
        error ""
        error "  Possible causes:"
        error "    1. Wrong cluster (different EKS cluster/account needed)"
        error "    2. Missing IAM policy (s3:ListBucket, s3:GetObject, s3:PutObject)"
        error "    3. Missing bucket policy for the break-glass role"
        error "    4. JIT access expired — re-request"
        error ""
        error "  Role ARN (from pod): ${POD_IDENTITY_ARN}"
        error ""
        error "═══════════════════════════════════════════════════════════════"
        echo ""
        select_option "How would you like to proceed?" \
            "Abort (fix IAM and re-run)" \
            "Continue anyway (e.g., testing the rest of the flow)"
        if [[ $SELECTED_INDEX -eq 0 ]]; then
            exit 1
        fi
        warn "Continuing despite access errors."
    fi

    confirm_proceed "Identity and access look correct? Continue?"
    save_checkpoint 6
}

# Probe s3:ListBucket on one URI. Decides on the AWS CLI's exit status: a key
# named "error_report.csv" or a prefix named "invalid/" is not a failure, and a
# genuine failure does not always contain the word "denied".
_check_bucket_access() {
    local label="$1" uri="$2" bucket prefix
    bucket=$(get_bucket_name "$uri")
    prefix=$(get_key_prefix "$uri")
    [[ -n "$prefix" ]] && prefix="${prefix}/"

    info "Testing s3:ListBucket on ${label}: ${bucket} ..."
    if pod_capture "aws s3api list-objects-v2 --bucket '${bucket}' --prefix '${prefix}' --max-items 1"; then
        success "✓ ${label^} accessible: $uri"
        return 0
    fi
    error "❌ ACCESS DENIED on ${label}: $uri"
    echo "$POD_OUT"
    return 1
}
