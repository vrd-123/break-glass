#!/usr/bin/env bash
# lib/checkpoint.sh — Checkpoint save/load/show/clean system
# Sourced by break_glass_copy.sh

mkdir -p "$CHECKPOINT_DIR"

clean_old_checkpoints() {
    find "$CHECKPOINT_DIR" -name "*.checkpoint" -mtime +${CHECKPOINT_MAX_AGE_DAYS} -delete 2>/dev/null || true
}

save_checkpoint() {
    local phase_num="$1"
    local ticket="${TICKET_ID:-UNKNOWN}"
    local ckpt_file="${CHECKPOINT_DIR}/${ticket}.checkpoint"

    local dest_list=""
    for d in "${DEST_S3_URIS[@]:-}"; do dest_list+="${d}|"; done
    dest_list="${dest_list%|}"

    local files_list_str=""
    for f in "${FILES_LIST[@]:-}"; do files_list_str+="${f}|"; done
    files_list_str="${files_list_str%|}"

    cat > "$ckpt_file" <<CKPT
# Break-Glass Checkpoint — ${ticket}
# Last updated: $(date -u '+%Y-%m-%d %H:%M:%S UTC')
CHECKPOINT_PHASE=${phase_num}
CHECKPOINT_TICKET_ID="${ticket}"
CHECKPOINT_AWS_PROFILE="${AWS_PROFILE:-}"
CHECKPOINT_REGION="${REGION:-}"
CHECKPOINT_CLUSTER_NAME="${CLUSTER_NAME:-}"
CHECKPOINT_CLUSTER_ARN="${CLUSTER_ARN:-}"
CHECKPOINT_KUBE_CONTEXT_ALIAS="${KUBE_CONTEXT_ALIAS:-}"
CHECKPOINT_SOURCE_S3_URI="${SOURCE_S3_URI:-}"
CHECKPOINT_DEST_S3_URIS="${dest_list}"
CHECKPOINT_COPY_MODE="${COPY_MODE:-}"
CHECKPOINT_FILES_LIST="${files_list_str}"
CHECKPOINT_POD_MODE_INDEX="${POD_MODE_INDEX:-0}"
CHECKPOINT_POD_NAME="${POD_NAME:-s3-sync-pod}"
CHECKPOINT_NAMESPACE="${NAMESPACE:-break-glass}"
CHECKPOINT_COPY_DURATION="${COPY_DURATION:-0}"
CHECKPOINT_COPY_ERRORS="${COPY_ERRORS:-0}"
CKPT
}

load_checkpoint() {
    local ckpt_file="$1"
    # shellcheck disable=SC1090
    source "$ckpt_file"

    TICKET_ID="$CHECKPOINT_TICKET_ID"
    AWS_PROFILE="$CHECKPOINT_AWS_PROFILE"
    REGION="$CHECKPOINT_REGION"
    CLUSTER_NAME="$CHECKPOINT_CLUSTER_NAME"
    CLUSTER_ARN="$CHECKPOINT_CLUSTER_ARN"
    KUBE_CONTEXT_ALIAS="$CHECKPOINT_KUBE_CONTEXT_ALIAS"
    SOURCE_S3_URI="$CHECKPOINT_SOURCE_S3_URI"
    COPY_MODE="$CHECKPOINT_COPY_MODE"
    POD_MODE_INDEX="$CHECKPOINT_POD_MODE_INDEX"
    POD_NAME="$CHECKPOINT_POD_NAME"
    NAMESPACE="$CHECKPOINT_NAMESPACE"
    COPY_DURATION="${CHECKPOINT_COPY_DURATION:-0}"
    COPY_ERRORS="${CHECKPOINT_COPY_ERRORS:-0}"

    IFS='|' read -ra DEST_S3_URIS <<< "$CHECKPOINT_DEST_S3_URIS"
    IFS='|' read -ra FILES_LIST <<< "${CHECKPOINT_FILES_LIST:-}"
}

show_checkpoint() {
    local ckpt_file="$1"
    # shellcheck disable=SC1090
    source "$ckpt_file"
    local phase_names=(
        "Phase 0: Pre-flight Checks"
        "Phase 1: AWS SSO Login"
        "Phase 2: EKS Cluster Setup"
        "Phase 3: Collect Inputs"
        "Phase 4: Confirmation"
        "Phase 5: Launch Pod"
        "Phase 6: Verify Identity"
        "Phase 7: Baseline Checks"
        "Phase 8: Dry-Run"
        "Phase 9: Execute Copy"
        "Phase 10: Monitoring"
        "Phase 11: Post-Validation"
        "Phase 12: Cleanup"
        "Phase 13: Summary"
    )
    local last_phase_name="${phase_names[$CHECKPOINT_PHASE]:-Phase $CHECKPOINT_PHASE}"
    local saved_at
    saved_at=$(grep '^# Last updated:' "$ckpt_file" | sed 's/# Last updated: //')

    echo -e "${BOLD}╔═══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BOLD}║              EXISTING CHECKPOINT FOUND                        ║${NC}"
    echo -e "${BOLD}╠═══════════════════════════════════════════════════════════════╣${NC}"
    echo -e "  ${BOLD}Ticket:${NC}       $CHECKPOINT_TICKET_ID"
    echo -e "  ${BOLD}Last Phase:${NC}   ${last_phase_name} ✓"
    echo -e "  ${BOLD}Saved At:${NC}     ${saved_at}"
    echo -e "  ${BOLD}Profile:${NC}      $CHECKPOINT_AWS_PROFILE"
    echo -e "  ${BOLD}Region:${NC}       $CHECKPOINT_REGION"
    echo -e "  ${BOLD}Cluster:${NC}      $CHECKPOINT_CLUSTER_NAME (context: $CHECKPOINT_KUBE_CONTEXT_ALIAS)"
    echo -e "  ${BOLD}Source:${NC}       $CHECKPOINT_SOURCE_S3_URI"
    IFS='|' read -ra _dests <<< "$CHECKPOINT_DEST_S3_URIS"
    for ((i=0; i<${#_dests[@]}; i++)); do
        echo -e "  ${BOLD}Dest $((i+1)):${NC}       ${_dests[$i]}"
    done
    echo -e "  ${BOLD}Copy Mode:${NC}    $CHECKPOINT_COPY_MODE"
    if [[ -n "${CHECKPOINT_FILES_LIST:-}" ]]; then
        echo -e "  ${BOLD}Files:${NC}        ${CHECKPOINT_FILES_LIST//|/, }"
    fi
    echo -e "${BOLD}╚═══════════════════════════════════════════════════════════════╝${NC}"
}

# Handle --clear-checkpoints
handle_clear_checkpoints() {
    local local_count
    local_count=$(find "$CHECKPOINT_DIR" -name "*.checkpoint" 2>/dev/null | wc -l)
    if [[ "$local_count" -gt 0 ]]; then
        rm -f "${CHECKPOINT_DIR}"/*.checkpoint
        success "Deleted $local_count checkpoint file(s)."
    else
        info "No checkpoint files found."
    fi
    exit 0
}

# Handle --resume logic
handle_resume() {
    if [[ -n "$CLI_RESUME_TICKET" ]]; then
        CKPT_FILE="${CHECKPOINT_DIR}/${CLI_RESUME_TICKET}.checkpoint"
        if [[ ! -f "$CKPT_FILE" ]]; then
            error "No checkpoint found for ticket: $CLI_RESUME_TICKET"
            exit 1
        fi
    else
        mapfile -t CKPT_FILES < <(find "$CHECKPOINT_DIR" -name "*.checkpoint" -printf "%f\n" 2>/dev/null | sort)
        if [[ ${#CKPT_FILES[@]} -eq 0 ]]; then
            info "No checkpoints found. Starting fresh."
            CLI_RESUME=""
            return
        else
            echo ""
            echo -e "${BOLD}Available checkpoints:${NC}"
            CKPT_LABELS=()
            for cf in "${CKPT_FILES[@]}"; do
                ticket_name="${cf%.checkpoint}"
                saved_at=$(grep '^# Last updated:' "${CHECKPOINT_DIR}/${cf}" | sed 's/# Last updated: //')
                # shellcheck disable=SC1090
                source "${CHECKPOINT_DIR}/${cf}"
                CKPT_LABELS+=("${ticket_name}  (Phase ${CHECKPOINT_PHASE}, saved ${saved_at})")
            done
            select_option "Select checkpoint to resume:" "${CKPT_LABELS[@]}"
            CKPT_FILE="${CHECKPOINT_DIR}/${CKPT_FILES[$SELECTED_INDEX]}"
        fi
    fi

    if [[ -n "${CKPT_FILE:-}" && -f "${CKPT_FILE:-}" ]]; then
        show_checkpoint "$CKPT_FILE"
        echo ""
        # shellcheck disable=SC1090
        source "$CKPT_FILE"
        NEXT_PHASE=$((CHECKPOINT_PHASE + 1))

        select_option "How would you like to resume?" \
            "Resume from Phase ${NEXT_PHASE} (next incomplete phase)" \
            "Jump to a specific phase" \
            "Start fresh (delete this checkpoint)"

        case $SELECTED_INDEX in
            0)
                load_checkpoint "$CKPT_FILE"
                START_PHASE=$NEXT_PHASE
                success "Resuming from Phase ${START_PHASE}."
                ;;
            1)
                echo ""
                read -rp "$(echo -e "${BOLD}Enter phase number to jump to (0-13): ${NC}")" jump_to
                if [[ "$jump_to" =~ ^[0-9]+$ ]] && (( jump_to >= 0 && jump_to <= 13 )); then
                    load_checkpoint "$CKPT_FILE"
                    START_PHASE=$jump_to
                    success "Jumping to Phase ${START_PHASE}."
                else
                    error "Invalid phase number."
                    exit 1
                fi
                ;;
            2)
                rm -f "$CKPT_FILE"
                success "Checkpoint deleted. Starting fresh."
                START_PHASE=0
                ;;
        esac
    fi
}

# Auto-detect existing checkpoints (no --resume flag)
handle_auto_checkpoint() {
    mapfile -t AUTO_CKPTS < <(find "$CHECKPOINT_DIR" -name "*.checkpoint" -printf "%f\n" 2>/dev/null | sort)
    if [[ ${#AUTO_CKPTS[@]} -gt 0 ]]; then
        echo ""
        warn "Found ${#AUTO_CKPTS[@]} existing checkpoint(s)."
        for cf in "${AUTO_CKPTS[@]}"; do
            ticket_name="${cf%.checkpoint}"
            info "  • $ticket_name"
        done
        echo ""
        select_option "What would you like to do?" \
            "Start fresh (ignore checkpoints)" \
            "Resume a checkpoint"
        if [[ $SELECTED_INDEX -eq 1 ]]; then
            if [[ ${#AUTO_CKPTS[@]} -eq 1 ]]; then
                CKPT_FILE="${CHECKPOINT_DIR}/${AUTO_CKPTS[0]}"
            else
                CKPT_LABELS=()
                for cf in "${AUTO_CKPTS[@]}"; do
                    ticket_name="${cf%.checkpoint}"
                    CKPT_LABELS+=("$ticket_name")
                done
                select_option "Select checkpoint:" "${CKPT_LABELS[@]}"
                CKPT_FILE="${CHECKPOINT_DIR}/${AUTO_CKPTS[$SELECTED_INDEX]}"
            fi
            show_checkpoint "$CKPT_FILE"
            # shellcheck disable=SC1090
            source "$CKPT_FILE"
            NEXT_PHASE=$((CHECKPOINT_PHASE + 1))
            select_option "How would you like to resume?" \
                "Resume from Phase ${NEXT_PHASE}" \
                "Jump to a specific phase" \
                "Start fresh"
            case $SELECTED_INDEX in
                0) load_checkpoint "$CKPT_FILE"; START_PHASE=$NEXT_PHASE ;;
                1)
                    read -rp "$(echo -e "${BOLD}Enter phase number (0-13): ${NC}")" jump_to
                    if [[ "$jump_to" =~ ^[0-9]+$ ]] && (( jump_to >= 0 && jump_to <= 13 )); then
                        load_checkpoint "$CKPT_FILE"; START_PHASE=$jump_to
                    else error "Invalid phase."; exit 1; fi
                    ;;
                2) START_PHASE=0 ;;
            esac
        fi
    fi
}
