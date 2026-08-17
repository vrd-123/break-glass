#!/usr/bin/env bash
# phases/phase_09_execute.sh — Execute Copy

run_phase_09() {
    if should_skip_phase 9; then
        skip "Phase 9: Execute Copy (checkpoint)"
        return
    fi

    header "Phase 9: Execute Copy"

    COPY_START=$(date +%s)
    COPY_ERRORS=0

    for dest in "${DEST_S3_URIS[@]}"; do
        divider
        SRC_URI="${SOURCE_S3_URI}/"
        DEST_URI="${dest}/"

        info "Copying: ${SRC_URI} → ${DEST_URI}"
        echo ""

        DEST_FAILED=false

        case "$COPY_MODE" in
            sync)
                info "Running sync..."
                if ! pod_exec "aws s3 sync '${SRC_URI}' '${DEST_URI}' --only-show-errors"; then
                    error "Sync FAILED for destination: $dest"
                    COPY_ERRORS=$((COPY_ERRORS + 1))
                    DEST_FAILED=true
                fi
                ;;
            cp-files)
                info "Running batch file copy (${#FILES_LIST[@]} files)..."
                FILE_ERRORS=0
                for f in "${FILES_LIST[@]}"; do
                    SRC_FILE="${SOURCE_S3_URI}/${f}"
                    DEST_FILE="${dest}/${f}"
                    echo -ne "  Copying: ${f} ... "
                    if pod_exec "aws s3 cp '${SRC_FILE}' '${DEST_FILE}'" 2>/dev/null; then
                        echo -e "${GREEN}OK${NC}"
                    else
                        echo -e "${RED}FAILED${NC}"
                        FILE_ERRORS=$((FILE_ERRORS + 1))
                    fi
                done
                if [[ $FILE_ERRORS -gt 0 ]]; then
                    error "$FILE_ERRORS/${#FILES_LIST[@]} file(s) FAILED for destination: $dest"
                    COPY_ERRORS=$((COPY_ERRORS + 1))
                    DEST_FAILED=true
                fi
                ;;
            cp-recursive)
                info "Running recursive copy..."
                if ! pod_exec "aws s3 cp '${SRC_URI}' '${DEST_URI}' --recursive"; then
                    error "Recursive copy FAILED for destination: $dest"
                    COPY_ERRORS=$((COPY_ERRORS + 1))
                    DEST_FAILED=true
                fi
                ;;
        esac

        if [[ "$DEST_FAILED" == false ]]; then
            success "✅ Copy completed successfully for: $dest"
        else
            error "❌ Copy had errors for: $dest"
            if [[ ${#DEST_S3_URIS[@]} -gt 1 ]]; then
                confirm_proceed "Continue with next destination?"
            fi
        fi
        echo ""
    done

    COPY_END=$(date +%s)
    COPY_DURATION=$((COPY_END - COPY_START))
    info "Total copy duration: ${COPY_DURATION}s"

    if [[ $COPY_ERRORS -gt 0 ]]; then
        warn "$COPY_ERRORS destination(s) had errors. Check output above."
    fi

    save_checkpoint 9
}
