#!/bin/bash

# Another image: what stands on the current one is let go of first, and if something of it is
# still in use the current one stays, with what it has. Esc keeps the current one.
handle_change_image() {
    local new_file
    new_file=$(select_file) || return 0
    [ -f "$new_file" ] || return 0
    [ "$new_file" != "$current_file" ] || return 0
    settle_running_qemu || return 0
    log "Changing image to: $new_file"
    cleanup_all_state
    if [ -n "$NBD_DEVICE" ] || [ ${#MOUNTED_PATHS[@]} -gt 0 ]; then
        log "Still on $current_file: ${NBD_DEVICE:-} ${MOUNTED_PATHS[*]} still in use"
        whiptail --title "Still in use" --msgbox "$(basename "$current_file") is still in use, and stays the current image:\n\n${MOUNTED_PATHS[*]:-$NBD_DEVICE}\n\nClose what is using it, then Clean NBD, and choose the other image again." 13 72
        return 1
    fi
    current_file="$new_file"
}

# New function to handle the "Resize Image" action
handle_resize_image() {
    local size=$(get_size)
    if [ $? -eq 0 ] && [ -n "$size" ]; then
        if whiptail --title "Confirmation" --yesno "Resize to $size?\n\nWARNING: This operation is irreversible!\nMake sure you have a backup." 12 70; then
            advanced_resize "$current_file" "$size"
        fi
    fi
}

# New function to handle the "Analyze Structure" action
handle_analyze_structure() {
    local format=$(sudo qemu-img info --output=json "$current_file" | jq -r '.format')
    [ -z "$format" ] && format="raw"

    if connect_nbd "$current_file" "$format"; then
        local analysis=$(analyze_partitions "$NBD_DEVICE")
        release_nbd_session

        whiptail --title "Structure of $(basename "$current_file")" --msgbox "$analysis" 20 100
    else
        whiptail --msgbox "Error analyzing the file." 8 50
    fi
}

# settle_running_qemu: before the image is left (exit, another image) with its machine still
# running, the user says what becomes of it. Stopped here, it loses what it had not saved; left,
# it goes on by itself and is no longer of this run. 1 when the user does not want to leave.
settle_running_qemu() {
    if [ -z "${QEMU_PID:-}" ] || ! kill -0 "$QEMU_PID" 2>/dev/null; then
        QEMU_PID=""
        return 0
    fi
    local answer
    answer=$(whiptail --title "The machine is still running" --menu "The machine started from this image is still running (PID $QEMU_PID).\n\nStopping it here is pulling its plug: what the system inside has not saved is lost. Shut it down from inside first, if you can." 16 74 3 \
        "Back"  "stay here: I shut it down myself" \
        "Leave" "go on, and leave the machine running by itself" \
        "Stop"  "stop it now" 3>&1 1>&2 2>&3) || return 1
    case "$answer" in
        Stop)
            stop_qemu || { whiptail --msgbox "The QEMU process (PID: $QEMU_PID) could not be stopped." 8 60; return 1; }
            ;;
        Leave)
            log "QEMU (PID: $QEMU_PID) left running by the user"
            QEMU_PID=""
            QEMU_LEFT=true    # its files in the folder of this run stay with it
            ;;
        *) return 1 ;;
    esac
}

# New function to handle cleanup and state reset
cleanup_all_state() {
    log "Performing full state cleanup"
    
    # The machine of this run, if the user did not choose to leave it (settle_running_qemu)
    stop_qemu || whiptail --msgbox "The QEMU process (PID: $QEMU_PID) could not be stopped." 8 60

    # What stands on the NBD device (mounts, volume groups, LUKS mappings), then the device. What
    # is still in use stays, and stays recorded.
    cleanup_nbd_devices
    release_own_mounts || log "Left mounted, still in use: ${MOUNTED_PATHS[*]}"

    CLEANUP_DONE=false
    QEMU_PID=""

    log "State cleanup complete."
}

handle_image_compression() {
    local file=$1
    local filename=$(basename -- "$file")
    local base="${filename%.*}"
    # beside the image, and named for what it is: the compressed copy is always a qcow2
    local output_file
    output_file="$(dirname -- "$file")/${base}_compressed.qcow2"

    if [ -e "$output_file" ]; then
        whiptail --title "Compressing Image" --msgbox "There is already a file with this name:\n\n$output_file\n\nMove it or delete it, then try again: nothing was written." 12 70
        return 1
    fi

    if whiptail --title "Compressing Image" --yesno "The compressed file will be saved as:\n\n$output_file\n\nPress OK to continue." 12 70; then
        if compress_image "$file" "$output_file"; then
            whiptail --title "Compression Complete" --msgbox "Image successfully compressed to:\n\n$output_file" 10 70
        fi
    else
        whiptail --title "Compression Cancelled" --msgbox "Compression cancelled. Returning to menu." 8 60
    fi
}

handle_nvram_reset() {
    local file=$1
    local nvram_file
    nvram_file=$(nvram_file_of "$file")

    if [ -f "$nvram_file" ]; then
        if whiptail --title "Reset UEFI NVRAM" --yesno "This will reset all UEFI settings for this VM:\n\n- Boot order\n- Boot entries\n- UEFI configuration\n\nNVRAM file: $nvram_file\n\nAre you sure you want to reset?" 16 70; then
            if reset_nvram "$file"; then
                whiptail --msgbox "NVRAM has been reset successfully.\n\nThe VM will start with fresh UEFI settings on next UEFI boot." 10 60
            else
                whiptail --msgbox "Error resetting NVRAM.\n\nCheck log file: $LOG_FILE" 10 60
            fi
        fi
    else
        whiptail --msgbox "No NVRAM file found for this VM.\n\nNVRAM is created automatically when you boot in UEFI mode.\n\nExpected location:\n$nvram_file" 12 70
    fi
}

# Everything the tool does, in one menu: the name of a row is the action, its first letter goes
# to it, and the menu comes back on the action that was just done.
main_menu() {
    local current_file=$1 choice last="" text size_on_disk virtual_size format
    local BOX

    while true; do
        read -r size_on_disk virtual_size format <<< "$(get_file_info "$current_file")"
        text="$(basename "$current_file")   $format, $virtual_size ($size_on_disk on disk)"$'\n'"$(dirname "$current_file")"
        if [ -n "$QEMU_PID" ] && kill -0 "$QEMU_PID" 2>/dev/null; then
            text+=$'\n'"QEMU is running (PID $QEMU_PID)"
        fi
        if [ ${#MOUNTED_PATHS[@]} -gt 0 ]; then
            text+=$'\n'"Mounted: ${MOUNTED_PATHS[*]}"
        fi

        local rows=(
            ""                   "── Look ──"
            "Details"            "the file, the image and what is on the disk, on one page"
            "Partitions"         "only the table of what is on the disk"
            ""                   "── Mount ──"
            "Mount (NBD)"        "a partition, also in LUKS or LVM: files, a shell, a chroot"
            "Mount (guestmount)" "the system of the image, through libguestfs"
            "Active mounts"      "what this run has mounted"
            "Clean NBD"          "detach the NBD devices that were left attached"
            ""                   "── Change ──"
            "Resize"             "the image, then a partition and its filesystem"
            "GParted Live"       "the partitions, by hand, in a machine started on the image"
            "Compress"           "a compressed qcow2 copy, beside the image"
            ""                   "── Start ──"
            "Start in QEMU"      "the image as a machine: it asks the firmware (BIOS, UEFI) and how"
            "Reset UEFI NVRAM"   "forget the boot entries and the UEFI settings of this image"
            ""                   "──"
            "Other image"        "leave this one and choose another"
            "Exit"               ""
        )
        menu_box $((${#rows[@]} / 2)) "$(wc -l <<< "$text")"
        choice=$(whiptail --title "vm-disk-manager" ${last:+--default-item "$last"} \
            --menu "$text" "${BOX[@]}" "${rows[@]}" 3>&1 1>&2 2>&3) || choice="Exit"
        [ -z "$choice" ] || last=$choice

        case $choice in
            "Details")            show_detailed_info "$current_file" ;;
            "Partitions")         handle_analyze_structure ;;
            "Mount (NBD)")        mount_with_nbd "$current_file" ;;
            "Mount (guestmount)") mount_with_guestmount "$current_file" ;;
            "Active mounts")      show_active_mounts ;;
            "Clean NBD")          cleanup_nbd_devices --all ;;
            "Resize")             handle_resize_image ;;
            "GParted Live")       gparted_boot "$current_file" ;;
            "Compress")           handle_image_compression "$current_file" ;;
            "Start in QEMU")      test_vm_qemu "$current_file" ;;
            "Reset UEFI NVRAM")   handle_nvram_reset "$current_file" ;;
            "Other image")        handle_change_image; last="" ;;
            "Exit")               settle_running_qemu && break ;;
        esac
    done
}
