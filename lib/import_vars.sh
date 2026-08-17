#!/usr/bin/env bash
# lib/import_vars.sh — Import bot-generated ticket_vars.sh
# Sourced by break_glass_copy.sh
#
# This module handles importing a ProdOps Bot-generated variables file
# (ticket_vars.sh) and mapping its variables to the script's internal
# variable names. Eliminates manual copy-paste of S3 paths and file names.

import_ticket_vars() {
    local vars_file="$1"

    if [[ ! -f "$vars_file" ]]; then
        error "Variables file not found: $vars_file"
        return 1
    fi

    info "Loading variables from: $vars_file"
    divider

    # Source the bot-generated file
    # shellcheck disable=SC1090
    source "$vars_file"

    # ── Map bot variables → script variables ──

    # Ticket ID
    TICKET_ID="${TICKET_KEY:-UNKNOWN}"

    # Source path
    if [[ -n "${SOURCE:-}" ]]; then
        SOURCE_S3_URI=$(strip_trailing_slash "$SOURCE")
    elif [[ -n "${SOURCES:-}" && ${#SOURCES[@]} -gt 0 ]]; then
        # Multi-pair mode: use first source as primary
        SOURCE_S3_URI=$(strip_trailing_slash "${SOURCES[0]}")
    else
        error "No SOURCE or SOURCES found in $vars_file"
        return 1
    fi

    # Destination path(s)
    DEST_S3_URIS=()
    if [[ -n "${DEST:-}" ]]; then
        DEST_S3_URIS+=($(strip_trailing_slash "$DEST"))
        [[ -n "${DEST_2:-}" ]] && DEST_S3_URIS+=($(strip_trailing_slash "$DEST_2"))
        [[ -n "${DEST_3:-}" ]] && DEST_S3_URIS+=($(strip_trailing_slash "$DEST_3"))
    elif [[ -n "${DESTINATIONS:-}" && ${#DESTINATIONS[@]} -gt 0 ]]; then
        for d in "${DESTINATIONS[@]}"; do
            DEST_S3_URIS+=($(strip_trailing_slash "$d"))
        done
    else
        error "No DEST or DESTINATIONS found in $vars_file"
        return 1
    fi

    # File list
    FILES_LIST=()
    if [[ -n "${FILES:-}" && ${#FILES[@]} -gt 0 ]]; then
        FILES_LIST=("${FILES[@]}")
    fi

    # Operation type → copy mode
    case "${OPERATION:-sync}" in
        sync)       COPY_MODE="sync" ;;
        cp)         COPY_MODE="cp-recursive" ;;
        batch_cp)   COPY_MODE="cp-files" ;;
        *)          COPY_MODE="sync"; warn "Unknown OPERATION '${OPERATION}', defaulting to sync" ;;
    esac

    # Validate for UNPARSED values
    if [[ "$SOURCE_S3_URI" == "UNPARSED_CHECK_TICKET" ]]; then
        error "Bot could not parse SOURCE from the ticket."
        error "Please update $vars_file manually and re-run."
        return 1
    fi
    for d in "${DEST_S3_URIS[@]}"; do
        if [[ "$d" == "UNPARSED_CHECK_TICKET" ]]; then
            error "Bot could not parse a DESTINATION from the ticket."
            error "Please update $vars_file manually and re-run."
            return 1
        fi
    done

    # Display imported config
    echo ""
    echo -e "${BOLD}╔═══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BOLD}║              IMPORTED FROM BOT-GENERATED FILE                 ║${NC}"
    echo -e "${BOLD}╠═══════════════════════════════════════════════════════════════╣${NC}"
    echo -e "  ${BOLD}Ticket:${NC}       $TICKET_ID"
    echo -e "  ${BOLD}Summary:${NC}      ${TICKET_SUMMARY:-N/A}"
    echo -e "  ${BOLD}Source:${NC}       $SOURCE_S3_URI"
    for ((i=0; i<${#DEST_S3_URIS[@]}; i++)); do
        echo -e "  ${BOLD}Dest $((i+1)):${NC}       ${DEST_S3_URIS[$i]}"
    done
    echo -e "  ${BOLD}Copy Mode:${NC}    $COPY_MODE"
    echo -e "  ${BOLD}Src Env:${NC}      ${SOURCE_ENV:-unknown}"
    echo -e "  ${BOLD}Dest Env:${NC}     ${DEST_ENV:-unknown}"
    if [[ ${#FILES_LIST[@]} -gt 0 ]]; then
        echo -e "  ${BOLD}Files (${#FILES_LIST[@]}):${NC}"
        for f in "${FILES_LIST[@]}"; do
            echo -e "    - $f"
        done
    else
        echo -e "  ${BOLD}Files:${NC}        (all — full prefix)"
    fi
    echo -e "${BOLD}╚═══════════════════════════════════════════════════════════════╝${NC}"
    echo ""

    confirm_proceed "Imported values look correct? Continue?"
    success "Variables imported successfully from $vars_file"
    return 0
}
