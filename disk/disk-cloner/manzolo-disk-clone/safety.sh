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

# What still holds a device: mounted filesystems, active swap, LVM/LUKS/RAID volumes built on it.
device_holders() {
    local device="$1"
    lsblk -nro NAME,TYPE,MOUNTPOINT "$device" 2>/dev/null | awk '
        $3 != ""                      { print "/dev/" $1 " mounted on " $3 }
        $2 != "disk" && $2 != "part" && $3 == "" { print "/dev/" $1 " (" $2 ") is active" }'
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
