clone_physical_to_physical_simple() {
    log "=== Physical to Physical Cloning (Simple Mode) ==="

    local source_device=$(select_physical_device "SOURCE")
    if [ -z "$source_device" ] || [ ! -b "$source_device" ]; then
        return 1
    fi

    local source_size=$(blockdev --getsize64 "$source_device" 2>/dev/null)
    log "Source: $source_device"
    log "Source Size: $((source_size / 1073741824)) GB"

    local target_device=$(select_physical_device "DESTINATION" "$source_device")
    if [ -z "$target_device" ] || [ ! -b "$target_device" ]; then
        return 1
    fi

    if [ "$source_device" = "$target_device" ]; then
        dialog --title "Error" --msgbox "Source and target devices cannot be the same!" 8 60
        return 1
    fi

    local target_size=$(blockdev --getsize64 "$target_device" 2>/dev/null)
    log "Target: $target_device"
    log "Target Size: $((target_size / 1073741824)) GB"

    if [ "$target_size" -lt "$source_size" ]; then
        dialog --title "Error" \
            --msgbox "Target device is too small!\n\nSource: $((source_size / 1073741824)) GB\nTarget: $((target_size / 1073741824)) GB" 10 60
        return 1
    fi

    # Safety checks
    if ! check_device_safety "$source_device"; then
        return 1
    fi

    if ! check_device_safety "$target_device"; then
        return 1
    fi
    if same_storage "$source_device" "$target_device"; then
        dialog --title "Error" --msgbox "$source_device and $target_device are the same disk, seen twice (same WWN).\n\nNothing was written." 9 70
        return 1
    fi
    if ! refuse_other_sectors "$source_device" "$target_device"; then
        return 1
    fi
    local source_identity target_identity
    source_identity=$(device_identity "$source_device")
    target_identity=$(device_identity "$target_device")

    local warning_msg="This operation will COMPLETELY DESTROY ALL DATA on the target device!\n\nSource: $source_device ($((source_size / 1073741824)) GB)\nTarget: $target_device ($((target_size / 1073741824)) GB)\n\nThis action is IRREVERSIBLE!"
    if [ "$DRY_RUN" = true ]; then
        warning_msg="$warning_msg\n\n🧪 DRY RUN MODE: No actual changes will be made"
    fi

    if ! dialog --title "⚠️ CRITICAL WARNING ⚠️" \
        --yesno "$warning_msg\n\nAre you sure you want to continue?" 16 70; then
        return 1
    fi

    local confirm_text
    if [ "$DRY_RUN" = true ]; then
        confirm_text=$(dialog --clear --title "Final Confirmation (Dry Run)" \
            --inputbox "To proceed with this DRY RUN simulation, type exactly: SIMULATE" 10 70 \
            3>&1 1>&2 2>&3)

        if [ "$confirm_text" != "SIMULATE" ]; then
            dialog --title "Cancelled" --msgbox "Dry run cancelled - confirmation text did not match." 8 60
            return 1
        fi
    else
        confirm_text=$(dialog --clear --title "Final Confirmation" \
            --inputbox "To proceed with this DESTRUCTIVE operation, type exactly: DESTROY" 10 70 \
            3>&1 1>&2 2>&3)

        if [ "$confirm_text" != "DESTROY" ]; then
            dialog --title "Cancelled" --msgbox "Operation cancelled - confirmation text did not match." 8 60
            return 1
        fi
    fi

    clear

    if [ "$DRY_RUN" = true ]; then
        log "Starting DRY RUN simulation of physical to physical clone..."
    else
        log "Starting simple physical to physical clone..."
    fi
    log "This will copy the entire source device to the target device"

    # Unmount partitions safely
    safe_unmount_device_partitions "$source_device"
    safe_unmount_device_partitions "$target_device"
    if ! ensure_device_released "$target_device"; then
        return 1
    fi
    if ! ensure_source_quiet "$source_device"; then
        return 1
    fi
    # the names are the ones of the disks that were chosen, still
    if ! still_the_device "$source_device" "$source_identity" || ! still_the_device "$target_device" "$target_identity"; then
        return 1
    fi
    if ! wipe_beyond "$target_device" "$source_size"; then
        log "Error: the old signatures of $target_device could not be removed"
        return 1
    fi

    # Perform the clone
    log "Cloning $source_device to $target_device..."

    if [ "$DRY_RUN" = true ]; then
        log "🧪 DRY RUN - Would clone entire device:"
        if command -v pv &> /dev/null; then
            log "🧪 DRY RUN - Would run: pv -tpreb '$source_device' | dd of='$target_device' bs=4M iflag=fullblock conv=notrunc,fsync"
        else
            log "🧪 DRY RUN - Would run: dd if='$source_device' of='$target_device' bs=4M status=progress conv=notrunc,fsync"
        fi
        log "🧪 DRY RUN - Would run: sync"
        log "🧪 DRY RUN - Would run: partprobe '$target_device'"

        dialog --title "✅ Dry Run Complete" \
            --msgbox "DRY RUN simulation completed successfully!\n\nWould have cloned:\n$source_device → $target_device\n\nAll commands logged without execution." 12 70
        return 0
    else
        # A read error stops the copy (no conv=noerror: it would go on and leave holes), the
        # status is the one of both ends of the pipe, and the copy is read back and compared
        # before it is called a copy.
        # iflag=fullblock: from a pipe dd gets 64 KiB at a time, and the dd of Ubuntu 26.04 (uutils)
        # then writes 17 MiB/s, a hundredth of what the disks give.
        local copy_status=0
        if command -v pv &> /dev/null; then
            log "Using pv for progress monitoring..."
            pv -tpreb -s "$source_size" "$source_device" | dd of="$target_device" bs=4M iflag=fullblock conv=notrunc,fsync 2>/dev/null || copy_status=1
        else
            log "Using dd with progress..."
            dd if="$source_device" of="$target_device" bs=4M status=progress conv=notrunc,fsync || copy_status=1
        fi

        if [ $copy_status -eq 0 ]; then
            sync
            log "Reading the copy back and comparing it with the source..."
            if command -v pv &> /dev/null; then
                pv -tpreb -s "$source_size" "$source_device" | cmp -s -n "$source_size" - "$target_device" || copy_status=2
            else
                cmp -s -n "$source_size" "$source_device" "$target_device" || copy_status=2
            fi
        fi

        if [ $copy_status -eq 0 ]; then
            log "Verifying partition table on target device..."
            partprobe "$target_device" 2>/dev/null || true
            sleep 3
            # after the comparison: from here the first sectors are no longer the ones of the source
            local larger_note
            larger_note=$(larger_disk_note "$target_device" "$source_size")

            dialog --title "✅ Success" \
                --msgbox "Simple cloning completed successfully!\n\n$source_device → $target_device\n\nThe copy was read back and is equal to the source.$larger_note" 16 70
            return 0
        elif [ $copy_status -eq 2 ]; then
            log_with_level ERROR "The copy on $target_device is NOT equal to $source_device"
            dialog --title "❌ Error" --msgbox "The copy was written, but reading it back it is NOT equal to the source.\n\nDo not rely on $target_device: check the disk and its cable, then clone again." 11 70
            return 1
        else
            log_with_level ERROR "The copy of $source_device to $target_device stopped on an error"
            dialog --title "❌ Error" --msgbox "Error during cloning: the copy is NOT complete.\n\nIf the source disk has unreadable sectors, a tool made for that is needed (ddrescue)." 11 70
            return 1
        fi
    fi
}

clone_physical_to_physical_with_uuid() {
    log "=== Physical to Physical Cloning (UUID Preservation Mode) ==="

    local source_device=$(select_physical_device "SOURCE")
    if [ -z "$source_device" ] || [ ! -b "$source_device" ]; then
        return 1
    fi

    local source_size=$(blockdev --getsize64 "$source_device" 2>/dev/null)
    log "Source: $source_device"
    log "Source Size: $((source_size / 1073741824)) GB"

    # Show source disk details
    echo
    log "Source disk partition layout:"
    lsblk "$source_device" | tee -a "$LOGFILE"

    local target_device
    while true; do
        target_device=$(select_physical_device "DESTINATION" "$source_device")
        if [ -z "$target_device" ] || [ ! -b "$target_device" ]; then
            return 1
        fi

        if [ "$source_device" = "$target_device" ]; then
            dialog --title "Error" --msgbox "Source and target devices cannot be the same!" 8 60
            continue
        fi
        break
    done

    local target_size=$(blockdev --getsize64 "$target_device" 2>/dev/null)
    log "Target: $target_device"
    log "Target Size: $((target_size / 1073741824)) GB"

    # Show target disk details
    echo
    log "Target disk current layout:"
    lsblk "$target_device" | tee -a "$LOGFILE"

    # Safety checks
    if ! check_device_safety "$source_device"; then
        return 1
    fi

    if ! check_device_safety "$target_device"; then
        return 1
    fi
    if same_storage "$source_device" "$target_device"; then
        dialog --title "Error" --msgbox "$source_device and $target_device are the same disk, seen twice (same WWN).\n\nNothing was written." 9 70
        return 1
    fi
    if ! refuse_other_sectors "$source_device" "$target_device"; then
        return 1
    fi
    local source_identity target_identity
    source_identity=$(device_identity "$source_device")
    target_identity=$(device_identity "$target_device")

    # Get partitions info with UUIDs
    local source_partitions=()
    if ! get_partitions_info_with_uuids "$source_device" source_partitions; then
        dialog --title "Error" --msgbox "Failed to get partition information from source device!" 10 60
        return 1
    fi

    log "Found ${#source_partitions[@]} partitions on source disk"

    # The partition table is copied as it is when the target can hold it. When it cannot, the
    # partitions are laid out again, those with data made smaller (fit_disk.sh), or it is refused.
    local needed_sectors fitted=false fit_entry_line fit_sector
    FIT_PLAN=()
    if ! needed_sectors=$(sectors_needed_on_target "$source_device" "$target_size"); then
        log "$target_device is too small for the table as it is: $((target_size / 512)) sectors, $needed_sectors needed"
        if ! fit_plan "$source_device" "$target_device"; then
            log "Error: $FIT_WHY"
            dialog --title "It does not fit" --msgbox "$FIT_WHY\n\nNothing was written." 18 76
            return 1
        fi
        fitted=true
    fi
    fit_sector=$(blockdev --getss "$source_device" 2>/dev/null) || fit_sector=512
    local target_sizes=() part_info
    for part_info in "${source_partitions[@]}"; do
        IFS=',' read -r partition size _ <<< "$part_info"
        if [ "$fitted" = true ] && fit_entry_line=$(fit_entry "$(partition_number "$partition")"); then
            read -r _ size _ <<< "$fit_entry_line"; size=$((size * fit_sector))
        fi
        target_sizes+=("$size")
    done

    # Show operation plan
    local plan_text="PHYSICAL TO PHYSICAL CLONING WITH UUID PRESERVATION\n\n"
    plan_text+="Source: $source_device ($(numfmt --to=iec --suffix=B $source_size))\n"
    plan_text+="Target: $target_device ($(numfmt --to=iec --suffix=B $target_size))\n\n"

    if [ "$DRY_RUN" = true ]; then
        plan_text+="🧪 DRY RUN MODE: NO ACTUAL CHANGES WILL BE MADE\n\n"
    else
        plan_text+="⚠️  TARGET DEVICE WILL BE COMPLETELY WIPED! ⚠️\n\n"
    fi

    plan_text+="Partitions to clone:\n"

    for i in "${!source_partitions[@]}"; do
        IFS=',' read -r partition size fs_type is_efi fs_uuid part_uuid disk_uuid <<< "${source_partitions[$i]}"
        local target_size="${target_sizes[$i]}"

        plan_text+="• $(basename $partition): ${fs_type:-unknown} "
        plan_text+="($(numfmt --to=iec --suffix=B $size) → $(numfmt --to=iec --suffix=B $target_size))"
        if [[ "$is_efi" == "true" ]]; then
            plan_text+=" [EFI]"
        fi
        plan_text+="\n"
    done

    if [ "$fitted" = true ]; then
        plan_text+="\nThe target is SMALLER: the partitions are laid out again, and those with data (ext, NTFS) are made smaller, never below what they hold. $source_device is not touched.\n"
        if [[ " ${FIT_PLAN[*]} " == *" shrunk ntfs "* ]]; then plan_text+="Windows checks a volume that was made smaller at its first start.\n"; fi
    fi
    plan_text+="\n✓ All UUIDs will be preserved\n"
    plan_text+="✓ Filesystem integrity maintained\n"
    plan_text+="✓ Bootloader compatibility preserved"

    if ! dialog --title "⚠️ DESTRUCTIVE OPERATION CONFIRMATION ⚠️" \
        --yesno "$plan_text" 26 80; then
        return 1
    fi

    local confirm_text
    if [ "$DRY_RUN" = true ]; then
        confirm_text=$(dialog --clear --title "Final Safety Check (Dry Run)" \
            --inputbox "This is a DRY RUN simulation!\n\nTo confirm, type exactly: SIMULATE" 12 80 \
            3>&1 1>&2 2>&3)

        if [ "$confirm_text" != "SIMULATE" ]; then
            dialog --title "Cancelled" --msgbox "Dry run cancelled - safety check failed." 8 60
            return 1
        fi
    else
        confirm_text=$(dialog --clear --title "Final Safety Check" \
            --inputbox "This will DESTROY all data on $target_device!\n\nTo confirm, type exactly: CLONE" 12 80 \
            3>&1 1>&2 2>&3)

        if [ "$confirm_text" != "CLONE" ]; then
            dialog --title "Cancelled" --msgbox "Operation cancelled - safety check failed." 8 60
            return 1
        fi
    fi

    clear

    if [ "$DRY_RUN" = true ]; then
        log "Starting DRY RUN simulation of physical to physical clone with UUID preservation..."
    else
        log "Starting physical to physical clone with UUID preservation..."
    fi

    # Unmount partitions safely
    safe_unmount_device_partitions "$source_device"
    safe_unmount_device_partitions "$target_device"
    if ! ensure_device_released "$target_device"; then
        return 1
    fi
    if ! ensure_source_quiet "$source_device"; then
        return 1
    fi
    # the names are the ones of the disks that were chosen, still
    if ! still_the_device "$source_device" "$source_identity" || ! still_the_device "$target_device" "$target_identity"; then
        return 1
    fi
    if ! wipe_beyond "$target_device" "$source_size"; then
        log "Error: the old signatures of $target_device could not be removed"
        return 1
    fi

    # Create partitions with UUID preservation
    log "Step 1/2: Creating partition table and partitions..."
    if [ "$fitted" = true ]; then
        if ! fit_write_table "$source_device" "$target_device"; then
            log "Error: Failed to create partitions"
            dialog --title "❌ Error" --msgbox "Failed to create partition table!" 8 50
            return 1
        fi
    elif ! replicate_partition_table "$source_device" "$target_device"; then
        log "Error: Failed to create partitions"
        dialog --title "❌ Error" --msgbox "Failed to create partition table!" 8 50
        return 1
    fi

    # Clone partitions with UUID preservation
    log "Step 2/2: Cloning partitions with UUID preservation..."
    if ! clone_partitions_with_uuid_preservation "$source_device" "$target_device" source_partitions; then
        log "Error: a partition was not copied"
        dialog --title "❌ Error" --msgbox "A partition could not be copied: the target is NOT a usable copy.\n\nThe log has the details." 10 64
        return 1
    fi

    # Verification
    log "Verifying clone results..."
    if [ "$DRY_RUN" = false ]; then
        sync
        partprobe "$target_device" 2>/dev/null || true
        sleep 3
    fi

    # Show verification results
    local verify_text=""
    if [ "$DRY_RUN" = true ]; then
        verify_text="DRY RUN SIMULATION COMPLETED!\n\n"
    else
        verify_text="CLONING COMPLETED!\n\n"
    fi

    verify_text+="Source: $source_device\n"
    verify_text+="Target: $target_device\n\n"
    verify_text+="Partition verification:\n"

    local uuid_mismatches=0

    for i in "${!source_partitions[@]}"; do
        IFS=',' read -r source_partition size fs_type is_efi fs_uuid part_uuid disk_uuid <<< "${source_partitions[$i]}"
        local target_partition
        target_partition=$(partition_path "$target_device" "$(partition_number "$source_partition")")

        if [ "$DRY_RUN" = true ]; then
            verify_text+="• $(basename $target_partition): ${fs_type:-unknown} ✓ UUID would be preserved"
            if [[ "$is_efi" == "true" ]]; then
                verify_text+=" [EFI]"
            fi
            verify_text+="\n"
        elif [[ -b "$target_partition" ]]; then
            local new_fs_uuid=$(get_filesystem_uuid "$target_partition")
            local new_part_uuid=$(get_partition_uuid "$target_partition")

            verify_text+="• $(basename $target_partition): ${fs_type:-unknown}"
            [[ -z "$part_uuid" || "$part_uuid" == "$new_part_uuid" ]] || { verify_text+=" ⚠ PARTUUID changed"; uuid_mismatches=$((uuid_mismatches + 1)); }

            if [[ -n "$fs_uuid" && "$fs_uuid" == "$new_fs_uuid" ]]; then
                verify_text+=" ✓ UUID"
            elif [[ -n "$fs_uuid" ]]; then
                verify_text+=" ⚠ UUID changed"
                uuid_mismatches=$((uuid_mismatches + 1))
            else
                verify_text+=" - No UUID"
            fi

            if [[ "$is_efi" == "true" ]]; then
                verify_text+=" [EFI]"
            fi
            verify_text+="\n"
        else
            verify_text+="• Partition $((i+1)): ❌ Not found\n"
            uuid_mismatches=$((uuid_mismatches + 1))
        fi
    done

    # Check disk UUID
    if [ "$DRY_RUN" = true ]; then
        verify_text+="\n✓ Disk UUID would be preserved"
    else
        local new_disk_uuid=$(get_disk_uuid "$target_device")
        local source_disk_uuid=""
        if [[ ${#source_partitions[@]} -gt 0 ]]; then
            IFS=',' read -r partition size fs_type is_efi fs_uuid part_uuid disk_uuid <<< "${source_partitions[0]}"
            source_disk_uuid="$disk_uuid"
        fi

        if [[ -n "$source_disk_uuid" && "$source_disk_uuid" == "$new_disk_uuid" ]]; then
            verify_text+="\n✓ Disk UUID preserved"
        elif [[ -n "$source_disk_uuid" ]]; then
            verify_text+="\n⚠ Disk UUID changed"
            uuid_mismatches=$((uuid_mismatches + 1))
        fi
    fi

    if [ "$DRY_RUN" = true ]; then
        verify_text+="\n\n✅ All UUIDs would be successfully preserved!"
        verify_text+="\nSystem would boot normally after real cloning."
    elif [[ $uuid_mismatches -gt 0 ]]; then
        verify_text+="\n\n⚠ Some UUIDs could not be preserved."
        verify_text+="\nYou may need to update /etc/fstab"
        verify_text+="\nand bootloader configuration."
    else
        verify_text+="\n\n✅ All UUIDs successfully preserved!"
        verify_text+="\nSystem should boot normally."
    fi

    local title="✅ Cloning Complete"
    if [ "$DRY_RUN" = true ]; then
        title="✅ Dry Run Complete"
    fi

    # with many partitions the verdict, at the end, would be out of the box
    local box_height=$((${#source_partitions[@]} + 16))
    [ "$box_height" -gt 20 ] || box_height=20
    local screen_lines; screen_lines=$(tput lines 2>/dev/null) || screen_lines=24
    [ "$box_height" -lt "$screen_lines" ] || box_height=$((screen_lines - 1))
    dialog --title "$title" \
        --msgbox "$verify_text" "$box_height" 70

    if [ "$DRY_RUN" = true ]; then
        log "Physical to physical cloning DRY RUN simulation completed!"
    else
        log "Physical to physical cloning with UUID preservation completed!"
    fi
    return 0
}
