clone_physical_to_virtual() {
    log "=== Physical to Virtual Cloning ==="

    local source_device=$(select_physical_device "SOURCE")
    if [ -z "$source_device" ] || [ ! -b "$source_device" ]; then
        return 1
    fi

    # before anything of it is unmounted. A partition alone is never unmounted here: one that is in
    # use, the system's too, is refused.
    if p2v_is_partition "$source_device"; then
        ensure_source_quiet "$source_device" || return 1
    elif ! check_device_safety "$source_device"; then
        return 1
    fi

    local device_size=$(blockdev --getsize64 "$source_device")

    log "Source: $source_device"
    log "Physical Size: $((device_size / 1073741824)) GB"

    local optimized_size=$(p2v_bytes_to_copy "$source_device")
    local optimized_gb=$(numfmt --to=iec --format=%.1f "$optimized_size")
    local device_gb=$((device_size / 1073741824))

    local clone_mode
    clone_mode=$(dialog --clear --title "Cloning Mode" \
        --menu "Choose cloning mode:\n\nPhysical size: ${device_gb}GB\nTo copy with the smart one: about ${optimized_gb}\n\nThe smart one leaves out the free blocks of ext and NTFS and the\nspace that is in no partition. The full one reads every byte." 17 74 2 \
        "optimized" "🚀 Smart Mode - only what is in use (~${optimized_gb})" \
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

    # Smart Mode builds a work file as large as the disk, in which only what is copied takes space
    if [ "$clone_mode" = "optimized" ] && [ "$DRY_RUN" = false ] && ! dir_keeps_holes "$dest_dir"; then
        local dest_fs; dest_fs=$(findmnt -n -o FSTYPE --target "$dest_dir" 2>/dev/null | head -n 1)
        log "❌ $dest_dir (${dest_fs:-unknown filesystem}) gives an empty file all its size: Smart Mode not possible there"
        dialog --title "Error" --msgbox "On $dest_dir (${dest_fs:-unknown filesystem}) an empty file takes all its size (exFAT, FAT and some network shares do that).\n\nSmart Mode needs there a work file as large as the disk, $device_gb GB.\n\nChoose a folder on ext4, NTFS, XFS or Btrfs, or use Full Mode with the qcow2 format." 15 74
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

    local filename
    filename=$(dialog --clear --title "File Name" \
        --inputbox "Name of the new virtual disk:" 10 60 \
        "clone_$(date +%Y%m%d_%H%M%S).$(image_extension "$format")" \
        3>&1 1>&2 2>&3)

    if [ -z "$filename" ]; then
        return 1
    fi

    if [[ "$filename" == */* ]]; then
        dialog --title "Error" --msgbox "Only the name: the folder was chosen before." 8 55
        return 1
    fi

    filename=$(name_for_format "$filename" "$format")
    local dest_file="$dest_dir/$filename"
    if [ -e "$dest_file" ] && [ "$DRY_RUN" = false ]; then
        dialog --title "Error" --msgbox "File already exists!" 8 50
        return 1
    fi

    local size_info=""
    if [ "$clone_mode" = "optimized" ]; then
        size_info="To copy: about ${optimized_gb} (smart copy)"
        size_info+="\n\nWhile it works, the .raw file there looks as big as the disk\n($(p2v_as_shown "$device_size")): it is mostly empty, and takes only what is copied."
    else
        size_info="Full size: ${device_gb}GB"
    fi

    # The image is built beside its place, then converted: for a while there are both
    local free_bytes need_bytes
    free_bytes=$(df -B1 --output=avail "$dest_dir" 2>/dev/null | tail -n 1 | tr -d ' ')
    if [ "$clone_mode" = "optimized" ]; then
        need_bytes=$((2 * $(p2v_bytes_to_copy "$source_device")))
    else
        need_bytes=$device_size
    fi
    size_info+="\n\nSpace for the work: about $((need_bytes / 1073741824 + 1)) GB, free there: $((${free_bytes:-0} / 1073741824)) GB"
    [ "${free_bytes:-0}" -ge "$need_bytes" ] || size_info+="\n⚠️ It may not be enough: if it is not, no image is left."

    local confirm_msg="Clone the device?\n\nSource: $source_device\nDestination: $dest_file\nFormat: $format\n$size_info\n\nMode: $clone_mode"
    if [ "$DRY_RUN" = true ]; then
        confirm_msg="$confirm_msg\n\n🧪 DRY RUN: No actual file will be created"
    fi

    if ! dialog --title "Confirm Cloning" \
        --yesno "$confirm_msg" 22 74; then
        return 1
    fi

    clear

    # the image is written beside its place, and takes its name when it is whole
    local work_file="${dest_file}.partial"
    if [ "$DRY_RUN" = false ] && ! reserve_file "$work_file"; then
        dialog --title "Error" --msgbox "$work_file is already there: another clone to the same file, or one that was interrupted.\n\nRemove it and try again." 10 70
        return 1
    fi
    P2V_OUTPUT="$work_file"

    local clone_status=0
    if [ "$clone_mode" = "optimized" ]; then
        if [ "$DRY_RUN" = true ]; then
            log "=== DRY RUN - OPTIMIZED CLONING MODE ==="
        else
            log "=== OPTIMIZED CLONING MODE ==="
        fi
        log "Creating space-efficient image with proper partition handling..."

        clone_physical_to_virtual_optimized "$source_device" "$work_file" "$format" || clone_status=1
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
            run_log qemu-img convert -p "${compress[@]}" -f raw -O "$format" "$source_device" "$work_file" || clone_status=1
            if [ $clone_status -eq 0 ] && [ "$format" = "qcow2" ]; then
                run_log qemu-img check "$work_file" || clone_status=1
            fi
            if [ $clone_status -eq 0 ]; then
                log "Reading the image back and comparing it with the disk..."
                run_log qemu-img compare -p -f raw -F "$format" "$source_device" "$work_file" || clone_status=1
            fi
        fi
    fi

    if [ $clone_status -eq 0 ]; then
        if [ "$DRY_RUN" = false ]; then
            sync
            P2V_OUTPUT=""    # whole: no longer something to remove
            if ! publish_image "$work_file" "$dest_file"; then
                dialog --title "❌ Error" --msgbox "A file named $dest_file appeared while the image was made.\n\nThe image is whole, and is $work_file" 10 74
                return 1
            fi
            give_to_user "$dest_file"
            local final_size=$(stat -c%s "$dest_file" 2>/dev/null || echo 0)
            dialog --title "✅ Success" \
                --msgbox "Cloning completed, and the image compared with what was copied.\n\n$source_device → $dest_file\n\nFile size: $((final_size / 1073741824)) GB" 12 70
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
CLONE_ERRORS=""    # what e2image says, while it copies

# Lets go of the loop device. The system may have activated by itself the volumes (LVM) it found in
# the copy: they hold the loop, and go first. Only those built on this loop, and only if nobody has
# them open (dmsetup refuses otherwise).
p2v_detach_loop() {
    [ -n "$P2V_LOOP" ] || return 0
    local holder name n
    udevadm settle 2>/dev/null || true
    for holder in /sys/block/"${P2V_LOOP##*/}"/holders/* /sys/block/"${P2V_LOOP##*/}"/"${P2V_LOOP##*/}"p*/holders/*; do
        [ -r "$holder/dm/name" ] || continue
        name=$(cat "$holder/dm/name")
        log "The volume $name was activated from the copy: deactivating it"
        dmsetup remove "$name" 2>/dev/null || true
    done
    losetup -d "$P2V_LOOP" 2>/dev/null || true
    for ((n = 0; n < 25; n++)); do
        losetup "$P2V_LOOP" >/dev/null 2>&1 || { P2V_LOOP=""; return 0; }
        sleep 0.2
    done
    log "⚠ $P2V_LOOP is still held by something: it goes away when that lets it go"
    P2V_LOOP=""
}

p2v_release() {
    # what works on the new partition goes first; if it does not go, the partition is left to be seen
    if fit_release; then paste_undo; else PASTE_NUMBER="" PASTE_TABLE=""; fi
    p2v_detach_loop
    if [ -n "$P2V_TEMP_IMAGE" ]; then
        # a loop device attached just before a stop, whose name was never told
        local stray
        for stray in $(losetup -j "$P2V_TEMP_IMAGE" 2>/dev/null | cut -d: -f1); do losetup -d "$stray" 2>/dev/null || true; done
        rm -f "$P2V_TEMP_IMAGE"
    fi
    [ -z "$P2V_OUTPUT" ] || rm -f "$P2V_OUTPUT"
    [ -z "$CLONE_ERRORS" ] || rm -f "$CLONE_ERRORS"
    P2V_LOOP="" P2V_TEMP_IMAGE="" P2V_OUTPUT="" CLONE_ERRORS=""
}

# An image of a disk has the private files of everybody on it: it is made readable by its owner
# only (umask of run_operation), and its owner is who asked for it with sudo.
give_to_user() {
    if [[ "${SUDO_UID:-}" =~ ^[0-9]+$ && "${SUDO_GID:-}" =~ ^[0-9]+$ ]]; then
        chown "$SUDO_UID:$SUDO_GID" "$1" 2>/dev/null || true
    fi
}

# reserve_file PATH: creates it, and fails if it is there already: two clones to the same name
# started together, or a link somebody put in its place.
reserve_file() { ( set -o noclobber; : > "$1" ) 2>/dev/null; }

# publish_image WORK FINAL: the finished image takes its name, unless something took it meanwhile
publish_image() {
    mv -n -- "$1" "$2" 2>/dev/null || true
    if [ -e "$1" ]; then
        log_with_level ERROR "$2 appeared while the image was made: the image is whole, and is $1"
        return 1
    fi
}

p2v_as_shown() {    # bytes as a file manager writes them: 250GB
    numfmt --to=si --round=nearest --format=%.0f --suffix=B "$1"
}

# 0 when a file with a hole takes no space in DIR. exFAT, FAT and some network shares give it all.
dir_keeps_holes() {
    local probe blocks
    probe=$(mktemp "$1/.manzolo-clone-probe.XXXXXX") || return 1
    truncate -s 64M "$probe" 2>/dev/null || true
    blocks=$(stat -c %b "$probe" 2>/dev/null) || blocks=999999
    rm -f "$probe"
    [ "$blocks" -lt 2048 ]
}

# The partitions of a disk that hold data, in the order they are on it: "PATH FIRST_BYTE BYTES".
# The extended partition of an MBR is not one of them (to the kernel it is 1 KiB long): it only
# holds the links to the logical ones, which are copied with what is between the partitions.
p2v_data_partitions() {
    lsblk -bnrpo NAME,START,SIZE,TYPE,PARTTYPE "$1" | sort -k2,2n | while read -r name start size type parttype; do
        case "$parttype" in 0x5|0xf|0x85) continue ;; esac
        [ "$type" = part ] && echo "$name $((start * 512)) $size"
    done
}

# p2v_why_whole DISK: says why the disk is copied whole (zeros apart) and answers 0; answers 1 when
# it can be copied a partition at a time. Leaving out what is in no partition is safe only on a
# disk laid out the plain way: when something does not add up, nothing is left out.
p2v_why_whole() {
    local disk="$1" sector size kernel table offset types=""
    sector=$(blockdev --getss "$disk" 2>/dev/null) && size=$(blockdev --getsize64 "$disk" 2>/dev/null) ||
        { echo "it cannot be measured"; return 0; }
    kernel=$(lsblk -bnrpo NAME,START,SIZE,TYPE,PARTTYPE "$disk" | awk '
        $4 == "part" && $5 !~ /^0x(5|f|85)$/ { n = $1; sub(/.*[^0-9]/, "", n); printf "%d %.0f %.0f\n", n, $2 * 512, $3 }' | sort -n)
    [ -n "$kernel" ] || { echo "it has no partitions"; return 0; }
    table=$(sfdisk -d "$disk" 2>/dev/null |
        sed -nE '/type= *(5|f|85)(,|$)/d; s#^/dev/[^ ]*[^0-9 ]([0-9]+) *: *start= *([0-9]+), *size= *([0-9]+).*#\1 \2 \3#p' |
        awk -v s="$sector" '{ printf "%d %.0f %.0f\n", $1, $2 * s, $3 * s }' | sort -n)
    if [ "$table" != "$kernel" ]; then
        echo "the partition table written on it and the partitions the system sees are not the same"; return 0
    fi
    if ! sort -k2,2n <<< "$kernel" | awk '{ if ($2 + 0 < end) exit 1; end = $2 + $3 }'; then
        echo "it has partitions that overlap"; return 0
    fi
    if [ "$(get_partition_table_type "$disk")" = gpt ]; then
        if [ "$(od -An -tu8 -j "$((sector + 32))" -N 8 "$disk" 2>/dev/null | tr -d ' ')" != "$((size / sector - 1))" ]; then
            echo "the backup of its GPT is not at the end of the disk"; return 0
        fi
        for offset in 450 466 482 498; do
            types+=$(od -An -tx1 -j "$offset" -N 1 "$disk" 2>/dev/null | tr -d ' 0')
        done
        if [ "$types" != ee ]; then
            echo "it has a GPT and an MBR with partitions of its own (hybrid)"; return 0
        fi
    fi
    return 1
}

# The sectors that link the logical partitions of an MBR disk (EBR), as bytes from its start.
# They are between the partitions, where nothing else is worth copying.
p2v_logical_links() {
    local disk="$1" base current type next hops=0 sector
    sector=$(blockdev --getss "$disk" 2>/dev/null) || return 0    # the table counts in sectors of the disk
    base=$(sfdisk -d "$disk" 2>/dev/null | sed -nE 's/.*start= *([0-9]+),.*type=(5|f|85)(,.*)?$/\1/p' | head -n 1)
    [ -n "$base" ] || return 0
    current=$base
    while [ $hops -lt 128 ]; do
        echo "$((current * sector))"
        type=$(od -An -tx1 -j "$((current * sector + 466))" -N 1 "$disk" | tr -d ' ')
        next=$(od -An -tu4 -j "$((current * sector + 470))" -N 4 "$disk" | tr -d ' ')
        case "$type" in 05|0f|85) ;; *) break ;; esac
        [ "${next:-0}" -gt 0 ] || break
        current=$((base + next)); hops=$((hops + 1))
    done
}

# What is outside the partitions, FIRST to END. A short stretch is copied whole: it can hold the
# boot code. So is what comes before the first partition, where GRUB lives, up to 1 GiB. Of a long
# one, the space nobody has given to a partition, only the two ends: the rest is what was left
# there by partitions deleted long ago, and would fill the image.
P2V_GAP_WHOLE=$((64 * 1024 * 1024))
P2V_GAP_FIRST=$((1024 * 1024 * 1024))
P2V_GAP_END=$((16 * 1024 * 1024))

# p2v_gap_bytes FIRST END: how many bytes of that stretch are copied
p2v_gap_bytes() {
    local size=$(($2 - $1)) limit=$P2V_GAP_WHOLE
    [ "$1" -ne 0 ] || limit=$P2V_GAP_FIRST
    if [ "$size" -le "$limit" ]; then echo "$size"; else echo $((2 * P2V_GAP_END)); fi
}

p2v_copy_outside() {
    local source="$1" target="$2" first="$3" end="$4" size=$(($4 - $3))
    if [ "$(p2v_gap_bytes "$first" "$end")" -eq "$size" ]; then
        log "Copying what is outside the partitions: bytes $first to $end"
        copy_range "$source" "$target" "$first" "$size" sparse
        return
    fi
    log "Free space from byte $first to $end, in no partition: $((size / 1048576)) MiB not copied"
    copy_range "$source" "$target" "$first" "$P2V_GAP_END" sparse &&
        copy_range "$source" "$target" "$((end - P2V_GAP_END))" "$P2V_GAP_END" sparse
}

# The table of a disk without the names of its devices, to compare two of them. Fails when it
# cannot be read: two tables that cannot be read are not two equal tables.
p2v_table() {
    local table
    table=$(sfdisk -d "$1" 2>/dev/null) && [ -n "$table" ] || return 1
    grep -v '^device:' <<< "$table" | sed -E 's#^/dev/[^ ]*[^0-9 ]([0-9]+) *:#\1:#'
}
p2v_same_table() {
    local one other
    one=$(p2v_table "$1") && other=$(p2v_table "$2") && [ "$one" = "$other" ]
}

p2v_is_partition() { [ -e "/sys/class/block/${1##*/}/partition" ]; }

# The image of one partition is a disk with a table and that partition alone, from its first
# megabyte: any program that opens images of disks opens it, and it can be written on a disk.
P2V_ALONE_START=1048576

# p2v_table_for_one PARTITION DISK: the table of that image, on DISK. Kind, name, flags and
# identifier of the partition are those it has.
p2v_table_for_one() {
    local source="$1" disk="$2" parent number table kind sector bytes name attrs uuid
    parent=/dev/$(lsblk -dno PKNAME "$source") && number=$(partition_number "$source") || return 1
    sector=$(blockdev --getss "$source") && bytes=$(blockdev --getsize64 "$source") || return 1
    table=$(blkid -p -o value -s PTTYPE "$parent" 2>/dev/null || true)
    case "$table" in gpt|dos) ;; *) table=gpt ;; esac
    kind=$(paste_kind "$source" "$(get_filesystem_type "$source")" "$table")
    [ -n "$kind" ] || { log_with_level ERROR "The kind of $source is not known"; return 1; }
    # of an MBR, the identifier of the disk and the mark of the partition to start from: its PARTUUID
    # is that identifier and its number, so it is the same only for the first partition of a disk
    local line id="" boot=""
    if [ "$table" = dos ]; then
        id=$(LC_ALL=C sfdisk -d "$parent" 2>/dev/null | sed -n 's/^label-id: *//p')
        line=$(LC_ALL=C sfdisk -d "$parent" 2>/dev/null | grep "^$source *:" || true)
        [[ "$line" != *bootable* ]] || boot=", bootable"
    fi
    printf 'label: %s\n%sstart=%s, size=%s, type=%s%s\n' "$table" "${id:+label-id: $id
}" $((P2V_ALONE_START / sector)) $((bytes / sector)) "$kind" "$boot" \
        | sfdisk -q "$disk" >> "$LOGFILE" 2>&1 || return 1
    [ "$table" = gpt ] || return 0
    name=$(lsblk -dno PARTLABEL "$source" 2>/dev/null || true)
    uuid=$(lsblk -dno PARTUUID "$source" 2>/dev/null || true)
    attrs=$(LC_ALL=C sfdisk --part-attrs "$parent" "$number" 2>/dev/null || true)
    if [ -n "$name" ]; then sfdisk -q --part-label "$disk" 1 "$name" >> "$LOGFILE" 2>&1 || return 1; fi
    if [ -n "$uuid" ]; then sfdisk -q --part-uuid "$disk" 1 "$uuid" >> "$LOGFILE" 2>&1 || return 1; fi
    if [ -n "$attrs" ]; then sfdisk -q --part-attrs "$disk" 1 "$attrs" >> "$LOGFILE" 2>&1 || return 1; fi
}

# About how much the image being built takes: the used blocks where the tool of the filesystem
# knows them, else the whole partition; everything, for a disk that is copied whole.
p2v_bytes_to_copy() {
    local total=0 name first bytes used cursor=0 size
    size=$(blockdev --getsize64 "$1")
    if p2v_is_partition "$1"; then
        case "$(get_filesystem_type "$1")" in
            ext2|ext3|ext4|ntfs) used=$(get_filesystem_used_space "$1"); echo "${used:-$size}" ;;
            swap) echo 0 ;;
            *) echo "$size" ;;
        esac
        return
    fi
    if p2v_why_whole "$1" >/dev/null; then echo "$size"; return; fi
    while read -r name first bytes; do
        [ "$first" -le "$cursor" ] || total=$((total + $(p2v_gap_bytes "$cursor" "$first")))
        [ "$((first + bytes))" -le "$cursor" ] || cursor=$((first + bytes))
        case "$(get_filesystem_type "$name")" in
            ext2|ext3|ext4|ntfs) used=$(get_filesystem_used_space "$name"); total=$((total + ${used:-$bytes})) ;;
            swap) ;;
            *) total=$((total + bytes)) ;;
        esac
    done < <(p2v_data_partitions "$1")
    [ "$size" -le "$cursor" ] || total=$((total + $(p2v_gap_bytes "$cursor" "$size")))
    echo "$total"
}

# Smart mode: an image as large as the disk in which only what is used takes space.
# Every partition is copied with the tool of its filesystem (only the used blocks) or byte by
# byte, skipping the zeros; of what is outside the partitions, the boot code, the partition table,
# the space where GRUB lives and the links to the logical partitions. The source is only read. One piece that cannot be copied and there is no image: never a clone with a hole in it.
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
    local alone=no
    if p2v_is_partition "$source_device"; then
        alone=yes
        partitions=("$source_device $P2V_ALONE_START $device_size")
        # room for the table before it, and for the spare copy of a GPT after it
        device_size=$((P2V_ALONE_START + (device_size + 1048575) / 1048576 * 1048576 + 1048576))
    else
        mapfile -t partitions < <(p2v_data_partitions "$source_device")
    fi

    if [ "$DRY_RUN" = true ]; then
        log "🧪 DRY RUN - Would build ${dest_file}.raw ($device_size bytes, sparse) and copy:"
        local line
        for line in "${partitions[@]}"; do
            log "🧪 DRY RUN -   partition ${line%% *} ($(get_filesystem_type "${line%% *}"))"
        done
        log "🧪 DRY RUN - Would convert it to $dest_format: $dest_file"
        return 0
    fi

    # beside the destination, where the space for an image is: /tmp is often memory
    P2V_TEMP_IMAGE="${dest_file}.raw"
    if ! reserve_file "$P2V_TEMP_IMAGE"; then
        log_with_level ERROR "$P2V_TEMP_IMAGE is already there (an interrupted clone?): remove it and try again"
        P2V_TEMP_IMAGE=""
        return 1
    fi
    if ! truncate -s "$device_size" "$P2V_TEMP_IMAGE"; then
        log_with_level ERROR "Cannot create $P2V_TEMP_IMAGE"
        p2v_release; return 1
    fi
    chmod 600 "$P2V_TEMP_IMAGE"
    # with the sectors of the disk: on one of 4096 bytes the table would not be read
    if ! P2V_LOOP=$(losetup -P --sector-size "$(blockdev --getss "$source_device")" --find --show "$P2V_TEMP_IMAGE"); then
        log_with_level ERROR "Cannot attach $P2V_TEMP_IMAGE to a loop device"
        P2V_LOOP=""; p2v_release; return 1
    fi
    log "Building the image on $P2V_LOOP"
    log "$(basename "$P2V_TEMP_IMAGE") looks as big as the disk ($(p2v_as_shown "$device_size")), but it is mostly empty: it takes only what is copied"

    # 1. what counts outside the partitions. A disk that is not laid out the plain way, or whose
    # table does not come out the same in the image, is copied whole: nothing of it is left out.
    local cursor=0 line name first bytes reason whole=no
    if [ "$alone" = yes ]; then
        if ! p2v_table_for_one "$source_device" "$P2V_LOOP"; then
            log_with_level ERROR "The partition table of the image could not be written: no image is made"
            p2v_release; return 1
        fi
    elif reason=$(p2v_why_whole "$source_device"); then
        whole=yes
    else
        for line in "${partitions[@]}" "end $device_size 0"; do
            read -r name first bytes <<< "$line"
            if [ "$first" -gt "$cursor" ]; then
                if ! p2v_copy_outside "$source_device" "$P2V_LOOP" "$cursor" "$first"; then
                    p2v_release; return 1
                fi
            fi
            [ "$((first + bytes))" -gt "$cursor" ] && cursor=$((first + bytes))
        done
        for first in $(p2v_logical_links "$source_device"); do
            if ! copy_range "$source_device" "$P2V_LOOP" "$first" "$(blockdev --getss "$source_device")"; then
                p2v_release; return 1
            fi
        done
        if ! p2v_same_table "$P2V_LOOP" "$source_device"; then
            reason="its partition table is not one that can be rebuilt a piece at a time"
            whole=yes
        fi
    fi
    if [ "$whole" = yes ]; then
        log "⚠ $source_device is copied whole, zeros apart: $reason"
        if ! copy_range "$source_device" "$P2V_LOOP" 0 "$device_size" sparse; then
            p2v_release; return 1
        fi
        partitions=()
    fi

    # 2. the partitions, now that the image has the table
    partprobe "$P2V_LOOP" 2>/dev/null || true
    udevadm settle 2>/dev/null || sleep 2
    local target fs_type count status
    for line in "${partitions[@]}"; do
        read -r name first bytes <<< "$line"
        if [ "$alone" = yes ]; then target=$(partition_path "$P2V_LOOP" 1)
        else target=$(partition_path "$P2V_LOOP" "$(partition_number "$name")"); fi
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
            ext2|ext3|ext4) clone_ext_filesystem "$name" "$target" "$fs_type" sparse || status=1 ;;
            ntfs)           clone_ntfs_filesystem "$name" "$target" sparse || status=1 ;;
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
    # the partitions were written through the table: it is looked at again, now that all is there
    if [ "$whole" = no ] && [ "$alone" = no ] && ! p2v_same_table "$P2V_LOOP" "$source_device"; then
        log_with_level ERROR "The image no longer has the partition table of $source_device: no image is made"
        p2v_release; return 1
    fi
    p2v_detach_loop

    # 3. to the format that was asked for. A raw image is the one that was built: it takes the name.
    P2V_OUTPUT="$dest_file"
    if [ "$dest_format" = raw ]; then
        mv -f -- "$P2V_TEMP_IMAGE" "$dest_file" || { p2v_release; return 1; }
        P2V_TEMP_IMAGE=""
    else
        log "The .raw file took $(p2v_as_shown "$(du -B1 "$P2V_TEMP_IMAGE" | cut -f1)") on the disk"
        log "Converting to $dest_format format..."
        local convert_opts=()
        case "$dest_format" in
            qcow2) convert_opts=(-c -o cluster_size=65536) ;;
            vmdk)  convert_opts=(-o adapter_type=lsilogic) ;;
            vdi)   convert_opts=(-o static=off) ;;
            vpc)   convert_opts=(-o force_size=on) ;;    # the size of the disk, not the next one with whole cylinders
        esac
        if ! run_log qemu-img convert -p "${convert_opts[@]}" -f raw -O "$dest_format" "$P2V_TEMP_IMAGE" "$dest_file"; then
            log_with_level ERROR "Conversion failed"
            p2v_release; return 1
        fi
        log "Comparing the image with what was copied..."
        if ! run_log qemu-img compare -f raw -F "$dest_format" "$P2V_TEMP_IMAGE" "$dest_file"; then
            log_with_level ERROR "The image is not equal to what was copied: no image is made"
            p2v_release; return 1
        fi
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
