interactive_mode() {
    screen_open

    # Ask the user what type of chroot they want
    local chroot_type
    if chroot_type=$(ui_menu "mchroot" "Enter a Linux system that is not running" physical \
                             physical "A system on the disks of this PC" "To repair it, update it, change a password" \
                             image "A virtual disk (vhd, qcow2, img...)" "The system inside the file of a virtual machine"); then
        case "$chroot_type" in
            "image")
                VIRTUAL_MODE=true
                log "Virtual disk image mode selected"
                
                # Select virtual image file
                VIRTUAL_IMAGE=$(select_image_file) || cancel
                [[ -n "$VIRTUAL_IMAGE" ]] || cancel
                
                log "Selected virtual image: $VIRTUAL_IMAGE"
                ;;
            "physical")
                VIRTUAL_MODE=false
                log "Physical disk mode selected"
                
                # Select root device
                local status=0
                select_root_device || status=$?
                case $status in
                    0) ;;
                    1) cancel ;;
                    2) screen_close; error "No partition was found on the disks of this PC"; exit 1 ;;
                    *) exit 1 ;;
                esac
                ;;
            *)
                error "Unknown chroot type selected"
                exit 1
                ;;
        esac
    else
        cancel
    fi
    
    # Common options for both modes
    if ui_yes "Graphical programs" "Will you start graphical programs from inside?" no \
              "It prepares the display and the files to have access to it (X11/Wayland)"; then
        ENABLE_GUI_SUPPORT=true
        local chroot_user
        if chroot_user=$(ui_input "User" "Who starts the graphical programs, inside (empty: root)" "$ORIGINAL_USER"); then
            if [[ -n "$chroot_user" ]]; then
                CHROOT_USER="$chroot_user"
            else
                CHROOT_USER="root"
            fi
        else
            CHROOT_USER="root"
        fi
    else
        ENABLE_GUI_SUPPORT=false
    fi
    
    # Mount point selection
    if ! ROOT_MOUNT=$(ui_input "Folder" "Where to mount the system while you work in it" "/mnt/chroot"); then
        cancel
    fi
    
    if [[ -z "$ROOT_MOUNT" ]]; then
        screen_close
        error "Empty mount point specified"
        exit 1
    fi
    
    # Additional options for physical mode only
    if [[ "$VIRTUAL_MODE" == false ]]; then
        # what the system itself says of its partitions, in its fstab
        local own_boot own_efi
        own_boot=$(fstab_partition "$ROOT_DEVICE" boot) || own_boot=""
        own_efi=$(fstab_partition "$ROOT_DEVICE" efi) || own_efi=""

        if [[ -d "/sys/firmware/efi" ]]; then
            if ui_yes "EFI partition" "Mount the EFI partition too? It is needed to repair the boot" yes \
                      "${own_efi:+This system uses $own_efi}"; then
                EFI_PART=$(select_device "EFI" true "$own_efi") || EFI_PART=""
            fi
        fi
        
        local boot_default=no
        [[ -z "$own_boot" ]] || boot_default=yes
        if ui_yes "Boot partition" "Is /boot on a partition of its own?" "$boot_default" \
                  "${own_boot:+This system uses $own_boot}"; then
            BOOT_PART=$(select_device "Boot" true "$own_boot") || BOOT_PART=""
        fi
    fi
    
    return 0
}
