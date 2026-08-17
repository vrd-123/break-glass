#!/usr/bin/env bash
# phases/phase_05_launch_pod.sh — Create Break-Glass Pod

run_phase_05() {
    NAMESPACE="${NAMESPACE:-break-glass}"

    if should_skip_phase 5; then
        skip "Phase 5: Launch Break-Glass Pod (checkpoint)"
        if [[ -z "${POD_NAME:-}" ]]; then
            error "No pod name in the checkpoint — cannot reattach. Re-run from Phase 5."
            exit 1
        fi
        POD_STATUS=$(kubectl get pod "$POD_NAME" -n "$NAMESPACE" --context "$KUBE_CONTEXT_ALIAS" \
            -o jsonpath='{.status.phase}' 2>/dev/null || echo "NotFound")
        if [[ "$POD_STATUS" != "Running" ]]; then
            warn "Pod '$POD_NAME' is not running (status: $POD_STATUS). Re-creating..."
            SKIP_POD_CREATE=false
        else
            success "Pod '$POD_NAME' is still Running from previous session."
            success "Reattached to pod '$POD_NAME'."
            POD_CREATED=true
            # Don't checkpoint phase 5 here: the checkpoint is already further
            # along, and rewriting it would lose that progress.
            return
        fi
    else
        header "Phase 5: Launch Break-Glass Pod"

        # A shared fixed name lets two operators collide, and the "delete
        # existing pod" branch below would then kill a colleague's transfer.
        POD_NAME="s3-sync-$(dns_safe "$TICKET_ID" 20)-$(dns_safe "$(whoami)" 12)-$(date +%H%M%S)"
        SKIP_POD_CREATE=false

        if kubectl get pod "$POD_NAME" -n "$NAMESPACE" --context "$KUBE_CONTEXT_ALIAS" &>/dev/null; then
            warn "Pod '$POD_NAME' already exists in namespace '$NAMESPACE'."
            select_option "What would you like to do?" \
                "Delete existing pod and create a new one" \
                "Reuse existing pod (skip creation)" \
                "Abort"
            case $SELECTED_INDEX in
                0)
                    info "Deleting existing pod..."
                    delete_pod --wait
                    success "Pod deleted."
                    ;;
                1)
                    info "Reusing existing pod..."
                    POD_STATUS=$(kubectl get pod "$POD_NAME" -n "$NAMESPACE" --context "$KUBE_CONTEXT_ALIAS" \
                        -o jsonpath='{.status.phase}' 2>/dev/null || echo "Unknown")
                    if [[ "$POD_STATUS" != "Running" ]]; then
                        error "Existing pod is not Running (status: $POD_STATUS). Delete it first."
                        exit 1
                    fi
                    success "Pod is Running. Reusing."
                    SKIP_POD_CREATE=true
                    POD_CREATED=true
                    ;;
                2) warn "Aborted."; exit 0 ;;
            esac
        fi
    fi

    if [[ "${SKIP_POD_CREATE:-false}" != "true" ]]; then
        info "Creating break-glass pod: $POD_NAME"
        info "  Namespace:      $NAMESPACE"
        info "  Image:          $POD_IMAGE"
        info "  ServiceAccount: break-glass"
        info "  Context:        $KUBE_CONTEXT_ALIAS"
        info "  Deadline:       ${POD_TTL_SECONDS}s (enforced by Kubernetes)"

        if [[ "$POD_IMAGE" == *:latest ]]; then
            warn "Image tag ':latest' is mutable, so runs are not reproducible for audit."
            warn "Set BREAK_GLASS_IMAGE (or --pod-image) to a pinned digest from internal ECR."
        fi

        # activeDeadlineSeconds makes Kubernetes reap the pod even if this
        # script never gets to clean up, so the break-glass role cannot stay
        # attached to a forgotten pod indefinitely.
        POD_OVERRIDES=$(printf '{ "spec": { "serviceAccountName": "break-glass", "activeDeadlineSeconds": %s }}' "$POD_TTL_SECONDS")

        run_cmd kubectl run "$POD_NAME" \
            --context "$KUBE_CONTEXT_ALIAS" \
            --namespace "$NAMESPACE" \
            --image "$POD_IMAGE" \
            --overrides "$POD_OVERRIDES" \
            --labels "app=break-glass-s3-copy,ticket=$(dns_safe "$TICKET_ID" 40),owner=$(dns_safe "$(whoami)" 40)" \
            --restart=Never \
            --command -- sleep "$POD_TTL_SECONDS"

        POD_CREATED=true

        info "Waiting for pod to reach Running state..."
        WAIT_TIMEOUT=120
        ELAPSED=0
        while true; do
            POD_STATUS=$(kubectl get pod "$POD_NAME" -n "$NAMESPACE" --context "$KUBE_CONTEXT_ALIAS" \
                -o jsonpath='{.status.phase}' 2>/dev/null || echo "Pending")
            if [[ "$POD_STATUS" == "Running" ]]; then
                success "Pod is Running."
                break
            fi
            if (( ELAPSED >= WAIT_TIMEOUT )); then
                error "Pod did not reach Running state within ${WAIT_TIMEOUT}s. Current status: $POD_STATUS"
                exit 1
            fi
            sleep 3
            ELAPSED=$((ELAPSED + 3))
            echo -ne "  Status: $POD_STATUS (${ELAPSED}s elapsed)\r"
        done
    fi

    save_checkpoint 5
}
