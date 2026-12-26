clone_physical_to_virtual() {
    log "=== Physical to Virtual Cloning ==="

    local source_device=$(select_physical_device "SOURCE")
    if [ -z "$source_device" ] || [ ! -b "$source_device" ]; then
        return 1
    fi

    local device_size=$(blockdev --getsize64 "$source_device")

    log "Source: $source_device"
    log "Physical Size: $((device_size / 1073741824)) GB"

    local optimized_size=$(analyze_device_usage "$source_device")
    local optimized_gb=$(echo "scale=2; $optimized_size / 1073741824" | bc)
    local device_gb=$((device_size / 1073741824))

    local clone_mode
    clone_mode=$(dialog --clear --title "Cloning Mode" \
        --menu "Choose cloning mode:\n\nPhysical size: ${device_gb}GB\nOptimized size: ${optimized_gb}GB (only used space + overhead)" 15 70 2 \
        "optimized" "🚀 Smart Mode - Create optimized image (~${optimized_gb}GB)" \
        "full" "📼 Full Mode - Clone entire disk (${device_gb}GB)" \
        3>&1 1>&2 2>&3)

    if [ -z "$clone_mode" ]; then
        return 1
    fi

    local dest_dir=$(select_directory "Select destination directory")

    if [ -z "$dest_dir" ]; then
        dialog --title "Error" --msgbox "Invalid or no directory selected!" 8 50
        return 1
    fi

    if ! refuse_if_on_device "$dest_dir" "$source_device"; then
        return 1
    fi

    local filename
    filename=$(dialog --clear --title "File Name" \
        --inputbox "Name of the new virtual disk:" 10 60 \
        "clone_$(date +%Y%m%d_%H%M%S).qcow2" \
        3>&1 1>&2 2>&3)

    if [ -z "$filename" ]; then
        return 1
    fi

    if [[ "$filename" == */* ]]; then
        dialog --title "Error" --msgbox "Only the name: the folder was chosen before." 8 55
        return 1
    fi

    local dest_file="$dest_dir/$filename"
    if [ -e "$dest_file" ] && [ "$DRY_RUN" = false ]; then
        dialog --title "Error" --msgbox "File already exists!" 8 50
        return 1
    fi

    local format
    format=$(dialog --clear --title "Disk Format" \
        --menu "Select format:" 12 60 5 \
        "qcow2" "QCOW2 - Best compression & features" \
        "vmdk" "VMDK - VMware (dynamic)" \
        "vdi" "VDI - VirtualBox (dynamic)" \
        "raw" "RAW - No compression (sparse file)" \
        "vpc" "VHD - Hyper-V" \
        3>&1 1>&2 2>&3)

    if [ -z "$format" ]; then
        return 1
    fi

    local size_info=""
    if [ "$clone_mode" = "optimized" ]; then
        size_info="Optimized size: ~${optimized_gb}GB (smart copy)"
    else
        size_info="Full size: ${device_gb}GB"
    fi

    local confirm_msg="Clone the device?\n\nSource: $source_device\nDestination: $dest_file\nFormat: $format\n$size_info\n\nMode: $clone_mode"
    if [ "$DRY_RUN" = true ]; then
        confirm_msg="$confirm_msg\n\n🧪 DRY RUN: No actual file will be created"
    fi

    if ! dialog --title "Confirm Cloning" \
        --yesno "$confirm_msg" 16 70; then
        return 1
    fi

    clear

    local clone_status=0
    if [ "$clone_mode" = "optimized" ]; then
        if [ "$DRY_RUN" = true ]; then
            log "=== DRY RUN - OPTIMIZED CLONING MODE ==="
        else
            log "=== OPTIMIZED CLONING MODE ==="
        fi
        log "Creating space-efficient image with proper partition handling..."

        clone_physical_to_virtual_optimized "$source_device" "$dest_file" "$format" || clone_status=1
    else
        if [ "$DRY_RUN" = true ]; then
            log "=== DRY RUN - FULL CLONING MODE ==="
        else
            log "=== FULL CLONING MODE ==="
        fi
        log "Cloning entire device..."

        if [ "$DRY_RUN" = true ]; then
            if [ "$format" = "qcow2" ]; then
                log "🧪 DRY RUN - Would run: qemu-img convert -p -c -O qcow2 '$source_device' '$dest_file'"
            else
                log "🧪 DRY RUN - Would run: qemu-img convert -p -O '$format' '$source_device' '$dest_file'"
            fi
            log "✅ DRY RUN - Full cloning simulation completed!"
            dialog --title "✅ Dry Run Success" \
                --msgbox "DRY RUN simulation completed successfully!\n\nWould have cloned:\n$source_device → $dest_file\n\nFormat: $format" 12 70
            return 0
        else
            safe_unmount_device_partitions "$source_device"
            if ! ensure_source_quiet "$source_device"; then
                return 1
            fi
            local compress=()
            [ "$format" != "qcow2" ] || compress=(-c)
            P2V_OUTPUT="$dest_file"
            run_log qemu-img convert -p "${compress[@]}" -f raw -O "$format" "$source_device" "$dest_file" || clone_status=1
            if [ $clone_status -eq 0 ] && [ "$format" = "qcow2" ]; then
                run_log qemu-img check "$dest_file" || clone_status=1
            fi
        fi
    fi

    if [ $clone_status -eq 0 ]; then
        if [ "$DRY_RUN" = false ]; then
            sync
            P2V_OUTPUT=""    # whole: no longer something to remove
            give_to_user "$dest_file"
            local final_size=$(stat -c%s "$dest_file" 2>/dev/null || echo 0)
            dialog --title "✅ Success" \
                --msgbox "Cloning completed successfully!\n\n$source_device → $dest_file\n\nFile size: $((final_size / 1073741824)) GB" 12 70
        fi
        return 0
    else
        if [ "$DRY_RUN" = false ]; then
            dialog --title "❌ Error" \
                --msgbox "Error during cloning!" 8 50
            p2v_release
        fi
        return 1
    fi
}

# The image being built, its loop device and the image being written: they are let go of when the
# operation ends or is interrupted (run_operation, in the same subshell that sets them)
P2V_TEMP_IMAGE=""
P2V_LOOP=""
P2V_OUTPUT=""

p2v_release() {
    [ -z "$P2V_LOOP" ] || losetup -d "$P2V_LOOP" 2>/dev/null || true
    [ -z "$P2V_TEMP_IMAGE" ] || rm -f "$P2V_TEMP_IMAGE"
    [ -z "$P2V_OUTPUT" ] || rm -f "$P2V_OUTPUT"
    P2V_LOOP="" P2V_TEMP_IMAGE="" P2V_OUTPUT=""
}

# An image of a disk has the private files of everybody on it: it is made readable by its owner
# only (umask of run_operation), and its owner is who asked for it with sudo.
give_to_user() {
    if [[ "${SUDO_UID:-}" =~ ^[0-9]+$ && "${SUDO_GID:-}" =~ ^[0-9]+$ ]]; then
        chown "$SUDO_UID:$SUDO_GID" "$1" 2>/dev/null || true
    fi
}

# The partitions of a disk that hold data, in the order they are on it: "PATH FIRST_BYTE BYTES".
# The extended partition of an MBR is not one of them (to the kernel it is 1 KiB long): it only
# holds the links to the logical ones, which are copied with what is between the partitions.
p2v_data_partitions() {
    lsblk -bnrpo NAME,START,SIZE,TYPE "$1" | sort -k2,2n | while read -r name start size type; do
        [ "$type" = part ] && [ "$size" -gt 1024 ] && echo "$name $((start * 512)) $size"
    done
}

# Smart mode: an image as large as the disk in which only what is used takes space.
# Every partition is copied with the tool of its filesystem (only the used blocks) or byte by
# byte, skipping the zeros; what is outside the partitions (boot code, partition table, the space
# where GRUB lives, the links to the logical partitions) is copied as it is. The source is only
# read. One piece that cannot be copied and there is no image: never a clone with a hole in it.
clone_physical_to_virtual_optimized() {
    local source_device="$1" dest_file="$2" dest_format="$3"

    log "Starting optimized cloning: $source_device -> $dest_file ($dest_format)"
    if ! validate_device_safety "$source_device" "read"; then
        return 1
    fi
    safe_unmount_device_partitions "$source_device"
    if ! ensure_source_quiet "$source_device"; then
        return 1
    fi

    local device_size
    device_size=$(blockdev --getsize64 "$source_device") || return 1
    log "Device size: $device_size bytes, partition table: $(get_partition_table_type "$source_device")"

    local -a partitions=()
    mapfile -t partitions < <(p2v_data_partitions "$source_device")

    if [ "$DRY_RUN" = true ]; then
        log "🧪 DRY RUN - Would build ${dest_file}.partial.raw ($device_size bytes, sparse) and copy:"
        local line
        for line in "${partitions[@]}"; do
            log "🧪 DRY RUN -   partition ${line%% *} ($(get_filesystem_type "${line%% *}"))"
        done
        log "🧪 DRY RUN - Would convert it to $dest_format: $dest_file"
        return 0
    fi

    # beside the destination, where the space for an image is: /tmp is often memory
    P2V_TEMP_IMAGE="${dest_file}.partial.raw"
    if [ -e "$P2V_TEMP_IMAGE" ]; then
        log_with_level ERROR "$P2V_TEMP_IMAGE is already there (an interrupted clone?): remove it and try again"
        P2V_TEMP_IMAGE=""
        return 1
    fi
    if ! truncate -s "$device_size" "$P2V_TEMP_IMAGE"; then
        log_with_level ERROR "Cannot create $P2V_TEMP_IMAGE"
        p2v_release; return 1
    fi
    chmod 600 "$P2V_TEMP_IMAGE"
    if ! P2V_LOOP=$(losetup -P --find --show "$P2V_TEMP_IMAGE"); then
        log_with_level ERROR "Cannot attach $P2V_TEMP_IMAGE to a loop device"
        P2V_LOOP=""; p2v_release; return 1
    fi
    log "Building the image on $P2V_LOOP"

    # 1. everything that is outside the partitions
    local cursor=0 line name first bytes
    for line in "${partitions[@]}" "end $device_size 0"; do
        read -r name first bytes <<< "$line"
        if [ "$first" -gt "$cursor" ]; then
            log "Copying what is outside the partitions: bytes $cursor to $first"
            if ! copy_range "$source_device" "$P2V_LOOP" "$cursor" "$((first - cursor))" sparse; then
                p2v_release; return 1
            fi
        fi
        [ "$((first + bytes))" -gt "$cursor" ] && cursor=$((first + bytes))
    done

    # 2. the partitions, now that the image has the table
    partprobe "$P2V_LOOP" 2>/dev/null || true
    udevadm settle 2>/dev/null || sleep 2
    local target fs_type count status
    for line in "${partitions[@]}"; do
        read -r name first bytes <<< "$line"
        target=$(partition_path "$P2V_LOOP" "$(partition_number "$name")")
        count=0
        while [ ! -b "$target" ] && [ $count -lt 10 ]; do
            sleep 1; count=$((count + 1)); partprobe "$P2V_LOOP" 2>/dev/null || true
        done
        if [ ! -b "$target" ] || [ "$(blockdev --getsize64 "$target")" != "$bytes" ]; then
            log_with_level ERROR "The image has no partition like $name ($bytes bytes) at $target"
            p2v_release; return 1
        fi
        fs_type=$(get_filesystem_type "$name")
        log "Cloning $name -> $target (${fs_type:-no known filesystem}, $bytes bytes)"
        status=0
        case "$fs_type" in
            ext2|ext3|ext4) clone_ext_filesystem "$name" "$target" "$fs_type" || status=1 ;;
            ntfs)           clone_ntfs_filesystem "$name" "$target" || status=1 ;;
            swap)           create_swap_partition "$name" "$target" true || status=1 ;;
            *)              copy_partition_exact "$name" "$target" "$bytes" sparse || status=1 ;;
        esac
        if [ $status -ne 0 ]; then
            log_with_level ERROR "$name could not be copied: no image is made"
            p2v_release; return 1
        fi
        if [ "$(get_filesystem_type "$target")" != "$fs_type" ]; then
            log_with_level ERROR "$target does not hold a $fs_type filesystem as $name does: no image is made"
            p2v_release; return 1
        fi
    done

    sync
    losetup -d "$P2V_LOOP" 2>/dev/null || true; P2V_LOOP=""

    # 3. to the format that was asked for
    log "Converting to $dest_format format..."
    local convert_opts=()
    case "$dest_format" in
        qcow2) convert_opts=(-c -o cluster_size=65536) ;;
        vmdk)  convert_opts=(-o adapter_type=lsilogic) ;;
        vdi)   convert_opts=(-o static=off) ;;
    esac
    P2V_OUTPUT="$dest_file"
    if ! run_log qemu-img convert -p "${convert_opts[@]}" -f raw -O "$dest_format" "$P2V_TEMP_IMAGE" "$dest_file"; then
        log_with_level ERROR "Conversion failed"
        p2v_release; return 1
    fi

    log "Verifying cloned image..."
    qemu-img info "$dest_file" | tee -a "$LOGFILE"
    if [ "$dest_format" = "qcow2" ] && ! run_log qemu-img check "$dest_file"; then
        log_with_level ERROR "The image does not pass qemu-img check"
        p2v_release; return 1
    fi
    P2V_OUTPUT=""; p2v_release    # the image is whole and stays; the raw one it was made from goes
    log "✅ Cloning completed: $device_size bytes of disk in $(stat -c%s "$dest_file") bytes of image"
    return 0
}
