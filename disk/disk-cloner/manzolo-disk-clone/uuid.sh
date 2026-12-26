get_filesystem_uuid() {
    local partition="$1"
    blkid -s UUID -o value "$partition" 2>/dev/null || echo ""
}

get_partition_uuid() {
    local partition="$1"
    blkid -s PARTUUID -o value "$partition" 2>/dev/null || echo ""
}

get_disk_uuid() {
    local device="$1"
    blkid -s PTUUID -o value "$device" 2>/dev/null || echo ""
}

get_partitions_info_with_uuids() {
    local disk="$1"
    local -n partitions_ref=$2

    partitions_ref=()

    local disk_base=$(basename "$disk")
    local disk_uuid=$(get_disk_uuid "$disk")
    log "Source disk UUID: ${disk_uuid:-none}"

    local partitions_list
    # by type, not by name: the partitions of nvme0n1 are nvme0n1p1, those of sda are sda1
    partitions_list=$(lsblk -ln -o NAME,TYPE "$disk" | awk '$2 == "part" { print $1 }')

    if [[ -z "$partitions_list" ]]; then
        log "Warning: No partitions found on $disk"
        return 1
    fi

    while IFS= read -r partition_name; do
        local partition_path="/dev/$partition_name"
        # its links to the logical partitions were written with the table, for the target
        is_extended_partition "$partition_path" && continue

        if [[ ! -b "$partition_path" ]]; then
            log "Error: partition $partition_path does not exist"
            return 1
        fi

        # a partition that is there and cannot be measured is an error, not one to leave out: the
        # clone would be announced as complete without it
        local size
        size=$(blockdev --getsize64 "$partition_path" 2>/dev/null) || size=0
        if [[ ! "$size" =~ ^[0-9]+$ || "$size" -eq 0 ]]; then
            log "Error: cannot read the size of $partition_path"
            return 1
        fi
        local fs_type=$(get_filesystem_type "$partition_path")
        local fs_uuid=$(get_filesystem_uuid "$partition_path")
        local part_uuid=$(get_partition_uuid "$partition_path")
        local is_efi=false

        if is_efi_partition "$partition_path"; then
            is_efi=true
        fi

        partitions_ref+=("$partition_path,$size,$fs_type,$is_efi,$fs_uuid,$part_uuid,$disk_uuid")
        log "Found partition: $partition_path ($(numfmt --to=iec --suffix=B $size), $fs_type, EFI: $is_efi)"
        log "  FS UUID: ${fs_uuid:-none}, Part UUID: ${part_uuid:-none}"
    done <<< "$partitions_list"

    if [[ ${#partitions_ref[@]} -eq 0 ]]; then
        log "Error: No valid partitions found on $disk"
        return 1
    fi

    return 0
}
