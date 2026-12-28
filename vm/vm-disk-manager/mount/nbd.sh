#!/bin/bash

# Where the NBD devices and their state are looked for (a test points them elsewhere)
: "${NBD_DEV_DIR:=/dev}" "${NBD_SYS_DIR:=/sys/block}"

# Prints a free NBD device. With all of them taken it prints nothing and fails: a device that is
# in use belongs to someone else, and must be neither connected to nor disconnected.
find_free_nbd() {
    local i
    for i in {0..15}; do
        [ -e "$NBD_SYS_DIR/nbd$i" ] || continue
        if [ ! -s "$NBD_SYS_DIR/nbd$i/pid" ]; then
            echo "$NBD_DEV_DIR/nbd$i"
            return 0
        fi
    done
    return 1
}

# Function to connect the image to NBD.
# NBD_DEVICE is set only when the connection is made: until then no device is ours, and what
# cleanup finds in NBD_DEVICE it disconnects.
connect_nbd() {
    local file=$1
    local format=${2:-raw}
    local candidate connect_status

    log "Starting connect_nbd for $file (format: $format)"

    # The state of this run is of one device: a second one would make it forget the first
    if [ -n "$NBD_DEVICE" ]; then
        log "$NBD_DEVICE is still attached by this session"
        whiptail --msgbox "This session still has $NBD_DEVICE attached:\n\n${MOUNTED_PATHS[*]:-(nothing mounted)}\n\nLet go of it first: Clean NBD, in the main menu." 12 70
        return 1
    fi

    if ! check_file_lock "$file"; then
        log "File lock check failed"
        return 1
    fi

    if ! lsmod | grep -q nbd; then
        log "Loading nbd module"
        modprobe nbd max_part=16 || { log "Failed to load nbd module"; return 1; }
    fi

    if ! candidate=$(find_free_nbd); then
        log "No free NBD device"
        whiptail --msgbox "All the NBD devices are in use: none was touched.\n\nDisconnect one and try again." 10 60
        return 1
    fi

    # Known before the attempt: interrupted between the connection and the end of the gauge,
    # cleanup looks here to see whether the device is served from our image
    NBD_PENDING="$candidate" NBD_PENDING_FILE="$file"
    local retries=3
    (
        for i in $(seq 1 $retries); do
            echo $(( (i-1)*33 ))
            echo "# Attempt $i/$retries: Connecting NBD..."
            log "Attempt $i/$retries: Connecting $candidate"
            if timeout 30 qemu-nbd --connect="$candidate" -f "$format" "$file" 2>>"$LOG_FILE"; then
                sleep 3
                if _nbd_is_blockdev "$candidate" && [ -s "$NBD_SYS_DIR/$(basename "$candidate")/pid" ]; then
                    echo 100
                    echo "# Connected successfully!"
                    log "NBD connected successfully, PID: $(cat "$NBD_SYS_DIR/$(basename "$candidate")/pid")"
                    sleep 1
                    exit 0
                fi
                # qemu-nbd said yes and the device is not there: the connection is ours to undo
                qemu-nbd --disconnect "$candidate" 2>/dev/null
            fi
            # qemu-nbd said no: nothing of ours is on the device (someone may have taken it
            # in the meantime), so it is not disconnected
            log "Attempt $i failed: $(tail -n 1 "$LOG_FILE")"
            sleep 2
        done
        echo 100
        echo "# Failed after $retries attempts."
        log "All NBD attempts failed"
        sleep 2
        exit 1
    ) | whiptail --gauge "Connecting NBD device..." 8 50 0
    connect_status=${PIPESTATUS[0]}   # of the connection: the gauge only draws

    if [ "$connect_status" -eq 0 ]; then
        NBD_DEVICE="$candidate"
        NBD_PENDING="" NBD_PENDING_FILE=""
        return 0
    else
        whiptail --msgbox "NBD connection failed after retries. Check log: $LOG_FILE" 8 50
        NBD_DEVICE=""
        return 1
    fi
}

# Function to mount with NBD
mount_with_nbd() {
    local file=$1
    local format=$(detect_format "$file")
    
    if [ -z "$format" ]; then
        format="raw"
    fi
    
    # One image at a time: the state of this run (device, mounts, LUKS) is of one device, and a
    # second one would make it forget the first, which would stay attached for ever.
    if [ -n "$NBD_DEVICE" ]; then
        if ! whiptail --title "NBD Mount" --yesno "This session already has something mounted:\n\n${MOUNTED_PATHS[*]:-$NBD_DEVICE}\n\nUnmount it and go on?" 13 70 3>&1 1>&2 2>&3; then
            return 1
        fi
        if ! release_nbd_session; then
            return 1
        fi
    fi

    if ! connect_nbd "$file" "$format"; then
        whiptail --msgbox "NBD connection error. Check $LOG_FILE for details." 8 50 3>&1 1>&2 2>&3
        return 1
    fi
    
    local part_items=()
    local counter=1
    for part in "${NBD_DEVICE}"p*; do
        if [ -b "$part" ]; then
            local fs_type=$(blkid -o value -s TYPE "$part" 2>/dev/null || echo "unknown")
            local size=$(lsblk -no SIZE "$part" 2>/dev/null || echo "?")
            part_items+=("$counter" "$(basename "$part") - $fs_type ($size)")
            ((counter++))
        fi
    done
    
    if [ ${#part_items[@]} -eq 0 ]; then
        whiptail --msgbox "No partitions found." 8 50 3>&1 1>&2 2>&3
        release_nbd_session
        return 1
    fi
    
    part_items+=("$counter" "Full analysis (without mounting)")
    local analyze_option=$counter
    
    local choice=$(whiptail --title "NBD Mount" --menu "Select the partition to mount:" 18 70 10 "${part_items[@]}" 3>&1 1>&2 2>&3)
    
    if [ $? -ne 0 ]; then
        release_nbd_session
        return 1
    fi
    
    if [ "$choice" -eq "$analyze_option" ]; then
        local analysis=$(analyze_partitions "$NBD_DEVICE" 2>>"$LOG_FILE")
        release_nbd_session
        whiptail --title "Structure of $(basename "$file")" --msgbox "$analysis" 20 100 3>&1 1>&2 2>&3
        return 0
    fi
    
    local selected_part=""
    local current_counter=1
    for part in "${NBD_DEVICE}"p*; do
        if [ -b "$part" ] && [ "$choice" -eq "$current_counter" ]; then
            selected_part="$part"
            break
        fi
        ((current_counter++))
    done
    
    if [ -z "$selected_part" ]; then
        whiptail --msgbox "Selection error." 8 50 3>&1 1>&2 2>&3
        release_nbd_session
        return 1
    fi
    
    echo "=== MOUNT DEBUG ===" >> "$LOG_FILE"
    echo "selected_part: $selected_part" >> "$LOG_FILE"
    echo "Is LUKS?: $(cryptsetup isLuks "$selected_part" 2>/dev/null && echo yes || echo no)" >> "$LOG_FILE"
    ls -la "$selected_part" >> "$LOG_FILE" 2>&1
    echo "===================" >> "$LOG_FILE"
    
    local luks_name=""
    if cryptsetup isLuks "$selected_part" 2>/dev/null; then
        local luks_mapped
        luks_mapped=$(open_luks "$selected_part")

        if [ $? -eq 0 ] && [ -n "$luks_mapped" ]; then
            selected_part="$luks_mapped"
            luks_name=$(basename "$luks_mapped")
            LUKS_MAPPED+=("$luks_name")
        else
            whiptail --msgbox "Cannot open the LUKS partition. Check $LOG_FILE for details." 8 50 3>&1 1>&2 2>&3
            release_nbd_session
            return 1
        fi
    fi
    
    local device_to_mount="$selected_part"
    local fs_type=$(blkid -o value -s TYPE "$selected_part" 2>/dev/null || echo "unknown")
    if [ "$fs_type" == "LVM2_member" ]; then
        log "LVM2_member filesystem detected on $selected_part. Activating volume groups..."
        
        if ! activate_own_volume_groups; then
            whiptail --msgbox "Failed to activate LVM volume groups.\nCheck log for details." 10 60 3>&1 1>&2 2>&3
            release_nbd_session
            return 1
        fi
        
        log "LVM volume groups activated successfully."
        
        # Wait a moment for devices to appear
        sleep 2
        
        local lv_items=()
        local lv_counter=1
        local lv_devices=()
        
        # Build list of available logical volumes
        local lv_path
        while read -r lv_path; do
            [ -b "$lv_path" ] || continue
            local basename_lv=$(basename "$lv_path")
            local lv_fs_type=$(blkid -o value -s TYPE "$lv_path" 2>/dev/null || echo "unknown")
            local lv_size=$(lsblk -dno SIZE "$lv_path" 2>/dev/null || echo "?")
            lv_items+=("$lv_counter" "$basename_lv - $lv_fs_type ($lv_size)")
            lv_devices+=("$lv_path")
            log "Found LV: $lv_path ($lv_fs_type, $lv_size)"
            ((lv_counter++))
        done < <([ ${#OWN_VGS[@]} -eq 0 ] || lvs --noheadings -o lv_dm_path "${OWN_VGS[@]}" 2>/dev/null | tr -d ' ')
        
        if [ ${#lv_items[@]} -eq 0 ]; then
            whiptail --msgbox "No logical volumes found after activating LVM." 10 60 3>&1 1>&2 2>&3
            release_nbd_session
            return 1
        fi
        
        local lv_choice=$(whiptail --title "LVM Logical Volumes" --menu "Select logical volume to mount:" 18 70 10 "${lv_items[@]}" 3>&1 1>&2 2>&3)
        if [ $? -ne 0 ]; then
            log "User cancelled LVM logical volume selection."
            release_nbd_session
            return 1
        fi
        
        # Get the selected device using array index
        local array_index=$((lv_choice - 1))
        if [ $array_index -ge 0 ] && [ $array_index -lt ${#lv_devices[@]} ]; then
            device_to_mount="${lv_devices[$array_index]}"
            log "Selected logical volume: $device_to_mount"
        else
            whiptail --msgbox "Invalid selection." 8 50 3>&1 1>&2 2>&3
            release_nbd_session
            return 1
        fi
    fi

    # === Fixed mounting section ===
    local mount_point="/mnt/nbd_mount_$$"
    mkdir -p "$mount_point"
    local original_user=${SUDO_USER:-$(who am i | awk '{print $1}')}

    local mount_success=false
    # First check if the mount point is already in use
    if mountpoint -q "$mount_point" 2>/dev/null; then
        log "Mount point $mount_point already in use, cleaning up"
        umount "$mount_point" 2>/dev/null || umount -l "$mount_point" 2>/dev/null
    fi

    (
        echo 10
        echo "# Detecting filesystem on $device_to_mount..."
        
        local detected_fs=""
        # Preferred method: use lsblk which is reliable on logical volumes
        detected_fs=$(lsblk -no FSTYPE "$device_to_mount" 2>/dev/null | head -n 1 | tr -d ' ')
        
        if [ -z "$detected_fs" ] || [ "$detected_fs" = "" ]; then
            # Fallback to blkid if lsblk fails
            detected_fs=$(blkid -o value -s TYPE "$device_to_mount" 2>/dev/null)
        fi
        
        if [ -z "$detected_fs" ] || [ "$detected_fs" = "" ]; then
            # Further fallback to file command
            local file_output=$(file -s "$device_to_mount" 2>/dev/null)
            if echo "$file_output" | grep -q "ext4"; then
                detected_fs="ext4"
            elif echo "$file_output" | grep -q "ext3"; then
                detected_fs="ext3"
            elif echo "$file_output" | grep -q "ext2"; then
                detected_fs="ext2"
            elif echo "$file_output" | grep -q "XFS"; then
                detected_fs="xfs"
            elif echo "$file_output" | grep -q "BTRFS"; then
                detected_fs="btrfs"
            fi
        fi
        
        log "Device to mount: $device_to_mount"
        log "Detected filesystem: ${detected_fs:-unknown}"
        
        echo 40
        echo "# Attempting to mount..."
        
        # Prepare mount options. A setuid program or a device file of the image would be one of
        # this computer for whoever can reach the mount point: neither counts here (the chroot,
        # which is the system of the image, gives them back inside its own namespace)
        local safe_opts="nosuid,nodev"
        local uid_gid_opts=""
        if [ -n "$original_user" ]; then
            local original_uid=$(id -u "$original_user" 2>/dev/null)
            local original_gid=$(id -g "$original_user" 2>/dev/null)
            if [ -n "$original_uid" ] && [ -n "$original_gid" ]; then
                uid_gid_opts="uid=$original_uid,gid=$original_gid,umask=022"
            fi
        fi
        
        echo 60
        # Try mounting with detected filesystem type and user options
        if [ -n "$detected_fs" ] && [ -n "$uid_gid_opts" ]; then
            if mount -t "$detected_fs" -o "$safe_opts,$uid_gid_opts" "$device_to_mount" "$mount_point" 2>>"$LOG_FILE"; then
                echo "mount_success=true" > "$VMDM_RUN_DIR/mount_result"
                log "Mounted successfully with filesystem type: $detected_fs and user options"
            else
                log "Mount failed with detected filesystem type and user options"
            fi
        fi
        
        # Try without user options if that failed
        if [ ! -f "$VMDM_RUN_DIR/mount_result" ] && [ -n "$detected_fs" ]; then
            echo 70
            echo "# Retrying without user options..."
            if mount -t "$detected_fs" -o "$safe_opts" "$device_to_mount" "$mount_point" 2>>"$LOG_FILE"; then
                echo "mount_success=true" > "$VMDM_RUN_DIR/mount_result"
                log "Mounted successfully with filesystem type: $detected_fs"
            else
                log "Mount failed with detected filesystem type: $detected_fs"
            fi
        fi
        
        # Try auto-detection without specifying filesystem type
        if [ ! -f "$VMDM_RUN_DIR/mount_result" ]; then
            echo 80
            echo "# Retrying with auto-detection..."
            if [ -n "$uid_gid_opts" ]; then
                if mount -o "$safe_opts,$uid_gid_opts" "$device_to_mount" "$mount_point" 2>>"$LOG_FILE"; then
                    echo "mount_success=true" > "$VMDM_RUN_DIR/mount_result"
                    log "Mounted successfully with auto-detection and user options"
                else
                    log "Mount failed with auto-detection and user options"
                fi
            fi
        fi
        
        # Final attempt: basic mount with no options
        if [ ! -f "$VMDM_RUN_DIR/mount_result" ]; then
            echo 90
            echo "# Final attempt with basic mount..."
            if mount -o "$safe_opts" "$device_to_mount" "$mount_point" 2>>"$LOG_FILE"; then
                echo "mount_success=true" > "$VMDM_RUN_DIR/mount_result"
                log "Mounted successfully with basic mount"
            else
                log "All mount attempts failed"
                echo "mount_success=false" > "$VMDM_RUN_DIR/mount_result"
            fi
        fi
        
        # Check final result
        if [ -f "$VMDM_RUN_DIR/mount_result" ] && grep -q "mount_success=true" "$VMDM_RUN_DIR/mount_result"; then
            echo 100
            echo "# Mounted successfully!"
            sleep 1
        else
            echo 100
            echo "# Mount failed - check logs"
            sleep 2
        fi
    ) | whiptail --gauge "Mounting partition" 8 50 0
    
    # Check the actual mount result
    if [ -f "$VMDM_RUN_DIR/mount_result" ] && grep -q "mount_success=true" "$VMDM_RUN_DIR/mount_result"; then
        mount_success=true
        rm -f "$VMDM_RUN_DIR/mount_result"
    else
        mount_success=false
        rm -f "$VMDM_RUN_DIR/mount_result"
    fi
    
    # Verify the mount actually worked by checking if mount point contains the device
    if [ "$mount_success" = true ]; then
        if ! mountpoint -q "$mount_point" 2>/dev/null; then
            mount_success=false
            log "Mount verification failed - mount point is not actually mounted"
        else
            # Double-check that it's our device that's mounted
            local mounted_device=$(mount | grep "$mount_point" | awk '{print $1}' | head -1)
            if [ "$mounted_device" != "$device_to_mount" ]; then
                log "Warning: Expected $device_to_mount but found $mounted_device mounted"
            fi
        fi
    fi
    
    if [ "$mount_success" = true ]; then
        MOUNTED_PATHS+=("$mount_point")
        # The owner and the mode of the mount point are those of the root directory of the image:
        # they are not touched, or the system inside gets a / that belongs to the user.

        log "Mounted $device_to_mount at $mount_point" >> "$LOG_FILE"
        
        local action_options=(
            "1" "Interactive shell in mount directory"
            "2" "Chroot into filesystem (Linux only)"
            "3" "Just mount and return to menu"
        )
        
        local action_choice=$(whiptail --title "Mount Action" --menu "Partition mounted at $mount_point\nWhat would you like to do?" 15 70 3 "${action_options[@]}" 3>&1 1>&2 2>&3)
        
        case $action_choice in
            1)
                whiptail --msgbox "Opening shell in mount directory.\n\nPath: $mount_point\n\nUse 'exit' to return to the menu." 12 70 3>&1 1>&2 2>&3
                if [ -n "$original_user" ]; then
                    sudo -u "$original_user" bash -c "cd '$mount_point' && exec bash -i"
                else
                    bash -c "cd '$mount_point' && exec bash -i"
                fi
                ;;
            2)
                if [ -d "$mount_point" ]; then
                    whiptail --msgbox "Entering isolated chroot environment.\n\nYou are now in the VM's filesystem as root.\nNetworking and some services may not work.\n\nUse 'exit' to return to the menu.\n\nWarning: Be careful with system modifications!" 15 70 3>&1 1>&2 2>&3
                    run_chroot_isolated "$mount_point"
                else
                    whiptail --msgbox "Invalid mount point.\nFalling back to regular shell." 10 60 3>&1 1>&2 2>&3
                    if [ -n "$original_user" ]; then
                        sudo -u "$original_user" bash -c "cd '$mount_point' && exec bash -i"
                    else
                        bash -c "cd '$mount_point' && exec bash -i"
                    fi
                fi
                ;;
            3)
                whiptail --msgbox "Partition mounted at: $mount_point\n\nIt stays mounted until Clean NBD, another image or the exit." 10 70 3>&1 1>&2 2>&3
                return 0
                ;;
            *)
                whiptail --msgbox "No action selected. Returning to menu.\n\nMount point: $mount_point" 10 70 3>&1 1>&2 2>&3
                return 0
                ;;
        esac
        
        log "Shell/chroot exited, cleaning up mount and NBD"
        
        # The mounts, the volume groups and the LUKS mappings of this run, then the device
        release_nbd_session || return 1

        whiptail --msgbox "Mount and NBD cleaned up successfully." 8 50 3>&1 1>&2 2>&3
        return 0
    else
        # what may be there goes with the rest: one half mounted is a mount of this run
        if mountpoint -q "$mount_point" 2>/dev/null; then
            MOUNTED_PATHS+=("$mount_point")
        else
            rmdir "$mount_point" 2>/dev/null
        fi
        release_nbd_session
        whiptail --msgbox "Mount failed. Check $LOG_FILE for details." 8 50 3>&1 1>&2 2>&3
        return 1
    fi
}
