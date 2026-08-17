#!/usr/bin/env bash
# phases/phase_11_post_validation.sh — Post-Validation

run_phase_11() {
    if should_skip_phase 11; then
        skip "Phase 11: Post-Validation (checkpoint)"
        return
    fi

    header "Phase 11: Post-Validation"

    for dest in "${DEST_S3_URIS[@]}"; do
        divider
        SRC_URI="${SOURCE_S3_URI}/"
        DEST_URI="${dest}/"

        info "Validating: $dest"
        echo ""

        info "11.1 — Dry-run check (should show no output if fully synced):"
        DRYRUN_OUTPUT=$(pod_exec "aws s3 sync '${SRC_URI}' '${DEST_URI}' --dryrun 2>&1") || true
        TRIMMED=$(echo "$DRYRUN_OUTPUT" | tr -d '[:space:]')
        if [[ -z "$DRYRUN_OUTPUT" || -z "$TRIMMED" || "$TRIMMED" == "0" ]]; then
            success "✓ No remaining differences — copy is complete."
        elif echo "$DRYRUN_OUTPUT" | grep -qi "error\|denied\|forbidden"; then
            error "✖ Cannot validate — access denied."
        else
            warn "Dry-run still shows pending objects:"
            echo "$DRYRUN_OUTPUT"
        fi

        echo ""
        info "11.2 — Object count comparison:"
        echo ""
        SOURCE_LS_URI="${SOURCE_S3_URI}/"
        DEST_LS_URI="${dest}/"
        info "  SOURCE totals:"
        pod_exec "aws s3 ls '${SOURCE_LS_URI}' --recursive --human-readable --summarize 2>&1 | tail -n 2" || true
        echo ""
        info "  DESTINATION totals:"
        pod_exec "aws s3 ls '${DEST_LS_URI}' --recursive --human-readable --summarize 2>&1 | tail -n 2" || true
    done

    echo ""
    divider
    info "NOTE (Confluence Section 11): Minor object count mismatches can occur even"
    info "when data is fully synced. Common causes:"
    echo "  • S3 folder marker objects (counted but not copied by sync)"
    echo "  • 0-byte files existing in one bucket but not the other"
    echo "  • Empty folders are not copied (S3 folders are just prefixes)"
    echo "  • Hidden/system objects from other tools"
    echo "  • New files added to source during sync"
    divider

    echo ""
    read -rp "$(echo -e "${YELLOW}Investigate exact mismatch objects? (Confluence Section 12) [y/N]: ${NC}")" do_mismatch
    if [[ "$do_mismatch" =~ ^[Yy]$ ]]; then
        for dest in "${DEST_S3_URIS[@]}"; do
            divider
            SRC_URI="${SOURCE_S3_URI}/"
            DEST_URI="${dest}/"
            info "Comparing: ${SRC_URI} vs ${DEST_URI}"
            pod_exec "
                aws s3 ls '${SRC_URI}' --recursive | awk '{print \\\$4}' | sort > /tmp/src.txt
                aws s3 ls '${DEST_URI}' --recursive | awk '{print \\\$4}' | sort > /tmp/dst.txt
                echo '--- Objects only in SOURCE ---'
                comm -23 /tmp/src.txt /tmp/dst.txt | head -n 20
                echo ''
                echo '--- Objects only in DESTINATION ---'
                comm -13 /tmp/src.txt /tmp/dst.txt | head -n 20
                echo ''
                echo 'Source count:' \\\$(wc -l < /tmp/src.txt)
                echo 'Dest count:' \\\$(wc -l < /tmp/dst.txt)
            " || warn "Mismatch investigation failed for $dest"
        done
    fi

    save_checkpoint 11
}
