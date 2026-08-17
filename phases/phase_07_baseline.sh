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

    SOURCE_TOTAL_OBJECTS=""
    SOURCE_TOTAL_SIZE=""

    info "SOURCE: ${SOURCE_S3_URI}/"
    if pod_capture "aws s3 ls '${SOURCE_S3_URI}/' --recursive --human-readable --summarize"; then
        printf '%s\n' "$POD_OUT" | tail -n 2
        SOURCE_TOTAL_OBJECTS=$(_summarize_field "$POD_OUT" "Total Objects")
        SOURCE_TOTAL_SIZE=$(_summarize_field "$POD_OUT" "Total Size")
    else
        warn "Could not list source — output:"
        echo "$POD_OUT"
    fi

    for dest in "${DEST_S3_URIS[@]}"; do
        divider
        info "DESTINATION: ${dest}/"
        if pod_capture "aws s3 ls '${dest}/' --recursive --human-readable --summarize"; then
            printf '%s\n' "$POD_OUT" | tail -n 2
        else
            warn "Could not list destination: $dest — output:"
            echo "$POD_OUT"
        fi
    done
    divider

    save_checkpoint 7
}

# Pull one "Total Objects:" / "Total Size:" value out of an --summarize listing.
_summarize_field() {
    printf '%s\n' "$1" | sed -n "s/^[[:space:]]*$2:[[:space:]]*\(.*\)$/\1/p" | tail -n 1
}
