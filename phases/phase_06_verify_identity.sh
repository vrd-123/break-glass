#!/usr/bin/env bash
# phases/phase_06_verify_identity.sh — Verify AWS Identity Inside Pod

run_phase_06() {
    if should_skip_phase 6; then
        skip "Phase 6: Verify AWS Identity (checkpoint)"
        return
    fi

    header "Phase 6: Verify AWS Identity Inside Pod (Mandatory)"

    info "Running: aws sts get-caller-identity"
    POD_IDENTITY=$(pod_exec "aws sts get-caller-identity" 2>&1) || {
        error "Failed to verify AWS identity inside pod. IRSA may not be configured."
        echo "$POD_IDENTITY"
        exit 1
    }
    success "Pod AWS Identity:"
    echo "$POD_IDENTITY"

    echo ""
    divider
    info "Running IAM access pre-check against source and destination buckets..."
    echo ""

    ACCESS_OK=true

    SOURCE_BUCKET=$(get_bucket_name "$SOURCE_S3_URI")
    SOURCE_PREFIX=$(echo "$SOURCE_S3_URI" | sed "s|s3://${SOURCE_BUCKET}/||")

    info "Testing s3:ListBucket on source: $SOURCE_BUCKET ..."
    PRECHECK_OUT=$(pod_exec "aws s3api list-objects-v2 --bucket '${SOURCE_BUCKET}' --prefix '${SOURCE_PREFIX}/' --max-items 1 2>&1") || true
    if echo "$PRECHECK_OUT" | grep -qi "error\|denied\|forbidden\|invalid"; then
        error "❌ ACCESS DENIED on source bucket: $SOURCE_BUCKET"
        ACCESS_OK=false
    else
        success "✓ Source bucket accessible: $SOURCE_BUCKET"
    fi

    for dest in "${DEST_S3_URIS[@]}"; do
        DEST_BUCKET=$(get_bucket_name "$dest")
        DEST_PREFIX=$(echo "$dest" | sed "s|s3://${DEST_BUCKET}/||")
        info "Testing s3:ListBucket on destination: $DEST_BUCKET ..."
        PRECHECK_OUT=$(pod_exec "aws s3api list-objects-v2 --bucket '${DEST_BUCKET}' --prefix '${DEST_PREFIX}/' --max-items 1 2>&1") || true
        if echo "$PRECHECK_OUT" | grep -qi "error\|denied\|forbidden\|invalid"; then
            error "❌ ACCESS DENIED on destination bucket: $DEST_BUCKET"
            ACCESS_OK=false
        else
            success "✓ Destination bucket accessible: $DEST_BUCKET"
        fi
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
        error "  Role ARN (from pod):"
        echo "$POD_IDENTITY"
        error ""
        error "═══════════════════════════════════════════════════════════════"
        echo ""
        select_option "How would you like to proceed?" \
            "Abort (fix IAM and re-run)" \
            "Continue anyway (e.g., testing the rest of the flow)"
        if [[ $SELECTED_INDEX -eq 0 ]]; then
            info "Cleaning up pod..."
            kubectl delete pod "$POD_NAME" -n "$NAMESPACE" --context "$KUBE_CONTEXT_ALIAS" --wait 2>/dev/null || true
            exit 1
        fi
        warn "Continuing despite access errors."
    fi

    confirm_proceed "Identity and access look correct? Continue?"
    save_checkpoint 6
}
