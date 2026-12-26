#!/bin/bash

# ═══════════════════════════════════════════════════════════════════
# Enhanced Filesystem Detection and Handling
# Now with ZFS and Btrfs support
# ═══════════════════════════════════════════════════════════════════

get_filesystem_type() {
    local partition="$1"
    # -d: of the partition itself, not also of what is open on it (LUKS, LVM), one per line
    lsblk -dno FSTYPE "$partition" 2>/dev/null
}

get_filesystem_used_space() {
    local partition="$1"
    local fs_type=$(get_filesystem_type "$partition")

    # Standard filesystem handling
    local temp_mount

    if [ "$DRY_RUN" = true ]; then
        log "🧪 DRY RUN - Would mount $partition to check used space"
        local part_size=$(blockdev --getsize64 "$partition" 2>/dev/null)
        echo $((part_size / 2))  # Assume 50% usage for dry run
        return
    fi

    # Only looked at: a plain "ro" still replays the journal, that is writes on the source
    local options=ro
    case "$fs_type" in
        ext3|ext4) options=ro,noload ;;
        xfs)       options=ro,norecovery,nouuid ;;
        btrfs)     options=ro,rescue=nologreplay ;;
        zfs_member) options="" ;;    # a pool is not a filesystem to mount: its whole size counts
    esac
    temp_mount=$(mktemp -d "${TMPDIR:-/tmp}/manzolo_clone_check_XXXXXX") || return 1

    if [ -n "$options" ] && mount -o "$options" "$partition" "$temp_mount" 2>/dev/null; then
        local used=$(df -B1 "$temp_mount" | tail -1 | awk '{print $3}')
        umount "$temp_mount" 2>/dev/null
        echo "$used"
    else
        blockdev --getsize64 "$partition" 2>/dev/null
    fi
    rmdir "$temp_mount" 2>/dev/null
    return 0
}

# Check if filesystem is supported for optimization
is_filesystem_supported() {
    local partition="$1"
    local fs_type=$(lsblk -no FSTYPE "$partition" 2>/dev/null)

    case "$fs_type" in
        ext2|ext3|ext4|ntfs|fat32|fat16|vfat|btrfs|xfs|zfs_member)
            echo "yes"
            ;;
        *)
            echo "no"
            ;;
    esac
}

# Every function below answers with the status of the copy: a partition that could not be
# copied whole is an error for who called, never a "done".

# Clone ext filesystem with optimization. The source is only read; the copy is checked after.
clone_ext_filesystem() {
    local source="$1" target="$2" fs_type="$3"

    log "  Cloning $fs_type filesystem with e2image"
    if [ "$DRY_RUN" = true ]; then
        log "  🧪 DRY RUN - Would run: e2image -ra -p '$source' '$target'"
        log "  🧪 DRY RUN - Would check the copy with: e2fsck -fy '$target'"
        return 0
    fi

    if ! e2image -ra -p "$source" "$target" 2>/dev/null; then
        log "    ⚠ e2image failed, copying the partition as it is"
        clone_generic_partition "$source" "$target" || return 1
    fi
    # 1 = something was fixed (a journal to replay); from 4 up the copy is not sound
    local fsck_status=0
    e2fsck -fy "$target" >/dev/null 2>&1 || fsck_status=$?
    if [ "$fsck_status" -gt 1 ]; then
        log "    ❌ The copy on $target is not a sound filesystem (e2fsck status $fsck_status)"
        return 1
    fi
    log "    ✓ $fs_type cloned successfully"

    if [ "$(blockdev --getsize64 "$target")" -gt "$(blockdev --getsize64 "$source")" ]; then
        log "    Resizing filesystem to use full partition..."
        resize2fs "$target" 2>/dev/null || true
    fi
    return 0
}

# Clone NTFS filesystem with optimization
clone_ntfs_filesystem() {
    local source="$1" target="$2"

    log "  Cloning NTFS filesystem"
    if command -v ntfsclone &>/dev/null; then
        log "    Using ntfsclone for optimized copy"
        if [ "$DRY_RUN" = true ]; then
            log "  🧪 DRY RUN - Would run: ntfsclone -f --overwrite '$target' '$source'"
            return 0
        fi
        if ntfsclone -f --overwrite "$target" "$source" 2>/dev/null; then
            log "    ✓ NTFS cloned successfully (UUID preserved)"
            if [ "$(blockdev --getsize64 "$target")" -gt "$(blockdev --getsize64 "$source")" ] && command -v ntfsresize &>/dev/null; then
                log "    Resizing NTFS filesystem..."
                ntfsresize -f "$target" 2>/dev/null || true
            fi
            return 0
        fi
        log "    ⚠ ntfsclone failed, copying the partition as it is"
    fi
    clone_generic_partition "$source" "$target"
}

# Create swap partition: nothing to copy, a new area with the label (and the UUID, if asked)
create_swap_partition() {
    local source="$1" target="$2" preserve_uuid="${3:-false}"
    local uuid label args=()

    log "  Creating swap partition"
    uuid=$(blkid -o value -s UUID "$source" 2>/dev/null || true)
    label=$(blkid -o value -s LABEL "$source" 2>/dev/null || true)
    [ "$preserve_uuid" = "true" ] && [ -n "$uuid" ] && args+=(-U "$uuid")
    [ -n "$label" ] && args+=(-L "$label")
    if [ "$DRY_RUN" = true ]; then
        log "  🧪 DRY RUN - Would run: mkswap ${args[*]} '$target'"
        return 0
    fi
    if ! mkswap "${args[@]}" "$target" >/dev/null 2>&1; then
        log "    ❌ mkswap failed on $target"
        return 1
    fi
    log "    ✓ Swap created"
}

# Generic partition clone: every byte, compared after (copy_partition_exact). A target smaller
# than the source would hold a filesystem cut short: it is refused.
clone_generic_partition() {
    local source="$1" target="$2"
    local source_size target_size

    source_size=$(blockdev --getsize64 "$source" 2>/dev/null) || source_size=""
    if [ -z "$source_size" ]; then
        log "    ❌ Cannot read the size of $source"
        return 1
    fi
    if [ "$DRY_RUN" != true ]; then
        target_size=$(blockdev --getsize64 "$target" 2>/dev/null) || target_size=0
        if [ "$target_size" -lt "$source_size" ]; then
            log "    ❌ $target ($target_size bytes) is smaller than $source ($source_size bytes): not copied"
            return 1
        fi
    fi
    copy_partition_exact "$source" "$target" "$source_size" || return 1
    log "    ✓ Partition cloned"
}
