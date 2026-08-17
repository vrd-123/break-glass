#!/usr/bin/env bash
# phases/phase_08_dryrun.sh — Dry-Run (Mandatory Safety Gate)

run_phase_08() {
    if should_skip_phase 8; then
        skip "Phase 8: Dry-Run (checkpoint)"
        return
    fi

    header "Phase 8: Dry-Run (Mandatory Safety Gate)"

    # An empty source means the prefix is wrong; the copy would "succeed"
    # having transferred nothing.
    if [[ "${SOURCE_TOTAL_OBJECTS:-}" == "0" ]]; then
        error "Source contains 0 objects: ${SOURCE_S3_URI}/"
        error "Check the prefix in the ticket before running a copy."
        exit 1
    fi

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
                if pod_capture "aws s3 sync '${SRC_URI}' '${DEST_URI}' --dryrun"; then
                    printf '%s\n' "$POD_OUT" | head -n 50
                    echo ""
                    info "Objects that would be copied: $(count_lines "$POD_OUT")"
                else
                    error "Dry-run failed:"
                    echo "$POD_OUT"
                    DRYRUN_ERRORS=$((DRYRUN_ERRORS + 1))
                fi
                ;;

            cp-files)
                info "Running actual --dryrun for each file:"
                CP_DRYRUN_FAILED=0
                for f in "${FILES_LIST[@]}"; do
                    echo -e "  ${CYAN}▸${NC} ${f}"
                    if pod_capture "aws s3 cp '${SOURCE_S3_URI}/${f}' '${dest}/${f}' --dryrun"; then
                        success "    ✔ $POD_OUT"
                    else
                        error "    ✖ FAILED: $POD_OUT"
                        CP_DRYRUN_FAILED=$((CP_DRYRUN_FAILED + 1))
                    fi
                done
                if [[ $CP_DRYRUN_FAILED -gt 0 ]]; then
                    error "$CP_DRYRUN_FAILED/${#FILES_LIST[@]} file(s) failed dry-run for $dest"
                    DRYRUN_ERRORS=$((DRYRUN_ERRORS + 1))
                fi
                ;;

            cp-recursive)
                info "Preview (first 50 lines):"
                if pod_capture "aws s3 cp '${SRC_URI}' '${DEST_URI}' --recursive --dryrun"; then
                    printf '%s\n' "$POD_OUT" | head -n 50
                    echo ""
                    info "Objects that would be copied: $(count_lines "$POD_OUT")"
                else
                    error "Dry-run failed:"
                    echo "$POD_OUT"
                    DRYRUN_ERRORS=$((DRYRUN_ERRORS + 1))
                fi
                ;;
        esac
    done

    divider
    echo ""
    info "Source totals: ${SOURCE_TOTAL_OBJECTS:-unknown} objects, ${SOURCE_TOTAL_SIZE:-unknown}"
    if [[ "$COPY_MODE" == "cp-files" ]]; then
        info "About to copy ${#FILES_LIST[@]} named file(s) to ${#DEST_S3_URIS[@]} destination(s)."
    else
        info "About to copy ${SOURCE_S3_URI}/ to ${#DEST_S3_URIS[@]} destination(s)."
    fi

    if [[ $DRYRUN_ERRORS -gt 0 ]]; then
        echo ""
        warn "⚠️  $DRYRUN_ERRORS destination(s) had dry-run errors."
        warn "This usually means an AccessDenied or missing file issue."
    fi
    confirm_proceed "Dry-run complete. Proceed with ACTUAL COPY?"

    save_checkpoint 8
}
