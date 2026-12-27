#!/bin/bash

# ═══════════════════════════════════════════════════════════════════
# Enhanced Filesystem Detection and Handling
# Now with ZFS and Btrfs support
# ═══════════════════════════════════════════════════════════════════

get_filesystem_type() {
    local partition="$1"
    # Read from the partition. lsblk repeats what udev noted, and udev gets there a moment after
    # a write: a swap just made was "nothing", and a good clone was thrown away.
    if [ -r "$partition" ]; then
        blkid -p -o value -s TYPE "$partition" 2>/dev/null || true
        return 0
    fi
    # without the rights to read it. -d: not also what is open on it (LUKS, LVM), one per line
    lsblk -dno FSTYPE "$partition" 2>/dev/null
}

# ext_whole_copy_reason PARTITION: says why this ext filesystem cannot be copied block by block,
# and answers 0; answers 1 when it can. e2image follows the inodes as they are on the disk: with a
# journal still to replay it would leave out the files the journal holds, and a filesystem smaller
# than its partition can have something else after it.
ext_whole_copy_reason() {
    local partition="$1" info block count size
    command -v e2image >/dev/null 2>&1 || { echo "e2image is not installed"; return 0; }
    info=$(LC_ALL=C dumpe2fs -h "$partition" 2>/dev/null) || { echo "its superblock cannot be read"; return 0; }
    if grep -q '^Filesystem features:.*needs_recovery' <<< "$info"; then
        echo "it was not closed well, its journal is still to replay"; return 0
    fi
    grep -Eq '^Filesystem state: +clean$' <<< "$info" || { echo "it is marked as having errors"; return 0; }
    block=$(sed -n 's/^Block size: *//p' <<< "$info"); count=$(sed -n 's/^Block count: *//p' <<< "$info")
    size=$(blockdev --getsize64 "$partition" 2>/dev/null) || size=0
    [[ "$block" =~ ^[0-9]+$ && "$count" =~ ^[0-9]+$ ]] || { echo "its size cannot be read"; return 0; }
    if [ $((size - block * count)) -ge 1048576 ]; then
        echo "it is smaller than its partition"; return 0
    fi
    return 1
}

# The bytes the copy of a partition takes: the used blocks where the tool of the filesystem copies
# only those (ext, NTFS, both closed well), else the whole partition. Nothing is mounted to know.
get_filesystem_used_space() {
    local partition="$1" size info block count free used
    size=$(blockdev --getsize64 "$partition" 2>/dev/null) || size=0
    case "$(get_filesystem_type "$partition")" in
        ext2|ext3|ext4)
            if ! ext_whole_copy_reason "$partition" >/dev/null; then
                info=$(LC_ALL=C dumpe2fs -h "$partition" 2>/dev/null)
                block=$(sed -n 's/^Block size: *//p' <<< "$info"); count=$(sed -n 's/^Block count: *//p' <<< "$info")
                free=$(sed -n 's/^Free blocks: *//p' <<< "$info")
                [[ "$free" =~ ^[0-9]+$ ]] && size=$(( (count - free) * block ))
            fi ;;
        ntfs)
            # without --force: a volume not closed well (Windows hibernated) answers nothing, and is copied whole
            used=$(LC_ALL=C ntfsresize --info --no-progress-bar "$partition" 2>/dev/null | sed -n 's/^Space in use *: *\([0-9]*\) MB.*/\1/p')
            [[ "$used" =~ ^[0-9]+$ ]] && size=$(( (used + 1) * 1000000 )) ;;
    esac
    echo "$size"
}

# Every function below answers with the status of the copy: a partition that could not be
# copied whole is an error for who called, never a "done".

# Clone ext filesystem with optimization. The source is only read; the copy is checked after.
# The last argument, "sparse", is for a target that is a new image: zeros are not written.
clone_ext_filesystem() {
    local source="$1" target="$2" fs_type="$3" sparse="${4:-}" reason errors

    if reason=$(ext_whole_copy_reason "$source"); then
        log "  $source ($fs_type) is copied whole, not only its used blocks: $reason"
        clone_generic_partition "$source" "$target" "$sparse"
        return
    fi
    log "  Cloning $fs_type filesystem with e2image"
    if [ "$DRY_RUN" = true ]; then
        log "  🧪 DRY RUN - Would run: e2image -ra -p '$source' '$target'"
        log "  🧪 DRY RUN - Would check the copy with: e2fsck -fn '$target'"
        return 0
    fi

    # e2image says "error reading block" and goes on, answering 0: what it says is read
    errors=$(mktemp "${TMPDIR:-/tmp}/manzolo_clone_e2image_XXXXXX") || return 1
    CLONE_ERRORS=$errors    # removed on every way out (p2v_release)
    local status=0
    LC_ALL=C e2image -ra -p "$source" "$target" 2> >(tee "$errors" >&2) || status=$?
    wait $! 2>/dev/null || true    # tee has written all of it
    if [ $status -ne 0 ] || grep -qi 'error' "$errors"; then
        grep -i 'error' "$errors" | head -n 20 >> "$LOGFILE" || true
        rm -f "$errors"
        log "    ⚠ e2image could not read every block: copying the partition as it is"
        clone_generic_partition "$source" "$target" "$sparse" || return 1
    else
        rm -f "$errors"
        # what is before the first block of the filesystem (a boot loader of the partition)
        copy_range "$source" "$target" 0 1024 || return 1
    fi
    # the source was closed well: a copy that needs repairing is not a copy. Only looked at (-n).
    if ! e2fsck -fn "$target" >> "$LOGFILE" 2>&1; then
        log "    ❌ The copy on $target is not a sound filesystem (e2fsck, see the log)"
        return 1
    fi
    log "    ✓ $fs_type cloned successfully"

    if [ "$(blockdev --getsize64 "$target")" -gt "$(blockdev --getsize64 "$source")" ]; then
        # resize2fs wants a filesystem checked just now: the look above wrote nothing, and does not count
        log "    Resizing filesystem to use full partition..."
        local checked=0
        e2fsck -fp "$target" >> "$LOGFILE" 2>&1 || checked=$?
        if [ "$checked" -gt 1 ] || ! resize2fs "$target" >> "$LOGFILE" 2>&1; then
            log "    ⚠ The filesystem could not be grown: it keeps the size it had, in a larger partition"
        fi
    fi
    return 0
}

# Clone NTFS filesystem with optimization. Never forced: of a volume that Windows left open
# (hibernated, fast startup) ntfsclone would copy the blocks an old map calls used.
clone_ntfs_filesystem() {
    local source="$1" target="$2" sparse="${3:-}"

    log "  Cloning NTFS filesystem"
    if command -v ntfsclone &>/dev/null; then
        log "    Using ntfsclone for optimized copy"
        if [ "$DRY_RUN" = true ]; then
            log "  🧪 DRY RUN - Would run: ntfsclone --overwrite '$target' '$source'"
            return 0
        fi
        if ntfsclone --overwrite "$target" "$source" >> "$LOGFILE" 2>&1; then
            log "    ✓ NTFS cloned successfully (UUID preserved)"
            if [ "$(blockdev --getsize64 "$target")" -gt "$(blockdev --getsize64 "$source")" ] && command -v ntfsresize &>/dev/null; then
                log "    Resizing NTFS filesystem..."
                ntfsresize -f "$target" 2>/dev/null || true
            fi
            return 0
        fi
        log "    ⚠ ntfsclone refused (a volume not closed well? Windows hibernated?): copying the partition as it is"
    fi
    clone_generic_partition "$source" "$target" "$sparse"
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
    local source="$1" target="$2" sparse="${3:-}"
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
    copy_partition_exact "$source" "$target" "$source_size" "$sparse" || return 1
    log "    ✓ Partition cloned"
}
