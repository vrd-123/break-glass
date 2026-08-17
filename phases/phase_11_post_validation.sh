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
        info "Validating: $dest"
        echo ""

        info "11.1 — Dry-run check (should show no output if fully synced):"
        if ! pod_capture "aws s3 sync '${SOURCE_S3_URI}/' '${dest}/' --dryrun"; then
            error "✖ Cannot validate — the dry-run itself failed:"
            echo "$POD_OUT"
        elif [[ -z "${POD_OUT//[[:space:]]/}" ]]; then
            success "✓ No remaining differences — copy is complete."
        else
            warn "Dry-run still shows $(count_lines "$POD_OUT") pending object(s):"
            printf '%s\n' "$POD_OUT" | head -n 20
        fi

        echo ""
        info "11.2 — Object count comparison:"
        echo ""
        info "  SOURCE totals:"
        pod_capture "aws s3 ls '${SOURCE_S3_URI}/' --recursive --human-readable --summarize" || true
        printf '%s\n' "$POD_OUT" | tail -n 2
        echo ""
        info "  DESTINATION totals:"
        pod_capture "aws s3 ls '${dest}/' --recursive --human-readable --summarize" || true
        printf '%s\n' "$POD_OUT" | tail -n 2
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

    if ask_yes_no "Investigate exact mismatch objects? (Confluence Section 12)"; then
        for dest in "${DEST_S3_URIS[@]}"; do
            divider
            info "Comparing: ${SOURCE_S3_URI}/ vs ${dest}/"
            _compare_prefixes "$dest"
        done
    fi

    save_checkpoint 11
}

# List both prefixes and diff the keys. The script body is sent over stdin
# because escaping awk's $4 through `sh -c` produced a syntax error that left
# the comparison silently reporting no differences.
_compare_prefixes() {
    local dest="$1" script="${POD_JOB_DIR}/compare.sh"
    printf '%s\n' \
        "#!/bin/sh" \
        "aws s3 ls '${SOURCE_S3_URI}/' --recursive | awk '{ \$1=\"\"; \$2=\"\"; \$3=\"\"; sub(/^ +/, \"\"); print }' | sort > ${POD_JOB_DIR}/src.txt" \
        "aws s3 ls '${dest}/' --recursive | awk '{ \$1=\"\"; \$2=\"\"; \$3=\"\"; sub(/^ +/, \"\"); print }' | sort > ${POD_JOB_DIR}/dst.txt" \
        "echo '--- Objects only in SOURCE ---'" \
        "comm -23 ${POD_JOB_DIR}/src.txt ${POD_JOB_DIR}/dst.txt | head -n 20" \
        "echo ''" \
        "echo '--- Objects only in DESTINATION ---'" \
        "comm -13 ${POD_JOB_DIR}/src.txt ${POD_JOB_DIR}/dst.txt | head -n 20" \
        "echo ''" \
        "echo \"Source count: \$(wc -l < ${POD_JOB_DIR}/src.txt)\"" \
        "echo \"Dest count:   \$(wc -l < ${POD_JOB_DIR}/dst.txt)\"" \
        | pod_write_script "$script"

    pod_exec "$script" || warn "Mismatch investigation failed for $dest"
}
