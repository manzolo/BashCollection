#!/bin/bash

# Function to resize LVM
resize_lvm() {
    local vg_lv=$1
    local luks_device=$2
    
    log "Resizing LVM: $vg_lv"
    (
        echo 0
        echo "# Resizing LVM..."
        if [ -n "$luks_device" ]; then
            echo 20
            echo "# Resizing PV..."
            pvresize "$luks_device" 2>>"$LOG_FILE" || {
                log "Error resizing PV: $(tail -n 1 "$LOG_FILE")"
                exit 1
            }
            local luks_name=$(basename "$luks_device" | sed 's|^mapper/||')
            echo 40
            echo "# Resizing LUKS..."
            cryptsetup resize "$luks_name" 2>>"$LOG_FILE" || {
                log "Error resizing LUKS: $(tail -n 1 "$LOG_FILE")"
                exit 1
            }
        fi
        echo 60
        echo "# Extending LV..."
        lvextend -l +100%FREE "/dev/$vg_lv" 2>>"$LOG_FILE" || {
            log "Error resizing LV: $(tail -n 1 "$LOG_FILE")"
            exit 1
        }
        echo 80
        echo "# Checking filesystem..."
        local fs_type=$(blkid -o value -s TYPE "/dev/$vg_lv" 2>/dev/null)
        case "$fs_type" in
            "ext2"|"ext3"|"ext4")
                e2fsck -f -y "/dev/$vg_lv" >/dev/null 2>&1 || true
                echo 90
                echo "# Resizing ext filesystem..."
                resize2fs -p "/dev/$vg_lv" >/dev/null 2>>"$LOG_FILE" || exit 1
                ;;
            "xfs")
                echo 100
                echo "# XFS detected, manual resize needed"
                exit 2
                ;;
        esac
        echo 100
        echo "# Done!"
        sleep 1
    ) | whiptail --gauge "Resizing LVM..." 8 50 0
    
    # Status of the work, not of the gauge
    local result=${PIPESTATUS[0]}
    if [ $result -eq 0 ]; then
        LVM_ACTIVE+=("/dev/$vg_lv")
        log "LVM resize completed successfully"
        whiptail --msgbox "LVM resizing completed successfully!" 8 50
        return 0
    elif [ $result -eq 2 ]; then
        log "XFS detected, manual resize suggested"
        whiptail --msgbox "XFS detected. After mounting, use:\nxfs_growfs /mount/path" 10 60
        return 0
    else
        log "LVM resize failed"
        whiptail --msgbox "Error resizing the LV. Check log: $LOG_FILE" 8 50
        return 1
    fi
}

# Function to resize an ext filesystem
resize_ext_filesystem() {
    local device_path=$1
    
    if ! command -v e2fsck &> /dev/null || ! command -v resize2fs &> /dev/null; then
        log "e2fsck or resize2fs not found. Aborting."
        whiptail --msgbox "Error: e2fsck or resize2fs not found.\nPlease install 'e2fsprogs' with:\nsudo apt install e2fsprogs" 10 60
        return 1
    fi
    
    log "Attempting to resize ext filesystem on $device_path"
    
    (
        echo 0
        echo "# Step 1/3: Checking filesystem consistency..."
        e2fsck -f -p "$device_path" 2>>"$LOG_FILE"
        if [ $? -gt 1 ]; then
            log "Filesystem check failed with critical errors on $device_path"
            echo 100
            echo "# Filesystem check failed."
            sleep 2
            exit 1
        fi
        
        echo 40
        echo "# Step 2/3: Resizing filesystem to the maximum size..."
        # the status is the one of the command: "local x=$(...)" would give the one of "local"
        local resize_output resize_status
        resize_output=$(resize2fs -p "$device_path" 2>&1); resize_status=$?
        if [ $resize_status -ne 0 ]; then
            log "resize2fs failed on $device_path: $resize_output"
            echo 100
            echo "# Filesystem resize failed."
            sleep 2
            exit 1
        fi
        
        echo 80
        echo "# Step 3/3: Verifying resize..."
        local final_check check_status
        final_check=$(e2fsck -n "$device_path" 2>&1); check_status=$?
        if [ $check_status -gt 1 ]; then
            log "Post-resize check failed with errors on $device_path: $final_check"
            echo 100
            echo "# Post-resize check failed."
            sleep 2
            exit 2
        fi
        
        echo 100
        echo "# Filesystem resized successfully!"
        log "Filesystem on $device_path resized successfully"
        sleep 1
    ) | whiptail --gauge "Resizing ext filesystem..." 8 50 0

    # Status of the work, not of the gauge
    local result=${PIPESTATUS[0]}
    
    if [ $result -eq 0 ]; then
        whiptail --msgbox "Ext filesystem resized successfully!" 8 60
        return 0
    elif [ $result -eq 2 ]; then
        # it is larger, and it is not sound: not a success, and not to be started as it is
        whiptail --title "Filesystem errors" --msgbox "The filesystem was resized, but the check that follows found errors in it.\n\nRepair it before the image is started or mounted: with the image attached (qemu-nbd -c), run e2fsck -f on the partition.\n\nDetails: $LOG_FILE" 14 72
        return 1
    else
        whiptail --msgbox "Error resizing ext filesystem.\nCheck the log file for details." 10 60
        return 1
    fi
}

# Funzione principale semplificata
advanced_resize() {
    local file=$1
    local size=$2
    
    log "Starting advanced_resize for $file to $size"
    
    # Controlli preliminari
    if ! check_file_lock "$file"; then
        log "File lock failed"
        return 1
    fi
    
    # Asked before the backup: qemu-img changes the size of these formats only
    local format
    format=$(detect_format "$file")
    case "${format:-raw}" in
        raw|qcow2|qed) ;;
        *)
            log "Resize refused: qemu-img cannot resize the format $format"
            whiptail --msgbox "A $format image cannot be resized: QEMU does it only for qcow2 and raw.\n\nConvert it first, then resize the copy:\nqemu-img convert -p -O qcow2 IMAGE NEW.qcow2" 12 72
            return 1
            ;;
    esac

    # Backup
    if ! handle_backup "$file"; then
        return 1
    fi
    
    # Controllo spazio
    if ! check_free_space "$file" "$size"; then
        return 1
    fi
    
    # Resize dell'immagine
    if ! resize_disk_image "$file" "$size"; then
        return 1
    fi
    
    # Connessione NBD e resize partizioni
    local resize_status=0
    resize_partitions "$file" || resize_status=$?
    if [ $resize_status -eq 2 ]; then
        log "Image and partition resized, not what is inside: $file"
        whiptail --msgbox "The image and the partition are now $size, but what is INSIDE the partition still has its old size.\n\nThe space is there: grow it from the system itself, or with GParted Live." 12 72
        return 2
    elif [ $resize_status -ne 0 ]; then
        return 1
    fi
    
    log "Resize completed for $file to $size"
    whiptail --msgbox "Resizing completed!\n\nFile: $(basename "$file")\nNew size: $size\n\nVerify the result with analysis or QEMU test." 12 70
    return 0
}

# Resize dell'immagine disco
resize_disk_image() {
    local file=$1
    local size=$2
    
    local format=$(detect_format "$file")
    if [ -z "$format" ]; then
        format="raw"
    fi
    
    (
        echo 0
        echo "# Resizing image to $size... This may take time."
        log "Resizing image with qemu-img"
        timeout 60 qemu-img resize -f "$format" "$file" "$size" 2>>"$LOG_FILE"
        local rc=$?          # read it before `echo 100` overwrites $?
        echo 100
        if [ $rc -eq 0 ]; then
            echo "# Resize completed!"
            log "Image resized successfully"
            sleep 1
        else
            echo "# Resize failed."
            log "Resize failed: $(tail -n 1 "$LOG_FILE")"
            sleep 2
            exit 1
        fi
    ) | whiptail --gauge "Resizing image..." 8 50 0

    # Status of the work, not of the gauge: `$?` here would be whiptail's
    if [ "${PIPESTATUS[0]}" -ne 0 ]; then
        whiptail --msgbox "Error resizing the image. Check log: $LOG_FILE" 8 50
        return 1
    fi
    return 0
}

# Gestione connessione NBD e resize partizioni
resize_partitions() {
    local file=$1
    local format=$(detect_format "$file")
    if [ -z "$format" ]; then
        format="raw"
    fi
    
    if ! connect_nbd "$file" "$format"; then
        whiptail --msgbox "NBD connection error." 8 50
        return 1
    fi
    
    sleep 2
    
    if [ ! -b "$NBD_DEVICE" ]; then
        log "NBD device not found after connect"
        whiptail --msgbox "Error: The NBD device $NBD_DEVICE does not exist. Check the connection." 10 70
        release_nbd_session
        return 1
    fi
    
    # Controllo Windows e selezione partizione
    if ! handle_windows_detection_and_partition_selection; then
        release_nbd_session
        return 1
    fi
    
    # Resize partizione e filesystem
    local resize_status=0
    resize_selected_partition || resize_status=$?
    
    release_nbd_session || return 1
    return $resize_status
}

# Resize partizione selezionata
resize_selected_partition() {
    (
        echo 0
        echo "# Resizing partition $selected_partition..."
        
        if [ "$is_last_partition" = false ] && detect_windows_image "$NBD_DEVICE"; then
            echo 100
            echo "# Non-last partition in Windows image, needs GParted"
            log "Non-last partition selected in Windows image"
            sleep 2
            exit 2
        fi
        
        if ! resize_partition_table; then
            log "Partition resize failed: $(tail -n 1 "$LOG_FILE")"
            echo 100
            echo "# Partition resize failed"
            sleep 2
            exit 1
        fi
        
        echo 100
        echo "# Partition resized!"
        sleep 1
    ) | whiptail --gauge "Resizing partition..." 8 50 0

    # Status of the work, not of the gauge (see resize_disk_image)
    local part_result=${PIPESTATUS[0]}
    if [ $part_result -eq 2 ]; then
        whiptail --title "Complex Layout" --yesno "Selected partition is not the last one in a Windows image.\nUse GParted Live to move partitions?" 10 60
        # the image must be free before a VM opens it
        if [ $? -eq 0 ] && release_nbd_session; then
            gparted_boot "$file"
        fi
        return 1
    elif [ $part_result -ne 0 ]; then
        whiptail --title "WARNING: Partition Resize Failed" --yesno "Automatic resizing failed (common for Windows layouts).\n\nLaunch GParted Live to resize manually?" 12 80
        # the image must be free before a VM opens it
        if [ $? -eq 0 ] && release_nbd_session; then
            gparted_boot "$file"
        fi
        return 1
    fi
    
    # Resize filesystem: 2 when the partition grew and what is inside is left to the user
    resize_filesystem_on_partition
}

# Identity of a GPT partition that a resize must never change:
# first sector, type GUID, unique GUID, name. One line, empty if unreadable.
_gpt_partition_identity() {
    sgdisk --info="$2" "$1" 2>/dev/null | awk '
        /^Partition GUID code:/   {type=$4}
        /^Partition unique GUID:/ {uniq=$4}
        /^First sector:/          {first=$3}
        /^Partition name:/        {sub(/^Partition name: /, ""); name=$0}
        END {if (type != "" && first != "") print first, type, uniq, name}'
}

_partition_last_sector() {
    sgdisk --info="$2" "$1" 2>/dev/null | awk '/^Last sector:/ {print $3}'
}

# Grow the selected partition to the end of the disk.
#
# The partition is resized in place (parted resizepart), never deleted and
# recreated: until 4.0.2 the GPT path ran `sgdisk --delete --new N:0:0
# --typecode N:0700`, which could move the start sector, replaced the unique
# GUID (breaking PARTUUID= in fstab and boot entries) and turned any Linux,
# LVM or LUKS partition into "Microsoft basic data". On GPT the identity of
# the partition is read before and after, and any difference is an error.
resize_partition_table() {
    local partition_table=""
    local parted_output=$(timeout 30 parted -s "$NBD_DEVICE" print 2>>"$LOG_FILE")

    if echo "$parted_output" | grep -q "gpt"; then
        partition_table="gpt"
    elif echo "$parted_output" | grep -q "msdos"; then
        partition_table="msdos"
    fi

    local before="" last_before=""
    if [ "$partition_table" = "gpt" ]; then
        if ! command -v sgdisk &> /dev/null; then
            log "sgdisk not found: cannot relocate the backup GPT header (install gdisk)"
            return 1
        fi
        before=$(_gpt_partition_identity "$NBD_DEVICE" "$selected_partition")
        last_before=$(_partition_last_sector "$NBD_DEVICE" "$selected_partition")
        if [ -z "$before" ]; then
            log "Cannot read GPT entry $selected_partition on $NBD_DEVICE: not resizing"
            return 1
        fi
        log "GPT entry $selected_partition before: $before (last sector $last_before)"
        echo 25
        echo "# Moving backup GPT header to the end of the disk..."
        # After the image has grown the backup header is in the middle of the
        # disk: it has to move before any partition can use the new space
        if ! sgdisk --move-second-header "$NBD_DEVICE" >>"$LOG_FILE" 2>&1; then
            log "sgdisk --move-second-header failed"
            return 1
        fi
    fi

    echo 50
    echo "# Resizing partition $selected_partition..."
    if ! parted --script "$NBD_DEVICE" resizepart "$selected_partition" 100% >>"$LOG_FILE" 2>&1; then
        log "parted resizepart $selected_partition failed"
        return 1
    fi

    if [ "$partition_table" = "gpt" ]; then
        local after last_after
        after=$(_gpt_partition_identity "$NBD_DEVICE" "$selected_partition")
        last_after=$(_partition_last_sector "$NBD_DEVICE" "$selected_partition")
        log "GPT entry $selected_partition after:  $after (last sector $last_after)"
        if [ "$after" != "$before" ]; then
            log "ERROR: partition $selected_partition changed identity during resize (before: $before | after: $after)"
            return 1
        fi
        if [ -z "$last_after" ] || [ "$last_after" -lt "$last_before" ]; then
            log "ERROR: partition $selected_partition shrank (last sector $last_before -> $last_after)"
            return 1
        fi
    fi

    echo 75
    echo "# Updating partition table..."
    # The table on the disk is right; if the kernel does not read it again, the filesystem
    # would be resized against the old size of the partition
    if ! partprobe "$NBD_DEVICE" 2>>"$LOG_FILE"; then
        log "ERROR: the partition table was written but the kernel did not read it again (partprobe failed)"
        return 1
    fi
    sleep 2
    log "Partition resize success"
    return 0
}

# Resize filesystem sulla partizione
resize_filesystem_on_partition() {
    log "Preparing to resize filesystem on selected partition $selected_partition"
    
    local target_dev="${NBD_DEVICE}p${selected_partition}"
    if ! _nbd_is_blockdev "$target_dev"; then
        log "Error: Target device $target_dev not found after partition resize."
        whiptail --msgbox "Error: Could not find the selected partition after resizing. The partition table might be corrupted. You may need to use GParted Live." 15 80
        return 1
    fi
    
    local fs_type=$(blkid -o value -s TYPE "$target_dev" 2>/dev/null)
    
    # The answer is the one of the filesystem: a resize that failed is not a resize done.
    # One this tool cannot grow (LUKS, LVM...) is a job half done, and is called so.
    case "$fs_type" in
        "ext2"|"ext3"|"ext4")
            resize_ext_filesystem "$target_dev" || return 1
            ;;
        "ntfs")
            resize_ntfs_filesystem "$target_dev" || return 1
            ;;
        "btrfs")
            resize_btrfs_filesystem "$target_dev" || return 1
            ;;
        "xfs")
            resize_xfs_filesystem "$target_dev" || return 1
            ;;
        *)
            handle_unsupported_filesystem "$fs_type"
            return 2
            ;;
    esac

    return 0
}

# Resize filesystem NTFS
resize_ntfs_filesystem() {
    local target_dev=$1
    
    if command -v ntfsresize &> /dev/null && command -v ntfsfix &> /dev/null; then
        (
            echo 0
            echo "# Checking NTFS consistency..."
            ntfsfix --clear-dirty "$target_dev" >/dev/null 2>&1
            echo 30
            echo "# Running chkdsk equivalent..."
            ntfsfix --no-action "$target_dev" >"$VMDM_RUN_DIR/ntfs_check.log" 2>&1
            echo 60
            echo "# Resizing NTFS..."
            local ntfs_output final_output final_status
            # The status says how the simulation went. Its words do not: growing, it never writes
            # "successfully would be resized", and no NTFS was ever grown looking for that.
            if ntfs_output=$(ntfsresize --force --no-action "$target_dev" 2>&1); then
                echo 80
                echo "# Applying resize..."
                final_output=$(ntfsresize --force "$target_dev" 2>&1); final_status=$?
                echo 100
                if [ $final_status -eq 0 ]; then
                    echo "# NTFS resized successfully!"
                    log "NTFS resize successful: $final_output"
                    sleep 1
                else
                    echo "# NTFS resize failed"
                    log "NTFS resize failed: $final_output"
                    sleep 2
                    exit 1
                fi
            else
                echo 100
                echo "# NTFS resize simulation failed"
                log "NTFS simulation failed: $ntfs_output"
                sleep 2
                exit 1
            fi
        ) | whiptail --gauge "Resizing NTFS filesystem..." 8 50 0

        # Status of the work, not of the gauge
        local ntfs_result=${PIPESTATUS[0]}
        rm -f "$VMDM_RUN_DIR/ntfs_check.log"
        if [ "$ntfs_result" -eq 0 ]; then
            whiptail --msgbox "NTFS resized successfully!" 8 60
        else
            whiptail --msgbox "Error resizing NTFS: the partition is larger, the filesystem is not.\n\nThe log has what ntfsresize said: $LOG_FILE\n\nTry booting in Windows and running:\nchkdsk /f C:\n\nOr use GParted Live." 15 70
            return 1
        fi
    else
        log "ntfs-3g tools missing"
        whiptail --msgbox "ntfs-3g tools missing. Install with:\nsudo apt install ntfs-3g" 10 60
        return 1
    fi
}

# Grows a filesystem that can only be grown while mounted (btrfs, XFS): it is mounted on a
# folder of this run, grown, and unmounted.
#   grow_mounted_filesystem DEVICE NAME COMMAND...   (the mount point is added to COMMAND)
grow_mounted_filesystem() {
    local target_dev=$1 fs_name=$2
    shift 2
    local mount_dir status=0

    if ! command -v "$1" &> /dev/null; then
        whiptail --msgbox "'$1' not found: the partition is larger, the $fs_name filesystem is not.\n\nInstall the tools of $fs_name and grow it by hand, mounted." 10 70
        return 1
    fi
    mount_dir=$(mktemp -d "${VMDM_MOUNT_BASE:-/mnt}/vdm_grow_XXXXXX") || return 1
    (
        echo 10
        echo "# Mounting the $fs_name filesystem..."
        if ! mount -o nosuid,nodev "$target_dev" "$mount_dir" 2>>"$LOG_FILE"; then
            log "Cannot mount $target_dev to grow it"
            exit 1
        fi
        echo 50
        echo "# Growing the $fs_name filesystem..."
        "$@" "$mount_dir" >>"$LOG_FILE" 2>&1 || status=1
        umount "$mount_dir" 2>>"$LOG_FILE" || { log "Cannot unmount $mount_dir"; status=1; }
        echo 100
        exit $status
    ) | whiptail --gauge "Resizing $fs_name filesystem..." 8 50 0
    status=${PIPESTATUS[0]}   # of the work, not of the gauge
    rmdir "$mount_dir" 2>/dev/null

    if [ "$status" -eq 0 ]; then
        log "$fs_name filesystem on $target_dev grown"
        whiptail --msgbox "$fs_name filesystem resized successfully!" 8 60
    else
        whiptail --msgbox "Error resizing $fs_name: the partition is larger, the filesystem is not.\n\nThe log has the details: $LOG_FILE" 10 70
        return 1
    fi
}

# btrfs: nothing is "repaired" first (btrfs check --repair is for a filesystem that is known to
# be broken, and can break a sound one)
resize_btrfs_filesystem() {
    grow_mounted_filesystem "$1" Btrfs btrfs filesystem resize max
}

resize_xfs_filesystem() {
    grow_mounted_filesystem "$1" XFS xfs_growfs
}
