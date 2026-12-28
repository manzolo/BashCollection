# shellcheck shell=bash
# The partitions of a disk, one at a time: a new one in free space, one taken away, the names of one
# changed. Nothing else on the disk is touched. Asked without menus (see batch.sh).

# The filesystems a new partition can be given: what makes them, and the kind of partition they go in
new_fs_tool() {
    case "$1" in
        ext4) echo mkfs.ext4 ;; ntfs) echo mkfs.ntfs ;; vfat) echo mkfs.vfat ;; exfat) echo mkfs.exfat ;;
        btrfs) echo mkfs.btrfs ;; xfs) echo mkfs.xfs ;; swap) echo mkswap ;; none) echo true ;;
    esac
}
new_fs_kind() {    # FILESYSTEM TABLE
    case "$2:$1" in
        gpt:ntfs|gpt:vfat|gpt:exfat) echo ebd0a0a2-b9e5-4433-87c0-68b6b72699c7 ;;
        gpt:swap) echo 0657fd6d-a4ab-43c4-84e5-0933c84b4f4f ;;
        gpt:*) echo 0fc63daf-8483-4772-8e79-3d69d8477de4 ;;
        dos:ntfs|dos:exfat) echo 7 ;;
        dos:vfat) echo c ;;
        dos:swap) echo 82 ;;
        dos:*) echo 83 ;;
    esac
}
# label_fits FILESYSTEM LABEL: nothing when it does, else why not
label_fits() {
    local max=0
    case "$2" in *[[:cntrl:]]*) echo "it has characters that cannot be written"; return 0 ;; esac
    case "$1" in
        ext2|ext3|ext4) max=16 ;; vfat) max=11 ;; exfat) max=15 ;; xfs) max=12 ;; swap) max=15 ;;
        ntfs) max=32 ;; btrfs) max=255 ;;
    esac
    # shellcheck disable=SC2000  # bytes, not characters: that is what the filesystems count
    if [ "$(printf %s "$2" | wc -c)" -gt "$max" ]; then echo "a $1 takes a label of $max bytes at most"; fi
    if [ "$1" = vfat ] && [[ "$2" == *[a-z\"\*/:\<\>\?\\\|.]* ]]; then echo "a FAT takes capital letters, digits and few signs"; fi
    return 0
}
make_filesystem() {    # PARTITION FILESYSTEM LABEL
    local -a label=()
    case "$2" in
        ext4) [ -z "$3" ] || label=(-L "$3"); mkfs.ext4 -q -F "${label[@]}" "$1" ;;
        ntfs) [ -z "$3" ] || label=(-L "$3"); mkfs.ntfs -Q -q -F "${label[@]}" "$1" ;;
        vfat) [ -z "$3" ] || label=(-n "$3"); mkfs.vfat -F 32 "${label[@]}" "$1" ;;
        exfat) [ -z "$3" ] || label=(-L "$3"); mkfs.exfat "${label[@]}" "$1" ;;
        btrfs) [ -z "$3" ] || label=(-L "$3"); mkfs.btrfs -q -f "${label[@]}" "$1" ;;
        xfs) [ -z "$3" ] || label=(-L "$3"); mkfs.xfs -q -f "${label[@]}" "$1" ;;
        swap) [ -z "$3" ] || label=(-L "$3"); mkswap "${label[@]}" "$1" ;;
        none) return 0 ;;
    esac >> "$LOGFILE" 2>&1
}

# new_partition: BATCH_TARGET, in the free space of BATCH_AT (or the first), BATCH_SIZE bytes (or
# all that space), with a BATCH_FS filesystem labelled BATCH_LABEL
new_partition() {
    local target fs="${BATCH_FS:-ext4}" label="${BATCH_LABEL:-}" tool why sector want identity part note=""
    target=$(batch_disk "$BATCH_TARGET") || return 1
    tool=$(new_fs_tool "$fs")
    if [ -z "$tool" ]; then paste_error "'$fs' is not a filesystem this tool makes (ext4, ntfs, vfat, exfat, btrfs, xfs, swap, none)."; return 1; fi
    if ! command -v "$tool" >/dev/null 2>&1; then paste_error "$tool is needed to make a $fs filesystem, and it is not installed."; return 1; fi
    if [ "$fs" = none ] && [ -n "$label" ]; then paste_error "A partition with no filesystem has no label."; return 1; fi
    why=$(label_fits "$fs" "$label"); if [ -n "$why" ]; then paste_error "The label '$label' cannot be given: $why."; return 1; fi
    check_device_safety "$target" || return 1
    identity=$(device_identity "$target")
    sector=$(blockdev --getss "$target")
    case "${BATCH_SIZE:-max}" in
        max) want=$((1048576 / sector)) ;;
        *[!0-9]*) paste_error "'$BATCH_SIZE' is not a size (--size wants a number of bytes, or \"max\")."; return 1 ;;
        *) want=$(( (BATCH_SIZE + sector - 1) / sector )) ;;
    esac
    if [ "$want" -lt $((1048576 / sector)) ]; then paste_error "A partition is of a megabyte at least."; return 1; fi
    free_place "$target" gpt "$want" "$(p2v_as_shown $((want * sector)))" || return 1
    [ "${BATCH_SIZE:-max}" != max ] || want=$PLACE_ROOM
    if [ "$want" -gt "$PLACE_ROOM" ]; then
        paste_error "The free space on $target is $(p2v_as_shown $((PLACE_ROOM * sector))): $(p2v_as_shown $((want * sector))) do not fit."; return 1
    fi
    [ -z "$PLACE_NEW_TABLE" ] || note="\n\n$target has no partition table: a new one ($PLACE_NEW_TABLE) is written on it."

    dialog --title "New partition" --yesno "Make a new partition on $target?\n\nNumber $PLACE_NUMBER, $(p2v_as_shown $((want * sector))), from byte $((PLACE_START * sector)), with $([ "$fs" = none ] && echo "no filesystem" || echo "a new $fs filesystem")${label:+ named '$label'}. The other partitions of $target are not touched.$note\n\nContinue?" 16 76 || return 1

    ensure_device_released "$target" || return 1
    still_the_device "$target" "$identity" || return 1
    if [ "$DRY_RUN" = true ]; then dialog --title "Success" --msgbox "DRY RUN: nothing was written." 8 50; return 0; fi
    log "New partition on $target: number $PLACE_NUMBER, start=$PLACE_START, size=$want sectors, $fs"
    make_partition "$target" "$PLACE_TABLE" "$PLACE_NEW_TABLE" "$PLACE_NUMBER" "$PLACE_START" "$want" "$(new_fs_kind "$fs" "$PLACE_TABLE")" || return 1
    part=$(partition_path "$target" "$PLACE_NUMBER")
    if ! make_filesystem "$part" "$fs" "$label"; then
        paste_error "The $fs filesystem could not be made on $part (the log has the details)."; return 1
    fi
    sync "$part" 2>/dev/null || sync
    PASTE_NUMBER="" PASTE_TABLE=""
    udevadm settle 2>/dev/null || true
    log "✓ $part made"
    dialog --title "Success" --msgbox "PARTITION MADE!\n\n$part: $([ "$fs" = none ] && echo "no filesystem" || echo "$fs"), $(p2v_as_shown "$(blockdev --getsize64 "$part")")" 10 70
}

# a_partition_of_mine PARTITION: the checks before one partition is changed. Says its disk.
a_partition_of_mine() {
    local part="$1" disk
    if [ ! -b "$part" ] || [ ! -e "/sys/class/block/${part##*/}/partition" ]; then
        paste_error "${part:-(nothing)} is not a partition."; return 1
    fi
    disk=/dev/$(lsblk -dno PKNAME "$part" 2>/dev/null)
    batch_disk "$disk" >/dev/null || return 1
    check_device_safety "$disk" >&2 || return 1
    echo "$disk"
}

# delete_partition: BATCH_SOURCE is taken out of the table of its disk, what marks its filesystem too
delete_partition() {
    local part="$BATCH_SOURCE" disk number identity fs label start
    disk=$(a_partition_of_mine "$part") || return 1
    number=$(partition_number "$part")
    if is_extended_partition "$part" && lsblk -lnpo NAME "$disk" | grep -qE "[^0-9]([5-9]|[1-9][0-9]+)$"; then
        paste_error "$part is an extended partition with logical ones inside: take those away first."; return 1
    fi
    identity=$(device_identity "$disk")
    fs=$(blkid -p -o value -s TYPE "$part" 2>/dev/null || true); label=$(blkid -p -o value -s LABEL "$part" 2>/dev/null || true)
    start=$(paste_start_of "$disk" "$number")

    dialog --title "Delete a partition" --yesno "DELETE $part (${fs:-no filesystem}${label:+ '$label'}, $(p2v_as_shown "$(blockdev --getsize64 "$part")"))?\n\nEVERYTHING in it is lost. The other partitions of $disk are not touched.\n\nContinue?" 14 76 || return 1

    ensure_device_released "$disk" || return 1
    still_the_device "$disk" "$identity" || return 1
    [ "$(paste_start_of "$disk" "$number")" = "$start" ] && [ -n "$start" ] || { paste_error "$part is no longer the partition that was chosen."; return 1; }
    if [ "$DRY_RUN" = true ]; then dialog --title "Success" --msgbox "DRY RUN: nothing was written." 8 50; return 0; fi
    log "Deleting $part (number $number of $disk, ${fs:-no filesystem})"
    # what marks the filesystem goes too: a partition made later in the same place would show it again
    is_extended_partition "$part" || wipefs -qa "$part" >> "$LOGFILE" 2>&1 || true
    if ! sfdisk -q --delete "$disk" "$number" >> "$LOGFILE" 2>&1; then
        paste_error "$part could not be taken out of the table of $disk (the log has the details)."; return 1
    fi
    partprobe "$disk" 2>/dev/null || true; udevadm settle 2>/dev/null || true
    log "✓ $part deleted"
    dialog --title "Success" --msgbox "PARTITION DELETED!\n\n$part is no longer on $disk: its space is free." 10 70
}

# edit_partition: BATCH_SOURCE gets the label BATCH_LABEL for its filesystem (--label) and the name
# BATCH_PART_NAME in a GPT (--part-name). What is not told stays as it is; told empty, it is taken away.
edit_partition() {
    local part="$BATCH_SOURCE" disk number identity fs why tool="" what=""
    disk=$(a_partition_of_mine "$part") || return 1
    number=$(partition_number "$part")
    fs=$(blkid -p -o value -s TYPE "$part" 2>/dev/null || true)
    if [ "${BATCH_LABEL+set}" != set ] && [ "${BATCH_PART_NAME+set}" != set ]; then
        paste_error "Nothing to change was told (--label, --part-name)."; return 1
    fi
    if [ "${BATCH_LABEL+set}" = set ]; then
        case "$fs" in
            ext2|ext3|ext4) tool=e2label ;; ntfs) tool=ntfslabel ;; vfat) tool=fatlabel ;; exfat) tool=exfatlabel ;;
            xfs) tool=xfs_admin ;; btrfs) tool=btrfs ;; swap) tool=swaplabel ;;
            *) paste_error "$part has ${fs:-no filesystem}: there is no label this tool can change."; return 1 ;;
        esac
        if ! command -v "$tool" >/dev/null 2>&1; then paste_error "$tool is needed to change the label of a $fs filesystem, and it is not installed."; return 1; fi
        why=$(label_fits "$fs" "$BATCH_LABEL"); if [ -n "$why" ]; then paste_error "The label '$BATCH_LABEL' cannot be given: $why."; return 1; fi
        what="\n\nLabel of the filesystem: '$(blkid -p -o value -s LABEL "$part" 2>/dev/null || true)' -> '$BATCH_LABEL'"
    fi
    if [ "${BATCH_PART_NAME+set}" = set ]; then
        if [ "$(blkid -p -o value -s PTTYPE "$disk" 2>/dev/null)" != gpt ]; then
            paste_error "$disk has an MBR table: its partitions have no name."; return 1
        fi
        case "$BATCH_PART_NAME" in *[[:cntrl:]]*) paste_error "The name has characters that cannot be written."; return 1 ;; esac
        if [ "${#BATCH_PART_NAME}" -gt 36 ]; then paste_error "The name of a partition is of 36 characters at most."; return 1; fi
        what="$what\n\nName of the partition: '$(lsblk -dno PARTLABEL "$part" 2>/dev/null || true)' -> '$BATCH_PART_NAME'"
    fi
    identity=$(device_identity "$disk")

    dialog --title "Change a partition" --yesno "Change $part?$what\n\nWhat is in it is not touched.\n\nContinue?" 14 76 || return 1

    ensure_device_released "$disk" || return 1
    still_the_device "$disk" "$identity" || return 1
    if [ "$DRY_RUN" = true ]; then dialog --title "Success" --msgbox "DRY RUN: nothing was written." 8 50; return 0; fi
    if [ "${BATCH_LABEL+set}" = set ]; then
        log "Label of $part ($fs): '$BATCH_LABEL'"
        case "$fs" in
            ext2|ext3|ext4) e2label "$part" "$BATCH_LABEL" ;;
            ntfs) ntfslabel "$part" "$BATCH_LABEL" ;;
            vfat) if [ -n "$BATCH_LABEL" ]; then fatlabel "$part" "$BATCH_LABEL"; else fatlabel -r "$part"; fi ;;
            exfat) exfatlabel "$part" "$BATCH_LABEL" ;;
            xfs) if [ -n "$BATCH_LABEL" ]; then xfs_admin -L "$BATCH_LABEL" "$part"; else xfs_admin -L -- "$part"; fi ;;
            btrfs) btrfs filesystem label "$part" "$BATCH_LABEL" ;;
            swap) swaplabel -L "$BATCH_LABEL" "$part" ;;
        esac >> "$LOGFILE" 2>&1 || { paste_error "The label of $part could not be changed (the log has the details)."; return 1; }
    fi
    if [ "${BATCH_PART_NAME+set}" = set ]; then
        log "Name of $part: '$BATCH_PART_NAME'"
        sfdisk -q --part-label "$disk" "$number" "$BATCH_PART_NAME" >> "$LOGFILE" 2>&1 \
            || { paste_error "The name of $part could not be changed (the log has the details)."; return 1; }
    fi
    sync; partprobe "$disk" 2>/dev/null || true; udevadm settle 2>/dev/null || true
    log "✓ $part changed"
    dialog --title "Success" --msgbox "PARTITION CHANGED!\n\n$part: label '$(blkid -p -o value -s LABEL "$part" 2>/dev/null || true)'$([ "${BATCH_PART_NAME+set}" = set ] && echo ", name '$BATCH_PART_NAME'")" 10 70
}
