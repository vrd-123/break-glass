#!/usr/bin/env bash
# phases/phase_05_launch_pod.sh — Create Break-Glass Pod

run_phase_05() {
    if should_skip_phase 5; then
        skip "Phase 5: Launch Break-Glass Pod (checkpoint)"
        POD_NAME="${POD_NAME:-s3-sync-pod}"
        NAMESPACE="${NAMESPACE:-break-glass}"
        POD_STATUS=$(kubectl get pod "$POD_NAME" -n "$NAMESPACE" --context "$KUBE_CONTEXT_ALIAS" \
            -o jsonpath='{.status.phase}' 2>/dev/null || echo "NotFound")
        if [[ "$POD_STATUS" != "Running" ]]; then
            warn "Pod '$POD_NAME' is not running (status: $POD_STATUS). Re-creating..."
            SKIP_POD_CREATE=false
        else
            success "Pod '$POD_NAME' is still Running from previous session."
            SKIP_POD_CREATE=true
        fi
    else
        header "Phase 5: Launch Break-Glass Pod"

        POD_NAME="s3-sync-pod"
        NAMESPACE="break-glass"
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
                    run_cmd kubectl delete pod "$POD_NAME" -n "$NAMESPACE" \
                        --context "$KUBE_CONTEXT_ALIAS" --wait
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
                    ;;
                2) warn "Aborted."; exit 0 ;;
            esac
        fi
    fi

    if [[ "${SKIP_POD_CREATE:-false}" != "true" ]]; then
        info "Creating break-glass pod: $POD_NAME"
        info "  Namespace:      $NAMESPACE"
        info "  Image:          amazon/aws-cli:latest"
        info "  ServiceAccount: break-glass"
        info "  Context:        $KUBE_CONTEXT_ALIAS"

        run_cmd kubectl run "$POD_NAME" \
            --context "$KUBE_CONTEXT_ALIAS" \
            --namespace "$NAMESPACE" \
            --image amazon/aws-cli:latest \
            --overrides '{ "spec": { "serviceAccount": "break-glass" }}' \
            --restart=Never \
            --command -- sleep 86400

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

        save_checkpoint 5
    fi
}
