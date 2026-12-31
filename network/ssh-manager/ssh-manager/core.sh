#!/bin/bash
# Core functions for SSH Manager
# Provides: logging, colors, messaging, basic utilities

# Colors for output
RED='\e[31m'
GREEN='\e[32m'
YELLOW='\e[33m'
BLUE='\e[34m'
RESET='\e[0m'

SSH_CONFIG_FILE="$HOME/.ssh/config"
EXPORT_DIR="$CONFIG_DIR/exports"

# Logging function
log_message() {
    local level="$1"
    local message="$2"
    rotate_log
    echo "$(date '+%Y-%m-%d %H:%M:%S') [$level] $message" >> "$LOG_FILE"
}

# Log rotation
rotate_log() {
    local max_size=$((1024*1024)) # 1MB
    if [[ -f "$LOG_FILE" ]]; then
        local file_size
        file_size=$(wc -c < "$LOG_FILE" 2>/dev/null)
        if [[ -n "$file_size" && "$file_size" =~ ^[0-9]+$ && "$file_size" -gt "$max_size" ]]; then
            mv "$LOG_FILE" "${LOG_FILE}.1"
            touch "$LOG_FILE"
            log_message "INFO" "Log file rotated"
        fi
    fi
}

# Function to print colored messages
print_message() {
    local color="$1"
    local message="$2"
    echo -e "${color}${message}${RESET}"
}

# Parsed SSH options are kept in a shared array for Bash 4 compatibility
PARSED_SSH_OPTIONS=()
INTERRUPTED=0
RETURN_TO_MAIN_MENU=0
RESOLVED_SERVER_NAME=""
RESOLVED_HOST=""
RESOLVED_USER=""
RESOLVED_PORT=""
RESOLVED_SSH_ALIAS=""
RESOLVED_SSH_TARGET=""
RESOLVED_DISPLAY_TARGET=""
RESOLVED_IDENTITY_FILE=""
RESOLVED_PROXY_JUMP=""
RESOLVED_HAS_ALIAS=0

handle_interrupt() {
    INTERRUPTED=1
    RETURN_TO_MAIN_MENU=1
    echo
}

clear_interrupt_state() {
    INTERRUPTED=0
}

clear_main_menu_request() {
    RETURN_TO_MAIN_MENU=0
}

should_return_to_main_menu() {
    [[ "$RETURN_TO_MAIN_MENU" -eq 1 ]]
}

pause_for_enter() {
    local prompt="${1:-\nPress ENTER to continue...}"

    if should_return_to_main_menu; then
        return 0
    fi

    print_message "$YELLOW" "$prompt"
    read -r

    if [[ $? -eq 130 || "$INTERRUPTED" -eq 1 ]]; then
        return 0
    fi

    return 0
}

pause_for_key() {
    local prompt="${1:-\nPress any key to continue...}"

    if should_return_to_main_menu; then
        return 0
    fi

    print_message "$YELLOW" "$prompt"
    read -r -n 1 -s

    if [[ $? -eq 130 || "$INTERRUPTED" -eq 1 ]]; then
        return 0
    fi

    return 0
}

ensure_manager_runtime_dirs() {
    mkdir -p "$CONFIG_DIR" "$EXPORT_DIR"
    chmod 700 "$CONFIG_DIR" 2>/dev/null
}

# Parse SSH options conservatively to avoid command injection.
# Complex shell constructs should live in ~/.ssh/config instead.
parse_ssh_options() {
    local raw_options="$1"
    PARSED_SSH_OPTIONS=()

    [[ -z "$raw_options" || "$raw_options" == "null" ]] && return 0

    if [[ "$raw_options" == *$'\n'* || "$raw_options" == *$'\r'* ]] || \
       [[ "$raw_options" =~ [\`\;\&\|\<\>\$\(\)\{\}\\\'\"] ]]; then
        print_message "$RED" "❌ Unsafe SSH options detected. Use simple flags only or move complex logic to ~/.ssh/config."
        return 1
    fi

    read -r -a PARSED_SSH_OPTIONS <<< "$raw_options"
    return 0
}

# Build a shell-escaped ssh command string for tools like sshfs that only accept a string.
build_ssh_command_string() {
    local port="$1"
    local target="${2:-}"
    local ssh_command=()
    local ssh_command_string

    ssh_command=(ssh)
    if [[ -z "$target" || "$target" == *@* ]]; then
        ssh_command+=(-p "$port")
    fi
    if [[ -n "$RESOLVED_PROXY_JUMP" ]]; then
        ssh_command+=(-J "$RESOLVED_PROXY_JUMP")
    fi
    if [[ ${#PARSED_SSH_OPTIONS[@]} -gt 0 ]]; then
        ssh_command+=("${PARSED_SSH_OPTIONS[@]}")
    fi

    printf -v ssh_command_string '%q ' "${ssh_command[@]}"
    printf '%s\n' "${ssh_command_string% }"
}

resolve_server_connection() {
    local index="$1"
    local ssh_options=""
    local ssh_g_output=""
    local configured_jump_host=""

    local fields
    readarray -t fields < <(jq -r --argjson index "$index" '.servers[$index] | (
        .name,
        .host,
        .user,
        (.port // 22 | tostring),
        (.ssh_alias // ""),
        (.jump_host // ""),
        (.ssh_options // "")
    )' "$CONFIG_FILE")
    RESOLVED_SERVER_NAME="${fields[0]}"
    RESOLVED_HOST="${fields[1]}"
    RESOLVED_USER="${fields[2]}"
    RESOLVED_PORT="${fields[3]}"
    RESOLVED_SSH_ALIAS="${fields[4]}"
    configured_jump_host="${fields[5]}"
    ssh_options="${fields[6]}"
    [[ "$RESOLVED_SSH_ALIAS" == "null" ]] && RESOLVED_SSH_ALIAS=""
    [[ "$configured_jump_host" == "null" ]] && configured_jump_host=""

    RESOLVED_IDENTITY_FILE=""
    RESOLVED_PROXY_JUMP=""
    RESOLVED_HAS_ALIAS=0

    if ! parse_ssh_options "$ssh_options"; then
        return 1
    fi

    if [[ -n "$RESOLVED_SSH_ALIAS" ]]; then
        RESOLVED_HAS_ALIAS=1
        RESOLVED_SSH_TARGET="$RESOLVED_SSH_ALIAS"

        if ssh_g_output=$(ssh -G "$RESOLVED_SSH_ALIAS" 2>/dev/null); then
            local resolved_host resolved_user resolved_port resolved_identity resolved_proxy_jump
            resolved_host=$(awk '$1=="hostname"{print $2; exit}' <<< "$ssh_g_output")
            resolved_user=$(awk '$1=="user"{print $2; exit}' <<< "$ssh_g_output")
            resolved_port=$(awk '$1=="port"{print $2; exit}' <<< "$ssh_g_output")
            resolved_identity=$(awk '$1=="identityfile"{print $2; exit}' <<< "$ssh_g_output")
            resolved_proxy_jump=$(awk '$1=="proxyjump"{print $2; exit}' <<< "$ssh_g_output")

            [[ -n "$resolved_host" ]] && RESOLVED_HOST="$resolved_host"
            [[ -n "$resolved_user" ]] && RESOLVED_USER="$resolved_user"
            [[ -n "$resolved_port" ]] && RESOLVED_PORT="$resolved_port"
            [[ -n "$resolved_identity" ]] && RESOLVED_IDENTITY_FILE="$resolved_identity"
            [[ -n "$resolved_proxy_jump" ]] && RESOLVED_PROXY_JUMP="$resolved_proxy_jump"
        fi
    else
        RESOLVED_SSH_TARGET="$RESOLVED_USER@$RESOLVED_HOST"
    fi

    if [[ -n "$configured_jump_host" ]]; then
        RESOLVED_PROXY_JUMP="$configured_jump_host"
    fi

    if [[ "$RESOLVED_HAS_ALIAS" -eq 1 ]]; then
        RESOLVED_DISPLAY_TARGET="$RESOLVED_SSH_ALIAS ($RESOLVED_USER@$RESOLVED_HOST:$RESOLVED_PORT)"
    else
        RESOLVED_DISPLAY_TARGET="$RESOLVED_USER@$RESOLVED_HOST:$RESOLVED_PORT"
    fi

    return 0
}

# A host that does not answer keeps ssh waiting for the TCP timeout of the kernel, about
# two minutes, with nothing on the screen. SSH_MANAGER_CONNECT_TIMEOUT (seconds, 0 to
# leave ssh alone) is used only when neither the options of the server nor ~/.ssh/config
# set ConnectTimeout: ssh keeps the first value it is given, and theirs comes first.
SSH_CONNECT_TIMEOUT="${SSH_MANAGER_CONNECT_TIMEOUT:-10}"

# Prints the seconds to give to -o ConnectTimeout, or nothing when it is already decided
default_connect_timeout() {
    local opt
    [[ "$SSH_CONNECT_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || return 0
    for opt in ${PARSED_SSH_OPTIONS[@]+"${PARSED_SSH_OPTIONS[@]}"}; do
        [[ "${opt,,}" == *connecttimeout* ]] && return 0
    done
    if ssh -G "$RESOLVED_SSH_TARGET" 2>/dev/null |
        awk 'tolower($1) == "connecttimeout" && $2 != "none" { found = 1 } END { exit !found }'; then
        return 0
    fi
    printf '%s\n' "$SSH_CONNECT_TIMEOUT"
}

append_resolved_connection_options() {
    local -n cmd_ref=$1
    local connect_timeout

    if [[ "$RESOLVED_HAS_ALIAS" -eq 0 ]]; then
        cmd_ref+=(-p "$RESOLVED_PORT")
    fi
    if [[ -n "$RESOLVED_PROXY_JUMP" ]]; then
        cmd_ref+=(-J "$RESOLVED_PROXY_JUMP")
    fi
    if [[ ${#PARSED_SSH_OPTIONS[@]} -gt 0 ]]; then
        cmd_ref+=("${PARSED_SSH_OPTIONS[@]}")
    fi
    connect_timeout=$(default_connect_timeout)
    if [[ -n "$connect_timeout" ]]; then
        cmd_ref+=(-o "ConnectTimeout=$connect_timeout")
    fi
}

format_last_used() {
    local last_used="$1"
    local now delta

    if [[ -z "$last_used" || "$last_used" == "null" || "$last_used" -le 0 ]]; then
        printf '%s\n' "never"
        return 0
    fi

    now=$(date +%s)
    delta=$((now - last_used))

    if [[ "$delta" -lt 60 ]]; then
        printf '%ss ago\n' "$delta"
    elif [[ "$delta" -lt 3600 ]]; then
        printf '%sm ago\n' "$((delta / 60))"
    elif [[ "$delta" -lt 86400 ]]; then
        printf '%sh ago\n' "$((delta / 3600))"
    else
        printf '%sd ago\n' "$((delta / 86400))"
    fi
}

record_server_usage() {
    local index="$1"
    local action="$2"
    local now

    now=$(date +%s)
    jq_inplace "$CONFIG_FILE" --argjson index "$index" --argjson now "$now" --arg action "$action" '
        (.servers[$index].use_count) = ((.servers[$index].use_count // 0) + 1) |
        (.servers[$index].last_used) = $now |
        (.servers[$index].last_action) = $action
    '
}

get_sorted_server_indices() {
    local sortable_lines=()
    local i=0
    local name favorite last_used

    while IFS= read -r name && IFS= read -r favorite && IFS= read -r last_used; do
        [[ "$favorite" == "true" ]] && favorite=0 || favorite=1
        [[ "$last_used" == "null" || -z "$last_used" ]] && last_used=0
        sortable_lines+=("${favorite}|${last_used}|${name}|${i}")
        ((i++))
    done < <(jq -r '.servers[] | (.name, (.favorite // false | tostring), (.last_used // 0 | tostring))' "$CONFIG_FILE")

    if [[ ${#sortable_lines[@]} -eq 0 ]]; then
        return 0
    fi

    printf '%s\n' "${sortable_lines[@]}" | sort -t'|' -k1,1n -k2,2nr -k3,3f | awk -F'|' '{print $4}'
}

build_server_menu_items() {
    local menu_items=()
    local sortable=()
    local i=0
    local name host user port desc fav lu
    local -a all_names all_hosts all_users all_ports all_descs all_favs all_lus

    while IFS= read -r name && IFS= read -r host && IFS= read -r user && \
          IFS= read -r port && IFS= read -r desc && IFS= read -r fav && \
          IFS= read -r lu; do
        all_names+=("$name")
        all_hosts+=("$host")
        all_users+=("$user")
        all_ports+=("$port")
        all_descs+=("$desc")
        all_favs+=("$fav")
        all_lus+=("$lu")
        local fav_sort=1 lu_sort="$lu"
        [[ "$fav" == "true" ]] && fav_sort=0
        [[ "$lu_sort" == "null" || -z "$lu_sort" ]] && lu_sort=0
        sortable+=("${fav_sort}|${lu_sort}|${name}|${i}")
        ((i++))
    done < <(jq -r '.servers[] | (.name, .host, .user, (.port // 22 | tostring), (.description // ""), (.favorite // false | tostring), (.last_used // 0 | tostring))' "$CONFIG_FILE")

    if [[ ${#sortable[@]} -eq 0 ]]; then
        return 0
    fi

    local idx display_text recent_label
    while IFS='|' read -r _ _ _ idx; do
        display_text="${all_names[$idx]} (${all_users[$idx]}@${all_hosts[$idx]}:${all_ports[$idx]})"
        [[ "${all_favs[$idx]}" == "true" ]] && display_text="★ $display_text"
        recent_label=$(format_last_used "${all_lus[$idx]}")
        [[ "$recent_label" != "never" ]] && display_text="$display_text - recent: $recent_label"
        [[ -n "${all_descs[$idx]}" && "${all_descs[$idx]}" != "null" ]] && display_text="$display_text - ${all_descs[$idx]}"
        menu_items+=("${all_names[$idx]}" "$display_text")
    done < <(printf '%s\n' "${sortable[@]}" | sort -t'|' -k1,1n -k2,2nr -k3,3f)

    printf '%s\0' "${menu_items[@]}"
}

list_ssh_config_aliases() {
    [[ ! -f "$SSH_CONFIG_FILE" ]] && return 0

    awk '
        /^[[:space:]]*[Hh][Oo][Ss][Tt][[:space:]]+/ {
            for (i = 2; i <= NF; i++) {
                if ($i !~ /[*?!]/) {
                    print $i
                }
            }
        }
    ' "$SSH_CONFIG_FILE" | sort -u
}

generate_export_host_alias() {
    local index="$1"
    local alias name fields
    readarray -t fields < <(jq -r --argjson i "$index" '.servers[$i] | (.ssh_alias // ""), .name' "$CONFIG_FILE")
    alias="${fields[0]}"
    name="${fields[1]}"
    [[ -n "$alias" ]] && { printf '%s\n' "$alias"; return 0; }
    name=$(echo "$name" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]/-/g; s/-\{2,\}/-/g; s/^-//; s/-$//')
    [[ -z "$name" ]] && name="ssh-manager-$index"
    printf '%s\n' "$name"
}

run_server_health_check() {
    local index="$1"
    local ssh_cmd=()
    local error_log tcp_status auth_status tunnel_count

    if ! resolve_server_connection "$index"; then
        print_message "$RED" "❌ Invalid SSH options for selected server"
        return 1
    fi

    # a name is letters, digits and .-_:% (IPv6 too): anything else is a mistake of typing
    if [[ ! "$RESOLVED_HOST" =~ ^[][A-Za-z0-9._:%-]+$ ]]; then
        print_message "$RED" "❌ '$RESOLVED_HOST' is not the name or the address of a server"
        return 1
    fi

    print_message "$BLUE" "🔎 Health check: $RESOLVED_SERVER_NAME"
    print_message "$BLUE" "   Target: $RESOLVED_DISPLAY_TARGET"

    tunnel_count=$(jq --argjson i "$index" '.servers[$i].portforwards | length' "$CONFIG_FILE" 2>/dev/null)
    [[ "$tunnel_count" == "null" || -z "$tunnel_count" ]] && tunnel_count=0
    print_message "$BLUE" "   Port forward profiles: $tunnel_count"

    if timeout 3 bash -c '</dev/tcp/$1/$2' - "$RESOLVED_HOST" "$RESOLVED_PORT" 2>/dev/null; then
        print_message "$GREEN" "   ✓ TCP port $RESOLVED_PORT reachable on $RESOLVED_HOST"
        tcp_status=0
    else
        print_message "$RED" "   ✗ TCP port $RESOLVED_PORT not reachable on $RESOLVED_HOST"
        tcp_status=1
    fi

    error_log=$(mktemp "${TMPDIR:-/tmp}/ssh-manager-health.XXXXXX")
    ssh_cmd=(ssh -o BatchMode=yes -o ConnectTimeout=5)
    append_resolved_connection_options ssh_cmd
    ssh_cmd+=("$RESOLVED_SSH_TARGET" exit)

    if "${ssh_cmd[@]}" 2>"$error_log"; then
        print_message "$GREEN" "   ✓ SSH authentication test passed"
        auth_status=0
    else
        print_message "$RED" "   ✗ SSH authentication/login test failed: $(cat "$error_log" 2>/dev/null)"
        auth_status=1
    fi
    rm -f "$error_log"

    if [[ -n "$RESOLVED_IDENTITY_FILE" ]]; then
        print_message "$BLUE" "   IdentityFile: $RESOLVED_IDENTITY_FILE"
    fi
    if [[ -n "$RESOLVED_PROXY_JUMP" ]]; then
        print_message "$BLUE" "   ProxyJump: $RESOLVED_PROXY_JUMP"
    fi

    if [[ "$tcp_status" -eq 0 && "$auth_status" -eq 0 ]]; then
        return 0
    fi

    return 1
}

# Test SSH connectivity
test_ssh_connection() {
    local user="$1"
    local host="$2"
    local port="${3:-22}"
    local error_log="$CONFIG_DIR/ssh_error.log"

    print_message "$BLUE" "🔍 Testing connectivity to $user@$host:$port..."

    if timeout 5 ssh -o BatchMode=yes -o ConnectTimeout=3 -p "$port" "$user@$host" exit 2> "$error_log"; then
        print_message "$GREEN" "✅ Connection successful"
        rm -f "$error_log"
        return 0
    fi

    if [[ -f "$error_log" ]]; then
        print_message "$RED" "❌ Connection failed: $(cat "$error_log")"
        log_message "ERROR" "Connection test failed for $user@$host:$port - $(cat "$error_log")"
        rm -f "$error_log"
    else
        print_message "$RED" "❌ Connection failed (no error log)"
        log_message "ERROR" "Connection test failed for $user@$host:$port"
    fi
    return 1
}

# Check for SSH key existence
check_ssh_key() {
    # any key ssh-copy-id would send: ssh-keygen has made ed25519 ones by default for years
    local key found=false
    for key in "$HOME"/.ssh/id_*.pub; do
        [[ -f "$key" ]] && { found=true; break; }
    done
    if [[ "$found" == false ]] && ! ssh-add -L >/dev/null 2>&1; then
        print_message "$RED" "❌ No SSH public key found. Generate one with 'ssh-keygen'."
        return 1
    fi
    return 0
}

# Get server index by name
get_server_index_by_name() {
    local server_name="$1"
    local idx
    idx=$(jq -r --arg name "$server_name" '.servers | to_entries[] | select(.value.name == $name) | .key' "$CONFIG_FILE")
    [[ -n "$idx" ]] && { echo "$idx"; return 0; }
    return 1
}

# Interactive fzf server picker. Prints selected server INDEX on stdout.
# Returns 0 on selection, 1 on cancel or fzf unavailable.
# Using numeric index as hidden field avoids any name-parsing/encoding issues.
select_server_fzf() {
    local prompt="${1:-Server}"
    command -v fzf >/dev/null 2>&1 || return 1
    [[ ! -f "$CONFIG_FILE" ]] && return 1

    # Field 1 (hidden): numeric JSON index
    # Field 2: [★] name  (padded)
    # Field 3: user@host:port  (padded)
    # Field 4: description
    local fzf_input
    fzf_input=$(jq -r '
        .servers | to_entries
        | sort_by([(if (.value.favorite // false) then 0 else 1 end), -(.value.last_used // 0)])
        | .[]
        | [(.key | tostring),
           (if (.value.favorite // false) then "★ " else "  " end) + .value.name,
           (.value.user + "@" + .value.host + ":" + (.value.port // 22 | tostring)),
           (.value.description // "")] | @tsv' "$CONFIG_FILE" \
        | awk -F'\t' '{printf "%s\t%-28s\t%-32s\t%s\n",$1,$2,$3,$4}')
    [[ -z "$fzf_input" ]] && return 1

    local back_line
    back_line=$(printf 'BACK\t%-28s\t%-32s\t' '← Back to main menu' '')
    fzf_input="${back_line}"$'\n'"${fzf_input}"

    clear >/dev/tty
    local selected
    selected=$(echo "$fzf_input" | fzf --color='bg+:236,fg+:215:bold,hl:215,hl+:215,pointer:215,marker:215,prompt:215,header:246,info:246,border:240' \
        --delimiter=$'\t' \
        --with-nth=2,3,4 \
        --nth=2,3,4 \
        --prompt="$prompt > " \
        --height=100% \
        --reverse \
        --no-multi \
        --bind='esc:abort') || return 1

    local idx
    idx=$(echo "$selected" | cut -f1 | tr -d '[:space:]')
    [[ "$idx" == "BACK" ]] && return 1
    echo "$idx"
}

# Fuzzy find: exact match first, then case-insensitive substring.
# Prints matching index/indices. Returns 0 (one match), 1 (no match), 2 (ambiguous).
find_server_fuzzy() {
    local query="$1"
    local idx

    # exact match
    idx=$(jq -r --arg q "$query" '.servers | to_entries[] | select(.value.name == $q) | .key' "$CONFIG_FILE")
    if [[ -n "$idx" ]]; then echo "$idx"; return 0; fi

    # case-insensitive substring
    local matches
    matches=$(jq -r --arg q "${query,,}" '
        .servers | to_entries[] |
        select(.value.name | ascii_downcase | contains($q)) |
        .key' "$CONFIG_FILE")

    local count
    # grep -c already prints 0 on no match (exit 1): "|| echo 0" would yield "0\n0"
    count=$(grep -c '[0-9]' <<<"$matches")

    if [[ "$count" -eq 0 ]]; then
        return 1
    elif [[ "$count" -eq 1 ]]; then
        echo "$matches"
        return 0
    else
        echo "$matches"
        return 2
    fi
}
