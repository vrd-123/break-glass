#!/usr/bin/env bash
# phases/phase_03_collect_inputs.sh — Collect Copy Task Inputs
# MODIFIED: Supports importing from bot-generated ticket_vars.sh

run_phase_03() {
    if should_skip_phase 3; then
        skip "Phase 3: Collect Copy Task Inputs (checkpoint)"
        return
    fi

    header "Phase 3: Collect Copy Task Inputs"

    # ── NEW: Import or Manual entry ──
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
            error "Import failed. Falling back to manual entry."
            _collect_inputs_manual
        fi
    else
        # ── Manual entry mode (original) ──
        _collect_inputs_manual
    fi

    # Pod lifecycle mode (common to both paths)
    echo ""
    select_option "Pod lifecycle mode (Confluence Section 4):" \
        "Option A — Interactive + auto-cleanup (--rm, recommended for quick tasks)" \
        "Option B — Keep pod running (delete manually later, for long transfers)"
    POD_MODE_INDEX=$SELECTED_INDEX

    save_checkpoint 3
}

# Internal: Manual input collection (original Phase 3 logic)
_collect_inputs_manual() {
    read -rp "$(echo -e "${BOLD}Enter Jira Ticket ID${NC} (e.g., PRODOPS-3579): ")" TICKET_ID
    TICKET_ID="${TICKET_ID:-UNKNOWN}"

    echo ""
    read -rp "$(echo -e "${BOLD}Enter Source S3 URI${NC} (e.g., s3://bucket/prefix/): ")" SOURCE_S3_URI
    if [[ -z "$SOURCE_S3_URI" ]]; then
        error "Source S3 URI is required."
        exit 1
    fi
    SOURCE_S3_URI=$(strip_trailing_slash "$SOURCE_S3_URI")

    echo ""
    select_option "How many destination paths?" "1" "2" "3"
    NUM_DESTS=$((SELECTED_INDEX + 1))

    DEST_S3_URIS=()
    for ((i=1; i<=NUM_DESTS; i++)); do
        read -rp "$(echo -e "${BOLD}Enter Destination $i S3 URI${NC}: ")" dest
        if [[ -z "$dest" ]]; then
            error "Destination URI cannot be empty."
            exit 1
        fi
        dest=$(strip_trailing_slash "$dest")
        DEST_S3_URIS+=("$dest")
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
            FILES_LIST+=("$fname")
        done
        if [[ ${#FILES_LIST[@]} -eq 0 ]]; then
            error "At least one file is required for cp-files mode."
            exit 1
        fi
        info "Files to copy: ${#FILES_LIST[@]}"
    fi
}
