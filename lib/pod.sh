#!/usr/bin/env bash
# lib/pod.sh — Break-glass pod command execution, detached job control, cleanup
# Sourced by break_glass_copy.sh

POD_JOB_DIR="/tmp/break-glass"

# Run a command inside the break-glass pod, streaming its output.
pod_exec() {
    local cmd_string="$1"
    show_cmd "kubectl exec --context ${KUBE_CONTEXT_ALIAS} -n ${NAMESPACE} ${POD_NAME} -- sh -c \"${cmd_string}\""
    kubectl exec --context "$KUBE_CONTEXT_ALIAS" -n "$NAMESPACE" "$POD_NAME" -- sh -c "$cmd_string"
}

# Run a command inside the pod, capturing its combined output in POD_OUT and
# returning the command's real exit status. Callers must branch on that status:
# matching output text against words like "error" or "invalid" both misses
# failures and flags healthy prefixes that contain those words.
pod_capture() {
    local cmd_string="$1" status=0
    show_cmd "kubectl exec --context ${KUBE_CONTEXT_ALIAS} -n ${NAMESPACE} ${POD_NAME} -- sh -c \"${cmd_string}\""
    POD_OUT=$(kubectl exec --context "$KUBE_CONTEXT_ALIAS" -n "$NAMESPACE" "$POD_NAME" -- sh -c "$cmd_string" 2>&1) || status=$?
    return "$status"
}

# Write a script into the pod from stdin. Sending the body over stdin keeps
# multi-line commands out of the `sh -c` argument, where nested quoting
# silently corrupts anything containing quotes or $.
pod_write_script() {
    local remote_path="$1"
    show_cmd "kubectl exec -i --context ${KUBE_CONTEXT_ALIAS} -n ${NAMESPACE} ${POD_NAME} -- sh -c \"cat > ${remote_path}\""
    kubectl exec -i --context "$KUBE_CONTEXT_ALIAS" -n "$NAMESPACE" "$POD_NAME" \
        -- sh -c "mkdir -p '${POD_JOB_DIR}' && cat > '${remote_path}' && chmod +x '${remote_path}'"
}

# Start a script inside the pod detached from this kubectl session, so the
# transfer survives a dropped connection, VPN drop or host sleep — the reason
# the break-glass pod is used in the first place.
# Sets POD_JOB_LOG and POD_JOB_RC for pod_job_wait.
pod_job_start() {
    local tag="$1" body="$2"
    local script="${POD_JOB_DIR}/${tag}.sh"
    POD_JOB_LOG="${POD_JOB_DIR}/${tag}.log"
    POD_JOB_RC="${POD_JOB_DIR}/${tag}.rc"

    printf '%s\n' "$body" | pod_write_script "$script"
    pod_exec "rm -f '${POD_JOB_LOG}' '${POD_JOB_RC}'; nohup /bin/sh -c '${script} > ${POD_JOB_LOG} 2>&1; echo \$? > ${POD_JOB_RC}' >/dev/null 2>&1 &"
}

# Wait for a detached pod job, streaming new log lines as they appear.
# Returns the job's own exit code.
pod_job_wait() {
    local poll_interval="${1:-10}" shown=0 chunk rc
    local marker="__BREAK_GLASS_RC__"

    while true; do
        # The remote command exits 0 even while the job is still running (no rc
        # file yet); a missing marker means the exec itself failed.
        if ! pod_capture "tail -n +$((shown + 1)) '${POD_JOB_LOG}' 2>/dev/null; echo '${marker}'; cat '${POD_JOB_RC}' 2>/dev/null; exit 0" \
            || [[ "$POD_OUT" != *"${marker}"* ]]; then
            warn "Lost contact with the pod while polling; the transfer keeps running. Retrying in ${poll_interval}s."
            sleep "$poll_interval"
            continue
        fi

        chunk="${POD_OUT%%${marker}*}"
        rc="${POD_OUT##*${marker}}"
        rc="${rc//[[:space:]]/}"

        if [[ -n "${chunk//[[:space:]]/}" ]]; then
            printf '%s' "$chunk"
            shown=$((shown + $(count_lines "${chunk%$'\n'}")))
        fi

        [[ "$rc" =~ ^[0-9]+$ ]] && return "$rc"
        sleep "$poll_interval"
    done
}

# Delete the break-glass pod, ignoring an already-absent pod.
delete_pod() {
    local wait_flag="${1:---wait}"
    run_cmd kubectl delete pod "$POD_NAME" -n "$NAMESPACE" \
        --context "$KUBE_CONTEXT_ALIAS" "$wait_flag" --ignore-not-found 2>/dev/null
}

# Registered on EXIT/INT/TERM. Without this, any unexpected failure or Ctrl-C
# leaves a pod holding the break-glass IAM role until its deadline expires.
cleanup_on_exit() {
    local rc=$? sig="${1:-}"
    trap - EXIT INT TERM

    # On a signal $? is usually 0, which would report an interrupted transfer
    # as a successful run.
    case "$sig" in
        INT)  rc=130 ;;
        TERM) rc=143 ;;
    esac

    if [[ "${POD_CREATED:-false}" == true && "${CLEANUP_DONE:-false}" != true ]]; then
        echo ""
        if [[ "${POD_MODE_INDEX:-0}" -eq 0 ]]; then
            warn "Run ended early (exit ${rc}). Deleting pod '${POD_NAME}' so the break-glass role is not left active."
            delete_pod --wait=false && success "Pod deletion requested." \
                || warn "Could not delete pod. Delete it manually: kubectl delete pod ${POD_NAME} -n ${NAMESPACE} --context ${KUBE_CONTEXT_ALIAS}"
        else
            warn "Run ended early (exit ${rc}). Pod '${POD_NAME}' was kept (Option B) — any detached transfer is still running."
            warn "Check it:  kubectl exec --context ${KUBE_CONTEXT_ALIAS} -n ${NAMESPACE} ${POD_NAME} -- tail -f ${POD_JOB_DIR}/copy-1.log"
            warn "Delete it: kubectl delete pod ${POD_NAME} -n ${NAMESPACE} --context ${KUBE_CONTEXT_ALIAS}"
        fi
    fi

    # Restore the original fds and let the log tee drain before exiting.
    if [[ -n "${STDOUT_FD:-}" ]]; then
        exec 1>&"$STDOUT_FD" 2>&"$STDERR_FD"
        [[ -n "${TEE_PID:-}" ]] && wait "$TEE_PID" 2>/dev/null
    fi
    exit "$rc"
}
