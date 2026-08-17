#!/usr/bin/env bash
# phases/phase_12_cleanup.sh — S3 Log Upload & Pod Cleanup

run_phase_12() {
    header "Phase 12: S3 Log Upload & Cleanup"

    LOG_UPLOADED=false
    LOG_S3_PREFIX=""

    # Determine log bucket
    if [[ -z "$S3_LOG_BUCKET" ]]; then
        S3_LOG_BUCKET=$(get_bucket_name "${DEST_S3_URIS[0]}")
        info "No --log-bucket specified. Defaulting to first destination bucket: $S3_LOG_BUCKET"
    fi

    S3_LOG_BUCKET_NAME=$(echo "$S3_LOG_BUCKET" | sed 's|s3://||' | cut -d'/' -f1)
    LOG_S3_PREFIX="s3://${S3_LOG_BUCKET_NAME}/break-glass-logs/${TICKET_ID}/${TIMESTAMP}"
    info "Uploading logs to: ${LOG_S3_PREFIX}/"
    echo ""

    # Flush log file
    sync 2>/dev/null || true

    # Generate metadata.json
    METADATA_FILE="${LOG_DIR}/metadata_${TIMESTAMP}.json"

    DEST_JSON_ARRAY="["
    for ((i=0; i<${#DEST_S3_URIS[@]}; i++)); do
        DEST_JSON_ARRAY+="\"${DEST_S3_URIS[$i]}\""
        if (( i < ${#DEST_S3_URIS[@]} - 1 )); then DEST_JSON_ARRAY+=","; fi
    done
    DEST_JSON_ARRAY+="]"

    FILES_JSON_ARRAY="["
    if [[ ${#FILES_LIST[@]} -gt 0 ]]; then
        for ((i=0; i<${#FILES_LIST[@]}; i++)); do
            FILES_JSON_ARRAY+="\"${FILES_LIST[$i]}\""
            if (( i < ${#FILES_LIST[@]} - 1 )); then FILES_JSON_ARRAY+=","; fi
        done
    fi
    FILES_JSON_ARRAY+="]"

    POD_ARN=$(echo "${POD_IDENTITY:-}" | grep -oP '"Arn"\s*:\s*"\K[^"]+' || echo "unknown")
    COPY_STATUS="success"
    if [[ "${COPY_ERRORS:-0}" -gt 0 ]]; then COPY_STATUS="partial_failure"; fi

    cat > "$METADATA_FILE" <<METAEOF
{
    "ticket_id": "${TICKET_ID}",
    "timestamp": "$(date -u '+%Y-%m-%dT%H:%M:%SZ')",
    "operator": "$(whoami)",
    "profile": "${AWS_PROFILE}",
    "region": "${REGION}",
    "cluster": "${CLUSTER_NAME}",
    "cluster_arn": "${CLUSTER_ARN}",
    "context": "${KUBE_CONTEXT_ALIAS}",
    "copy_mode": "${COPY_MODE}",
    "source": "${SOURCE_S3_URI}",
    "destinations": ${DEST_JSON_ARRAY},
    "files": ${FILES_JSON_ARRAY},
    "duration_seconds": ${COPY_DURATION:-0},
    "errors": ${COPY_ERRORS:-0},
    "status": "${COPY_STATUS}",
    "pod_identity_arn": "${POD_ARN}",
    "log_file": "run_${TIMESTAMP}.log",
    "summary_file": "summary_${TICKET_ID}_${TIMESTAMP}.txt"
}
METAEOF
    info "Generated metadata.json"

    # Upload directly from host using aws CLI with SSO profile
    UPLOAD_FAILED=false

    info "Uploading log file to S3 (via host aws CLI)..."
    if run_cmd aws s3 cp "$LOG_FILE" "${LOG_S3_PREFIX}/run_${TIMESTAMP}.log" \
        --profile "$AWS_PROFILE" --region "$REGION" 2>/dev/null; then
        success "✓ Log file uploaded."
    else
        warn "Failed to upload log file."
        UPLOAD_FAILED=true
    fi

    info "Uploading metadata.json to S3..."
    if run_cmd aws s3 cp "$METADATA_FILE" "${LOG_S3_PREFIX}/metadata.json" \
        --profile "$AWS_PROFILE" --region "$REGION" 2>/dev/null; then
        success "✓ metadata.json uploaded."
    else
        warn "Failed to upload metadata.json."
        UPLOAD_FAILED=true
    fi

    if [[ "$UPLOAD_FAILED" != true ]]; then
        LOG_UPLOADED=true
        success "✅ Logs uploaded to: ${LOG_S3_PREFIX}/"
    else
        warn "⚠️  S3 log upload failed — local logs are still available at: $LOG_FILE"
        warn "You can manually upload later from the local path."
    fi

    echo ""
    divider

    # ── Pod Cleanup ──
    if [[ $POD_MODE_INDEX -eq 0 ]]; then
        info "Pod mode was Option A (auto-cleanup). Deleting pod..."
        run_cmd kubectl delete pod "$POD_NAME" -n "$NAMESPACE" \
            --context "$KUBE_CONTEXT_ALIAS" --wait 2>/dev/null || true
        success "Pod '$POD_NAME' deleted."
    else
        warn "Pod mode was Option B (keep pod). Pod '$POD_NAME' is still running."
        echo ""
        select_option "What would you like to do?" \
            "Delete the pod now" \
            "Keep the pod running (remember to delete manually later!)"
        if [[ $SELECTED_INDEX -eq 0 ]]; then
            run_cmd kubectl delete pod "$POD_NAME" -n "$NAMESPACE" \
                --context "$KUBE_CONTEXT_ALIAS" --wait
            success "Pod deleted."
        else
            warn "Pod is STILL RUNNING. Delete it when done:"
            echo -e "  ${CYAN}kubectl delete pod $POD_NAME -n $NAMESPACE --context $KUBE_CONTEXT_ALIAS${NC}"
        fi
    fi

    echo ""
    info "Verifying pod cleanup..."
    if kubectl get pod "$POD_NAME" -n "$NAMESPACE" --context "$KUBE_CONTEXT_ALIAS" &>/dev/null; then
        warn "Pod still exists (may be terminating)."
    else
        success "Pod confirmed terminated."
    fi
}
