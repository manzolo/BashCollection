# copy_range SOURCE TARGET OFFSET BYTES [sparse]: the bytes from OFFSET, to the same place of the
# target, to the last one (a count in whole megabytes left the tail out), written through to the
# disk, then read back and compared. A read error stops the copy: a clone with holes is not
# announced as a clone. "sparse" does not write the blocks of zeros: only for a target that is
# known to be all zeros (a new image).
copy_range() {
    local source="$1" target="$2" offset="$3" bytes="$4" conv="notrunc,fsync"
    [ "${5:-}" = sparse ] && conv="notrunc,sparse,fsync"
    [ "$bytes" -gt 0 ] || return 0
    if [ "$DRY_RUN" = true ]; then
        log "🧪 DRY RUN - Would copy $bytes bytes from byte $offset: $source -> $target"
        return 0
    fi
    if ! dd if="$source" of="$target" bs=4M skip="$offset" seek="$offset" count="$bytes" \
            iflag=skip_bytes,count_bytes,fullblock oflag=seek_bytes conv="$conv" status=progress; then
        log "Error: the copy of $source to $target failed (from byte $offset, $bytes bytes)"
        return 1
    fi
    if ! cmp -s -n "$bytes" -i "$offset" "$source" "$target"; then
        log "Error: $target is not equal to $source after the copy (from byte $offset, $bytes bytes)"
        return 1
    fi
    log "Copied and compared: $bytes bytes from byte $offset"
}

# copy_partition_exact SOURCE TARGET BYTES [sparse]: a whole partition (see copy_range)
copy_partition_exact() {
    if [[ ! "$3" =~ ^[0-9]+$ || "$3" -eq 0 ]]; then
        log "Error: the size of $1 is not known: not copied"
        return 1
    fi
    copy_range "$1" "$2" 0 "$3" "${4:-}"
}

clone_partitions_with_uuid_preservation() {
    local source_disk="$1"
    local target_disk="$2"
    local -n source_parts_ref=$3

    for i in "${!source_parts_ref[@]}"; do
        IFS=',' read -r source_partition size fs_type is_efi fs_uuid part_uuid disk_uuid <<< "${source_parts_ref[$i]}"
        local target_partition
        target_partition=$(partition_path "$target_disk" "$(partition_number "$source_partition")")

        log "Cloning $source_partition to $target_partition with UUID preservation"
        log "Filesystem type: ${fs_type:-unknown}, EFI: $is_efi"
        log "FS UUID: ${fs_uuid:-none}"

        if [[ ! -b "$source_partition" ]] || ([[ ! -b "$target_partition" ]] && [ "$DRY_RUN" = false ]); then
            log "Error: Source or target partition does not exist"
            return 1
        fi

        local source_size=$(blockdev --getsize64 "$source_partition" 2>/dev/null || echo "0")
        local target_size
        if [ "$DRY_RUN" = true ]; then
            target_size=$source_size  # Assume same size for dry run
        else
            target_size=$(blockdev --getsize64 "$target_partition" 2>/dev/null || echo "0")
        fi

        if [[ ! "$source_size" =~ ^[0-9]+$ || "$source_size" -eq 0 ]]; then
            log "Error: cannot read the size of $source_partition"
            return 1
        fi

        log "Source size: $(numfmt --to=iec --suffix=B $source_size)"
        log "Target size: $(numfmt --to=iec --suffix=B $target_size)"

        # A filesystem copied into a smaller partition is a broken one, whatever the tool says:
        # this mode does not shrink, so the target is at least as large or nothing is copied.
        if [[ "$DRY_RUN" = false && $target_size -lt $source_size ]]; then
            log "Error: $target_partition ($target_size bytes) is smaller than $source_partition ($source_size bytes): not cloned"
            return 1
        fi

        case "$fs_type" in
            "ext2"|"ext3"|"ext4")
                log "Using e2image for ext filesystem"
                # The source is only read: it is the copy that gets checked, after.
                if [ "$DRY_RUN" = true ]; then
                    log "🧪 DRY RUN - Would run: e2image -ra -p '$source_partition' '$target_partition'"
                    log "🧪 DRY RUN - Would check the copy with: e2fsck -fy '$target_partition'"
                else
                    e2image -ra -p "$source_partition" "$target_partition" 2>/dev/null \
                        || { log "Error: the copy of $source_partition to $target_partition failed"; return 1; }
                    # e2fsck answers 1 when it found something and fixed it (a journal to replay):
                    # that is not a failure. From 4 up the copy is not a sound filesystem.
                    local fsck_status=0
                    e2fsck -fy "$target_partition" >/dev/null 2>&1 || fsck_status=$?
                    if [ "$fsck_status" -gt 1 ]; then
                        log "Error: the copy on $target_partition is not a sound filesystem (e2fsck status $fsck_status)"
                        return 1
                    fi
                    if [[ $target_size -gt $source_size ]]; then
                        resize2fs "$target_partition" 2>/dev/null || true
                    fi
                fi
                ;;
            "ntfs")
                if command -v ntfsclone >/dev/null 2>&1; then
                    log "Using ntfsclone for NTFS filesystem"
                    if [ "$DRY_RUN" = true ]; then
                        log "🧪 DRY RUN - Would run: ntfsclone -f --overwrite '$target_partition' '$source_partition'"
                    else
                        ntfsclone -f --overwrite "$target_partition" "$source_partition" 2>/dev/null \
                            || { log "Error: the copy of $source_partition to $target_partition failed"; return 1; }
                        if [[ $target_size -gt $source_size ]]; then
                            ntfsresize -f "$target_partition" 2>/dev/null || true
                        fi
                    fi
                else
                    log "ntfsclone not available: copying the partition as it is"
                    copy_partition_exact "$source_partition" "$target_partition" "$source_size" || return 1
                fi
                ;;
            "crypto_LUKS")
                log "Copying the LUKS container as it is"
                copy_partition_exact "$source_partition" "$target_partition" "$source_size" || return 1
                if [ "$DRY_RUN" = true ]; then
                    log "🧪 DRY RUN - Would verify LUKS header with: cryptsetup luksDump '$target_partition'"
                elif ! command -v cryptsetup >/dev/null 2>&1; then
                    log "Warning: cryptsetup not available - cannot verify LUKS integrity"
                elif cryptsetup luksDump "$target_partition" >/dev/null 2>&1; then
                    log "LUKS header verified successfully"
                else
                    log "Error: LUKS header verification failed - partition may be corrupted"
                    return 1
                fi
                ;;
            "swap")
                # nothing to copy in a swap area: a new one, with the UUID and the label of the old
                local swap_label swap_args=()
                swap_label=$(blkid -s LABEL -o value "$source_partition" 2>/dev/null || true)
                [[ -n "$fs_uuid" ]] && swap_args+=(-U "$fs_uuid")
                [[ -n "$swap_label" ]] && swap_args+=(-L "$swap_label")
                log "Creating new swap area (UUID: ${fs_uuid:-new}, label: ${swap_label:-none})"
                if [ "$DRY_RUN" = true ]; then
                    log "🧪 DRY RUN - Would run: mkswap ${swap_args[*]} '$target_partition'"
                else
                    mkswap "${swap_args[@]}" "$target_partition" >/dev/null 2>&1 \
                        || { log "Error: mkswap failed on $target_partition"; return 1; }
                fi
                ;;
            *)
                # FAT, XFS, btrfs, LVM, a BIOS boot partition, anything unknown: every byte
                log "Copying ${fs_type:-a partition without a known filesystem} as it is"
                copy_partition_exact "$source_partition" "$target_partition" "$source_size" || return 1
                ;;
        esac

        log "Successfully cloned $source_partition to $target_partition"

        if [ "$DRY_RUN" = true ]; then
            log "🧪 DRY RUN - Would verify UUID preservation"
        else
            local new_fs_uuid=$(get_filesystem_uuid "$target_partition")
            if [[ -n "$new_fs_uuid" && "$new_fs_uuid" == "$fs_uuid" ]]; then
                log "UUID correctly preserved: $new_fs_uuid"
            elif [[ -n "$fs_uuid" ]]; then
                # the system on the clone looks for its filesystems by UUID: without, it does not start
                log "Error: the UUID of $target_partition is '${new_fs_uuid:-none}', the one of $source_partition is '$fs_uuid'"
                return 1
            fi
        fi
    done
}
