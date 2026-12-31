#!/bin/bash
# Connection handlers for SSH Manager
# Provides: SSH, SFTP, SSHFS+MC connection handlers

# Generic function to handle SSH actions
handle_ssh_action() {
    local action="$1"

    if ! validate_config; then
        dialog --title "Error" --msgbox "Invalid or empty configuration file" 8 50
        return 1
    fi

    if command -v fzf >/dev/null 2>&1; then
        while true; do
            local server_index
            server_index=$(select_server_fzf "$action") || return
            if ! [[ "$server_index" =~ ^[0-9]+$ ]]; then
                print_message "$RED" "❌ Invalid selection (got '$server_index')"
                pause_for_key
                continue
            fi
            execute_ssh_action "$action" "$server_index"
            if [[ "$INTERRUPTED" -eq 1 ]]; then
                clear_interrupt_state
                clear_main_menu_request
            fi
        done
        return
    fi

    while true; do
        local menu_items=()
        mapfile -d '' menu_items < <(build_server_menu_items)
        menu_items+=("T" "🔍 Test connectivity")
        menu_items+=("Q" "← Back to main menu")

        local choice
        choice=$(dialog --clear --title "SSH Manager - $action" --menu \
            "Select a server:\n(Use arrow keys and press Enter, or type to search)" \
            20 80 10 "${menu_items[@]}" 2>&1 >/dev/tty)

        if should_return_to_main_menu; then
            clear
            return
        fi

        case "$choice" in
            ""|"Q") clear; return ;;
            "T") test_connectivity_menu; continue ;;
            *)
                local server_index
                server_index=$(get_server_index_by_name "$choice")
                if [[ $? -eq 0 ]]; then
                    execute_ssh_action "$action" "$server_index"
                    if [[ "$INTERRUPTED" -eq 1 ]]; then
                        clear_interrupt_state
                        clear_main_menu_request
                        continue
                    fi
                fi
                ;;
        esac
    done
}

# Execute specific SSH action
execute_ssh_action() {
    local action="$1"
    local index="$2"
    local status connect_timeout
    local ssh_cmd=()

    if ! resolve_server_connection "$index"; then
        pause_for_key
        return 1
    fi

    clear

    # Checked here, so that a status after this point is the one of the connection: with a log that
    # cannot be opened, or without the program, nothing is started at all
    local error_log="$CONFIG_DIR/ssh_error.log"
    if ! : 2>/dev/null > "$error_log"; then
        error_log=$(mktemp "${TMPDIR:-/tmp}/ssh-manager-error.XXXXXX") || error_log=/dev/null
    fi
    # sshfs-mc has its own check, below
    if [[ "$action" != "sshfs-mc" ]] && ! command -v "$action" >/dev/null 2>&1; then
        print_message "$RED" "❌ $action is not installed"
        pause_for_key
        return 127
    fi

    case "$action" in
        "ssh")
            print_message "$BLUE" "🚀 Connecting to: $RESOLVED_DISPLAY_TARGET ($RESOLVED_SERVER_NAME)..."
            log_message "INFO" "SSH connection to $RESOLVED_DISPLAY_TARGET"
            ssh_cmd=(ssh)
            append_resolved_connection_options ssh_cmd
            ssh_cmd+=(-t "$RESOLVED_SSH_TARGET")
            "${ssh_cmd[@]}" 2> "$error_log"
            status=$?
            ;;
        "ssh-copy-id")
            if ! check_ssh_key; then
                dialog --title "Error" --msgbox "No SSH public key found" 8 50
                return 1
            fi
            print_message "$BLUE" "🔑 Copying SSH key to: $RESOLVED_DISPLAY_TARGET ($RESOLVED_SERVER_NAME)..."
            log_message "INFO" "Copying SSH key to $RESOLVED_DISPLAY_TARGET"
            ssh_cmd=(ssh-copy-id)
            append_resolved_connection_options ssh_cmd
            ssh_cmd+=("$RESOLVED_SSH_TARGET")
            "${ssh_cmd[@]}" 2> "$error_log"
            status=$?
            ;;
        "sftp")
            print_message "$BLUE" "📁 Starting SFTP with: $RESOLVED_DISPLAY_TARGET ($RESOLVED_SERVER_NAME)..."
            log_message "INFO" "SFTP connection to $RESOLVED_DISPLAY_TARGET"
            ssh_cmd=(sftp)
            if [[ "$RESOLVED_HAS_ALIAS" -eq 0 ]]; then
                ssh_cmd+=(-P "$RESOLVED_PORT")
            fi
            if [[ -n "$RESOLVED_PROXY_JUMP" ]]; then
                ssh_cmd+=(-o "ProxyJump=$RESOLVED_PROXY_JUMP")
            fi
            if [[ ${#PARSED_SSH_OPTIONS[@]} -gt 0 ]]; then
                ssh_cmd+=("${PARSED_SSH_OPTIONS[@]}")
            fi
            connect_timeout=$(default_connect_timeout)
            if [[ -n "$connect_timeout" ]]; then
                ssh_cmd+=(-o "ConnectTimeout=$connect_timeout")
            fi
            ssh_cmd+=("$RESOLVED_SSH_TARGET")
            "${ssh_cmd[@]}" 2> "$error_log"
            status=$?
            ;;
        "sshfs-mc")
            if ! check_sshfs_mc; then
                print_message "$RED" "❌ Required packages not available"
                pause_for_key
                return 1
            fi

            execute_sshfs_mc "$index"
            status=$?
            ;;
    esac

    if [[ $status -eq 130 || "$INTERRUPTED" -eq 1 ]]; then
        print_message "$YELLOW" "⚠️  Operation cancelled, returning to main menu"
        log_message "INFO" "Operation $action interrupted by user"
        [[ "$error_log" == /dev/null ]] || rm -f "$error_log"
    elif [[ "$action" == "ssh" && $status -ne 0 && $status -ne 255 ]]; then
        # ssh answers 255 for its own failures; any other number is the one of the last command
        # typed on the server before leaving, and the connection went well
        print_message "$GREEN" "✅ SSH connection terminated (the last command on the server answered $status)"
        [[ "$error_log" == /dev/null ]] || rm -f "$error_log"
    elif [[ $status -ne 0 ]]; then
        print_message "$RED" "❌ Error during $action: $(cat "$error_log" 2>/dev/null || echo 'Unknown error')"
        log_message "ERROR" "$action failed on $RESOLVED_DISPLAY_TARGET - $(cat "$error_log" 2>/dev/null || echo 'Unknown error')"
        [[ "$error_log" == /dev/null ]] || rm -f "$error_log"
    else
        case "$action" in
            "ssh") print_message "$GREEN" "✅ SSH connection terminated successfully" ;;
            "ssh-copy-id") print_message "$GREEN" "✅ SSH key copied successfully" ;;
            "sftp") print_message "$GREEN" "✅ SFTP session terminated" ;;
            "sshfs-mc") print_message "$GREEN" "✅ SSHFS+MC session completed" ;;
        esac
        record_server_usage "$index" "$action"
        log_message "INFO" "Operation $action completed successfully on $RESOLVED_DISPLAY_TARGET"
    fi

    if [[ "$action" != "sshfs-mc" ]]; then
        pause_for_key
    fi
    return "$status"
}

# Unmounts a folder of sshfs: with fuse 3 the program is fusermount3, and the old name may not be
# there. The answer is the one of the mount table, not of the program.
unmount_sshfs() {
    local mount_point="$1" program attempt
    for attempt in 1 2 3; do
        for program in fusermount3 fusermount; do
            command -v "$program" >/dev/null 2>&1 || continue
            "$program" -u "$mount_point" && break
        done
        mountpoint -q "$mount_point" || return 0
        sleep 1
    done
    return 1
}

# Execute SSHFS + MC
execute_sshfs_mc() {
    local index="$1"
    local mount_point
    local sshfs_cmd=()
    local ssh_command_string

    if ! resolve_server_connection "$index"; then
        return 1
    fi

    # Create mount point
    mount_point="/tmp/sshfs-${RESOLVED_SERVER_NAME// /_}-$$"
    mkdir -p "$mount_point" || {
        print_message "$RED" "❌ Cannot create mount point: $mount_point"
        return 1
    }

    print_message "$BLUE" "🔗 Mounting remote filesystem: $RESOLVED_DISPLAY_TARGET ($RESOLVED_SERVER_NAME)..."
    print_message "$BLUE" "📂 Mount point: $mount_point"

    sshfs_cmd=(sshfs)
    if [[ "$RESOLVED_HAS_ALIAS" -eq 0 ]]; then
        sshfs_cmd+=(-p "$RESOLVED_PORT")
    fi
    if [[ -n "$RESOLVED_PROXY_JUMP" || ${#PARSED_SSH_OPTIONS[@]} -gt 0 ]]; then
        ssh_command_string=$(build_ssh_command_string "$RESOLVED_PORT" "$RESOLVED_SSH_TARGET")
        sshfs_cmd+=(-o "ssh_command=$ssh_command_string")
    fi

    # Add common SSHFS options for better experience
    sshfs_cmd+=(-o "reconnect,ServerAliveInterval=15,ServerAliveCountMax=3")

    # Mount the remote filesystem
    sshfs_cmd+=("${RESOLVED_SSH_TARGET}:/" "$mount_point")
    if "${sshfs_cmd[@]}" 2> "$CONFIG_DIR/sshfs_error.log"; then
        print_message "$GREEN" "✅ Remote filesystem mounted successfully"
        log_message "INFO" "SSHFS mount successful: ${RESOLVED_SSH_TARGET}:/ -> $mount_point"

        print_message "$BLUE" "🗂️  Starting Midnight Commander..."
        print_message "$YELLOW" "💡 When you exit MC, the remote filesystem will be automatically unmounted"

        # Wait a moment to let user read the message
        sleep 2

        # Start Midnight Commander
        mc "$mount_point" 2> "$CONFIG_DIR/mc_error.log"
        local mc_status=$?

        # Unmount the filesystem
        print_message "$BLUE" "🔌 Unmounting remote filesystem..."
        if ! unmount_sshfs "$mount_point" 2> "$CONFIG_DIR/unmount_error.log"; then
            print_message "$RED" "❌ $mount_point is still mounted: $(cat "$CONFIG_DIR/unmount_error.log")"
            print_message "$YELLOW" "   Close what is using it, then: fusermount3 -u $mount_point"
            log_message "ERROR" "SSHFS still mounted: $mount_point - $(cat "$CONFIG_DIR/unmount_error.log")"
            rm -f "$CONFIG_DIR/sshfs_error.log" "$CONFIG_DIR/mc_error.log"
            return 1
        fi
        print_message "$GREEN" "✅ Remote filesystem unmounted successfully"
        log_message "INFO" "SSHFS unmount successful: $mount_point"

        # Clean up mount point
        rmdir "$mount_point" 2>/dev/null

        # Clean up error logs
        rm -f "$CONFIG_DIR/sshfs_error.log" "$CONFIG_DIR/mc_error.log" "$CONFIG_DIR/unmount_error.log"

        if [[ $mc_status -eq 0 ]]; then
            return 0
        else
            print_message "$YELLOW" "⚠️  MC exited with status: $mc_status"
            return 0  # Non è necessariamente un errore
        fi

    else
        if [[ "$INTERRUPTED" -eq 1 ]]; then
            rmdir "$mount_point" 2>/dev/null
            rm -f "$CONFIG_DIR/sshfs_error.log"
            print_message "$YELLOW" "⚠️  SSHFS operation cancelled, returning to main menu"
            return 130
        fi

        print_message "$RED" "❌ Failed to mount remote filesystem: $(cat "$CONFIG_DIR/sshfs_error.log")"
        log_message "ERROR" "SSHFS mount failed: ${RESOLVED_SSH_TARGET}:/ -> $mount_point - $(cat "$CONFIG_DIR/sshfs_error.log")"

        # Clean up
        rmdir "$mount_point" 2>/dev/null
        rm -f "$CONFIG_DIR/sshfs_error.log"

        pause_for_key
        return 1
    fi
}

# Connectivity test menu
test_connectivity_menu() {
    if ! validate_config; then
        dialog --title "Error" --msgbox "Invalid configuration file" 8 50
        return
    fi

    local menu_items=()
    local sorted_indices
    sorted_indices=$(get_sorted_server_indices)

    while IFS= read -r i; do
        [[ -z "$i" ]] && continue
        local fields name host user fav label
        readarray -t fields < <(jq -r --argjson i "$i" \
            '.servers[$i] | .name, .host, .user, (.favorite // false | tostring)' "$CONFIG_FILE")
        name="${fields[0]}" host="${fields[1]}" user="${fields[2]}" fav="${fields[3]}"
        label="$name ($user@$host)"
        [[ "$fav" == "true" ]] && label="★ $label"
        menu_items+=("$name" "$label")
    done <<< "$sorted_indices"

    local choice
    choice=$(dialog --clear --title "Connectivity Test" --menu \
        "Select server to test:" \
        15 60 8 "${menu_items[@]}" 2>&1 >/dev/tty)

    if should_return_to_main_menu; then
        clear
        return
    fi

    if [[ -n "$choice" ]]; then
        local server_index
        server_index=$(get_server_index_by_name "$choice")
        if [[ $? -eq 0 ]]; then
            clear
            run_server_health_check "$server_index"
            pause_for_key
            if [[ "$INTERRUPTED" -eq 1 ]]; then
                clear_interrupt_state
                clear_main_menu_request
                return
            fi
        fi
    fi
}
