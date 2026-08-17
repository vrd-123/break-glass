#!/usr/bin/env bash
# phases/phase_10_monitoring.sh — Monitoring Tip
# Runs before Phase 9: monitoring instructions are only useful while the
# transfer is still going.

run_phase_10() {
    if should_skip_phase 10; then
        skip "Phase 10: Monitoring Tip (checkpoint)"
        return
    fi

    echo ""
    divider
    info "TIP: To monitor from another terminal:"
    echo -e "  ${CYAN}kubectl get pods -n $NAMESPACE --context $KUBE_CONTEXT_ALIAS${NC}"
    echo ""
    info "The transfer runs detached inside the pod and writes to a log there,"
    info "so follow that file rather than 'kubectl logs' (the pod's own command"
    info "is just a sleep and produces no output):"
    for ((i=1; i<=${#DEST_S3_URIS[@]}; i++)); do
        echo -e "  ${CYAN}kubectl exec --context $KUBE_CONTEXT_ALIAS -n $NAMESPACE $POD_NAME -- tail -f ${POD_JOB_DIR}/copy-${i}.log${NC}"
    done
    echo ""
    info "With --only-show-errors a quiet log means progress, not a stall. To"
    info "gauge remaining work, count what a dry-run still wants to copy:"
    echo -e "  ${CYAN}kubectl exec --context $KUBE_CONTEXT_ALIAS -n $NAMESPACE $POD_NAME -- sh -c \"aws s3 sync ${SOURCE_S3_URI}/ ${DEST_S3_URIS[0]}/ --dryrun | wc -l\"${NC}"
    divider
}
