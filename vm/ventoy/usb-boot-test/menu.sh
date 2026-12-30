# shellcheck shell=bash
# Interactive whiptail menus.

# --- Input helpers ---------------------------------------------------------
# whiptail prints an empty string on ESC/Cancel. Assigning that straight into a
# config variable used to blank it (e.g. MEMORY="" → `qemu -m ""`). These
# helpers only commit a value when the user actually entered a valid one.

# prompt_number VARNAME TITLE PROMPT MIN MAX
prompt_number() {
    local varname="$1" title="$2" prompt="$3" min="$4" max="$5"
    local current="${!varname}" value
    value=$(whiptail --title "$title" --inputbox "$prompt" 10 50 "$current" 3>&1 1>&2 2>&3) || return 0
    [[ -n "$value" ]] || return 0
    if [[ "$value" =~ ^[0-9]+$ ]] && (( value >= min && value <= max )); then
        printf -v "$varname" '%s' "$value"
    else
        whiptail --title "Invalid value" --msgbox \
            "\"$value\" is not valid.\nEnter a whole number between $min and $max." 9 50 || true
    fi
}

# prompt_choice VARNAME TITLE PROMPT HEIGHT WIDTH LISTHEIGHT tag desc [tag desc ...]
prompt_choice() {
    local varname="$1" title="$2" prompt="$3" h="$4" w="$5" lh="$6"
    shift 6
    local value
    value=$(whiptail --title "$title" --default-item "${!varname}" \
        --menu "$prompt" "$h" "$w" "$lh" "$@" 3>&1 1>&2 2>&3) || return 0
    [[ -n "$value" ]] && printf -v "$varname" '%s' "$value"
    return 0
}

# --- Disk selection --------------------------------------------------------
# select_disk_menu [TITLE]: 0 a target was chosen, 1 the list was left,
# 2 the path was not given or was refused (the wizard asks again).
select_disk_menu() {
    local title="${1:-Disk/Image Selection}"
    local devices_array=()

    readarray -t devices_array < <(detect_usb_devices)

    if [[ ${#devices_array[@]} -eq 0 ]]; then
        whiptail --title "Error" --msgbox \
            "Unable to detect devices.\n\nUse manual selection options." \
            10 60 || true
        devices_array=("BROWSE" "Browse image file..." "CUSTOM" "Custom path...")
    fi

    # Open on the target of the last test, when it is still in the list.
    local default=() tag
    for tag in "${devices_array[@]}"; do
        [[ -n "$DISK" && "$tag" == "$DISK" ]] && default=(--default-item "$DISK")
    done

    local selected
    selected=$(whiptail --title "$title" "${default[@]}" \
        --menu "Select a USB device or image file to test:" \
        22 90 14 "${devices_array[@]}" 3>&1 1>&2 2>&3) || true

    local new_disk=""
    case "$selected" in
        "BROWSE")
            new_disk=$(browse_image_files) || return 2
            ;;
        "CUSTOM")
            new_disk=$(whiptail --title "Custom Path" \
                --inputbox "Enter the full path of a device or image file:" \
                10 75 "$DISK" 3>&1 1>&2 2>&3) || return 2
            ;;
        "")
            return 1
            ;;
        *)
            new_disk="$selected"
            ;;
    esac

    [[ -n "$new_disk" ]] || return 2

    DISK="$new_disk"
    FORMAT=$(detect_image_format "$DISK")
    [[ "$FORMAT" == "unknown" ]] && FORMAT="raw"
    refresh_media_type

    if [[ -f "$DISK" ]]; then
        show_image_details_dialog "$DISK"
    fi

    validate_selected_disk "$DISK" || return 2
}

# --- Settings --------------------------------------------------------------
# One entry for each subject, with its value. With "test" as argument
# (Customize, from the summary of the guided test) only what was not just asked.
settings_menu() {
    local scope="${1:-all}" selected="" choice
    while true; do
        local items=() mode="$BIOS_MODE" snapshot net=off sound=off
        [[ "$DUAL_TEST" == true ]] && mode="uefi + bios"
        [[ "$NETWORK" == true ]] && net=on
        [[ "$SOUND" == true ]] && sound=on
        snapshot=$(snapshot_label)
        if [[ "$scope" == all ]]; then
            local target="none yet"
            [[ -n "$DISK" ]] && target="$(basename "$DISK")"
            items+=("target"  "💾 Target & media · ${target:0:40}")
            items+=("boot"    "⚙️  Boot & firmware · $mode")
        else
            items+=("target"  "💾 Media & format · $MEDIA, $FORMAT")
        fi
        items+=("hardware" "💻 Hardware · $(current_profile), ${MEMORY} MB, ${CORES} cores")
        items+=("display"  "🖥  Display & mouse · $VGA_MODE, $DISPLAY_SCALE, $MOUSE_MODE")
        items+=("network"  "🌐 Network & audio · network $net, audio $sound")
        items+=("snapshot" "🔒 Snapshot · $snapshot")
        [[ "$scope" == all ]] && items+=("config" "📝 Saved configuration · save, load, reset")
        items+=("back" "Back")

        choice=$(whiptail --title "🔧 Settings" --cancel-button "Back" \
            --default-item "${selected:-${items[0]}}" \
            --menu "Saved at every test and found again the next time:" \
            17 76 8 "${items[@]}" 3>&1 1>&2 2>&3) || true
        [[ -n "$choice" ]] && selected="$choice"
        case "$choice" in
            target)   target_menu "$scope" ;;
            boot)     bios_menu ;;
            hardware) system_config_menu ;;
            display)  display_menu ;;
            network)  network_menu ;;
            snapshot) toggle_snapshot ;;
            config)   config_management_menu ;;
            back|"")  break ;;
        esac
    done
}

# --- Target and media ------------------------------------------------------
# The target, and how it is given to the machine. With "test" as argument the
# target is not there: the guided test has just asked it.
target_menu() {
    local scope="${1:-all}" selected="" choice
    while true; do
        local items=() media_status="$MEDIA"
        [[ "$MEDIA_MODE" == auto ]] && media_status="$MEDIA (auto)"
        [[ "$scope" == all ]] && items+=("target" "Target: ${DISK:-none yet}")
        items+=("media" "Media: $media_status" "format" "Disk format: $FORMAT" "back" "Back")

        choice=$(whiptail --title "Target and Media" --cancel-button "Back" \
            --default-item "${selected:-${items[0]}}" \
            --menu "What is started, and how the machine sees it:" \
            14 76 4 "${items[@]}" 3>&1 1>&2 2>&3) || true
        [[ -n "$choice" ]] && selected="$choice"
        case "$choice" in
            target) select_disk_menu || true ;;
            media)
                prompt_choice MEDIA_MODE "Media Type" \
                    "How the target is presented to the guest:\n\nauto: plain ISO 9660 images (no partition table) become a\nUSB CD-ROM, everything else a USB disk." 16 70 3 \
                    "auto"  "Detect from the image (recommended)" \
                    "disk"  "USB disk (partitioned media, hybrid ISOs)" \
                    "cdrom" "USB CD-ROM (El Torito boot, read-only)"
                refresh_media_type
                ;;
            format)
                prompt_choice FORMAT "Disk Format" "Select disk format:" 13 50 5 \
                    "raw" "Raw (physical devices, ISO, IMG)" \
                    "qcow2" "QEMU Copy-On-Write" \
                    "vpc" "VHD / Ventoy .vtoy" \
                    "vdi" "VirtualBox Disk" \
                    "vmdk" "VMware Disk"
                refresh_media_type
                ;;
            back|"") break ;;
        esac
    done
}

# --- Hardware --------------------------------------------------------------
system_config_menu() {
    while true; do
        local choice
        choice=$(whiptail --title "Hardware" --cancel-button "Back" \
            --menu "Virtual hardware configuration:" \
            18 70 8 \
            "1" "Quick profiles: $(current_profile) (Windows / Generic)" \
            "2" "RAM: ${MEMORY}MB" \
            "3" "CPU Cores: $CORES" \
            "4" "CPU Threads/core: $THREADS" \
            "5" "CPU Sockets: $SOCKETS" \
            "6" "Machine Type: $MACHINE_TYPE" \
            "7" "USB Version: $USB_VERSION" \
            "8" "Back" \
            3>&1 1>&2 2>&3) || true

        case $choice in
            1) profile_menu ;;
            2) prompt_number MEMORY "RAM Configuration" "RAM in MB (Windows profile: 8192):" 128 262144 ;;
            3) prompt_number CORES "CPU Cores" "Number of CPU cores (1-$(nproc)):" 1 "$(nproc)" ;;
            4) prompt_number THREADS "CPU Threads" "Threads per core (1-2):" 1 2 ;;
            5) prompt_number SOCKETS "CPU Sockets" "Number of CPU sockets (usually 1):" 1 4 ;;
            6)
                prompt_choice MACHINE_TYPE "Machine Type" "Select machine type:" 12 50 3 \
                    "q35" "Modern (recommended)" \
                    "pc" "Legacy compatibility" \
                    "microvm" "Minimal (advanced)"
                ;;
            7)
                prompt_choice USB_VERSION "USB Version" "Select USB controller version:" 12 50 3 \
                    "1.1" "USB 1.1 (UHCI)" \
                    "2.0" "USB 2.0 (EHCI)" \
                    "3.0" "USB 3.0 (xHCI)"
                ;;
            8|"") break ;;
        esac
    done
}

# --- Boot mode and firmware ------------------------------------------------
# shellcheck disable=SC2034  # DUAL_TEST is read by the wizard
bios_menu() {
    local choice current="$BIOS_MODE" firmware="missing"
    [[ "$DUAL_TEST" == true ]] && current="both"
    [[ -f "$DEFAULT_BIOS" ]] && firmware="$(basename "$DEFAULT_BIOS")"
    choice=$(whiptail --title "Boot and Firmware" --cancel-button "Back" \
        --default-item "$current" --menu "Select boot mode:" \
        15 66 5 \
        "uefi" "UEFI (modern, recommended)" \
        "bios" "BIOS Legacy/MBR" \
        "both" "Both, UEFI first, then BIOS" \
        "auto" "Detect from the selected target" \
        "ovmf" "OVMF, the UEFI firmware: $firmware" \
        3>&1 1>&2 2>&3) || return 0

    case "$choice" in
        uefi|bios) BIOS_MODE="$choice" DUAL_TEST=false ;;
        both)      DUAL_TEST=true ;;
        ovmf)      ovmf_management_menu; return 0 ;;
        auto)
            if [[ -z "$DISK" ]]; then
                whiptail --title "Automatic Detection" --msgbox \
                    "Select a target first, then run detection again." 8 55 || true
                return 0
            fi
            local detected reason text="Selected mode"
            detected=$(detect_boot_mode "$DISK") || text="Defaulting to"
            read -r BIOS_MODE reason <<< "$detected"
            DUAL_TEST=false
            whiptail --title "Automatic Detection" --msgbox \
                "$(basename "$DISK"): $reason\n\n$text: $BIOS_MODE" \
                10 60 || true
            ;;
        *) return 0 ;;
    esac
    [[ "$choice" == bios ]] || offer_ovmf
}

# UEFI was chosen and there is no firmware for it: offer to install it.
offer_ovmf() {
    [[ "$DUAL_TEST" == true || "$BIOS_MODE" == uefi ]] || return 0
    [[ -f "$DEFAULT_BIOS" ]] && return 0
    if whiptail --title "OVMF Not Found" --yesno \
        "UEFI needs the OVMF firmware and none was found.\nWould you like to install it now?" 10 56; then
        ovmf_management_menu
    fi
    return 0
}

# --- Network and audio -----------------------------------------------------
network_menu() {
    while true; do
        local choice network_status="Disabled ✗" sound_status="Disabled ✗"
        [[ "$NETWORK" == true ]] && network_status="Enabled ✓"
        [[ "$SOUND" == true ]] && sound_status="Enabled ✓"
        choice=$(whiptail --title "Network and Audio" --cancel-button "Back" \
            --menu "Enter switches it on or off:" 13 70 3 \
            "1" "Network: $network_status" \
            "2" "Audio: $sound_status" \
            "3" "Back" 3>&1 1>&2 2>&3) || true
        case "$choice" in
            1) [[ "$NETWORK" == true ]] && NETWORK=false || NETWORK=true ;;
            2) [[ "$SOUND" == true ]] && SOUND=false || SOUND=true ;;
            3|"") break ;;
        esac
    done
}

# --- Snapshot --------------------------------------------------------------
# Off is asked, on is not.
toggle_snapshot() {
    if [[ "$SNAPSHOT" != true ]]; then
        SNAPSHOT=true
    elif whiptail --title "Disable snapshot?" --yesno \
        "With snapshot OFF the guest can write to the real device/image\n(installers, Ventoy persistence, saved settings...).\n\nDisable snapshot mode?" \
        11 68; then
        SNAPSHOT=false
    fi
    return 0
}

# --- Display and pointer --------------------------------------------------
display_menu() {
    while true; do
        local choice
        choice=$(whiptail --title "Display and Mouse" --cancel-button "Back" \
            --menu "Video card and window (headless ignores the rest):" 15 72 5 \
            "1" "VGA: $VGA_MODE" \
            "2" "Mouse: $MOUSE_MODE" \
            "3" "Image scaling: $DISPLAY_SCALE" \
            "4" "Start fullscreen: $FULLSCREEN" \
            "5" "Back" 3>&1 1>&2 2>&3) || true
        case "$choice" in
            1)
                prompt_choice VGA_MODE "Video Mode" "Select video mode:" 15 60 6 \
                    "virtio" "VirtIO (recommended)" \
                    "virtio-gl" "VirtIO + 3D (niri, Hyprland, DMS)" \
                    "std" "Standard VGA" \
                    "cirrus" "Cirrus Logic" \
                    "qxl" "QXL (SPICE)" \
                    "none" "Headless (serial console only)"
                ;;
            2)
                prompt_choice MOUSE_MODE "Mouse" "Select pointer mode:" 12 70 2 \
                    "tablet" "Integrated pointer (recommended)" \
                    "relative" "Legacy mouse (Ctrl+Alt+G releases capture)"
                ;;
            3)
                prompt_choice DISPLAY_SCALE "Image Scaling" \
                    "Scale the image; guest resolution is configured inside the VM." 12 76 2 \
                    "fit" "Fit image to window (recommended)" \
                    "native" "Native image size"
                ;;
            4) [[ "$FULLSCREEN" == true ]] && FULLSCREEN=false || FULLSCREEN=true ;;
            5|"") break ;;
        esac
    done
}

# --- OVMF management -------------------------------------------------------
ovmf_management_menu() {
    local ovmf_status
    if [[ -f "$DEFAULT_BIOS" ]]; then
        ovmf_status="Present ✓ ($DEFAULT_BIOS)"
    else
        ovmf_status="Missing ✗"
    fi

    local choice
    choice=$(whiptail --title "OVMF Management" \
        --menu "OVMF Status: $ovmf_status\n\nAvailable options:" \
        16 70 4 \
        "1" "Install prebuilt OVMF (package manager)" \
        "2" "Compile OVMF from source" \
        "3" "Custom OVMF path" \
        "4" "Back" \
        3>&1 1>&2 2>&3) || true

    case $choice in
        1) download_ovmf_prebuilt ;;
        2) prepare_ovmf_interactive ;;
        3)
            local path
            path=$(whiptail --title "OVMF Path" \
                --inputbox "Enter OVMF firmware file path (OVMF.fd or OVMF_CODE*.fd):" \
                10 70 "$DEFAULT_BIOS" 3>&1 1>&2 2>&3) || return 0
            [[ -n "$path" ]] || return 0
            if [[ -f "$path" ]]; then
                DEFAULT_BIOS="$path"
            else
                whiptail --title "Not found" --msgbox "File not found:\n$path" 9 60 || true
            fi
            ;;
    esac
}

# --- Configuration management ----------------------------------------------
config_management_menu() {
    local choice
    choice=$(whiptail --title "Configuration Management" \
        --menu "Configuration file: $CONFIG_FILE" \
        12 70 4 \
        "1" "Save current configuration" \
        "2" "Load saved configuration" \
        "3" "Reset to default configuration" \
        "4" "Back" \
        3>&1 1>&2 2>&3) || true

    case $choice in
        1)
            save_config
            whiptail --title "Saved" --msgbox "Configuration saved to:\n$CONFIG_FILE" 9 60 || true
            ;;
        2)
            if [[ -f "$CONFIG_FILE" ]]; then
                load_config
                whiptail --title "Loaded" --msgbox "Configuration loaded successfully!" 8 40 || true
            else
                whiptail --title "Error" --msgbox "No saved configuration found." 8 40 || true
            fi
            ;;
        3)
            if whiptail --title "Reset Configuration" --yesno \
                "Reset to default values?\nThe current configuration will be lost." \
                10 50; then
                reset_to_defaults
                whiptail --title "Reset" --msgbox "Configuration reset to defaults." 8 50 || true
            fi
            ;;
    esac
}

# --- Diagnostics -----------------------------------------------------------
diagnostic_menu() {
    while true; do
        local choice
        choice=$(whiptail --title "System Diagnostics" \
            --menu "Diagnostic tools:" \
            13 60 4 \
            "1" "Hardware Info" \
            "2" "KVM Test" \
            "3" "Verify Dependencies" \
            "4" "Back" \
            3>&1 1>&2 2>&3) || true

        case $choice in
            1) show_hardware_info ;;
            2) test_kvm_functionality ;;
            3) verify_all_dependencies ;;
            4|"") break ;;
        esac
    done
}
