#!/usr/bin/env bash
# phases/phase_07_baseline.sh — Baseline Checks (Before Copy)

run_phase_07() {
    if should_skip_phase 7; then
        skip "Phase 7: Baseline Checks (checkpoint)"
        return
    fi

    header "Phase 7: Baseline Checks (Before Copy)"

    info "Capturing object count + total size for source and destination(s)..."
    divider

    SOURCE_LS_URI="${SOURCE_S3_URI}/"

    info "SOURCE: ${SOURCE_LS_URI}"
    SOURCE_BASELINE=$(pod_exec "aws s3 ls '${SOURCE_LS_URI}' --recursive --human-readable --summarize 2>&1") || true
    if echo "$SOURCE_BASELINE" | grep -qi "error\|denied\|forbidden\|invalid"; then
        warn "Could not list source — output:"
        echo "$SOURCE_BASELINE"
    else
        echo "$SOURCE_BASELINE" | tail -n 2
    fi

    for dest in "${DEST_S3_URIS[@]}"; do
        divider
        DEST_LS_URI="${dest}/"
        info "DESTINATION: ${DEST_LS_URI}"
        DEST_BASELINE=$(pod_exec "aws s3 ls '${DEST_LS_URI}' --recursive --human-readable --summarize 2>&1") || true
        if echo "$DEST_BASELINE" | grep -qi "error\|denied\|forbidden\|invalid"; then
            warn "Could not list destination: $dest — output:"
            echo "$DEST_BASELINE"
        else
            echo "$DEST_BASELINE" | tail -n 2
        fi
    done
    divider

    save_checkpoint 7
}
