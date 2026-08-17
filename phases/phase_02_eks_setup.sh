#!/usr/bin/env bash
# phases/phase_02_eks_setup.sh — EKS Cluster & Kubectl Context Setup

run_phase_02() {
    if should_skip_phase 2; then
        skip "Phase 2: EKS Cluster & Kubectl Context Setup (checkpoint)"
        return
    fi

    header "Phase 2: EKS Cluster & Kubectl Context Setup"

    info "Current kubectl context:"
    kubectl config current-context 2>/dev/null || warn "No current context set."

    # Region selection menu
    echo ""
    REGION_OPTIONS=(
        "us-east-1    (N. Virginia) — Default"
        "us-east-2    (Ohio)"
        "us-west-1    (N. California)"
        "us-west-2    (Oregon)"
        "eu-west-1    (Ireland)"
        "eu-central-1 (Frankfurt)"
        "Other        (enter manually)"
    )
    select_option "Select AWS Region:" "${REGION_OPTIONS[@]}"

    if [[ $SELECTED_INDEX -eq 6 ]]; then
        read -rp "$(echo -e "${BOLD}Enter AWS region code${NC} (e.g., ap-south-1): ")" REGION
        if [[ -z "$REGION" ]]; then
            error "Region cannot be empty."
            exit 1
        fi
    else
        REGION=$(echo "$SELECTED_VALUE" | awk '{print $1}')
    fi
    info "Selected region: ${BOLD}$REGION${NC}"

    # List EKS clusters
    info "Listing EKS clusters in region $REGION..."
    if ! run_capture aws eks list-clusters --region "$REGION" --profile "$AWS_PROFILE" \
        --query 'clusters[]' --output text; then
        error "Failed to list EKS clusters:"
        echo "$RUN_OUT"
        exit 1
    fi

    mapfile -t CLUSTERS < <(printf '%s\n' "$RUN_OUT" | tr '\t' '\n' | sed '/^[[:space:]]*$/d')
    if [[ ${#CLUSTERS[@]} -eq 0 ]]; then
        error "No EKS clusters found in $REGION."
        exit 1
    fi

    select_option "Select EKS Cluster:" "${CLUSTERS[@]}"
    CLUSTER_NAME="$SELECTED_VALUE"
    info "Selected cluster: ${BOLD}$CLUSTER_NAME${NC}"

    echo ""
    info "Fetching cluster ARN..."
    if run_capture aws eks describe-cluster --name "$CLUSTER_NAME" --region "$REGION" \
        --profile "$AWS_PROFILE" --query "cluster.arn" --output text; then
        CLUSTER_ARN="$RUN_OUT"
        success "Cluster ARN: $CLUSTER_ARN"
    else
        warn "Could not fetch cluster ARN (non-blocking):"
        echo "$RUN_OUT"
        CLUSTER_ARN="(unavailable)"
    fi

    echo ""
    read -rp "$(echo -e "${BOLD}Enter kubectl context alias${NC} (e.g., bluekc-prd, ngdev02): ")" KUBE_CONTEXT_ALIAS
    if [[ -z "$KUBE_CONTEXT_ALIAS" ]]; then
        error "Context alias cannot be empty."
        exit 1
    fi

    # An existing alias is about to be repointed silently, which is how a run
    # ends up against the wrong cluster.
    EXISTING_CLUSTER=$(kubectl config view -o "jsonpath={.contexts[?(@.name=='${KUBE_CONTEXT_ALIAS}')].context.cluster}" 2>/dev/null || true)
    if [[ -n "$EXISTING_CLUSTER" && "$EXISTING_CLUSTER" != "$CLUSTER_ARN" ]]; then
        warn "Context alias '$KUBE_CONTEXT_ALIAS' already exists and points at:"
        warn "  $EXISTING_CLUSTER"
        warn "It will be repointed to: $CLUSTER_ARN"
        confirm_proceed "Repoint alias '$KUBE_CONTEXT_ALIAS' to the selected cluster?"
    fi

    info "Updating kubeconfig..."
    run_cmd aws eks update-kubeconfig --region "$REGION" --name "$CLUSTER_NAME" \
        --profile "$AWS_PROFILE" --alias "$KUBE_CONTEXT_ALIAS"
    success "Kubeconfig updated with alias: $KUBE_CONTEXT_ALIAS"

    echo ""
    info "Available kubectl contexts:"
    kubectl config get-contexts
    divider

    info "Switching to context: $KUBE_CONTEXT_ALIAS"
    run_cmd kubectl config use-context "$KUBE_CONTEXT_ALIAS"
    success "Active context: $KUBE_CONTEXT_ALIAS"

    save_checkpoint 2
}
