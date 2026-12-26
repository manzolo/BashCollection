#!/bin/bash

# Function to get simplified file information
get_file_info() {
    local file=$1
    local info_text=""
    
    # Get basic file size on disk
    local file_size=$(sudo du -h "$file" 2>/dev/null | cut -f1 || echo "?")
    
    # Virtual image information using qemu-img
    local virtual_size="?"
    local format="?"
    
    if command -v qemu-img &> /dev/null; then
        local qemu_info=$(sudo qemu-img info --output=json "$file" 2>/dev/null)
        if [ -n "$qemu_info" ]; then
            virtual_size=$(echo "$qemu_info" | jq -r '.["virtual-size"]' 2>/dev/null | numfmt --to=iec-i --suffix=B 2>/dev/null || echo "?")
            format=$(echo "$qemu_info" | jq -r '.format' 2>/dev/null || echo "?")
        fi
    fi
    
    echo "$file_size" "$virtual_size" "$format"
}

# Everything about an image on one page: the file, the image, what is on the disk.
# Only read: the image is attached read-write by nobody (see connect_nbd) and let go of.
show_detailed_info() {
    local file=$1 path info
    path=$(readlink -f "$file" 2>/dev/null || echo "$file")

    info="FILE\n"
    info+="$(report_line "Name" "$(basename "$path")")\n"
    info+="$(report_line "Folder" "$(dirname "$path")")\n"
    info+="$(report_line "Size on disk" "$(human_size "$(du -B1 "$path" 2>/dev/null | cut -f1)")")\n"
    info+="$(report_line "Modified" "$(stat -c %y "$path" 2>/dev/null | cut -c1-16)")\n"

    local json=""
    command -v qemu-img &> /dev/null && json=$(qemu-img info -U --output=json "$path" 2>/dev/null)
    info+="\nIMAGE\n"
    if [ -n "$json" ]; then
        local format virtual actual backing encrypted compression cluster corrupt
        IFS=$'\x1f' read -r format virtual actual backing encrypted compression cluster corrupt < <(jq -r '[.format, ."virtual-size", ."actual-size" // "",
            ."backing-filename" // "", .encrypted // false, ."format-specific".data."compression-type" // "", ."cluster-size" // "",
            ."format-specific".data.corrupt // false] | map(tostring) | join("\u001f")' <<< "$json")
        info+="$(report_line "Format" "$format")\n"
        info+="$(report_line "Virtual size" "$(human_size "$virtual")")\n"
        if [[ "$actual" =~ ^[0-9]+$ && "$virtual" =~ ^[1-9][0-9]*$ ]]; then
            if [ "$actual" -le "$virtual" ]; then
                info+="$(report_line "Filled" "$((actual * 100 / virtual))% of the virtual size")\n"
            else
                info+="$(report_line "Filled" "more than the virtual size: the snapshots take the rest")\n"
            fi
        fi
        info+="$(report_line "Backing file" "${backing:-none}")\n"
        [ "$encrypted" != true ] || info+="$(report_line "Encrypted" "yes")\n"
        [ -z "$compression" ] || info+="$(report_line "Compression" "$compression")\n"
        [ -z "$cluster" ] || info+="$(report_line "Cluster size" "$(human_size "$cluster")")\n"
        [ "$corrupt" != true ] || info+="$(report_line "Corrupt" "YES: run qemu-img check on it")\n"

        local snapshots
        snapshots=$(jq -r '.snapshots[]? | [.id, .name, (."date-sec" | strftime("%Y-%m-%d %H:%M"))] | join("\u001f")' <<< "$json")
        if [ -z "$snapshots" ]; then
            info+="$(report_line "Snapshots" "none")\n"
        else
            info+="\nSNAPSHOTS\n$(printf '  %-3s %-30s %s' "#" "Name" "Taken (UTC)")\n"
            local id name taken
            while IFS=$'\x1f' read -r id name taken; do
                info+="$(printf '  %-3s %-30s %s' "$id" "${name:0:30}" "$taken")\n"
            done <<< "$snapshots"
        fi
    else
        info+="$(report_line "Unknown" "qemu-img cannot read it")\n"
    fi

    # what is on the disk: the image is attached for a moment, read, and let go of
    local format_for_nbd
    format_for_nbd=$(jq -r '.format // "raw"' <<< "${json:-{\}}" 2>/dev/null)
    if connect_nbd "$file" "${format_for_nbd:-raw}"; then
        info+="\n$(analyze_partitions "$NBD_DEVICE")"
        release_nbd_session
    else
        info+="\nDISK\n$(report_line "Unknown" "the image could not be attached to look inside")"
    fi

    whiptail --title "Details of $(basename "$file")" --msgbox "$info" 25 100
}

# Function to safely get a numeric size for resizing
get_size() {
    local size_input=$(whiptail --title "Resize Image" --inputbox "Enter new size (e.g., 20G, 50M):" 8 60 3>&1 1>&2 2>&3)
    local result=$?
    
    if [ $result -ne 0 ]; then
        return 1
    fi
    
    # Convert to bytes
    local size_bytes=$(numfmt --from=iec "$size_input" 2>/dev/null)
    if [ -z "$size_bytes" ]; then
        whiptail --msgbox "Invalid size format. Please use a format like 20G or 50M." 8 60
        return 1
    fi
    
    echo "$size_input"
}
