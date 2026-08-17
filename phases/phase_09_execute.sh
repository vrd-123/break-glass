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
    COPY_FAILED_OBJECTS=0
    FAILED_OBJECTS=()

    local idx dest job_body job_tag
    for ((idx=0; idx<${#DEST_S3_URIS[@]}; idx++)); do
        dest="${DEST_S3_URIS[$idx]}"
        job_tag="copy-$((idx + 1))"
        divider

        info "Copying: ${SOURCE_S3_URI}/ → ${dest}/"
        echo ""

        job_body=$(_build_copy_script "$dest")

        # The transfer runs detached inside the pod: a dropped kubectl session,
        # VPN drop or host sleep no longer kills a multi-hour copy.
        pod_job_start "$job_tag" "$job_body"
        success "Transfer started in the pod (detached). Log: ${POD_JOB_LOG}"
        info "Streaming output; safe to leave running."
        echo ""

        if pod_job_wait "$POLL_INTERVAL"; then
            success "✅ Copy completed successfully for: $dest"
        else
            error "❌ Copy had errors for: $dest"
            COPY_ERRORS=$((COPY_ERRORS + 1))
            _collect_failed_objects
            if (( idx < ${#DEST_S3_URIS[@]} - 1 )); then
                confirm_proceed "Continue with next destination?"
            fi
        fi
        echo ""
    done

    COPY_END=$(date +%s)
    COPY_DURATION=$((COPY_END - COPY_START))
    info "Total copy duration: ${COPY_DURATION}s"

    if [[ $COPY_ERRORS -gt 0 ]]; then
        warn "$COPY_ERRORS of ${#DEST_S3_URIS[@]} destination(s) had errors."
        if [[ ${#FAILED_OBJECTS[@]} -gt 0 ]]; then
            warn "Objects that failed to copy (${#FAILED_OBJECTS[@]}):"
            for f in "${FAILED_OBJECTS[@]}"; do
                echo "  • $f"
            done
        fi
    fi

    save_checkpoint 9
}

# Build the shell script that runs inside the pod for one destination.
# Every interpolated value is validated in Phase 3 / import, so single quotes
# here cannot be escaped by a crafted path or file name.
_build_copy_script() {
    local dest="$1" f
    local lines=("#!/bin/sh")

    case "$COPY_MODE" in
        sync)
            lines+=("aws s3 sync '${SOURCE_S3_URI}/' '${dest}/' --only-show-errors")
            ;;
        cp-recursive)
            lines+=("aws s3 cp '${SOURCE_S3_URI}/' '${dest}/' --recursive")
            ;;
        cp-files)
            lines+=("rc=0")
            for f in "${FILES_LIST[@]}"; do
                lines+=("if aws s3 cp '${SOURCE_S3_URI}/${f}' '${dest}/${f}'; then echo 'COPIED: ${f}'; else echo 'FAILED: ${f}'; rc=1; fi")
            done
            lines+=('exit $rc')
            ;;
    esac

    printf '%s\n' "${lines[@]}"
}

# Read the per-object failures the pod job recorded, so the summary and the
# audit record name the objects instead of only counting destinations.
_collect_failed_objects() {
    [[ "$COPY_MODE" != "cp-files" ]] && return 0
    pod_capture "grep '^FAILED: ' '${POD_JOB_LOG}' 2>/dev/null || true" || return 0
    [[ -z "${POD_OUT//[[:space:]]/}" ]] && return 0
    local line
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        FAILED_OBJECTS+=("${line#FAILED: }")
    done <<< "$POD_OUT"
    COPY_FAILED_OBJECTS=${#FAILED_OBJECTS[@]}
}
