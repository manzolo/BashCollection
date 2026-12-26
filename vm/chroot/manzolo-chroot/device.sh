# select_device Root|EFI|Boot ALLOW-SKIP [DEFAULT]: prints the device chosen.
# First only what one is looking for (the systems, the EFI partitions, the
# /boot ones); every partition, disk by disk, is one entry further. Status 1: cancelled
# or skipped; 2: there is nothing to choose.
select_device() {
    local device_type="$1" allow_skip="$2" default="${3:-}"

    if [[ "$QUIET_MODE" == true ]]; then
        return 0
    fi

    debug "Selecting $device_type device"
    screen_message "Looking at the disks, read-only..."

    local title help wanted few=() all=() last_disk="" first="" known=""
    local disk path size fstype label mountpoint text names kind what detail boot efi short line
    case "$device_type" in
        Root) wanted=" linux locked lvm "; title="Which system do you want to enter?"; help="Found on the disks of this PC" ;;
        EFI) wanted=" efi "; title="EFI partition"; help="Partitions with EFI boot files" ;;
        *) wanted=" boot "; title="$device_type partition"; help="Partitions with a kernel" ;;
    esac
    # shellcheck disable=SC2034  # the fields that are not used have a name too
    while IFS=$'\x1f' read -r disk path size fstype label mountpoint text names; do
        [[ -n "$path" ]] || continue
        # an EFI partition is always FAT
        [[ "$device_type" != "EFI" || "$fstype" == vfat ]] || continue
        IFS=$'\t' read -r kind what detail boot efi < <(look_inside "$path" "$fstype" "$mountpoint")
        case "$fstype" in
            crypto_LUKS) fstype=LUKS ;;
            LVM2_member) fstype=LVM ;;
            *_raid_member) fstype=RAID ;;
        esac
        short=${path##*/}
        [[ "$detail" != "-" ]] || detail=""
        line="$path, ${fstype:-no file system}${label:+, \"$label\"}${detail:+, $detail}${mountpoint:+, mounted on $mountpoint}"
        if [[ "$mountpoint" == "/" ]]; then
            what="This PC, running now: $what"
        elif [[ "$wanted" == *" $kind "* ]]; then
            few+=("$path" "$what"$'\t'"$short, $size" "$line, on $text")
            [[ -n "$first" ]] || first=$path
            [[ -n "$known" || "$kind" != linux ]] || known=$path
        fi
        if [[ "$disk" != "$last_disk" ]]; then
            [[ -z "$last_disk" ]] || all+=("" "" "")
            all+=("" "$text" "")
            last_disk=$disk
        fi
        [[ "$kind" != data || -z "$label" ]] || what="$label: $what"
        all+=("$path" "$(printf '  %-10s %6s   %s' "$short" "$size" "$what")" "$line")
    done < <(list_filesystems)

    if [[ ${#all[@]} -eq 0 ]]; then
        debug "No suitable devices found"
        return 2
    fi
    [[ ${#few[@]} -eq 0 ]] || few+=("all" "Show every partition..." "")
    if [[ "$allow_skip" == true ]]; then
        [[ ${#few[@]} -eq 0 ]] || few+=("None" "Skip this mount" "")
        all+=("None" "Skip this mount" "")
    fi

    local selected=all
    # a system that was recognised, before one that is closed
    [[ -n "$default" ]] || default=${known:-$first}
    if [[ ${#few[@]} -gt 0 ]]; then
        selected=$(ui_menu "$title" "$help" "$default" "${few[@]}") || selected=cancelled
    fi
    if [[ "$selected" == all ]]; then
        selected=$(ui_menu "$title" "Every partition, disk by disk" "$default" "${all[@]}") || selected=cancelled
    fi
    case "$selected" in
        cancelled) debug "Device selection cancelled"; return 1 ;;
        ""|None) debug "$device_type device selection: None/Skip"; return 1 ;;
    esac
    debug "$device_type device selected: $selected"
    echo "$selected"
}

# True when the volume group already has active volumes: it was activated by someone else (the
# running system, another tool), and is not ours to deactivate at the end
vg_has_active_volumes() {
    [[ -n "$1" ]] && lvs --noheadings -o lv_active "$1" 2>/dev/null | grep -q active
}

# select_root_device: as select_device, in ROOT_DEVICE. LVM volumes that are
# not active are activated when chosen (and closed at the end, as the others),
# then the menu comes back with them in it.
select_root_device() {
    local vg proposed=""
    while true; do
        ROOT_DEVICE=$(select_device "Root" false "$proposed") || return $?
        [[ "$(blkid -o value -s TYPE "$ROOT_DEVICE" 2>/dev/null)" == "LVM2_member" ]] || return 0
        vg=$(pvs --noheadings -o vg_name "$ROOT_DEVICE" 2>/dev/null | tr -d ' ') || vg=""
        local was_active=false
        vg_has_active_volumes "$vg" && was_active=true
        if [[ -z "$vg" ]] || ! vgchange -ay "$vg" >/dev/null 2>&1; then
            screen_close
            error "The LVM volumes on $ROOT_DEVICE cannot be activated"
            return 3
        fi
        # a group that was already active is someone else's to close
        [[ "$was_active" == true ]] || ACTIVATED_VGS+=("$vg")
        udevadm settle --timeout=5 2>/dev/null || true
        proposed=$(lsblk -nrpo NAME,TYPE "$ROOT_DEVICE" 2>/dev/null | awk '$2 == "lvm" { print $1; exit }') || proposed=""
    done
}

detect_and_handle_luks() {
    local device="$1"
    local result_var="$2"  # Nome della variabile dove mettere il risultato
    
    debug "=== LUKS Detection for $device ==="
    
    # Log del comando blkid
    debug "Checking filesystem type with: blkid -o value -s TYPE $device"
    local fs_type=$(run_with_privileges blkid -o value -s TYPE "$device" 2>/dev/null || echo "unknown")
    debug "Filesystem type result: '$fs_type'"
    
    if [[ "$fs_type" == "crypto_LUKS" ]] || [[ "$fs_type" == "LUKS" ]]; then
        log "LUKS partition detected: $device"
        
        # Generate unique mapping name
        local mapping_name="luks_$(basename $device)_$(date +%s)"
        log "Generated mapping name: $mapping_name"
        
        log "Opening LUKS partition $device as /dev/mapper/$mapping_name"
        debug "Command: cryptsetup luksOpen $device $mapping_name"
        
        # Try to open LUKS partition
        if run_with_privileges cryptsetup luksOpen "$device" "$mapping_name" >/dev/null 2>&1; then
            
            # Aggiungere all'array GLOBALE (ora dovrebbe funzionare)
            LUKS_MAPPINGS+=("$mapping_name")
            debug "Added $mapping_name to LUKS_MAPPINGS array"
            debug "LUKS_MAPPINGS now contains: ${LUKS_MAPPINGS[*]}"
            
            log "LUKS partition opened successfully: /dev/mapper/$mapping_name"
            
            # Wait for device to be ready
            debug "Waiting for mapped device to be ready..."
            sleep 2
            
            # Verify the mapped device exists and is accessible
            local mapped_device="/dev/mapper/$mapping_name"
            debug "Verifying mapped device: $mapped_device"
            
            if [[ -b "$mapped_device" ]]; then
                log "Mapped device verified: $mapped_device"
                
                # Check what filesystem is inside
                debug "Checking inner filesystem with: blkid -o value -s TYPE $mapped_device"
                local inner_fs=$(run_with_privileges blkid -o value -s TYPE "$mapped_device" 2>/dev/null || echo "unknown")
                log "Filesystem inside LUKS: $inner_fs"
                
                # If it's LVM, handle it
                if [[ "$inner_fs" == "LVM2_member" ]]; then
                    log "LVM detected inside LUKS, activating volume groups"
                    
                    # Scan for LVM with full logging
                    debug "Running: pvscan --cache"
                    run_with_privileges pvscan --cache >/dev/null 2>&1 || true
                    
                    debug "Running: vgscan --mknodes"
                    run_with_privileges vgscan --mknodes >/dev/null 2>&1 || true
                    
                    # Find VGs on this PV
                    debug "Finding VGs with: pvs --noheadings -o vg_name $mapped_device"
                    local vgs
                    vgs=$(run_with_privileges pvs --noheadings -o vg_name "$mapped_device" 2>/dev/null | awk '{print $1}' | sort -u || true)
                    debug "Found VGs: '$vgs'"
                    
                    if [[ -n "$vgs" ]]; then
                        while read -r vg; do
                            [[ -z "$vg" ]] && continue
                            log "Activating VG: $vg"
                            debug "Command: vgchange -ay $vg"
                            
                            if run_with_privileges vgchange -ay "$vg" >/dev/null 2>&1; then
                                # ours to close: it sits on the LUKS mapping opened a moment ago
                                # (udev may have activated it before us: it is ours all the same)
                                ACTIVATED_VGS+=("$vg")
                                debug "Added $vg to ACTIVATED_VGS array"
                                debug "ACTIVATED_VGS now contains: ${ACTIVATED_VGS[*]}"
                                
                                debug "VG activated successfully: $vg"
                                
                                # Find root LV in this VG
                                debug "Finding LVs with: lvs --noheadings -o lv_path $vg"
                                local all_lvs
                                all_lvs=$(run_with_privileges lvs --noheadings -o lv_path "$vg" 2>/dev/null | awk '{print $1}' || true)
                                debug "All LVs in $vg: $all_lvs"
                                
                                # Try to find root-like LV
                                local root_lv
                                root_lv=$(echo "$all_lvs" | grep -E "(root|system|ubuntu)" | head -1 || echo "$all_lvs" | head -1 || true)
                                
                                if [[ -n "$root_lv" ]]; then
                                    log "Selected root LV: $root_lv"
                                    debug "Setting result variable $result_var to: $root_lv"
                                    printf -v "$result_var" '%s' "$root_lv"
                                    return 0
                                else
                                    debug "No suitable LV found in VG: $vg"
                                fi
                            else
                                error "Failed to activate VG: $vg"
                            fi
                        done <<< "$vgs"
                    else
                        debug "No VGs found on $mapped_device"
                    fi
                    
                    error "No suitable logical volume found after LVM activation"
                    return 1
                else
                    # Direct filesystem in LUKS
                    debug "Direct filesystem in LUKS, setting result variable $result_var to: $mapped_device"
                    printf -v "$result_var" '%s' "$mapped_device"
                    return 0
                fi
            else
                error "Mapped device not accessible: $mapped_device"
                debug "Device check failed for: $mapped_device"
                return 1
            fi
        else
            error "Failed to open LUKS partition: $device"
            return 1
        fi
    else
        # Not a LUKS partition, return original device
        debug "$device is not LUKS (type: $fs_type), setting result variable $result_var to original"
        printf -v "$result_var" '%s' "$device"
        return 0
    fi
}


show_luks_info() {
    local device="$1"
    
    if command -v cryptsetup &> /dev/null; then
        local fs_type=$(sudo blkid -o value -s TYPE "$device" 2>/dev/null || echo "unknown")
        
        if [[ "$fs_type" == "crypto_LUKS" ]] || [[ "$fs_type" == "LUKS" ]]; then
            local uuid=$(sudo blkid -o value -s UUID "$device" 2>/dev/null || echo "unknown")
            echo "  LUKS Partition: $device (UUID: $uuid)"
            
            # Show LUKS header info if available
            if sudo cryptsetup luksDump "$device" >/dev/null 2>&1; then
                local version=$(sudo cryptsetup luksDump "$device" | grep "Version:" | awk '{print $2}' || echo "unknown")
                echo "    LUKS Version: $version"
            fi
            return 0
        fi
    fi
    return 1
}

verify_luks_device() {
    local mapped_device="$1"
    
    log "Verifying LUKS mapped device: $mapped_device"

    # Verifica esistenza
    if [[ ! -b "$mapped_device" ]]; then
        error "Mapped device does not exist: $mapped_device"
        return 1
    fi
    
    # Verifica leggibilità
    if ! sudo dd if="$mapped_device" of=/dev/null bs=512 count=1 2>/dev/null; then
        error "Cannot read from mapped device: $mapped_device"
        return 1
    fi
    
    # Verifica filesystem
    local fs_type=$(sudo blkid -o value -s TYPE "$mapped_device" 2>/dev/null || echo "unknown")
    if [[ "$fs_type" == "unknown" ]] || [[ -z "$fs_type" ]]; then
        warning "Cannot determine filesystem type on $mapped_device"
        # Proviamo con file command
        local file_type=$(sudo file -s "$mapped_device" 2>/dev/null || echo "")
        log "File command output: $file_type"
    else
        log "Filesystem type: $fs_type"
    fi
    
    return 0
}