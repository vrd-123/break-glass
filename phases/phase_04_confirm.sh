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
        echo -e "  ${BOLD}Dest $((i+1)):${NC}       ${DEST_S3_URIS[$i]} (env: ${DEST_ENVS[$i]:-unknown})"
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

    # A destination that is the same as, or nested under, the source (or vice
    # versa) means the pair was entered wrong — copying it would corrupt data.
    local dest
    for dest in "${DEST_S3_URIS[@]}"; do
        if uri_overlaps "$SOURCE_S3_URI" "$dest"; then
            echo ""
            error "Source and destination overlap:"
            error "  Source:      $SOURCE_S3_URI"
            error "  Destination: $dest"
            error "Check the ticket — the source/destination pair looks reversed or duplicated."
            exit 1
        fi
    done

    _confirm_prod_destinations
    echo ""
    confirm_proceed "All inputs correct? Proceed to launch break-glass pod?"
}

# Writing into production is the one mistake that cannot be undone, and these
# runs are normally prod → lower environment. Require the bucket name typed out.
_confirm_prod_destinations() {
    local i dest bucket typed
    for ((i=0; i<${#DEST_S3_URIS[@]}; i++)); do
        dest="${DEST_S3_URIS[$i]}"
        if looks_like_prod "$dest" || looks_like_prod "${DEST_ENVS[$i]:-unknown}"; then
            bucket=$(get_bucket_name "$dest")
            echo ""
            warn "═══════════════════════════════════════════════════════════════"
            warn "  DESTINATION LOOKS LIKE PRODUCTION"
            warn "═══════════════════════════════════════════════════════════════"
            warn "  Destination: $dest"
            warn "  Env label:   ${DEST_ENVS[$i]:-unknown}"
            warn "  Source:      $SOURCE_S3_URI"
            warn "  These copies normally run prod → lower environment. If this"
            warn "  pair is reversed, you are about to overwrite production data."
            echo ""
            read -rp "$(echo -e "${YELLOW}Type the destination bucket name to confirm writing to production: ${NC}")" typed
            if [[ "$typed" != "$bucket" ]]; then
                error "Bucket name did not match ('$typed' != '$bucket'). Aborting."
                exit 1
            fi
            success "Production write confirmed for: $bucket"
        fi
    done
}
