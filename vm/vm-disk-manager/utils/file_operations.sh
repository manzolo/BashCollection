#!/bin/bash

# _image_users FILE: who has the image open, one "PID (program)" per line
_image_users() {
    lsof -w -- "$1" 2>/dev/null | tail -n +2 | awk '{print $2 " (" $1 ")"}' | sort -u
}

# check_file_lock FILE: 0 when nobody has the image open, so that it can be changed or attached.
# Nobody is killed to get there: a qemu-nbd that is killed takes with it what its filesystem had
# not written yet. What this run has on the image is let go of in order, if the user wants; what
# belongs to others is named, and left.
check_file_lock() {
    local file=$1 users

    log "Checking file lock for $file"
    users=$(_image_users "$file")
    if [ -z "$users" ]; then
        log "File lock check passed"
        return 0
    fi

    # ours: the image attached by this run, with what is mounted from it
    if [ -n "$NBD_DEVICE" ] && _nbd_serves "$NBD_DEVICE" "$file"; then
        if ! whiptail --title "Image in use" --yesno "This run has the image attached on $NBD_DEVICE:\n\n${MOUNTED_PATHS[*]:-(nothing mounted)}\n\nUnmount and detach it, then go on?" 13 70; then
            log "The image stays attached on $NBD_DEVICE"
            return 1
        fi
        release_nbd_session || return 1
        users=$(_image_users "$file")
    fi

    # ours: the machine started from it
    if [ -n "$users" ] && [ -n "${QEMU_PID:-}" ] && grep -q "^$QEMU_PID " <<< "$users"; then
        whiptail --title "Image in use" --msgbox "The machine started from this image is still running (PID $QEMU_PID).\n\nShut it down, or close its window, then try again." 11 70
        return 1
    fi

    if [ -n "$users" ]; then
        log "The image is in use by: $(tr '\n' ' ' <<< "$users")"
        whiptail --title "Image in use" --msgbox "The image is currently in use by:\n\n$users\n\nNothing was touched. Close what is using it (another tool, a virtual machine, a mount), then try again." 15 70
        return 1
    fi

    log "File lock check passed"
    return 0
}

# Function to get the new size
get_size() {
    local size_options=(
        "1" "1G - 1 Gigabyte"
        "2" "5G - 5 Gigabyte"
        "3" "10G - 10 Gigabyte"
        "4" "20G - 20 Gigabyte"
        "5" "50G - 50 Gigabyte"
        "6" "100G - 100 Gigabyte"
        "7" "200G - 200 Gigabyte"
        "8" "Enter custom size"
    )
    
    choice=$(whiptail --title "Image Size" --menu "Select the new size:" 18 60 8 "${size_options[@]}" 3>&1 1>&2 2>&3)
    
    if [ $? -ne 0 ]; then
        return 1
    fi
    
    case $choice in
        1) echo "1G" ;;
        2) echo "5G" ;;
        3) echo "10G" ;;
        4) echo "20G" ;;
        5) echo "50G" ;;
        6) echo "100G" ;;
        7) echo "200G" ;;
        8) 
            custom_size=$(whiptail --title "Custom Size" --inputbox "Enter the size (e.g., 15G, 500M, 1T):" 10 60 3>&1 1>&2 2>&3)
            if [ $? -eq 0 ] && [[ $custom_size =~ ^[0-9]+(\.[0-9]+)?[KMGT]?$ ]]; then
                echo "$custom_size"
            else
                return 1
            fi
            ;;
        *) return 1 ;;
    esac
}

# Function to check free space before resizing
check_free_space() {
    local file=$1
    local new_size=$2
    
    # 700M is 700 MiB, not 700 GiB: the size is read as qemu-img reads it (K, M, G, T by 1024;
    # no letter, bytes)
    local new_size_bytes
    new_size_bytes=$(LC_ALL=C numfmt --from=iec --round=up -- "$new_size" 2>/dev/null) || new_size_bytes=0

    local current_size=$(stat -c%s "$file" 2>/dev/null || echo 0)
    local available_space=$(df --output=avail -B1 "$(dirname "$file")" | tail -1)
    
    local space_needed=$((new_size_bytes - current_size))
    
    if [ $space_needed -gt $available_space ]; then
        local needed_gb=$(echo "scale=2; $space_needed / 1024 / 1024 / 1024" | bc)
        local available_gb=$(echo "scale=2; $available_space / 1024 / 1024 / 1024" | bc)
        
        whiptail --msgbox "Insufficient disk space!\n\nNeeded: ${needed_gb}G additional\nAvailable: ${available_gb}G\n\nFree up space or choose another location." 12 70
        return 1
    fi
    
    return 0
}

# Function to detect disk format with improved handling for VHD/VPC and others
detect_format() {
    local file=$1
    local ext="${file##*.}"  # Get file extension (lowercase)
    ext="${ext,,}"
    
    local format=""
    
    case "$ext" in
        vtoy)
            # Try VPC format first for .vhd files
            if qemu-img info -f vpc "$file" &>/dev/null; then
                format="vpc"
                log "Detected VPC (VHD) format for $file using -f vpc"
            fi
            ;;
        vhd)
            # Try VPC format first for .vhd files
            if qemu-img info -f vpc "$file" &>/dev/null; then
                format="vpc"
                log "Detected VPC (VHD) format for $file using -f vpc"
            fi
            ;;
        vhdx)
            # Try VHDX format for .vhdx files
            if qemu-img info -f vhdx "$file" &>/dev/null; then
                format="vhdx"
                log "Detected VHDX format for $file using -f vhdx"
            fi
            ;;
    esac
    
    # Fallback to automatic detection if specific probe failed
    if [ -z "$format" ]; then
        format=$(qemu-img info "$file" 2>/dev/null | grep "file format:" | awk '{print $3}')
        if [ -z "$format" ]; then
            format="raw"
        fi
        log "Fallback detection for $file: $format"
    fi
    
    echo "$format"
}