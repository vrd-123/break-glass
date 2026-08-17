#!/usr/bin/env bash
# phases/phase_12_cleanup.sh — S3 Log Upload & Pod Cleanup

run_phase_12() {
    header "Phase 12: S3 Log Upload & Cleanup"

    LOG_UPLOADED=false
    LOG_S3_PREFIX=""

    _write_metadata
    _upload_logs

    echo ""
    divider

    _cleanup_pod

    echo ""
    info "Verifying pod cleanup..."
    if kubectl get pod "$POD_NAME" -n "$NAMESPACE" --context "$KUBE_CONTEXT_ALIAS" &>/dev/null; then
        warn "Pod still exists (may be terminating)."
    else
        success "Pod confirmed terminated."
    fi
}

_write_metadata() {
    METADATA_FILE="${LOG_DIR}/metadata_${TIMESTAMP}.json"

    local dest_json="[" files_json="[" failed_json="[" i
    for ((i=0; i<${#DEST_S3_URIS[@]}; i++)); do
        (( i > 0 )) && dest_json+=","
        dest_json+="\"$(json_escape "${DEST_S3_URIS[$i]}")\""
    done
    dest_json+="]"
    for ((i=0; i<${#FILES_LIST[@]}; i++)); do
        (( i > 0 )) && files_json+=","
        files_json+="\"$(json_escape "${FILES_LIST[$i]}")\""
    done
    files_json+="]"
    for ((i=0; i<${#FAILED_OBJECTS[@]}; i++)); do
        (( i > 0 )) && failed_json+=","
        failed_json+="\"$(json_escape "${FAILED_OBJECTS[$i]}")\""
    done
    failed_json+="]"

    local copy_status="success"
    if [[ "${COPY_ERRORS:-0}" -gt 0 ]]; then copy_status="partial_failure"; fi

    cat > "$METADATA_FILE" <<METAEOF
{
    "ticket_id": "$(json_escape "${TICKET_ID}")",
    "timestamp": "$(date -u '+%Y-%m-%dT%H:%M:%SZ')",
    "operator": "$(json_escape "$(whoami)")",
    "profile": "$(json_escape "${AWS_PROFILE}")",
    "region": "$(json_escape "${REGION}")",
    "cluster": "$(json_escape "${CLUSTER_NAME}")",
    "cluster_arn": "$(json_escape "${CLUSTER_ARN}")",
    "context": "$(json_escape "${KUBE_CONTEXT_ALIAS}")",
    "pod_name": "$(json_escape "${POD_NAME}")",
    "copy_mode": "$(json_escape "${COPY_MODE}")",
    "source": "$(json_escape "${SOURCE_S3_URI}")",
    "destinations": ${dest_json},
    "files": ${files_json},
    "duration_seconds": ${COPY_DURATION:-0},
    "failed_destinations": ${COPY_ERRORS:-0},
    "failed_objects_count": ${COPY_FAILED_OBJECTS:-0},
    "failed_objects": ${failed_json},
    "status": "${copy_status}",
    "pod_identity_arn": "$(json_escape "${POD_IDENTITY_ARN:-unknown}")",
    "log_file": "run_${TIMESTAMP}.log",
    "summary_file": "summary_${TICKET_ID}_${TIMESTAMP}.txt"
}
METAEOF
    info "Generated metadata.json"
}

_upload_logs() {
    # Run logs list every object key that was copied, so they are not safe to
    # drop into whichever client data bucket happens to be the destination.
    if [[ -z "$S3_LOG_BUCKET" ]]; then
        warn "No log bucket configured — skipping S3 upload. Logs stay local:"
        warn "  $LOG_FILE"
        warn "Set --log-bucket (a dedicated, access-controlled audit bucket) plus"
        warn "--log-kms-key-id to archive them."
        return 0
    fi

    local log_base
    log_base=$(strip_trailing_slash "$S3_LOG_BUCKET")
    [[ "$log_base" == s3://* ]] || log_base="s3://${log_base}"
    if ! validate_s3_uri "$log_base"; then
        error "--log-bucket is not a valid S3 URI: $S3_LOG_BUCKET — skipping upload."
        return 0
    fi

    if [[ -z "$S3_LOG_KMS_KEY_ID" ]]; then
        error "No KMS key configured for log upload — skipping it."
        error "Audit logs must be encrypted with an approved KMS key; pass"
        error "--log-kms-key-id (or set S3_LOG_KMS_KEY_ID). Logs stay local: $LOG_FILE"
        return 0
    fi

    LOG_S3_PREFIX="${log_base}/break-glass-logs/${TICKET_ID}/${TIMESTAMP}"
    info "Uploading logs to: ${LOG_S3_PREFIX}/"
    echo ""

    local upload_failed=false
    info "Uploading log file to S3 (via host aws CLI)..."
    if _upload_one "$LOG_FILE" "${LOG_S3_PREFIX}/run_${TIMESTAMP}.log"; then
        success "✓ Log file uploaded."
    else
        warn "Failed to upload log file: $RUN_OUT"
        upload_failed=true
    fi

    info "Uploading metadata.json to S3..."
    if _upload_one "$METADATA_FILE" "${LOG_S3_PREFIX}/metadata.json"; then
        success "✓ metadata.json uploaded."
    else
        warn "Failed to upload metadata.json: $RUN_OUT"
        upload_failed=true
    fi

    if [[ "$upload_failed" != true ]]; then
        LOG_UPLOADED=true
        success "✅ Logs uploaded to: ${LOG_S3_PREFIX}/"
    else
        warn "⚠️  S3 log upload failed — local logs are still available at: $LOG_FILE"
        warn "You can manually upload later from the local path."
    fi
}

# Upload one artefact with explicit SSE-KMS.
_upload_one() {
    run_capture aws s3 cp "$1" "$2" \
        --profile "$AWS_PROFILE" --region "$REGION" \
        --sse aws:kms --sse-kms-key-id "$S3_LOG_KMS_KEY_ID"
}

_cleanup_pod() {
    if [[ $POD_MODE_INDEX -eq 0 ]]; then
        info "Pod mode was Option A (auto-cleanup). Deleting pod..."
        delete_pod --wait || true
        success "Pod '$POD_NAME' deleted."
        CLEANUP_DONE=true
        return
    fi

    warn "Pod mode was Option B (keep pod). Pod '$POD_NAME' is still running."
    echo ""
    select_option "What would you like to do?" \
        "Delete the pod now" \
        "Keep the pod running (remember to delete manually later!)"
    if [[ $SELECTED_INDEX -eq 0 ]]; then
        delete_pod --wait
        success "Pod deleted."
    else
        warn "Pod is STILL RUNNING. Delete it when done:"
        echo -e "  ${CYAN}kubectl delete pod $POD_NAME -n $NAMESPACE --context $KUBE_CONTEXT_ALIAS${NC}"
        warn "Kubernetes will reap it after ${POD_TTL_SECONDS}s regardless."
    fi
    CLEANUP_DONE=true
}
