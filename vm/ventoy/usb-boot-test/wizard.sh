# shellcheck shell=bash
# The guided test: three questions and a summary, from the target to the boot.
#
#   target  → what is tested (device or image)
#   boot    → the firmware: UEFI, BIOS, or both one after the other
#   profile → the kind of system, which sets the virtual hardware
#   summary → start, customize the rest, or go back
#
# Every question opens on the answer that fits the target or the last test, so
# Enter all the way starts it. Esc (or Back) returns to the question before;
# on the first one it leaves the wizard.
#
# "Use current settings" is the summary alone: Back leaves it, Customize opens
# all the settings, and a target is asked only when there is none.

# The target is still there: a USB stick can be pulled out at any time.
target_present() {
    [[ -n "$DISK" && ( -b "$DISK" || -f "$DISK" ) ]]
}

# wizard_run [target|current]: 0 when a test was started, 1 when it was left.
wizard_run() {
    local from="${1:-target}" step rc
    step="$from"
    while true; do
        rc=0
        case "$step" in
            current)
                if ! target_present; then
                    if [[ -n "$DISK" ]]; then
                        whiptail --title "Target not found" --msgbox \
                            "$DISK is not there any more.\n\nPlug it in again or choose another one." 10 70 || true
                    fi
                    select_disk_menu "What do you want to test?" || rc=$?
                    [[ $rc -eq 1 ]] && return 1
                    continue                    # asked again if it was refused
                fi
                wizard_summary || rc=$?
                case $rc in
                    0) target_present || continue
                       start_test; return 0 ;;
                    2) settings_menu ;;
                    *) return 1 ;;
                esac
                ;;
            target)
                select_disk_menu "1/3 · What do you want to test?" || rc=$?
                case $rc in
                    0) step=boot ;;
                    1) return 1 ;;
                    *) ;;                       # a path that was refused: ask again
                esac
                ;;
            boot)
                wizard_boot || rc=$?
                if [[ $rc -eq 0 ]]; then step=profile; else step=target; fi
                ;;
            profile)
                wizard_profile || rc=$?
                if [[ $rc -eq 0 ]]; then step=summary; else step=boot; fi
                ;;
            summary)
                wizard_summary || rc=$?
                case $rc in
                    0) if target_present; then start_test; return 0; fi
                       step=current ;;          # says it, and asks another one
                    2) settings_menu test ;;    # then the summary again
                    *) step=profile ;;
                esac
                ;;
        esac
    done
}

# The firmware. The answer read from the target is the one selected.
# shellcheck disable=SC2034  # DUAL_TEST is read by test_summary and start_test
wizard_boot() {
    local detected suggested="$BIOS_MODE" reason hint
    if detected=$(detect_boot_mode "$DISK"); then
        read -r suggested reason <<< "$detected"
        hint="$(basename "$DISK"): $reason."
    else
        read -r _ reason <<< "$detected"
        hint="$(basename "$DISK"): ${reason%%, defaulting*}; the mode of the last test is selected."
    fi
    [[ "$DUAL_TEST" == true ]] && suggested="both"

    local choice
    choice=$(whiptail --title "2/3 · How does it boot?" --cancel-button "Back" \
        --default-item "$suggested" --menu "$hint" 14 74 3 \
        "uefi" "UEFI · modern PCs" \
        "bios" "BIOS · legacy / MBR" \
        "both" "Both · UEFI first, then BIOS" \
        3>&1 1>&2 2>&3) || return 1
    [[ -n "$choice" ]] || return 1

    DUAL_TEST=false
    case "$choice" in
        both) DUAL_TEST=true ;;
        *)    BIOS_MODE="$choice" ;;
    esac
    offer_ovmf
}

# The kind of system. "Keep my settings" is offered only when the hardware was
# changed by hand, and is then the one selected.
wizard_profile() {
    local current items=()
    current=$(current_profile)
    items+=("generic" "💿 Linux and the rest · 2 GiB, 4 cores, VirtIO video")
    items+=("windows" "🪟 Windows · 8 GiB, 4 cores, standard VGA")
    if [[ "$current" == custom ]]; then
        items+=("custom" "🔧 Keep my settings · ${MEMORY} MB, ${CORES} cores, VGA $VGA_MODE")
    fi

    local choice
    choice=$(whiptail --title "3/3 · What is on it?" --cancel-button "Back" \
        --default-item "$current" \
        --menu "It sets memory, processor and video card.\nThe rest can be changed from the summary." \
        14 74 3 "${items[@]}" 3>&1 1>&2 2>&3) || return 1
    case "$choice" in
        windows|generic) apply_hardware_profile "$choice" ;;
        custom) ;;
        *) return 1 ;;
    esac
    return 0
}

# What is about to start, in a few lines.
test_summary() {
    local mode="$BIOS_MODE"
    [[ "$DUAL_TEST" == true ]] && mode="uefi, then bios"
    local summary device=""
    # The name of a device can be another disk after a restart: say which one.
    [[ -b "$DISK" ]] && device=" · $(lsblk -dno MODEL,SIZE "$DISK" 2>/dev/null | xargs || true)"
    summary="• Target: $DISK$device ($FORMAT, $(media_label))\n"
    summary+="• Mode: $mode\n"
    if [[ "$SNAPSHOT" == false && "$MEDIA" != cdrom ]]; then
        summary+="• ⚠ Snapshot: OFF · THE GUEST WRITES TO THE TARGET\n"
    else
        summary+="• Snapshot: $(snapshot_label)\n"
    fi
    summary+="• RAM: ${MEMORY}MB · CPU: ${CORES}c/${THREADS}t/${SOCKETS}s · USB: $USB_VERSION\n"
    summary+="• VGA: $VGA_MODE"
    if [[ "$VGA_MODE" != none ]]; then
        summary+=" · Mouse: $MOUSE_MODE · Scale: $DISPLAY_SCALE"
        [[ "$FULLSCREEN" == true ]] && summary+=" · Fullscreen"
    fi
    summary+="\n• Network: $([[ $NETWORK == true ]] && echo "Yes" || echo "No")"
    summary+=" · Audio: $([[ $SOUND == true ]] && echo "Yes" || echo "No")"
    printf '%s' "$summary"
}

# The same in one line, for the main menu: what the dashboard above it does not
# already say. It is cut at the width of the menu: keep it under 60 columns.
test_preview() {
    local on_off=(off on) net=0 sound=0
    [[ "$NETWORK" == true ]] && net=1
    [[ "$SOUND" == true ]] && sound=1
    local preview="${MEMORY} MB · ${CORES} cores · video $VGA_MODE"
    preview+=" · audio ${on_off[sound]} · network ${on_off[net]}"
    printf '%s' "$preview"
}

# 0 start, 2 customize, 1 back.
wizard_summary() {
    local choice
    choice=$(whiptail --title "Ready to start" --cancel-button "Back" --default-item "start" \
        --menu "$(test_summary)\n\nCtrl+C in the terminal ends the test." 20 78 3 \
        "start"     "🚀 Start the test" \
        "customize" "🔧 Customize · hardware, display, network, snapshot" \
        "back"      "Back" \
        3>&1 1>&2 2>&3) || return 1
    case "$choice" in
        start)     return 0 ;;
        customize) return 2 ;;
        *)         return 1 ;;
    esac
}

start_test() {
    if [[ "$DUAL_TEST" == true ]]; then
        start_dual_test
    else
        start_single_test
    fi
}
