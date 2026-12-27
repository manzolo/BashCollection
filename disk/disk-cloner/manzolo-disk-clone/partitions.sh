get_partition_table_type() {
    local device="$1"

    # blkid reads the table itself. gdisk is not asked: on an MBR disk it prints
    # "GPT: not present", and looking for "gpt" in that made every MBR disk a GPT one.
    case "$(blkid -o value -s PTTYPE "$device" 2>/dev/null)" in
        gpt) echo "gpt"; return ;;
        dos) echo "mbr"; return ;;
    esac

    # Check with parted
    local parted_output=$(parted "$device" print 2>/dev/null | head -10)
    if echo "$parted_output" | grep -qi "partition table: gpt"; then
        echo "gpt"
        return
    elif echo "$parted_output" | grep -qi "partition table: msdos\|partition table: dos"; then
        echo "mbr"
        return
    fi

    # Check with fdisk
    local fdisk_output=$(fdisk -l "$device" 2>/dev/null | head -10)
    if echo "$fdisk_output" | grep -qi "disklabel type: gpt"; then
        echo "gpt"
        return
    elif echo "$fdisk_output" | grep -qi "disklabel type: dos"; then
        echo "mbr"
        return
    fi

    # Binary check as fallback
    if dd if="$device" bs=1 count=8 skip="$(blockdev --getss "$device" 2>/dev/null || echo 512)" 2>/dev/null | grep -q "EFI PART"; then
        echo "gpt"
    else
        echo "mbr"
    fi
}

# partition_path DISK NUMBER: /dev/sda 2 -> /dev/sda2, /dev/nvme0n1 2 -> /dev/nvme0n1p2
partition_path() {
    case "$1" in
        *[0-9]) echo "${1}p${2}" ;;
        *)      echo "${1}${2}" ;;
    esac
}

# 0 for the extended partition of an MBR: a box for the logical ones, with no data of its own
is_extended_partition() {
    case "$(lsblk -dno PARTTYPE "$1" 2>/dev/null | tr -d ' ')" in
        0x5|0xf|0x85) return 0 ;;
    esac
    return 1
}

# partition_number PARTITION: the number at the end of its name (/dev/nvme0n1p12 -> 12)
partition_number() {
    local name="${1##*/}"
    echo "${name##*[!0-9]}"
}

# The sector after the last one used by a partition of DISK (512-byte units, as the kernel counts)
last_used_sector() {
    lsblk -bnro START,SIZE,TYPE "$1" | awk '$3 == "part" { end = $1 + $2 / 512; if (end > max) max = end } END { print max + 0 }'
}

# sectors_needed_on_target SOURCE TARGET_BYTES: prints the sectors the target must have, and
# fails when it has fewer. The target must reach where the last partition of the source ends;
# a GPT also keeps a backup copy of the table at the end of the disk (16 KiB of entries and a
# header of one sector, whatever the size of the sectors), an MBR does not. This mode does not
# shrink filesystems, and a filesystem copied into a smaller partition is one that does not mount.
sectors_needed_on_target() {
    local needed tail=0 sector entries
    sector=$(blockdev --getss "$1" 2>/dev/null) || sector=512
    if [ "$(get_partition_table_type "$1")" = gpt ]; then
        # 128 entries of 128 bytes as a rule; a table made longer keeps a longer copy
        entries=$(sfdisk -d "$1" 2>/dev/null | sed -n 's/^table-length: *//p')
        [[ "$entries" =~ ^[0-9]+$ ]] && [ "$entries" -gt 128 ] || entries=128
        tail=$(( ((entries * 128 + sector - 1) / sector * sector + sector) / 512 ))
    fi
    needed=$(( $(last_used_sector "$1") + tail ))
    echo "$needed"
    [ "$needed" -le $(( $2 / 512 )) ]
}

# On an MBR disk the boot loader is not in a partition: 440 bytes in the first sector, before the
# table, and for GRUB the sectors between it and the first partition. Without them the copy has
# every file and does not start.
copy_mbr_boot_code() {
    local source_disk="$1" target_disk="$2" first sector
    sector=$(blockdev --getss "$source_disk" 2>/dev/null) || sector=512
    log "Copying the boot code of $source_disk"
    copy_range "$source_disk" "$target_disk" 0 440 || return 1
    first=$(sfdisk -d "$source_disk" 2>/dev/null | sed -n 's/.*start= *\([0-9]*\).*/\1/p' | sort -n | head -n 1)
    [ -n "$first" ] && [ "$first" -gt 1 ] || return 0
    copy_range "$source_disk" "$target_disk" 512 $(( first * sector - 512 ))
}

# replicate_partition_table SOURCE TARGET: the same table on the target. Starts, sizes, types,
# names, the identifier of the disk and those of the partitions are the ones of the source: a
# partition of another size cannot hold a filesystem copied as it is, and an EFI partition
# that is no longer of type EFI is not found by the firmware.
replicate_partition_table() {
    local source_disk="$1" target_disk="$2" table_type
    table_type=$(get_partition_table_type "$source_disk")
    log "Copying the $table_type partition table of $source_disk to $target_disk"
    if [ "$table_type" = gpt ] && ! command -v sgdisk >/dev/null 2>&1; then
        log "Error: sgdisk (package gdisk) is needed to copy a GPT: nothing was written"
        return 1
    fi

    dry_run_cmd wipefs -af "$target_disk" || return 1
    if [ "$table_type" = gpt ]; then
        dry_run_cmd sgdisk --zap-all "$target_disk" || return 1
        # --replicate copies the table with its GUIDs; -e then moves the backup copy to the end
        # of the target, which may be larger than the source
        dry_run_cmd sgdisk --replicate="$target_disk" "$source_disk" || return 1
        dry_run_cmd sgdisk -e "$target_disk" || return 1
    elif [ "$DRY_RUN" = true ]; then
        log "🧪 DRY RUN - Would execute: sfdisk -d $source_disk | sfdisk $target_disk"
        log "🧪 DRY RUN - Would copy the boot code: the first 440 bytes and what is before the first partition"
    else
        log "Executing: sfdisk -d $source_disk | sfdisk $target_disk"
        local table
        table=$(sfdisk -d "$source_disk") && [ -n "$table" ] || return 1
        sfdisk "$target_disk" <<< "$table" || return 1
        copy_mbr_boot_code "$source_disk" "$target_disk" || return 1
    fi

    dry_run_cmd partprobe "$target_disk" || return 1
    [ "$DRY_RUN" = true ] && return 0
    udevadm settle 2>/dev/null || sleep 3

    # every partition of the source is there, with the same size
    local source_partition target_partition count
    while IFS= read -r source_partition; do
        target_partition=$(partition_path "$target_disk" "$(partition_number "$source_partition")")
        count=0
        while [[ ! -b "$target_partition" && $count -lt 10 ]]; do
            sleep 1; count=$((count + 1)); partprobe "$target_disk" 2>/dev/null || true
        done
        if [[ ! -b "$target_partition" ]]; then
            log "Error: $target_partition did not appear after the table was copied"
            return 1
        fi
        if [ "$(blockdev --getsize64 "$source_partition")" != "$(blockdev --getsize64 "$target_partition")" ]; then
            log "Error: $target_partition has not the size of $source_partition"
            return 1
        fi
        log "Partition $target_partition is there, with the size of $source_partition"
    done < <(lsblk -lnpo NAME,TYPE "$source_disk" | awk '$2 == "part" {print $1}')
    return 0
}

# gpt_backup_to_end DISK COPIED-BYTES: after a whole disk is copied on a larger one, the spare copy
# of a GPT is where the old disk ended. Every tool that reads the table complains of it, the space
# after it cannot be used, and the Smart Mode of this tool then copies such a disk whole. It is
# moved to the end of this disk: no partition is touched, no identifier changes.
# 0: moved. 1: nothing to move. 2: it could not be moved (the copy is good all the same).
gpt_backup_to_end() {
    local disk="$1" copied="$2" size offset types="" said
    [ "$DRY_RUN" = true ] && return 1
    size=$(blockdev --getsize64 "$disk" 2>/dev/null) || return 1
    [ "$size" -gt "$copied" ] || return 1
    [ "$(blkid -p -o value -s PTTYPE "$disk" 2>/dev/null)" = gpt ] || return 1
    if ! command -v sgdisk >/dev/null 2>&1; then
        log "The spare copy of the GPT of $disk is not at its end, and sgdisk (package gdisk) is not here to move it"
        return 2
    fi
    # a GPT with an MBR of its own (hybrid): sgdisk writes the MBR again, and its partitions would be lost
    for offset in 450 466 482 498; do
        types+=$(od -An -tx1 -j "$offset" -N 1 "$disk" 2>/dev/null | tr -d ' 0')
    done
    if [ "$types" != ee ]; then
        log "The spare copy of the GPT of $disk is not at its end; it is left there: the disk has an MBR with partitions of its own (hybrid)"
        return 2
    fi
    log "$disk is larger: moving the spare copy of its partition table to its end"
    run_log sgdisk -e "$disk" || return 2
    sync "$disk" 2>/dev/null || true; blockdev --flushbufs "$disk" 2>/dev/null || true
    partprobe "$disk" 2>/dev/null || true; udevadm settle 2>/dev/null || true
    said=$(LC_ALL=C sgdisk -v "$disk" 2>&1) || return 2
    grep -q 'No problems found' <<< "$said" || { log "After the move sgdisk still finds problems in the table of $disk"; return 2; }
    return 0
}
# larger_disk_note DISK COPIED-BYTES: the same, and the words for the box that says the copy is done
larger_disk_note() {
    local status=0
    gpt_backup_to_end "$1" "$2" || status=$?
    case $status in
        0) printf '%s' "\n\nThe disk is larger than what was copied: the spare copy of its partition table was moved to its end." ;;
        2) printf '%s' "\n\nThe disk is larger than what was copied, and the spare copy of its partition table could not be moved to its end: a partition tool will offer to do it." ;;
    esac
    return 0
}
