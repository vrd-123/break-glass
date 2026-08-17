#!/usr/bin/env bash
# phases/phase_08_dryrun.sh — Dry-Run (Mandatory Safety Gate)

run_phase_08() {
    if should_skip_phase 8; then
        skip "Phase 8: Dry-Run (checkpoint)"
        return
    fi

    header "Phase 8: Dry-Run (Mandatory Safety Gate)"

    DRYRUN_ERRORS=0

    for dest in "${DEST_S3_URIS[@]}"; do
        divider
        SRC_URI="${SOURCE_S3_URI}/"
        DEST_URI="${dest}/"

        info "Dry-run for: ${SRC_URI} → ${DEST_URI}"
        echo ""

        case "$COPY_MODE" in
            sync)
                info "Preview (first 50 lines):"
                SYNC_DRYRUN=$(pod_exec "aws s3 sync '${SRC_URI}' '${DEST_URI}' --dryrun 2>&1") || true
                if echo "$SYNC_DRYRUN" | grep -qi "error\|denied\|forbidden"; then
                    error "Dry-run failed:"
                    echo "$SYNC_DRYRUN"
                    DRYRUN_ERRORS=$((DRYRUN_ERRORS + 1))
                else
                    echo "$SYNC_DRYRUN" | head -n 50
                    echo ""
                    info "Total objects that would be copied:"
                    echo "$SYNC_DRYRUN" | wc -l
                fi
                ;;

            cp-files)
                info "Running actual --dryrun for each file:"
                CP_DRYRUN_FAILED=0
                for f in "${FILES_LIST[@]}"; do
                    echo -e "  ${CYAN}▸${NC} ${f}"
                    SRC_FILE="${SOURCE_S3_URI}/${f}"
                    DEST_FILE="${dest}/${f}"
                    DRYRUN_RESULT=$(pod_exec "aws s3 cp '${SRC_FILE}' '${DEST_FILE}' --dryrun 2>&1") || true
                    if echo "$DRYRUN_RESULT" | grep -qi "error\|denied\|forbidden\|fatal\|does not exist\|invalid"; then
                        error "    ✖ FAILED: $DRYRUN_RESULT"
                        CP_DRYRUN_FAILED=$((CP_DRYRUN_FAILED + 1))
                    else
                        success "    ✔ $DRYRUN_RESULT"
                    fi
                done
                if [[ $CP_DRYRUN_FAILED -gt 0 ]]; then
                    error "$CP_DRYRUN_FAILED/${#FILES_LIST[@]} file(s) failed dry-run for $dest"
                    DRYRUN_ERRORS=$((DRYRUN_ERRORS + 1))
                fi
                ;;

            cp-recursive)
                info "Preview (first 50 lines):"
                RECURSIVE_DRYRUN=$(pod_exec "aws s3 cp '${SRC_URI}' '${DEST_URI}' --recursive --dryrun 2>&1") || true
                if echo "$RECURSIVE_DRYRUN" | grep -qi "error\|denied\|forbidden"; then
                    error "Dry-run failed:"
                    echo "$RECURSIVE_DRYRUN"
                    DRYRUN_ERRORS=$((DRYRUN_ERRORS + 1))
                else
                    echo "$RECURSIVE_DRYRUN" | head -n 50
                    echo ""
                    info "Total objects count:"
                    echo "$RECURSIVE_DRYRUN" | wc -l
                fi
                ;;
        esac
    done

    divider
    echo ""
    if [[ $DRYRUN_ERRORS -gt 0 ]]; then
        warn "⚠️  $DRYRUN_ERRORS destination(s) had dry-run errors."
        warn "This usually means an AccessDenied or missing file issue."
        echo ""
    fi
    confirm_proceed "Dry-run complete. Proceed with ACTUAL COPY?"

    save_checkpoint 8
}
