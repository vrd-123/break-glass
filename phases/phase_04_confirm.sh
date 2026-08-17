#!/usr/bin/env bash
# phases/phase_04_confirm.sh — Confirmation Summary

run_phase_04() {
    if should_skip_phase 4; then
        skip "Phase 4: Confirmation Summary (checkpoint)"
        return
    fi

    header "Phase 4: Confirmation Summary"

    echo -e "  ${BOLD}Ticket:${NC}       $TICKET_ID"
    echo -e "  ${BOLD}Profile:${NC}      $AWS_PROFILE"
    echo -e "  ${BOLD}Region:${NC}       $REGION"
    echo -e "  ${BOLD}Cluster:${NC}      $CLUSTER_NAME"
    echo -e "  ${BOLD}Cluster ARN:${NC}  $CLUSTER_ARN"
    echo -e "  ${BOLD}Context:${NC}      $KUBE_CONTEXT_ALIAS"
    echo -e "  ${BOLD}Source:${NC}       $SOURCE_S3_URI"
    for ((i=0; i<${#DEST_S3_URIS[@]}; i++)); do
        echo -e "  ${BOLD}Dest $((i+1)):${NC}       ${DEST_S3_URIS[$i]}"
    done
    echo -e "  ${BOLD}Copy Mode:${NC}    $COPY_MODE"
    if [[ "$COPY_MODE" == "cp-files" ]]; then
        echo -e "  ${BOLD}Files:${NC}        ${FILES_LIST[*]}"
    fi
    if [[ $POD_MODE_INDEX -eq 0 ]]; then
        echo -e "  ${BOLD}Pod Mode:${NC}     Option A (auto-cleanup with --rm)"
    else
        echo -e "  ${BOLD}Pod Mode:${NC}     Option B (keep pod, manual delete)"
    fi
    echo ""
    confirm_proceed "All inputs correct? Proceed to launch break-glass pod?"
}
