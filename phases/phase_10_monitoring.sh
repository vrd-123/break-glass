#!/usr/bin/env bash
# phases/phase_10_monitoring.sh — Monitoring Tip

run_phase_10() {
    if should_skip_phase 10; then
        skip "Phase 10: Monitoring Tip (checkpoint)"
        return
    fi

    echo ""
    divider
    info "TIP: To monitor from another terminal:"
    echo -e "  ${CYAN}kubectl get pods -n $NAMESPACE --context $KUBE_CONTEXT_ALIAS${NC}"
    echo -e "  ${CYAN}kubectl logs $POD_NAME -n $NAMESPACE --context $KUBE_CONTEXT_ALIAS${NC}"
    echo ""
    info "If logs are quiet (--only-show-errors), use dry-run count as progress:"
    echo -e "  ${CYAN}kubectl exec --context $KUBE_CONTEXT_ALIAS -n $NAMESPACE $POD_NAME -- aws s3 sync <SRC> <DEST> --dryrun | wc -l${NC}"
    divider
}
