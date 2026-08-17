#!/usr/bin/env bash
# lib/import_vars.sh — Import bot-generated ticket_vars.sh
# Sourced by break_glass_copy.sh
#
# This module handles importing a ProdOps Bot-generated variables file
# (ticket_vars.sh) and mapping its variables to the script's internal
# variable names. Eliminates manual copy-paste of S3 paths and file names.
#
# The file is parsed as data, never sourced: its contents come from Jira ticket
# text, so sourcing it would let anyone able to edit a ticket run commands on
# the operator's workstation while an SSO session and JIT access are live.

declare -A TV=()
TV_FILES=()
TV_SOURCES=()
TV_DESTINATIONS=()

# Split an array body into one token per line, honouring quotes, without eval.
_tv_tokenize() {
    local s="$1" tok
    while [[ -n "$s" ]]; do
        while [[ "$s" == [[:space:]]* ]]; do s="${s:1}"; done
        [[ -z "$s" ]] && break
        if [[ "$s" == \"* ]]; then
            s="${s#\"}"; tok="${s%%\"*}"; s="${s#*\"}"
        elif [[ "$s" == \'* ]]; then
            s="${s#\'}"; tok="${s%%\'*}"; s="${s#*\'}"
        else
            tok="${s%%[[:space:]]*}"; s="${s#"$tok"}"
        fi
        [[ -n "$tok" ]] && printf '%s\n' "$tok"
    done
}

_tv_unquote() {
    local v="$1"
    while [[ "$v" == [[:space:]]* ]]; do v="${v:1}"; done
    while [[ "$v" == *[[:space:]] ]]; do v="${v%?}"; done
    if [[ "$v" == \"*\" ]]; then v="${v#\"}"; v="${v%\"}"
    elif [[ "$v" == \'*\' ]]; then v="${v#\'}"; v="${v%\'}"
    fi
    printf '%s\n' "$v"
}

# Parse KEY="value" and KEY=(item item) lines into TV / TV_<ARRAY>.
# Returns non-zero if the file contains anything that is not a plain assignment.
parse_ticket_vars_file() {
    local file="$1" line key val body arr_name="" lineno=0 rc=0
    TV=(); TV_FILES=(); TV_SOURCES=(); TV_DESTINATIONS=()

    while IFS= read -r line || [[ -n "$line" ]]; do
        lineno=$((lineno + 1))
        line="${line%$'\r'}"

        if [[ -n "$arr_name" ]]; then
            if [[ "$line" == *")"* ]]; then
                body+=" ${line%%)*}"
                _tv_store_array "$arr_name" "$body"
                arr_name=""; body=""
            else
                body+=" ${line}"
            fi
            continue
        fi

        [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && continue

        if [[ "$line" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=\((.*)$ ]]; then
            arr_name="${BASH_REMATCH[1]}"
            body="${BASH_REMATCH[2]}"
            if [[ "$body" == *")"* ]]; then
                _tv_store_array "$arr_name" "${body%%)*}"
                arr_name=""; body=""
            fi
            continue
        fi

        if [[ "$line" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
            key="${BASH_REMATCH[1]}"
            val=$(_tv_unquote "${BASH_REMATCH[2]}")
            TV["$key"]="$val"
            continue
        fi

        error "Line ${lineno} of ${file} is not a plain assignment and was refused:"
        error "  ${line}"
        rc=1
    done < "$file"

    [[ -n "$arr_name" ]] && { error "Unterminated array '${arr_name}' in ${file}."; rc=1; }
    return "$rc"
}

_tv_store_array() {
    local name="$1" body="$2"
    case "$name" in
        FILES)        mapfile -t TV_FILES < <(_tv_tokenize "$body") ;;
        SOURCES)      mapfile -t TV_SOURCES < <(_tv_tokenize "$body") ;;
        DESTINATIONS) mapfile -t TV_DESTINATIONS < <(_tv_tokenize "$body") ;;
        *)            warn "Ignoring unrecognised array '${name}'." ;;
    esac
}

# Normalise and validate one destination, appending to DEST_S3_URIS/DEST_ENVS.
_add_dest() {
    local uri env_name="$2"
    uri=$(strip_trailing_slash "$1")
    if ! validate_s3_uri "$uri"; then
        error "Destination is not a valid S3 URI: $1"
        return 1
    fi
    DEST_S3_URIS+=("$uri")
    DEST_ENVS+=("${env_name:-unknown}")
}

import_ticket_vars() {
    local vars_file="$1"

    if [[ ! -f "$vars_file" ]]; then
        error "Variables file not found: $vars_file"
        return 1
    fi

    info "Loading variables from: $vars_file"
    divider

    if ! parse_ticket_vars_file "$vars_file"; then
        error "Refusing to use $vars_file until the offending line(s) are removed."
        return 1
    fi

    # ── Map bot variables → script variables ──

    TICKET_ID="${TV[TICKET_KEY]:-UNKNOWN}"
    if ! validate_ticket_id "$TICKET_ID"; then
        error "TICKET_KEY '${TICKET_ID}' is not a valid ticket id (expected e.g. PRODOPS-3579)."
        error "It is used in log paths and file names, so it must match that shape."
        return 1
    fi

    # Source path
    local raw_source=""
    if [[ -n "${TV[SOURCE]:-}" ]]; then
        raw_source="${TV[SOURCE]}"
    elif [[ ${#TV_SOURCES[@]} -gt 0 ]]; then
        raw_source="${TV_SOURCES[0]}"
    else
        error "No SOURCE or SOURCES found in $vars_file"
        return 1
    fi
    if [[ "$raw_source" == "UNPARSED_CHECK_TICKET" ]]; then
        error "Bot could not parse SOURCE from the ticket."
        error "Please update $vars_file manually and re-run."
        return 1
    fi
    SOURCE_S3_URI=$(strip_trailing_slash "$raw_source")
    if ! validate_s3_uri "$SOURCE_S3_URI"; then
        error "SOURCE is not a valid S3 URI: $raw_source"
        return 1
    fi

    # Destination path(s)
    DEST_S3_URIS=()
    DEST_ENVS=()
    local d
    if [[ -n "${TV[DEST]:-}" ]]; then
        _add_dest "${TV[DEST]}" "${TV[DEST_ENV]:-}" || return 1
        [[ -n "${TV[DEST_2]:-}" ]] && { _add_dest "${TV[DEST_2]}" "${TV[DEST_2_ENV]:-}" || return 1; }
        [[ -n "${TV[DEST_3]:-}" ]] && { _add_dest "${TV[DEST_3]}" "${TV[DEST_3_ENV]:-}" || return 1; }
    elif [[ ${#TV_DESTINATIONS[@]} -gt 0 ]]; then
        for d in "${TV_DESTINATIONS[@]}"; do
            _add_dest "$d" "${TV[DEST_ENV]:-}" || return 1
        done
    else
        error "No DEST or DESTINATIONS found in $vars_file"
        return 1
    fi

    for d in "${DEST_S3_URIS[@]}"; do
        if [[ "$d" == "UNPARSED_CHECK_TICKET" ]]; then
            error "Bot could not parse a DESTINATION from the ticket."
            error "Please update $vars_file manually and re-run."
            return 1
        fi
    done

    # File list
    FILES_LIST=()
    local f
    for f in "${TV_FILES[@]:-}"; do
        [[ -z "$f" ]] && continue
        if ! validate_object_key "$f"; then
            error "File name is not a safe object key: $f"
            return 1
        fi
        FILES_LIST+=("$f")
    done

    # Operation type → copy mode
    case "${TV[OPERATION]:-sync}" in
        sync)       COPY_MODE="sync" ;;
        cp)         COPY_MODE="cp-recursive" ;;
        batch_cp)   COPY_MODE="cp-files" ;;
        *)          COPY_MODE="sync"; warn "Unknown OPERATION '${TV[OPERATION]:-}', defaulting to sync" ;;
    esac

    if [[ "$COPY_MODE" == "cp-files" && ${#FILES_LIST[@]} -eq 0 ]]; then
        error "OPERATION is batch_cp but FILES is empty in $vars_file"
        return 1
    fi

    # Display imported config
    echo ""
    echo -e "${BOLD}╔═══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BOLD}║              IMPORTED FROM BOT-GENERATED FILE                 ║${NC}"
    echo -e "${BOLD}╠═══════════════════════════════════════════════════════════════╣${NC}"
    echo -e "  ${BOLD}Ticket:${NC}       $TICKET_ID"
    echo -e "  ${BOLD}Summary:${NC}      ${TV[TICKET_SUMMARY]:-N/A}"
    echo -e "  ${BOLD}Source:${NC}       $SOURCE_S3_URI"
    for ((i=0; i<${#DEST_S3_URIS[@]}; i++)); do
        echo -e "  ${BOLD}Dest $((i+1)):${NC}       ${DEST_S3_URIS[$i]} (env: ${DEST_ENVS[$i]})"
    done
    echo -e "  ${BOLD}Copy Mode:${NC}    $COPY_MODE"
    echo -e "  ${BOLD}Src Env:${NC}      ${TV[SOURCE_ENV]:-unknown}"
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

    if ! ask_yes_no "Imported values look correct? Continue?"; then
        warn "Imported values rejected."
        return 1
    fi
    success "Variables imported successfully from $vars_file"
    return 0
}
