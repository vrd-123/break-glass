#!/usr/bin/env bash
# phases/phase_13_summary.sh — Run Summary & Jira Comment

run_phase_13() {
    header "Phase 13: Run Summary"

    SUMMARY_FILE="${LOG_DIR}/summary_${TICKET_ID}_${TIMESTAMP}.txt"

    cat <<EOF | tee "$SUMMARY_FILE"
╔═══════════════════════════════════════════════════════════════╗
║                    BREAK-GLASS COPY SUMMARY                   ║
╠═══════════════════════════════════════════════════════════════╣
  Ticket:         ${TICKET_ID}
  Timestamp:      $(date '+%Y-%m-%d %H:%M:%S %Z')
  Profile:        ${AWS_PROFILE}
  Region:         ${REGION}
  Cluster:        ${CLUSTER_NAME} (${CLUSTER_ARN})
  Context:        ${KUBE_CONTEXT_ALIAS}
  Pod:            ${POD_NAME} (namespace: ${NAMESPACE})
  Pod Identity:   ${POD_IDENTITY_ARN:-unknown}
  Copy Mode:      ${COPY_MODE}
  Source:         ${SOURCE_S3_URI}
$(for ((i=0; i<${#DEST_S3_URIS[@]}; i++)); do echo "  Dest $((i+1)):         ${DEST_S3_URIS[$i]}"; done)
  Duration:       ${COPY_DURATION:-0}s
  Failed dests:   ${COPY_ERRORS:-0} of ${#DEST_S3_URIS[@]}
  Failed objects: ${COPY_FAILED_OBJECTS:-0}
  Local Log:      ${LOG_FILE}
$(if [[ "$LOG_UPLOADED" == true ]]; then echo "  S3 Logs:        ${LOG_S3_PREFIX}/"; fi)
╚═══════════════════════════════════════════════════════════════╝
EOF

    # Upload summary to S3 if logs were uploaded
    if [[ "$LOG_UPLOADED" == true ]]; then
        info "Uploading summary to S3..."
        _upload_one "$SUMMARY_FILE" "${LOG_S3_PREFIX}/summary_${TICKET_ID}_${TIMESTAMP}.txt" \
            || warn "Could not upload summary to S3 (non-blocking)."
    fi

    # Jira comment template
    echo ""
    divider
    info "Paste-ready Jira comment (copy below into $TICKET_ID):"
    divider
    cat <<EOF
_S3 Copy/Sync Completed_
* _Copy Mode:_ ${COPY_MODE}
* _Source:_ {{${SOURCE_S3_URI}}}
$(for dest in "${DEST_S3_URIS[@]}"; do echo "* _Destination:_ {{$dest}}"; done)
$(if [[ "$COPY_MODE" == "cp-files" ]]; then echo "* _Files:_"; for f in "${FILES_LIST[@]}"; do echo "** {{$f}}"; done; fi)
* _Cluster:_ ${CLUSTER_NAME} (context: ${KUBE_CONTEXT_ALIAS})
* _Pod:_ ${POD_NAME} (namespace: ${NAMESPACE})
* _Duration:_ ${COPY_DURATION:-0}s
* _Validation:_ See Phase 11 output for the post-copy dry-run result.
$(if [[ "${COPY_ERRORS:-0}" -gt 0 ]]; then echo "* _⚠️ Errors:_ ${COPY_ERRORS} destination(s), ${COPY_FAILED_OBJECTS:-0} object(s) failed — see thread for details."; fi)
$(if [[ "$LOG_UPLOADED" == true ]]; then echo "* _Logs:_ {{${LOG_S3_PREFIX}/}}"; fi)
* _Executed by:_ $(whoami) on $(date '+%Y-%m-%d %H:%M %Z')
EOF
    divider

    echo ""
    success "Summary saved to: $SUMMARY_FILE"
    success "Full log saved to: $LOG_FILE"
    if [[ "$LOG_UPLOADED" == true ]]; then
        success "S3 logs at: ${LOG_S3_PREFIX}/"
    fi

    # Clean up checkpoint on successful completion
    CKPT_FILE_FINAL="${CHECKPOINT_DIR}/${TICKET_ID}.checkpoint"
    if [[ -f "$CKPT_FILE_FINAL" ]]; then
        rm -f "$CKPT_FILE_FINAL"
        info "Checkpoint file cleaned up (run completed successfully)."
    fi

    echo ""
    success "Done! 🎉"
}
