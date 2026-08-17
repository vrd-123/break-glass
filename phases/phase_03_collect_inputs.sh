#!/usr/bin/env bash
# phases/phase_03_collect_inputs.sh — Collect Copy Task Inputs
# Supports importing from bot-generated ticket_vars.sh

run_phase_03() {
    if should_skip_phase 3; then
        skip "Phase 3: Collect Copy Task Inputs (checkpoint)"
        return
    fi

    # --import already loaded and validated the inputs.
    if [[ "${INPUTS_IMPORTED:-false}" == true ]]; then
        header "Phase 3: Collect Copy Task Inputs (auto-imported)"
        success "Variables loaded from: $CLI_IMPORT_FILE"
        _select_pod_mode
        save_checkpoint 3
        return
    fi

    header "Phase 3: Collect Copy Task Inputs"

    # ── Import or Manual entry ──
    select_option "How would you like to provide copy task inputs?" \
        "Import from bot-generated file (ticket_vars.sh)" \
        "Enter manually (interactive prompts)"

    if [[ $SELECTED_INDEX -eq 0 ]]; then
        # ── Import mode ──
        echo ""
        read -rp "$(echo -e "${BOLD}Enter path to ticket_vars.sh${NC} (default: ./ticket_vars.sh): ")" VARS_PATH
        VARS_PATH="${VARS_PATH:-./ticket_vars.sh}"

        if import_ticket_vars "$VARS_PATH"; then
            info "Inputs imported. Selecting pod lifecycle mode..."
        else
            warn "Import not used. Falling back to manual entry."
            _collect_inputs_manual
        fi
    else
        # ── Manual entry mode ──
        _collect_inputs_manual
    fi

    _select_pod_mode
    save_checkpoint 3
}

# Pod lifecycle mode, common to the import and manual paths.
_select_pod_mode() {
    echo ""
    select_option "Pod lifecycle mode (Confluence Section 4):" \
        "Option A — Interactive + auto-cleanup (--rm, recommended for quick tasks)" \
        "Option B — Keep pod running (delete manually later, for long transfers)"
    POD_MODE_INDEX=$SELECTED_INDEX
}

# Internal: prompt until a valid S3 URI is entered, result in READ_S3_URI
_read_s3_uri() {
    local prompt="$1" value
    while true; do
        read -rp "$(echo -e "${BOLD}${prompt}${NC}: ")" value
        if [[ -z "$value" ]]; then
            error "An S3 URI is required."
            continue
        fi
        value=$(strip_trailing_slash "$value")
        if validate_s3_uri "$value"; then
            READ_S3_URI="$value"
            return
        fi
        error "Not a valid S3 URI. Expected s3://bucket/prefix with no empty path segment ('//')."
    done
}

# Internal: Manual input collection
_collect_inputs_manual() {
    while true; do
        read -rp "$(echo -e "${BOLD}Enter Jira Ticket ID${NC} (e.g., PRODOPS-3579): ")" TICKET_ID
        validate_ticket_id "${TICKET_ID:-}" && break
        error "Expected a ticket id like PRODOPS-3579 — it is used in log paths and file names."
    done

    echo ""
    _read_s3_uri "Enter Source S3 URI (e.g., s3://bucket/prefix/)"
    SOURCE_S3_URI="$READ_S3_URI"

    echo ""
    select_option "How many destination paths?" "1" "2" "3"
    NUM_DESTS=$((SELECTED_INDEX + 1))

    DEST_S3_URIS=()
    DEST_ENVS=()
    for ((i=1; i<=NUM_DESTS; i++)); do
        _read_s3_uri "Enter Destination $i S3 URI"
        DEST_S3_URIS+=("$READ_S3_URI")
        DEST_ENVS+=("unknown")
    done

    echo ""
    select_option "Select copy mode (see Confluence Section 2 for guidance):" \
        "sync       — Incremental copy (new/updated objects, supports --dryrun)" \
        "cp-single  — Copy specific file(s) via a batch loop (Section 8.4)" \
        "cp-recursive — Copy entire prefix once (cp --recursive)"
    COPY_MODE_INDEX=$SELECTED_INDEX

    case $COPY_MODE_INDEX in
        0) COPY_MODE="sync" ;;
        1) COPY_MODE="cp-files" ;;
        2) COPY_MODE="cp-recursive" ;;
    esac
    info "Copy mode: $COPY_MODE"

    FILES_LIST=()
    if [[ "$COPY_MODE" == "cp-files" ]]; then
        echo ""
        info "Enter file names to copy (one per line). Press Enter on empty line to finish:"
        while true; do
            read -rp "  File: " fname
            [[ -z "$fname" ]] && break
            if ! validate_object_key "$fname"; then
                error "  Not a safe object key: $fname"
                error "  Expected a relative key without spaces, quotes or '..'."
                continue
            fi
            FILES_LIST+=("$fname")
        done
        if [[ ${#FILES_LIST[@]} -eq 0 ]]; then
            error "At least one file is required for cp-files mode."
            exit 1
        fi
        info "Files to copy: ${#FILES_LIST[@]}"
    fi
}
