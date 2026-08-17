#!/usr/bin/env bash
# lib/checkpoint.sh — Checkpoint save/load/show/clean system
# Sourced by break_glass_copy.sh

mkdir -p "$CHECKPOINT_DIR"

declare -A CKPT=()

clean_old_checkpoints() {
    find "$CHECKPOINT_DIR" -name "*.checkpoint" -mtime +${CHECKPOINT_MAX_AGE_DAYS} -delete 2>/dev/null || true
}

# Checkpoint file names, sorted. Avoids `find -printf`, which is GNU-only.
list_checkpoints() {
    local f
    for f in "$CHECKPOINT_DIR"/*.checkpoint; do
        [[ -e "$f" ]] || continue
        printf '%s\n' "${f##*/}"
    done | sort
}

# Read a checkpoint as data into CKPT. Sourcing it would execute whatever the
# file contains, and checkpoints are on-disk files anything could have edited.
parse_checkpoint_file() {
    local file="$1" line key val
    CKPT=()
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && continue
        [[ "$line" =~ ^(CHECKPOINT_[A-Z0-9_]+)=(.*)$ ]] || continue
        key="${BASH_REMATCH[1]}"
        val="${BASH_REMATCH[2]}"
        val="${val%\"}"; val="${val#\"}"
        CKPT["$key"]="$val"
    done < "$file"
    [[ -n "${CKPT[CHECKPOINT_PHASE]:-}" ]]
}

save_checkpoint() {
    local phase_num="$1"
    local ticket="${TICKET_ID:-UNKNOWN}"

    # TICKET_ID reaches a file path here, so keep it to the validated shape.
    validate_ticket_id "$ticket" || ticket="UNKNOWN"
    local ckpt_file="${CHECKPOINT_DIR}/${ticket}.checkpoint"

    # Phases 1-2 run before the ticket is known; drop that placeholder file
    # once the real ticket arrives so it stops showing up in the resume list.
    if [[ "$ticket" != "UNKNOWN" && -f "${CHECKPOINT_DIR}/UNKNOWN.checkpoint" ]]; then
        rm -f "${CHECKPOINT_DIR}/UNKNOWN.checkpoint"
    fi

    local dest_list=""
    for d in "${DEST_S3_URIS[@]:-}"; do dest_list+="${d}|"; done
    dest_list="${dest_list%|}"

    local dest_env_list=""
    for e in "${DEST_ENVS[@]:-}"; do dest_env_list+="${e}|"; done
    dest_env_list="${dest_env_list%|}"

    local files_list_str=""
    for f in "${FILES_LIST[@]:-}"; do files_list_str+="${f}|"; done
    files_list_str="${files_list_str%|}"

    cat > "$ckpt_file" <<CKPT
# Break-Glass Checkpoint — ${ticket}
# Last updated: $(date -u '+%Y-%m-%d %H:%M:%S UTC')
CHECKPOINT_PHASE=${phase_num}
CHECKPOINT_SAVED_AT="$(date -u '+%Y-%m-%d %H:%M:%S UTC')"
CHECKPOINT_TICKET_ID="${ticket}"
CHECKPOINT_AWS_PROFILE="${AWS_PROFILE:-}"
CHECKPOINT_REGION="${REGION:-}"
CHECKPOINT_CLUSTER_NAME="${CLUSTER_NAME:-}"
CHECKPOINT_CLUSTER_ARN="${CLUSTER_ARN:-}"
CHECKPOINT_KUBE_CONTEXT_ALIAS="${KUBE_CONTEXT_ALIAS:-}"
CHECKPOINT_SOURCE_S3_URI="${SOURCE_S3_URI:-}"
CHECKPOINT_DEST_S3_URIS="${dest_list}"
CHECKPOINT_DEST_ENVS="${dest_env_list}"
CHECKPOINT_COPY_MODE="${COPY_MODE:-}"
CHECKPOINT_FILES_LIST="${files_list_str}"
CHECKPOINT_POD_MODE_INDEX="${POD_MODE_INDEX:-0}"
CHECKPOINT_POD_NAME="${POD_NAME:-}"
CHECKPOINT_NAMESPACE="${NAMESPACE:-break-glass}"
CHECKPOINT_POD_IDENTITY_ARN="${POD_IDENTITY_ARN:-}"
CHECKPOINT_SOURCE_TOTAL_OBJECTS="${SOURCE_TOTAL_OBJECTS:-}"
CHECKPOINT_SOURCE_TOTAL_SIZE="${SOURCE_TOTAL_SIZE:-}"
CHECKPOINT_COPY_DURATION="${COPY_DURATION:-0}"
CHECKPOINT_COPY_ERRORS="${COPY_ERRORS:-0}"
CHECKPOINT_COPY_FAILED_OBJECTS="${COPY_FAILED_OBJECTS:-0}"
CKPT
}

load_checkpoint() {
    local ckpt_file="$1"
    parse_checkpoint_file "$ckpt_file" || { error "Could not parse checkpoint: $ckpt_file"; exit 1; }

    TICKET_ID="${CKPT[CHECKPOINT_TICKET_ID]:-UNKNOWN}"
    AWS_PROFILE="${CKPT[CHECKPOINT_AWS_PROFILE]:-}"
    REGION="${CKPT[CHECKPOINT_REGION]:-}"
    CLUSTER_NAME="${CKPT[CHECKPOINT_CLUSTER_NAME]:-}"
    CLUSTER_ARN="${CKPT[CHECKPOINT_CLUSTER_ARN]:-}"
    KUBE_CONTEXT_ALIAS="${CKPT[CHECKPOINT_KUBE_CONTEXT_ALIAS]:-}"
    SOURCE_S3_URI="${CKPT[CHECKPOINT_SOURCE_S3_URI]:-}"
    COPY_MODE="${CKPT[CHECKPOINT_COPY_MODE]:-}"
    POD_MODE_INDEX="${CKPT[CHECKPOINT_POD_MODE_INDEX]:-0}"
    POD_NAME="${CKPT[CHECKPOINT_POD_NAME]:-}"
    NAMESPACE="${CKPT[CHECKPOINT_NAMESPACE]:-break-glass}"
    POD_IDENTITY_ARN="${CKPT[CHECKPOINT_POD_IDENTITY_ARN]:-}"
    SOURCE_TOTAL_OBJECTS="${CKPT[CHECKPOINT_SOURCE_TOTAL_OBJECTS]:-}"
    SOURCE_TOTAL_SIZE="${CKPT[CHECKPOINT_SOURCE_TOTAL_SIZE]:-}"
    COPY_DURATION="${CKPT[CHECKPOINT_COPY_DURATION]:-0}"
    COPY_ERRORS="${CKPT[CHECKPOINT_COPY_ERRORS]:-0}"
    COPY_FAILED_OBJECTS="${CKPT[CHECKPOINT_COPY_FAILED_OBJECTS]:-0}"

    DEST_S3_URIS=()
    DEST_ENVS=()
    FILES_LIST=()
    [[ -n "${CKPT[CHECKPOINT_DEST_S3_URIS]:-}" ]] && IFS='|' read -ra DEST_S3_URIS <<< "${CKPT[CHECKPOINT_DEST_S3_URIS]}"
    [[ -n "${CKPT[CHECKPOINT_DEST_ENVS]:-}" ]] && IFS='|' read -ra DEST_ENVS <<< "${CKPT[CHECKPOINT_DEST_ENVS]}"
    [[ -n "${CKPT[CHECKPOINT_FILES_LIST]:-}" ]] && IFS='|' read -ra FILES_LIST <<< "${CKPT[CHECKPOINT_FILES_LIST]}"
}

show_checkpoint() {
    local ckpt_file="$1"
    parse_checkpoint_file "$ckpt_file" || { error "Could not parse checkpoint: $ckpt_file"; return 1; }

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
    local ckpt_phase="${CKPT[CHECKPOINT_PHASE]}"
    local last_phase_name="${phase_names[$ckpt_phase]:-Phase $ckpt_phase}"

    echo -e "${BOLD}╔═══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BOLD}║              EXISTING CHECKPOINT FOUND                        ║${NC}"
    echo -e "${BOLD}╠═══════════════════════════════════════════════════════════════╣${NC}"
    echo -e "  ${BOLD}Ticket:${NC}       ${CKPT[CHECKPOINT_TICKET_ID]:-}"
    echo -e "  ${BOLD}Last Phase:${NC}   ${last_phase_name} ✓"
    echo -e "  ${BOLD}Saved At:${NC}     ${CKPT[CHECKPOINT_SAVED_AT]:-unknown}"
    echo -e "  ${BOLD}Profile:${NC}      ${CKPT[CHECKPOINT_AWS_PROFILE]:-}"
    echo -e "  ${BOLD}Region:${NC}       ${CKPT[CHECKPOINT_REGION]:-}"
    echo -e "  ${BOLD}Cluster:${NC}      ${CKPT[CHECKPOINT_CLUSTER_NAME]:-} (context: ${CKPT[CHECKPOINT_KUBE_CONTEXT_ALIAS]:-})"
    echo -e "  ${BOLD}Source:${NC}       ${CKPT[CHECKPOINT_SOURCE_S3_URI]:-}"
    local _dests=()
    [[ -n "${CKPT[CHECKPOINT_DEST_S3_URIS]:-}" ]] && IFS='|' read -ra _dests <<< "${CKPT[CHECKPOINT_DEST_S3_URIS]}"
    for ((i=0; i<${#_dests[@]}; i++)); do
        echo -e "  ${BOLD}Dest $((i+1)):${NC}       ${_dests[$i]}"
    done
    echo -e "  ${BOLD}Copy Mode:${NC}    ${CKPT[CHECKPOINT_COPY_MODE]:-}"
    if [[ -n "${CKPT[CHECKPOINT_FILES_LIST]:-}" ]]; then
        echo -e "  ${BOLD}Files:${NC}        ${CKPT[CHECKPOINT_FILES_LIST]//|/, }"
    fi
    if [[ -n "${CKPT[CHECKPOINT_POD_NAME]:-}" ]]; then
        echo -e "  ${BOLD}Pod:${NC}          ${CKPT[CHECKPOINT_POD_NAME]}"
    fi
    echo -e "${BOLD}╚═══════════════════════════════════════════════════════════════╝${NC}"
}

# Handle --clear-checkpoints
handle_clear_checkpoints() {
    local local_count
    local_count=$(list_checkpoints | wc -l | tr -d '[:space:]')
    if [[ "$local_count" -gt 0 ]]; then
        rm -f "${CHECKPOINT_DIR}"/*.checkpoint
        success "Deleted $local_count checkpoint file(s)."
    else
        info "No checkpoint files found."
    fi
    exit 0
}

# Shared by --resume and auto-detection: show the checkpoint, ask how to
# resume, and set START_PHASE.
choose_resume_point() {
    local ckpt_file="$1"
    show_checkpoint "$ckpt_file" || exit 1
    echo ""
    parse_checkpoint_file "$ckpt_file"
    local next_phase=$(( ${CKPT[CHECKPOINT_PHASE]} + 1 ))

    select_option "How would you like to resume?" \
        "Resume from Phase ${next_phase} (next incomplete phase)" \
        "Jump to a specific phase" \
        "Start fresh (delete this checkpoint)"

    case $SELECTED_INDEX in
        0)
            load_checkpoint "$ckpt_file"
            START_PHASE=$next_phase
            success "Resuming from Phase ${START_PHASE}."
            ;;
        1)
            echo ""
            read -rp "$(echo -e "${BOLD}Enter phase number to jump to (0-13): ${NC}")" jump_to
            if [[ "$jump_to" =~ ^[0-9]+$ ]] && (( jump_to >= 0 && jump_to <= 13 )); then
                load_checkpoint "$ckpt_file"
                START_PHASE=$jump_to
                success "Jumping to Phase ${START_PHASE}."
            else
                error "Invalid phase number."
                exit 1
            fi
            ;;
        2)
            rm -f "$ckpt_file"
            success "Checkpoint deleted. Starting fresh."
            START_PHASE=0
            ;;
    esac
}

# Handle --resume logic
handle_resume() {
    local ckpt_file=""
    if [[ -n "$CLI_RESUME_TICKET" ]]; then
        ckpt_file="${CHECKPOINT_DIR}/${CLI_RESUME_TICKET}.checkpoint"
        if [[ ! -f "$ckpt_file" ]]; then
            error "No checkpoint found for ticket: $CLI_RESUME_TICKET"
            exit 1
        fi
    else
        mapfile -t CKPT_FILES < <(list_checkpoints)
        if [[ ${#CKPT_FILES[@]} -eq 0 ]]; then
            info "No checkpoints found. Starting fresh."
            CLI_RESUME=""
            return
        fi
        echo ""
        echo -e "${BOLD}Available checkpoints:${NC}"
        CKPT_LABELS=()
        for cf in "${CKPT_FILES[@]}"; do
            parse_checkpoint_file "${CHECKPOINT_DIR}/${cf}" || continue
            CKPT_LABELS+=("${cf%.checkpoint}  (Phase ${CKPT[CHECKPOINT_PHASE]}, saved ${CKPT[CHECKPOINT_SAVED_AT]:-unknown})")
        done
        select_option "Select checkpoint to resume:" "${CKPT_LABELS[@]}"
        ckpt_file="${CHECKPOINT_DIR}/${CKPT_FILES[$SELECTED_INDEX]}"
    fi

    [[ -f "$ckpt_file" ]] && choose_resume_point "$ckpt_file"
}

# Auto-detect existing checkpoints (no --resume flag)
handle_auto_checkpoint() {
    mapfile -t AUTO_CKPTS < <(list_checkpoints)
    [[ ${#AUTO_CKPTS[@]} -eq 0 ]] && return

    echo ""
    warn "Found ${#AUTO_CKPTS[@]} existing checkpoint(s)."
    for cf in "${AUTO_CKPTS[@]}"; do
        info "  • ${cf%.checkpoint}"
    done
    echo ""
    select_option "What would you like to do?" \
        "Start fresh (ignore checkpoints)" \
        "Resume a checkpoint"
    [[ $SELECTED_INDEX -eq 0 ]] && return

    local ckpt_file
    if [[ ${#AUTO_CKPTS[@]} -eq 1 ]]; then
        ckpt_file="${CHECKPOINT_DIR}/${AUTO_CKPTS[0]}"
    else
        CKPT_LABELS=()
        for cf in "${AUTO_CKPTS[@]}"; do
            CKPT_LABELS+=("${cf%.checkpoint}")
        done
        select_option "Select checkpoint:" "${CKPT_LABELS[@]}"
        ckpt_file="${CHECKPOINT_DIR}/${AUTO_CKPTS[$SELECTED_INDEX]}"
    fi
    choose_resume_point "$ckpt_file"
}
