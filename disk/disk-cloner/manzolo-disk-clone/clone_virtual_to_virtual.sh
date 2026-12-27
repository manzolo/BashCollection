# compare_images FORMAT-A FILE-A FORMAT-B FILE-B: reads the two images and compares them.
# A VHD against a VMDK is the one pair qemu-img walks a small step at a time: 52 minutes for a
# 250GB disk with 16GB in it, where every other pair takes one (measured 2026-12-27, qemu 10.2).
# The VHD is then read through an empty qcow2 laid over it, which says the same bytes: 35 seconds.
VEIL_DIR=""
compare_images() {
    local a_format=$1 a=$2 b_format=$3 b=$4 veil="" dir status=0
    if { [ "$a_format" = vpc ] && [ "$b_format" = vmdk ]; } || { [ "$a_format" = vmdk ] && [ "$b_format" = vpc ]; }; then
        if dir=$(mktemp -d "${TMPDIR:-/tmp}/manzolo_clone_veil_XXXXXX"); then
            veil="$dir/veil.qcow2" VEIL_DIR=$dir
            if [ "$a_format" = vpc ] && qemu-img create -q -f qcow2 -F vpc -b "$(readlink -f "$a")" "$veil" 2>/dev/null; then
                a=$veil a_format=qcow2
            elif [ "$b_format" = vpc ] && qemu-img create -q -f qcow2 -F vpc -b "$(readlink -f "$b")" "$veil" 2>/dev/null; then
                b=$veil b_format=qcow2
            fi
        fi
    fi
    run_log qemu-img compare -p -f "$a_format" -F "$b_format" "$a" "$b" || status=1
    if [ -n "$veil" ]; then rm -f -- "$veil"; rmdir -- "$dir" 2>/dev/null; VEIL_DIR=""; fi
    return $status
}

clone_virtual_to_virtual() {
    log "=== Virtual to Virtual Cloning ==="

    local source_file=$(select_file "Select source virtual disk")
    if [ -z "$source_file" ] || [ ! -f "$source_file" ]; then
        dialog --title "Error" --msgbox "Invalid or no file selected!" 8 50
        return 1
    fi

    local file_info=$(get_virtual_disk_info "$source_file")
    if [ -z "$file_info" ]; then
        dialog --title "Error" --msgbox "Unable to read disk file!" 8 50
        return 1
    fi

    local src_format=$(echo "$file_info" | grep "file format:" | cut -d: -f2 | tr -d ' ')
    local virt_size=$(echo "$file_info" | grep "virtual size:" | grep -o '[0-9]*' | tail -1)
    local actual_size=$(echo "$file_info" | grep "disk size:" | cut -d: -f2 | tr -d ' ')

    local wrong
    if wrong=$(not_an_image "$source_file" "$src_format"); then
        log "Error: $source_file is not an image of a disk: $wrong"
        dialog --title "Error" --msgbox "This is not an image of a disk:\n\n$source_file\n\n$wrong" 12 70
        return 1
    fi

    log "Source: $source_file"
    log "Format: $src_format"
    log "Virtual Size: $((virt_size / 1073741824)) GB"
    log "Actual Size: $actual_size"

    local dest_choice
    dest_choice=$(dialog --clear --title "Destination Virtual Disk" \
        --menu "Choose destination option:" 12 60 2 \
        "new" "Create new virtual disk" \
        "existing" "Use existing virtual disk file" \
        3>&1 1>&2 2>&3)

    if [ -z "$dest_choice" ]; then
        return 1
    fi

    local dest_file=""
    local dest_format=""
    local USE_MAX_COMPRESS=false

    if [ "$dest_choice" = "new" ]; then
        local dest_dir=$(select_directory "Select destination directory")
        if [ -z "$dest_dir" ]; then
            dialog --title "Error" --msgbox "Invalid or no directory selected!" 8 50
            return 1
        fi

        dest_format=$(dialog --clear --title "Disk Format" \
            --menu "Select format (with optimization):" 14 65 6 \
            "qcow2" "QCOW2 - Best compression & features" \
            "qcow2-compress" "QCOW2 - Maximum compression (slower)" \
            "vmdk" "VMDK - VMware (dynamic/thin)" \
            "vdi" "VDI - VirtualBox (dynamic)" \
            "raw" "RAW - No compression (sparse)" \
            "vpc" "VHD - Hyper-V" \
            3>&1 1>&2 2>&3)

        if [ -z "$dest_format" ]; then
            return 1
        fi

        if [ "$dest_format" = "qcow2-compress" ]; then
            dest_format="qcow2"
            USE_MAX_COMPRESS=true
        fi

        local filename
        filename=$(dialog --clear --title "File Name" \
            --inputbox "Name of the new virtual disk:" 10 60 \
            "copy_$(date +%Y%m%d_%H%M%S).$(image_extension "$dest_format")" \
            3>&1 1>&2 2>&3)

        if [ -z "$filename" ]; then
            return 1
        fi

        filename=$(name_for_format "$filename" "$dest_format")
        dest_file="$dest_dir/$filename"
        if [ -e "$dest_file" ] && [ "$DRY_RUN" = false ]; then
            dialog --title "Error" --msgbox "File already exists!" 8 50
            return 1
        fi
    else
        dest_file=$(select_file "Select destination virtual disk file")
        if [ -z "$dest_file" ] || [ ! -f "$dest_file" ]; then
            dialog --title "Error" --msgbox "Invalid or no file selected!" 8 50
            return 1
        fi

        if [ "$source_file" -ef "$dest_file" ]; then
            dialog --title "Error" --msgbox "Source and destination cannot be the same file!" 8 60
            return 1
        fi

        local dest_info=$(get_virtual_disk_info "$dest_file")
        if [ -z "$dest_info" ]; then
            dialog --title "Error" --msgbox "Unable to read destination disk file!" 8 50
            return 1
        fi

        local dest_size=$(echo "$dest_info" | grep "virtual size:" | grep -o '[0-9]*' | tail -1)
        dest_format=$(echo "$dest_info" | grep "file format:" | cut -d: -f2 | tr -d ' ')

        if [ "$dest_size" -lt "$virt_size" ]; then
            dialog --title "Error" \
                --msgbox "Destination file is too small!\n\nSource: $((virt_size / 1073741824)) GB\nDestination: $((dest_size / 1073741824)) GB" 10 60
            return 1
        fi

        local warning_msg="This will OVERWRITE the existing file:\n$dest_file"
        if [ "$DRY_RUN" = true ]; then
            warning_msg="$warning_msg\n\n🧪 DRY RUN: No actual changes will be made"
        fi

        if ! dialog --title "⚠️ WARNING ⚠️" \
            --yesno "$warning_msg\n\nAre you sure?" 12 70; then
            return 1
        fi
    fi

    local confirm_msg="Clone the virtual disk?\n\nSource: $source_file ($src_format)\nDestination: $dest_file ($dest_format)\n\nOptimization will be applied automatically."
    if [ "$DRY_RUN" = true ]; then
        confirm_msg="$confirm_msg\n\n🧪 DRY RUN: No actual file changes will be made"
    fi

    if ! dialog --title "Confirm Cloning" \
        --yesno "$confirm_msg" 14 70; then
        return 1
    fi

    clear
    log "Cloning with optimization..."
    log "Converting from $src_format to $dest_format"

    local convert_cmd=(qemu-img convert -p)

    case "$dest_format" in
        qcow2)
            if [ "$USE_MAX_COMPRESS" = true ]; then
                log "Using maximum compression (this will be slower)..."
                convert_cmd+=(-c -o cluster_size=65536)
            else
                convert_cmd+=(-c)
            fi
            ;;
        vmdk)
            convert_cmd+=(-o adapter_type=lsilogic,subformat=streamOptimized)
            ;;
        vdi)
            convert_cmd+=(-o static=off)
            ;;
        raw)
            convert_cmd+=(-S 512k)
            ;;
        vpc)    # the size of the source, not the next one with whole cylinders
            convert_cmd+=(-o force_size=on)
            ;;
    esac

    if [ "$DRY_RUN" = true ]; then
        log "🧪 DRY RUN - Would run: ${convert_cmd[*]} -O '$dest_format' '$source_file' '$dest_file'"
        if [ "$dest_format" = "qcow2" ]; then
            log "🧪 DRY RUN - Would check it: qemu-img check '$dest_file'"
        fi
        log "✅ DRY RUN - Virtual to virtual cloning simulation completed!"

        dialog --title "✅ Dry Run Success" \
            --msgbox "DRY RUN simulation completed!\n\nWould have cloned:\nSource: $(basename "$source_file") ($src_format)\nDestination: $(basename "$dest_file") ($dest_format)" 12 70
        return 0
    else
        # Written beside its place and given its name when it is whole and equal to the source: an
        # image that is replaced stays as it was until then. What does not come out whole is removed.
        local work_file="${dest_file}.partial"
        if ! reserve_file "$work_file"; then
            dialog --title "Error" --msgbox "$work_file is already there: another clone to the same file, or one that was interrupted.\n\nRemove it and try again." 10 70
            return 1
        fi
        P2V_OUTPUT="$work_file"
        local clone_status=0
        run_log "${convert_cmd[@]}" -f "$src_format" -O "$dest_format" "$source_file" "$work_file" || clone_status=1
        if [ $clone_status -eq 0 ] && [ "$dest_format" = "qcow2" ]; then
            log "Checking the image..."
            run_log qemu-img check "$work_file" || clone_status=1
        fi
        if [ $clone_status -eq 0 ]; then
            log "Reading the image back and comparing it with the source..."
            compare_images "$src_format" "$source_file" "$dest_format" "$work_file" || clone_status=1
        fi
        if [ $clone_status -eq 0 ]; then
            sync
            P2V_OUTPUT=""
            if [ "$dest_choice" = "new" ]; then
                publish_image "$work_file" "$dest_file" || return 1
                give_to_user "$dest_file"
            else
                chown --reference="$dest_file" "$work_file" 2>/dev/null || true
                chmod --reference="$dest_file" "$work_file" 2>/dev/null || true
                mv -f -- "$work_file" "$dest_file" || return 1
            fi
        fi

        if [ $clone_status -eq 0 ]; then
            local src_actual=$(stat -c%s "$source_file" 2>/dev/null || echo 0)
            local dst_actual=$(stat -c%s "$dest_file" 2>/dev/null || echo 0)
            local src_gb=$(echo "scale=2; $src_actual / 1073741824" | bc)
            local dst_gb=$(echo "scale=2; $dst_actual / 1073741824" | bc)
            local saved=$(echo "scale=2; $src_gb - $dst_gb" | bc)

            dialog --title "✅ Success" \
                --msgbox "Cloning completed, and compared with the source!\n\nSource: $(basename "$source_file") ($src_gb GB)\nDestination: $(basename "$dest_file") ($dst_gb GB)\n\nSpace saved: $saved GB" 12 70
            return 0
        else
            dialog --title "❌ Error" --msgbox "Error during cloning!" 8 50
            p2v_release
            return 1
        fi
    fi
}
