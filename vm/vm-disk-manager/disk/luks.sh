open_luks() {
    local luks_part=$1
    local mapper_name="luks_$(basename "$luks_part" | sed 's/[^a-zA-Z0-9]/_/g')_$$"
    local max_attempts=3
    
    log "Attempting to open LUKS partition: $luks_part"
    
    if ! cryptsetup isLuks "$luks_part" 2>/dev/null; then
        log "Error: $luks_part is not a valid LUKS partition"
        whiptail --msgbox "Error: Not a valid LUKS partition\n$luks_part" 10 60 3>&1 1>&2 2>&3
        return 1
    fi
    
    local luks_info=$(cryptsetup luksDump "$luks_part" 2>/dev/null | head -10)
    local luks_version=$(echo "$luks_info" | grep "Version:" | awk '{print $2}' || echo "Unknown")
    local cipher=$(echo "$luks_info" | grep "Cipher name:" | awk '{print $3}' || echo "Unknown")
    
    if ! whiptail --title "LUKS Partition Detected" --yesno \
        "LUKS encrypted partition found:\n\nDevice: $luks_part\nVersion: LUKS$luks_version\nCipher: $cipher\n\nDo you want to unlock this partition?" 14 70 3>&1 1>&2 2>&3; then
        log "User declined to open LUKS partition"
        return 1
    fi
    
    for attempt in $(seq 1 $max_attempts); do
        log "LUKS unlock attempt $attempt/$max_attempts"
        
        local password=""
        # Ripristino I/O per la passwordbox
        password=$(whiptail --title "LUKS Password - Attempt $attempt/$max_attempts" \
            --passwordbox "Enter password for encrypted partition:\n$luks_part" \
            12 70 3>&1 1>&2 2>&3)
        local whiptail_exit=$?
        
        if [[ $whiptail_exit -ne 0 ]]; then
            log "Password input cancelled by user"
            return 1
        fi
        
        if [[ -z "$password" ]]; then
            log "Empty password provided on attempt $attempt"
            if [[ $attempt -lt $max_attempts ]]; then
                whiptail --msgbox "Empty password. Please try again.\n\nAttempt $attempt of $max_attempts" 10 50 3>&1 1>&2 2>&3
                continue
            else
                whiptail --msgbox "No password provided. Aborting LUKS unlock." 8 50 3>&1 1>&2 2>&3
                return 1
            fi
        fi
        
        # The password goes to cryptsetup through a pipe, written by the shell itself: it is never
        # a file (an unlock that is interrupted would leave it on the disk) nor an argument
        local luks_error=""
        luks_error=$(printf '%s' "$password" | timeout 30 cryptsetup luksOpen "$luks_part" "$mapper_name" --key-file - 2>&1 >/dev/null)
        local luks_status=$?
        unset password
        if [ $luks_status -eq 0 ]; then
            LUKS_MAPPED+=("$mapper_name")
            log "LUKS partition successfully opened: /dev/mapper/$mapper_name"
            echo "/dev/mapper/$mapper_name"
            return 0
        else
            [ $luks_status -ne 124 ] || luks_error="timeout"
            log "LUKS unlock attempt $attempt failed: ${luks_error:-Unknown error}"
            
            if [[ $attempt -lt $max_attempts ]]; then
                local retry_msg="Failed to unlock LUKS partition.\n\n"
                if [[ "$luks_error" == *"No key available"* ]] || [[ "$luks_error" == *"incorrect passphrase"* ]]; then
                    retry_msg+="❌ Incorrect password."
                elif [[ "$luks_error" == *"timeout"* ]]; then
                    retry_msg+="⏰ Operation timed out."
                else
                    retry_msg+="⚠️  Error: ${luks_error:0:100}"
                fi
                retry_msg+="\n\nAttempt $attempt of $max_attempts"
                retry_msg+="\nWould you like to try again?"
                
                if whiptail --title "LUKS Unlock Failed" --yesno "$retry_msg" 14 60 3>&1 1>&2 2>&3; then
                    continue
                else
                    log "User chose not to retry LUKS unlock"
                    return 1
                fi
            else
                whiptail --msgbox "❌ Failed to unlock LUKS partition after $max_attempts attempts.\n\nLast error: ${luks_error:0:150}" 12 70 3>&1 1>&2 2>&3
                return 1
            fi
        fi
    done
    
    return 1
}

# The volume groups with a physical volume on what this run attached: the NBD device given, or a
# LUKS mapping opened from it. Only these are ours: the others on this PC (the running system, the
# disks of another tool) are never activated nor deactivated here.
own_volume_groups() {
    local device=$1 pv vg
    [ -n "$device" ] || return 0
    pvs --noheadings -o pv_name,vg_name 2>/dev/null | while read -r pv vg; do
        [ -n "$vg" ] || continue
        if lsblk -nspo PATH "$pv" 2>/dev/null | grep -qx "$device"; then
            echo "$vg"
        fi
    done | sort -u
}

# Activates the volume groups found on the NBD device of this run, and records them in OWN_VGS
activate_own_volume_groups() {
    local vg
    pvscan --cache &>>"$LOG_FILE" || true
    while read -r vg; do
        [ -n "$vg" ] || continue
        log "Activating volume group of the image: $vg"
        # recorded before: one activated only in part (a volume failed) is still ours to close
        [[ " ${OWN_VGS[*]} " == *" $vg "* ]] || OWN_VGS+=("$vg")
        vgchange -ay "$vg" &>>"$LOG_FILE" || return 1
    done < <(own_volume_groups "$NBD_DEVICE")
}

# Deactivates the volume groups this run activated (OWN_VGS), and no other. One that does not go
# (a volume is still in use) stays in the list: it is still ours to close.
cleanup_lvm_volumes() {
    local vg left=()
    for vg in "${OWN_VGS[@]}"; do
        [ -n "$vg" ] || continue
        log "Deactivating volume group: $vg"
        if ! vgchange -an "$vg" &>>"$LOG_FILE"; then
            log "Volume group $vg is still in use"
            left+=("$vg")
        fi
    done
    OWN_VGS=("${left[@]}")
    [ ${#OWN_VGS[@]} -eq 0 ]
}

# Closes the LUKS mappings this run opened (LUKS_MAPPED), and no other: a mapping named luks_*
# that is not in the list was opened by someone else
cleanup_luks_mappings() {
    local luks_map left=()
    for luks_map in "${LUKS_MAPPED[@]}"; do
        if [ -n "$luks_map" ] && [ -b "/dev/mapper/$luks_map" ]; then
            log "Closing LUKS mapping: $luks_map"
            if ! cryptsetup luksClose "$luks_map" 2>>"$LOG_FILE"; then
                log "Could not close LUKS mapping $luks_map"
                left+=("$luks_map")
            fi
        fi
    done
    LUKS_MAPPED=("${left[@]}")
    [ ${#LUKS_MAPPED[@]} -eq 0 ]
}

verify_device_state() {
    local device=$1
    log "Verifying device state: $device"
    
    # Verifica che il device esista e sia accessibile
    if [ ! -b "$device" ]; then
        log "Error: Device $device does not exist"
        return 1
    fi
    
    # Verifica che il device non sia già in uso
    if mount | grep -q "^$device "; then
        log "Warning: Device $device is already mounted"
        return 1
    fi
    
    # Per device LUKS, verifica che sia correttamente aperto
    if [[ "$device" == "/dev/mapper/luks_"* ]]; then
        if ! cryptsetup status "$(basename "$device")" >/dev/null 2>&1; then
            log "Error: LUKS device $device is not properly opened"
            return 1
        fi
    fi
    
    # Verifica filesystem con file command come backup
    local file_output=$(file -s "$device" 2>/dev/null)
    log "Device $device file output: $file_output"
    
    return 0
}

improve_filesystem_detection() {
    local device=$1
    local detected_fs=""
    
    # Metodo 1: lsblk (più affidabile per LVM)
    detected_fs=$(lsblk -no FSTYPE "$device" 2>/dev/null | head -n 1 | tr -d ' ')
    
    # Metodo 2: blkid come fallback
    if [ -z "$detected_fs" ] || [ "$detected_fs" = "" ]; then
        detected_fs=$(blkid -o value -s TYPE "$device" 2>/dev/null)
    fi
    
    # Metodo 3: file command con sleep per dare tempo al kernel
    if [ -z "$detected_fs" ] || [ "$detected_fs" = "" ]; then
        sleep 1  # Importante: dai tempo al kernel di aggiornare le informazioni
        local file_output=$(file -s "$device" 2>/dev/null)
        if echo "$file_output" | grep -qi "ext4"; then
            detected_fs="ext4"
        elif echo "$file_output" | grep -qi "ext3"; then
            detected_fs="ext3"
        elif echo "$file_output" | grep -qi "ext2"; then
            detected_fs="ext2"
        elif echo "$file_output" | grep -qi "xfs"; then
            detected_fs="xfs"
        elif echo "$file_output" | grep -qi "btrfs"; then
            detected_fs="btrfs"
        fi
    fi
    
    # Metodo 4: Prova diretta con fsck (read-only)
    if [ -z "$detected_fs" ] || [ "$detected_fs" = "" ]; then
        if fsck.ext4 -n "$device" >/dev/null 2>&1; then
            detected_fs="ext4"
        elif fsck.ext3 -n "$device" >/dev/null 2>&1; then
            detected_fs="ext3"
        elif fsck.ext2 -n "$device" >/dev/null 2>&1; then
            detected_fs="ext2"
        fi
    fi
    
    echo "$detected_fs"
}
