# Main QEMU test function
test_vm_qemu() {
    local file=$1
    
    if ! command -v qemu-system-x86_64 &> /dev/null; then
        whiptail --msgbox "qemu-system-x86_64 not found.\nInstall with: apt install qemu-system-x86" 10 60
        return 1
    fi
    
    # Each row says its firmware: choosing BIOS is choosing BIOS, there is no second question
    local qemu_options=(
        "BIOS"     "legacy boot (MBR), in a window"
        "UEFI"     "UEFI firmware, in a window; its boot entries are kept"
        "Headless" "BIOS, no window: the console of the machine on this terminal"
        "Debug"    "BIOS, in a window, with a trace of what QEMU does"
        "Custom"   "BIOS, with the arguments of QEMU typed by hand"
    )

    local choice
    choice=$(whiptail --title "Start in QEMU" --menu "With which firmware, and how:" 14 74 5 "${qemu_options[@]}" 3>&1 1>&2 2>&3) || {
        log "QEMU boot mode selection cancelled" >> "$LOG_FILE"
        return 1
    }
    # the numbers the rest of the function goes by
    case "$choice" in
        BIOS) choice=1 ;; UEFI) choice=2 ;; Headless) choice=3 ;; Custom) choice=4 ;; Debug) choice=5 ;;
    esac
    
    # Detect file format and KVM support
    local file_format=$(detect_file_format "$file")
    local kvm_option=$(check_kvm_support)
    
    log "Detected file format: $file_format for file: $file" >> "$LOG_FILE"
    
    local qemu_args=()
    local boot_description=""
    
    case $choice in
        1)
            # Enhanced MBR Boot with options
            local prefs memory network audio graphics
            if ! prefs=$(get_user_preferences 2048) || [ -z "$prefs" ]; then
                log "MBR boot preferences cancelled or invalid" >> "$LOG_FILE"
                whiptail --msgbox "Preferences selection cancelled. Returning to main menu." 8 50
                return 1
            fi
            IFS='|' read -r memory network audio graphics <<< "$prefs"
            
            configure_mbr_boot "$file" "$file_format" "$kvm_option" "$memory" "$network" "$audio" "$graphics"
            qemu_args=("${QEMU_ARGS[@]}")
            boot_description="Enhanced MBR Boot (${memory}MB RAM, Network: $network, Audio: $audio, Graphics: ${graphics:-std})"
            ;;
        2)
            # UEFI/EFI Boot
            local prefs memory network audio graphics
            if ! prefs=$(get_user_preferences 2048) || [ -z "$prefs" ]; then
                log "UEFI boot preferences cancelled or invalid" >> "$LOG_FILE"
                whiptail --msgbox "Preferences selection cancelled. Returning to main menu." 8 50
                return 1
            fi
            IFS='|' read -r memory network audio graphics <<< "$prefs"
            
            if ! configure_uefi_boot "$file" "$file_format" "$kvm_option" "$memory" "$network" "$audio" "$graphics"; then
                log "UEFI configuration failed" >> "$LOG_FILE"
                whiptail --msgbox "UEFI configuration failed. Returning to main menu." 8 50
                return 1
            fi
            qemu_args=("${QEMU_ARGS[@]}")
            boot_description="UEFI/EFI Boot (${memory}MB RAM, Network: $network, Audio: $audio, Graphics: ${graphics:-std})"
            ;;
        3)
            # Headless Mode
            local prefs memory network audio graphics
            if ! prefs=$(get_user_preferences 1024) || [ -z "$prefs" ]; then
                log "Headless mode preferences cancelled or invalid" >> "$LOG_FILE"
                whiptail --msgbox "Preferences selection cancelled. Returning to main menu." 8 50
                return 1
            fi
            IFS='|' read -r memory network audio graphics <<< "$prefs"
            
            configure_headless_boot "$file" "$file_format" "$kvm_option" "$memory" "$network"
            qemu_args=("${QEMU_ARGS[@]}")
            boot_description="Headless Mode (${memory}MB RAM, Network: $network, Audio: disabled)"
            whiptail --msgbox "Headless mode starting.\n\nSSH access (with the user network): ssh -p 2222 user@localhost\n\nThe console of the machine is this terminal.\n- Ctrl+A, then X: stop QEMU\n- Ctrl+A, then C: the QEMU monitor, and back" 14 66
            ;;
        4)
            # Custom Boot
            local custom_args=$(whiptail --title "Custom Options" --inputbox "Enter QEMU arguments (file will be added automatically):" 12 70 "-m 2048 $kvm_option -vga virtio" 3>&1 1>&2 2>&3)
            if [ $? -ne 0 ] || [ -z "$custom_args" ]; then
                log "Custom boot configuration cancelled or empty" >> "$LOG_FILE"
                whiptail --msgbox "Custom configuration cancelled or empty. Returning to main menu." 8 50
                return 1
            fi
            qemu_args=(-drive "file=${file//,/,,},format=$file_format,if=virtio")
            IFS=' ' read -ra ADDR <<< "$custom_args"
            qemu_args+=("${ADDR[@]}")
            boot_description="Custom Boot"
            ;;
        5)
            # Debug Mode
            local prefs memory network audio graphics
            if ! prefs=$(get_user_preferences 2048) || [ -z "$prefs" ]; then
                log "Debug mode preferences cancelled or invalid" >> "$LOG_FILE"
                whiptail --msgbox "Preferences selection cancelled. Returning to main menu." 8 50
                return 1
            fi
            IFS='|' read -r memory network audio graphics <<< "$prefs"
            
            configure_debug_boot "$file" "$file_format" "$kvm_option" "$memory" "$network" "$audio" "$graphics"
            qemu_args=("${QEMU_ARGS[@]}")
            boot_description="Debug Mode (${memory}MB RAM, Network: $network, Audio: $audio, Graphics: ${graphics:-std})"
            ;;
    esac
    
    if [ ${#qemu_args[@]} -eq 0 ]; then
        log "No QEMU arguments configured - aborting" >> "$LOG_FILE"
        whiptail --msgbox "Error: No valid QEMU arguments configured." 8 50
        return 1
    fi
    
    if ! check_file_lock "$file"; then
        log "File lock check failed for $file" >> "$LOG_FILE"
        whiptail --msgbox "File lock check failed. Returning to main menu." 8 50
        return 1
    fi
    
    # Start QEMU
    log "Attempting to start QEMU with: $boot_description" >> "$LOG_FILE"
    log "Command: qemu-system-x86_64 ${qemu_args[*]}" >> "$LOG_FILE"
    
    local error_log="$VMDM_RUN_DIR/qemu-error.log"
    
    # Handle different execution modes
    if [[ "${qemu_args[*]}" == *"-nographic"* ]]; then
        # Headless mode - run in foreground
        qemu-system-x86_64 "${qemu_args[@]}" 2>>"$error_log"
        local qemu_exit_code=$?
        log "QEMU exited with code: $qemu_exit_code" >> "$LOG_FILE"
        
        if [ $qemu_exit_code -eq 0 ]; then
            whiptail --msgbox "QEMU session completed successfully." 8 50
        else
            whiptail --msgbox "QEMU exited with error code: $qemu_exit_code" 8 50
        fi
        return $qemu_exit_code
    else
        # GUI mode - run in background
        qemu_window_env
        "${QEMU_ENV[@]}" qemu-system-x86_64 "${qemu_args[@]}" </dev/null 2>"$error_log" &
        QEMU_PID=$!
        log "QEMU started with PID: $QEMU_PID, Error log: $error_log" >> "$LOG_FILE"
    fi

    # Check if the process started correctly
    (
        echo 10; echo "# Starting QEMU process..."
        sleep 1
        echo 30; echo "# Checking process status (PID: $QEMU_PID)..."
        sleep 2
        
        if kill -0 "$QEMU_PID" 2>/dev/null; then
            echo 60; echo "# QEMU process is running..."
            sleep 1
            echo 80; echo "# Waiting for initialization..."
            sleep 2
            
            if kill -0 "$QEMU_PID" 2>/dev/null; then
                echo 100; echo "# QEMU started successfully!"
                sleep 1
            else
                echo 100; echo "# QEMU process died during startup"
                sleep 2; exit 1
            fi
        else
            echo 100; echo "# Error: QEMU process failed to start"
            sleep 2; exit 1
        fi
    ) | whiptail --gauge "Starting QEMU..." 8 50 0
    
    # Status of the work, not of the gauge
    if [ "${PIPESTATUS[0]}" -eq 0 ]; then
        log "QEMU started successfully: PID $QEMU_PID, Mode: $boot_description" >> "$LOG_FILE"
        
        # Success message with relevant information
        local info_msg="QEMU started successfully!\n\nMode: $boot_description\nPID: $QEMU_PID"
        
        # Add mode-specific information
        case $choice in
            1|2|5)
                info_msg+="\n\nFeatures:\n- VirtIO disk and network for better performance\n- SSH forwarding: ssh -p 2222 user@localhost (virtio-net)\n- SSH forwarding: ssh -p 2223 user@localhost (e1000)"
                ;;
            3)
                info_msg+="\n\nAccess:\n- SSH: ssh -p 2222 user@localhost"
                ;;
            4)
                info_msg+="\n\nCustom configuration applied."
                ;;
        esac
        
        if [[ "$choice" == "2" ]]; then
            info_msg+="\n\nEFI Boot:\n- UEFI boot screen may take a moment\n- Serial log, while this tool is open: $VMDM_RUN_DIR/qemu-serial.log"
        fi
        
        if [[ "$choice" == "5" ]]; then
            info_msg+="\n\nDebug files:\n(while this tool is open)\n- Serial: $VMDM_RUN_DIR/qemu-debug.log\n- Trace: $VMDM_RUN_DIR/qemu-trace.log"
        fi
        
        info_msg+="\n\nClose the QEMU window to terminate.\nIf network is not detected, check VirtIO or e1000 drivers in the guest OS."
        
        whiptail --msgbox "$info_msg" 20 80
        rm -f "$error_log"
    else
        log "QEMU start failed" >> "$LOG_FILE"
        
        local error_details=""
        if [ -f "$error_log" ] && [ -s "$error_log" ]; then
            error_details=$(head -10 "$error_log" | tr '\n' ' ')
            log "QEMU error output: $error_details" >> "$LOG_FILE"
        fi
        
        local error_msg="Error starting QEMU.\n\nMode: $boot_description\nPID: $QEMU_PID"
        
        if [ -n "$error_details" ]; then
            error_msg+="\n\nError details:\n${error_details:0:200}"
        fi
        
        error_msg+="\n\nCheck logs:\n- Main: $LOG_FILE\n- Errors: $error_log"
        
        whiptail --msgbox "$error_msg" 18 80
        QEMU_PID=""
        return 1
    fi
    
    return 0
}
