validate_device_safety() {
    local device="$1"
    local operation="$2"  # "read" or "write"

    if [ ! -b "$device" ]; then
        log_with_level ERROR "Device $device is not a block device"
        return 1
    fi

    # Check if device exists and is accessible
    if ! blockdev --getsize64 "$device" >/dev/null 2>&1; then
        log_with_level ERROR "Cannot access device $device"
        return 1
    fi

    # Check for ZFS pool membership
    if command -v zpool &>/dev/null; then
        if zpool status 2>/dev/null | grep -q "$device"; then
            log_with_level WARN "Device $device is part of a ZFS pool"
            if [ "$operation" = "write" ]; then
                log_with_level ERROR "Cannot write to device in active ZFS pool"
                return 1
            fi
        fi
    fi

    # Check for Btrfs filesystem
    if command -v btrfs &>/dev/null; then
        if btrfs filesystem show 2>/dev/null | grep -q "$device"; then
            log_with_level WARN "Device $device contains Btrfs filesystem"
            local btrfs_mounted=$(mount | grep "$device" | grep "type btrfs")
            if [ -n "$btrfs_mounted" ] && [ "$operation" = "write" ]; then
                log_with_level ERROR "Cannot write to mounted Btrfs filesystem"
                return 1
            fi
        fi
    fi

    # For write operations, additional safety checks
    if [ "$operation" = "write" ]; then
        # Check if it's a system disk
        local root_device=$(findmnt -n -o SOURCE / | sed 's/[0-9]*$//')
        if [ "$device" = "$root_device" ]; then
            log_with_level ERROR "Cannot write to root device $device"
            return 1
        fi

        # Check if device is read-only
        if [ "$(blockdev --getro "$device" 2>/dev/null)" = "1" ]; then
            log_with_level ERROR "Device $device is read-only"
            return 1
        fi

        # Check for critical mounts
        if findmnt -n -o SOURCE | grep -q "^$device"; then
            local critical_mounts=$(findmnt -n -o SOURCE,TARGET | grep "^$device" | grep -E '/$|/boot|/home|/usr|/var')
            if [ -n "$critical_mounts" ]; then
                log_with_level WARN "Device contains critical system mounts:"
                echo "$critical_mounts" | while read line; do
                    log_with_level WARN "  $line"
                done
                return 1
            fi
        fi
    fi

    return 0
}

check_partclone_tools() {
    local partclone_found=false
    local available_tools=()

    for tool in partclone.ext4 partclone.ext3 partclone.ext2 partclone.ntfs partclone.vfat partclone.btrfs partclone.xfs; do
        if command -v $tool &> /dev/null; then
            partclone_found=true
            available_tools+=("$tool")
        fi
    done

    # Check for Btrfs-specific partclone
    if command -v partclone.btrfs &> /dev/null; then
        log "  ✓ Btrfs partclone support available"
    fi

    if [ "$partclone_found" = false ]; then
        log "Warning: No partclone tools found!"
        log "For optimal cloning, install with: sudo apt-get install partclone"
        log "The script will work with basic dd cloning."
        sleep 2
    else
        log "✓ Partclone tools found: ${available_tools[*]}"
    fi
}

# Check UUID preservation tools
check_uuid_tools() {
    local missing_uuid_tools=()

    command -v sgdisk &> /dev/null || missing_uuid_tools+=("gdisk")
    command -v e2image &> /dev/null || missing_uuid_tools+=("e2fsprogs")
    command -v ntfsclone &> /dev/null || missing_uuid_tools+=("ntfs-3g")
    command -v tune2fs &> /dev/null || missing_uuid_tools+=("e2fsprogs")
    command -v xfs_admin &> /dev/null || missing_uuid_tools+=("xfsprogs")
    command -v btrfstune &> /dev/null || missing_uuid_tools+=("btrfs-progs")

    if [ ${#missing_uuid_tools[@]} -gt 0 ]; then
        log "Optional UUID tools not found: ${missing_uuid_tools[*]}"
        log "For complete UUID preservation, install: sudo apt-get install gdisk e2fsprogs ntfs-3g xfsprogs btrfs-progs dosfstools mtools"
        UUID_SUPPORT="partial"
    else
        log "✅ Full UUID preservation support available"
        UUID_SUPPORT="full"
    fi
}

# True for an EFI system partition: by the type in the partition table (GPT GUID or MBR 0xef),
# whatever the name of the disk (sda1, nvme0n1p1, loop0p1). The source is not mounted to find out.
is_efi_partition() {
    local partition="$1"
    case "$(lsblk -dno PARTTYPE "$partition" 2>/dev/null | tr '[:upper:]' '[:lower:]')" in
        c12a7328-f81f-11d2-ba4b-00a0c93ec93b|0xef) return 0 ;;
    esac
    return 1
}

check_optional_tools() {
    local missing_tools=()
    for tool in partclone.ext4 partclone.ntfs zerofree; do
        if ! command -v $tool &> /dev/null; then
            missing_tools+=("$tool")
        fi
    done
    if [ ${#missing_tools[@]} -gt 0 ]; then
        log "Optional optimization tools not found:"
        log "  ${missing_tools[*]}"
        log "For best results, install with: sudo apt-get install partclone zerofree"
        log "The script will work without them but with reduced optimization."
        sleep 3
    fi
}
