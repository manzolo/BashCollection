# Guards that keep the cloner away from the disks the running system lives on.
# A typed confirmation is not one of them: these checks cannot be answered away.

# The block devices behind the running system: the sources of the critical mounts and active swap.
system_sources() {
    local mp src pool
    {
        for mp in / /boot /boot/efi /usr /var /home /etc; do
            findmnt -n -o SOURCE --mountpoint "$mp" 2>/dev/null || true
        done
        swapon --noheadings --raw --show=NAME 2>/dev/null || true
    } | sed 's/\[.*\]$//' | sort -u | while IFS= read -r src; do
        [ -n "$src" ] || continue
        if [ -b "$src" ]; then
            echo "$src"
        elif command -v zpool >/dev/null 2>&1; then
            # a ZFS dataset (rpool/ROOT/debian): the devices of its pool
            pool="${src%%/*}"
            zpool status -LP "$pool" 2>/dev/null | grep -o '/dev/[^[:space:]]*' || true
        fi
    done
}

# The whole disks under a device, through partitions, LVM, LUKS and RAID (lsblk walks the ancestors).
whole_disks_of() {
    lsblk -nrso NAME,TYPE "$1" 2>/dev/null | awk '$2 == "disk" { print "/dev/" $1 }' | sort -u
}

system_disks() {
    local src
    system_sources | while IFS= read -r src; do whole_disks_of "$src"; done | sort -u
}

# 0 when the device, or the disk it sits on, carries the running system.
is_system_device() {
    local disk system
    system=$(system_disks)
    while IFS= read -r disk; do
        [ -n "$disk" ] && grep -qxF "$disk" <<< "$system" && return 0
    done < <(whole_disks_of "$1")
    return 1
}

# The devices of the ZFS pools that are imported, one per line. lsblk shows neither a mount nor a
# holder for them: without this a disk of a pool in use looks free.
imported_zfs_devices() {
    command -v zpool >/dev/null 2>&1 || return 0
    zpool status -LP 2>/dev/null | grep -o '/dev/[^[:space:]]*' || true
}

# The devices of the Btrfs filesystems that are mounted, one name per line. A filesystem on
# several disks is mounted from one of them: the others show no mount point, and are as much in use.
mounted_btrfs_members() {
    local link
    for link in "${SYS_FS_BTRFS:-/sys/fs/btrfs}"/*/devices/*; do
        [ -e "$link" ] && echo "${link##*/}"
    done
    return 0
}

# What still holds a device: mounted filesystems, active swap, ZFS pools, Btrfs filesystems on
# several disks, LVM/LUKS/RAID volumes built on it.
device_holders() {
    local device="$1" zfs name btrfs
    lsblk -nro NAME,TYPE,MOUNTPOINT "$device" 2>/dev/null | awk '
        $3 != ""                      { print "/dev/" $1 " mounted on " $3 }
        $2 != "disk" && $2 != "part" && $3 == "" { print "/dev/" $1 " (" $2 ") is active" }'
    btrfs=$(mounted_btrfs_members)
    if [ -n "$btrfs" ]; then
        lsblk -nro NAME,MOUNTPOINT "$device" 2>/dev/null | while read -r name mounted; do
            [ -z "$mounted" ] && grep -qxF "$name" <<< "$btrfs" && echo "/dev/$name is part of a mounted Btrfs filesystem"
        done
    fi
    zfs=$(imported_zfs_devices)
    [ -n "$zfs" ] || return 0
    lsblk -nrpo NAME "$device" 2>/dev/null | while IFS= read -r name; do
        if grep -qxF "$name" <<< "$zfs"; then echo "$name is in an imported ZFS pool"; fi
    done
}

# What can still write on a device that is about to be read. A mounted filesystem does. A volume
# that udev activated by itself (LVM, LUKS) and nobody has open writes nothing; one that somebody
# has open does, and so do a RAID that is rebuilding and a bcache with its cache.
device_writers() {
    local device="$1" name kname type open action
    device_holders "$device" | grep -v ') is active$' || true
    lsblk -nro NAME,KNAME,TYPE "$device" 2>/dev/null | while read -r name kname type; do
        case "$type" in
            disk|part)
                [ ! -d "/sys/class/block/$kname/bcache" ] || echo "/dev/$name is a bcache device in use"
                ;;
            raid*|md)
                action=$(cat "/sys/class/block/$kname/md/sync_action" 2>/dev/null || echo idle)
                [ "$action" = idle ] || echo "/dev/$name (RAID) is busy: $action"
                ;;
            *)
                # one that only carries other volumes is open by them: they are looked at in their turn
                [ -z "$(ls "/sys/class/block/$kname/holders" 2>/dev/null)" ] || continue
                open=$(dmsetup info -c --noheadings -o open "$name" 2>/dev/null | tr -d ' ')
                [ "${open:-0}" = 0 ] || echo "/dev/$name ($type) is open by somebody"
                ;;
        esac
    done | sort -u
}

# 0 when PATH is on the disk DEVICE, through partitions, LVM, LUKS and RAID
path_is_on_device() {
    local path="$1" device="$2" source
    source=$(findmnt -n -o SOURCE --target "$path" 2>/dev/null | head -n 1 | sed 's/\[.*\]$//')
    [ -b "$source" ] || return 1
    whole_disks_of "$source" | grep -qxF "$device"
}

# To call before anything is unmounted or created: an image kept on the disk that is copied into
# it (or the other way round) would be written over what is being read.
refuse_if_on_device() {
    local path="$1" device="$2"
    path_is_on_device "$path" "$device" || return 0
    log "❌ $path is on $device"
    dialog --title "Error" \
        --msgbox "ERROR: $path is on $device, the disk of this same operation.\n\nThe image must be on another disk." 10 70
    return 1
}

check_device_safety() {
    local device="$1"

    if is_system_device "$device"; then
        log "❌ CRITICAL: $device carries the running system (system disks: $(system_disks | tr '\n' ' '))"
        dialog --title "Critical Error" \
            --msgbox "ERROR: $device carries the running system (root, boot or swap).\n\nIt cannot be used as source or destination from this system.\n\nBoot from a live medium to clone it, or select a different device." 13 70
        return 1
    fi
    return 0
}

# To call after the unmount step and before the first write: nothing may still hold the target.
ensure_device_released() {
    local device="$1"
    [ "$DRY_RUN" = true ] && return 0

    local holders
    holders=$(device_holders "$device")
    if [ -n "$holders" ]; then
        log "❌ $device is still in use:"
        log "$holders"
        dialog --title "Device in use" \
            --msgbox "ERROR: $device is still in use and will not be written:\n\n$holders\n\nUnmount it, turn its swap off or deactivate its volumes, then retry." 16 70
        return 1
    fi
    return 0
}

# To call after the unmount step and before the first read: a disk that is written while it is
# copied gives a copy that never existed, whatever the status of the copy says.
ensure_source_quiet() {
    local device="$1" writers
    [ "$DRY_RUN" = true ] && return 0

    writers=$(device_writers "$device")
    if [ -n "$writers" ]; then
        log "❌ $device is in use, and would change while it is copied:"
        log "$writers"
        dialog --title "Device in use" \
            --msgbox "ERROR: the source $device is in use, and would change while it is copied:\n\n$writers\n\nUnmount it (or start from a live medium), then retry." 16 70
        return 1
    fi
    return 0
}


# --- which disk is which -----------------------------------------------------------------------
# /dev/sdb is a name the kernel gives again: a USB disk that falls off and another one that takes
# its name, between the question and the writing, would be written in its place.

# device_identity DEVICE: what tells this disk from any other that may get its name
device_identity() {
    local name="${1##*/}"
    echo "$(cat "/sys/class/block/$name/diskseq" 2>/dev/null) $(cat "/sys/class/block/$name/dev" 2>/dev/null)" \
        "$(lsblk -bdnro SIZE,WWN,SERIAL "$1" 2>/dev/null)"
}

# still_the_device DEVICE IDENTITY: to call right before the first write
still_the_device() {
    [ "$DRY_RUN" = true ] && return 0
    [ "$(device_identity "$1")" = "$2" ] && return 0
    log "❌ $1 is no longer the disk that was chosen (was: $2, is: $(device_identity "$1"))"
    dialog --title "Error" --msgbox "ERROR: $1 is no longer the disk that was chosen: it was unplugged, or another one took its name.\n\nNothing was written. Start again." 11 70
    return 1
}

# 0 when two names are the same storage: the two paths of a SAN disk, for example
same_storage() {
    local a b
    a=$(lsblk -dnro WWN "$1" 2>/dev/null); b=$(lsblk -dnro WWN "$2" 2>/dev/null)
    [ -n "$a" ] && [ "$a" = "$b" ]
}

# refuse_other_sectors SOURCE TARGET: a partition table counts in sectors. Copied on a disk whose
# sectors have another size it points nowhere, even if every byte is equal.
refuse_other_sectors() {
    local a b
    a=$(blockdev --getss "$1" 2>/dev/null); b=$(blockdev --getss "$2" 2>/dev/null)
    [ -n "$a" ] && [ "$a" = "$b" ] && return 0
    log "❌ $1 has sectors of ${a:-?} bytes, $2 of ${b:-?}"
    dialog --title "Error" --msgbox "ERROR: $1 has sectors of ${a:-?} bytes and $2 of ${b:-?}.\n\nA partition table copied between the two would not be read: not cloned." 11 70
    return 1
}

# wipe_beyond DEVICE BYTES: what a larger target had after the place where the copy ends (the
# backup of an old GPT, the labels of a RAID or of ZFS at the end of the disk) would be found
# again by who looks for it. The last MiB is zeroed, and the signatures wipefs knows.
wipe_beyond() {
    local device="$1" from="$2" size
    size=$(blockdev --getsize64 "$device") || return 1
    [ "$size" -gt "$from" ] || return 0
    log "Removing old signatures from $device (it is larger than what is copied on it)"
    dry_run_cmd wipefs -af "$device" || return 1
    [ "$DRY_RUN" = true ] && return 0
    local tail=$((1024 * 1024)); [ $((size - from)) -ge $tail ] || tail=$((size - from))
    dd if=/dev/zero of="$device" bs=1M seek=$((size - tail)) oflag=seek_bytes count="$tail" iflag=count_bytes conv=notrunc,fsync status=none
}
