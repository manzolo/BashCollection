#!/bin/bash

# Function to detect Windows image
detect_windows_image() {
    local device=$1
    log "Detecting if $device is a Windows image"
    for part in "${device}"p*; do
        if [ -b "$part" ]; then
            local fs_type=$(blkid -o value -s TYPE "$part" 2>/dev/null)
            if [ "$fs_type" = "ntfs" ]; then
                local temp_mount="$VMDM_RUN_DIR/win_check"
                mkdir -p "$temp_mount"
                if mount -o ro,nosuid,nodev "$part" "$temp_mount" 2>/dev/null; then
                    if [ -f "$temp_mount/Windows/System32/config/SYSTEM" ] || [ -f "$temp_mount/bootmgr" ]; then
                        umount "$temp_mount"
                        rmdir "$temp_mount"
                        log "Windows image detected"
                        return 0
                    fi
                    umount "$temp_mount"
                fi
                rmdir "$temp_mount"
            fi
        fi
    done
    log "Not a Windows image"
    return 1
}


# Function to handle LVM
handle_lvm() {
    log "Scanning for LVM"
    vgscan >/dev/null 2>&1
    pvscan >/dev/null 2>&1
    lvscan >/dev/null 2>&1
    
    local vgs=($(vgs --noheadings -o vg_name 2>/dev/null | tr -d ' '))
    
    if [ ${#vgs[@]} -eq 0 ]; then
        log "No Volume Groups found"
        return 1
    fi
    
    local vg_items=()
    for i in "${!vgs[@]}"; do
        vg_items+=("$((i+1))" "${vgs[i]}")
    done
    
    local choice=$(whiptail --title "LVM Detected" --menu "Select Volume Group:" 15 60 8 "${vg_items[@]}" 3>&1 1>&2 2>&3)
    
    if [ $? -ne 0 ] || [ -z "$choice" ]; then
        log "LVM VG selection cancelled"
        return 1
    fi
    
    local selected_vg="${vgs[$((choice-1))]}"
    local lvs=($(lvs --noheadings -o lv_name "$selected_vg" 2>/dev/null | tr -d ' '))
    
    if [ ${#lvs[@]} -eq 0 ]; then
        log "No Logical Volumes found in $selected_vg"
        whiptail --msgbox "No Logical Volumes found in $selected_vg" 8 50
        return 1
    fi
    
    local lv_items=()
    for i in "${!lvs[@]}"; do
        lv_items+=("$((i+1))" "${lvs[i]}")
    done
    
    local lv_choice=$(whiptail --title "Logical Volumes" --menu "Select LV to resize:" 15 60 8 "${lv_items[@]}" 3>&1 1>&2 2>&3)
    
    if [ $? -eq 0 ] && [ -n "$lv_choice" ]; then
        log "Selected LV: $selected_vg/${lvs[$((lv_choice-1))]}"
        echo "$selected_vg/${lvs[$((lv_choice-1))]}"
        return 0
    fi
    
    log "LVM LV selection cancelled"
    return 1
}

# Gestione backup
handle_backup() {
    local file=$1
    
    if whiptail --title "Backup" --yesno "Do you want to create a backup before resizing?\n(Highly recommended)" 10 60; then
        (
            echo 0
            echo "# Creating backup..."
            backup="$file.backup.$(date +%Y%m%d_%H%M%S)"
            if ! cp "$file" "$backup" 2>>"$LOG_FILE"; then
                rm -f "$backup"    # half a copy is not a backup
                exit 1
            fi
            echo 100
            echo "# Backup created!"
            sleep 1
        ) | whiptail --gauge "Creating backup..." 8 50 0
        
        # Status of the work, not of the gauge
        if [ "${PIPESTATUS[0]}" -ne 0 ]; then
            log "Error creating backup"
            whiptail --msgbox "Error creating backup.\n\n$(tail -n 2 "$LOG_FILE")" 12 70
            return 1
        fi
    fi
    return 0
}

# Gestione rilevamento Windows e selezione partizione
handle_windows_detection_and_partition_selection() {
    if detect_windows_image "$NBD_DEVICE"; then
        log "Windows image warning shown"
        if whiptail --title "Windows Detected" --yesno "This appears to be a Windows image with potentially complex partitions (e.g., recovery at end).\nAutomatic resize may fail.\n\nProceed anyway, or use GParted Live?" 12 70; then
            log "Windows image with potentially complex partitions -> Automatic resize"
        else
            log "User chose GParted for Windows image"
            gparted_boot "$file"
            return 1
        fi
    fi
    
    if ! analyze_and_select_partition; then
        return 1
    fi
    
    return 0
}

# Analisi partizioni e selezione
analyze_and_select_partition() {
    log "Analyzing partitions with parted"
    local parted_output=$(timeout 30 parted -s "$NBD_DEVICE" print 2>>"$LOG_FILE")
    if [ $? -ne 0 ]; then
        log "Parted failed: $(tail -n 1 "$LOG_FILE")"
        whiptail --msgbox "Error while reading partitions with parted.\n\nDetails:\n$parted_output\nCheck log: $LOG_FILE" 15 70
        return 1
    fi
    log "Parted output: $parted_output"
    
    local partitions=($(echo "$parted_output" | grep "^ " | awk '{print $1}'))
    local partition_items=()
    
    # Costruzione lista partizioni con informazioni
    for part in "${partitions[@]}"; do
        if ! build_partition_info "$part" "$parted_output" partition_items; then
            continue
        fi
    done
    
    if [ ${#partition_items[@]} -eq 0 ]; then
        whiptail --msgbox "No partitions were found on the disk. The parted command output was:\n\n$parted_output" 15 70
        return 1
    fi
    
    # Selezione partizione
    if ! selected_partition=$(whiptail --title "Select Partition" --menu "Select the partition to resize:" 20 80 12 "${partition_items[@]}" 3>&1 1>&2 2>&3); then
        whiptail --msgbox "Partition selection cancelled. The script will now terminate and perform cleanup." 10 60
        log "Partition selection cancelled by the user."
        return 1
    fi
    
    # Controllo se è l'ultima partizione
    is_last_partition=false
    if [ "$selected_partition" = "${partitions[-1]}" ]; then
        is_last_partition=true
    fi
    
    return 0
}

# Costruzione informazioni partizione
build_partition_info() {
    local part=$1
    local parted_output=$2
    local -n partition_items_ref=$3
    
    local part_info=$(echo "$parted_output" | grep "^ $part " | sed 's/^[[:space:]]*//')
    local part_dev="${NBD_DEVICE}p${part}"
    local fs_type=$(blkid -o value -s TYPE "$part_dev" 2>/dev/null || echo "Unknown FS")
    local tmp_mount="/mnt/tmp_resize_check_$$"
    
    mkdir -p "$tmp_mount"
    local total_size="?"
    local used_size="?"
    local free_size="?"
    
    if mount -o nosuid,nodev "$part_dev" "$tmp_mount" 2>/dev/null; then
        total_size=$(df -h --output=size "$tmp_mount" | sed '1d' | tr -d ' ')
        used_size=$(df -h --output=used "$tmp_mount" | sed '1d' | tr -d ' ')
        free_size=$(df -h --output=avail "$tmp_mount" | sed '1d' | tr -d ' ')
        umount "$tmp_mount"
    fi
    rmdir "$tmp_mount" 2>/dev/null
    
    local label="Partition $part | Total: $total_size | Used: $used_size | Free: $free_size | FS Type: $fs_type"
    partition_items_ref+=("$part" "$label")
    return 0
}


# Gestione filesystem non supportati
handle_unsupported_filesystem() {
    local fs_type=$1
    
    if [ -n "$fs_type" ]; then
        log "Unsupported filesystem: $fs_type"
        whiptail --msgbox "Filesystem '$fs_type' is not supported for automatic resizing. You may need to use GParted Live." 10 70
    else
        log "Filesystem not recognized"
        whiptail --msgbox "Filesystem not recognized. You may need to use GParted Live to verify and resize manually." 10 70
    fi
}

# human_size BYTES: "36.5 GiB"
human_size() {
    [[ "${1:-}" =~ ^[0-9]+$ ]] || { echo "?"; return; }
    LC_ALL=C numfmt --to=iec-i --suffix=B --format=%.1f "$1" 2>/dev/null | sed -E 's/\.0([A-Za-z])/\1/; s/([0-9])([A-Za-z])/\1 \2/' || echo "$1 B"
}

# report_line NAME VALUE: a row of a report, the values in a column
report_line() { printf '  %-17s %s\n' "$1" "$2"; }

# analyze_partitions DEVICE: what is on a disk, as a table. Nothing is mounted and nothing is
# written; the answers are those of the kernel and of blkid, in English whatever the language.
analyze_partitions() {
    local device=$1

    if [ ! -b "$device" ]; then
        log "Device $device not available"
        echo "Device $device not available"
        return 1
    fi

    log "Analyzing partitions on $device"
    udevadm settle 2>/dev/null || true
    local json
    if ! json=$(LC_ALL=C lsblk -bJo NAME,START,SIZE,TYPE,PTTYPE,LOG-SEC,PHY-SEC,PARTTYPENAME,FSTYPE,LABEL,UUID "$device" 2>/dev/null) ||
        ! jq -e '.blockdevices[0]' <<< "$json" >/dev/null 2>&1; then
        log "Error analyzing partitions"
        echo "Error analyzing partitions"
        return 1
    fi

    local size table logical physical
    IFS=$'\x1f' read -r size table logical physical < <(jq -r '.blockdevices[0] | [.size, .pttype // "", ."log-sec", ."phy-sec"] | map(tostring) | join("\u001f")' <<< "$json")
    case "$table" in gpt) table="GPT" ;; dos) table="MBR (msdos)" ;; "") table="none" ;; esac
    echo "DISK"
    report_line "Size" "$(human_size "$size")"
    report_line "Partition table" "$table"
    report_line "Sectors" "$logical B logical, $physical B physical"

    local rows
    rows=$(jq -r '.blockdevices[0].children[]? | [.name, .start // 0, .size, .parttypename // "", .fstype // "", .label // "", .uuid // ""] | map(tostring) | join("\u001f")' <<< "$json" | sort -t $'\x1f' -k2,2n)
    echo ""
    echo "PARTITIONS"
    if [ -z "$rows" ]; then
        local whole
        whole=$(jq -r '.blockdevices[0] | [.fstype // "", .label // "", .uuid // ""] | join("\u001f")' <<< "$json")
        if [ "${whole%%$'\x1f'*}" != "" ]; then
            local fs label uuid
            IFS=$'\x1f' read -r fs label uuid <<< "$whole"
            report_line "None" "the whole disk is one $fs filesystem"
            [ -z "$label" ] || report_line "Label" "$label"
            [ -z "$uuid" ] || report_line "UUID" "$uuid"
        else
            report_line "None" "nothing that is known on this disk"
        fi
        return 0
    fi

    # Space that is in no partition is shown where it is, as GParted does, from 1 MiB up: less is
    # what the alignment of the partitions leaves.
    local name start bytes type fs label uuid number cursor=0 free format='  %-3s %10s  %-20s %-12s %-12s %s\n'
    free_row() { [ "$1" -le 1048576 ] || printf "$format" "-" "$(human_size "$1")" "(free space)" "" "" ""; }
    short() { if [ "${#1}" -gt "$2" ]; then echo "${1:0:$(($2 - 1))}…"; else echo "$1"; fi; }
    # shellcheck disable=SC2059
    printf "$format" "#" "Size" "Type" "Filesystem" "Label" "UUID"
    while IFS=$'\x1f' read -r name start bytes type fs label uuid; do
        number=${name##*[!0-9]}; start=$((start * 512))
        case "$fs" in crypto_LUKS) fs="LUKS" ;; LVM2_member) fs="LVM" ;; linux_raid_member) fs="RAID" ;; "") fs="-" ;; esac
        if [ "$bytes" -le 1024 ] 2>/dev/null; then    # only holds the logical ones
            # shellcheck disable=SC2059
            printf "$format" "$number" "" "$(short "$type" 20)" "(extended)" "" ""
            continue
        fi
        [ "$start" -le "$cursor" ] || free_row "$((start - cursor))"
        # shellcheck disable=SC2059
        printf "$format" "$number" "$(human_size "$bytes")" "$(short "$type" 20)" "$(short "$fs" 12)" "$(short "$label" 12)" "$uuid"
        [ "$((start + bytes))" -le "$cursor" ] || cursor=$((start + bytes))
    done <<< "$rows"
    [ "$size" -le "$cursor" ] || free_row "$((size - cursor))"
    unset -f free_row short
    return 0
}

