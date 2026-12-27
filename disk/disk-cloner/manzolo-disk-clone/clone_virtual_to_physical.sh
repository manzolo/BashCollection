clone_virtual_to_physical() {
    log "=== Virtual to Physical Cloning ==="

    local source_file=$(select_file "Select source virtual disk")

    if [ -z "$source_file" ] || [ ! -f "$source_file" ]; then
        dialog --title "Error" --msgbox "Invalid or no file selected!" 8 50
        return 1
    fi

    local file_info=$(get_virtual_disk_info "$source_file")
    if [ -z "$file_info" ]; then
        dialog --title "Error" --msgbox "Unable to read disk file!\n\nFile might be corrupted." 10 60
        return 1
    fi

    local format=$(echo "$file_info" | grep "file format:" | cut -d: -f2 | tr -d ' ')
    local virt_size=$(echo "$file_info" | grep "virtual size:" | grep -o '[0-9]*' | tail -1)

    local wrong
    if wrong=$(not_an_image "$source_file" "$format"); then
        log "Error: $source_file is not an image of a disk: $wrong"
        dialog --title "Error" --msgbox "This is not an image of a disk:\n\n$source_file\n\n$wrong" 12 70
        return 1
    fi

    local image_state
    image_state=$(stat -c '%d %i %s %y' "$source_file") || return 1
    log "Source: $source_file"
    log "Format: $format"
    log "Size: $((virt_size / 1073741824)) GB"

    local dest_device=$(select_physical_device "DESTINATION")
    if [ -z "$dest_device" ] || [ ! -b "$dest_device" ]; then
        return 1
    fi

    if ! check_device_safety "$dest_device"; then
        return 1
    fi

    if ! refuse_if_on_device "$source_file" "$dest_device"; then
        return 1
    fi
    local dest_identity
    dest_identity=$(device_identity "$dest_device")

    local dest_size=$(blockdev --getsize64 "$dest_device" 2>/dev/null)

    # a disk smaller than the one of the image: only if the partitions end before it does
    local head="" fit="" table_kind="" first_byte="" copy_bytes="$virt_size" smaller=""
    if [ "$dest_size" -lt "$virt_size" ]; then
        head=$(mktemp "${TMPDIR:-/tmp}/manzolo_clone_head_XXXXXX") || return 1
        P2V_TEMP_IMAGE="$head"    # removed on every way out (p2v_release)
        if [ "$(blockdev --getss "$dest_device" 2>/dev/null)" != 512 ]; then
            fit="$dest_device has not sectors of 512 bytes."
        elif ! image_head "$source_file" "$format" "$virt_size" "$head"; then
            fit="The beginning of the image cannot be read."
        elif fit=$(image_fits "$source_file" "$format" "$virt_size" "$head" "$dest_size"); then
            read -r table_kind first_byte copy_bytes <<< "$fit"; fit=""
        fi
        if [ -n "$fit" ]; then
            log "Error: $dest_device is too small for $source_file: $fit"
            dialog --title "Error" \
                --msgbox "Destination device is too small!\n\nImage of a disk of $(p2v_as_shown "$virt_size"), destination $(p2v_as_shown "$dest_size").\n\n$fit" 15 70
            return 1
        fi
        log "$dest_device is smaller than the disk of the image, but the partitions end at byte $copy_bytes: they fit"
        smaller="\n\nThe disk is smaller ($(p2v_as_shown "$dest_size") for $(p2v_as_shown "$virt_size")), but the partitions fit: they end at $(p2v_as_shown "$copy_bytes"). What the image has after them, in no partition, is left out."
    fi

    local warning_msg="WARNING: This operation will DESTROY ALL DATA on $dest_device!\n\nSource: $source_file\nDestination: $dest_device$smaller"
    if [ "$DRY_RUN" = true ]; then
        warning_msg="$warning_msg\n\n🧪 DRY RUN: No actual changes will be made"
    fi

    if ! dialog --title "⚠️ CONFIRM CLONING ⚠️" \
        --yesno "$warning_msg\n\nAre you SURE you want to continue?" 19 74; then
        return 1
    fi

    clear

    safe_unmount_device_partitions "$dest_device"
    if ! ensure_device_released "$dest_device" || ! still_the_device "$dest_device" "$dest_identity"; then
        return 1
    fi
    if ! wipe_beyond "$dest_device" "$copy_bytes"; then
        log "Error: the old signatures of $dest_device could not be removed"
        return 1
    fi

    log "Cloning in progress..."

    if [ "$DRY_RUN" = true ]; then
        log "🧪 DRY RUN - Would run: qemu-img convert -p -f $format -O raw '$source_file' '$dest_device'"
        [ -z "$smaller" ] || log "🧪 DRY RUN - Only the first $copy_bytes bytes, then the table for the size of $dest_device"
        log "✅ DRY RUN - Virtual to physical cloning simulation completed!"
        dialog --title "✅ Dry Run Success" \
            --msgbox "DRY RUN simulation completed successfully!\n\nWould have cloned:\n$source_file → $dest_device" 10 60
        return 0
    else
        local clone_status=0
        if [ -n "$smaller" ]; then
            write_on_smaller "$source_file" "$format" "$dest_device" "$head" "$table_kind" "$first_byte" "$copy_bytes" || clone_status=$?
        else
            run_log qemu-img convert -p -f "$format" -O raw "$source_file" "$dest_device" || clone_status=1
        fi
        if [ $clone_status -eq 0 ] && [ -z "$smaller" ]; then
            drop_cache "$dest_device" || clone_status=2
            log "Reading the disk back and comparing it with the image..."
            # as many bytes as the image has: what the disk had after them does not count.
            # In the options of qemu-img a comma in a name is written twice.
            run_log qemu-img compare --image-opts \
                "driver=$format,file.driver=file,file.filename=${source_file//,/,,}" \
                "driver=raw,size=$virt_size,file.driver=host_device,file.filename=$dest_device" || clone_status=2
        fi

        # another program that writes in the image meanwhile: what is on the disk is of no moment of it
        if [ $clone_status -eq 0 ] && [ "$(stat -c '%d %i %s %y' "$source_file" 2>/dev/null)" != "$image_state" ]; then
            log "Error: $source_file changed while it was copied"
            clone_status=2
        fi

        if [ $clone_status -eq 2 ]; then
            log_with_level ERROR "$dest_device is NOT equal to $source_file"
            dialog --title "❌ Error" --msgbox "The image was written, but reading the disk back it is NOT equal to it, or the image changed meanwhile (is it in use by a virtual machine?).\n\nDo not rely on $dest_device: see the log, check the disk and its cable, then clone again." 13 70
            return 1
        elif [ $clone_status -eq 0 ]; then
            local larger_note=""
            [ -n "$smaller" ] || larger_note=$(larger_disk_note "$dest_device" "$virt_size")
            partprobe "$dest_device" 2>/dev/null || true
            dialog --title "✅ Success" \
                --msgbox "Cloning completed successfully!\n\n$source_file → $dest_device$larger_note" 15 70
            return 0
        else
            dialog --title "❌ Error" --msgbox "Error during cloning!" 8 50
            return 1
        fi
    fi
}
