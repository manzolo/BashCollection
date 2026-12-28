#!/bin/bash
# PKG_NAME: manzolo-disk-clone
# PKG_VERSION: 2.14.0
# PKG_SECTION: admin
# PKG_PRIORITY: optional
# PKG_ARCHITECTURE: all
# PKG_DEPENDS: bash (>= 4.0), dialog, partclone, qemu-utils, parted, gdisk, pv, dmsetup
# PKG_RECOMMENDS: cryptsetup, lvm2, manzolo-dialog, rsync, dosfstools, exfatprogs, xfsprogs
# PKG_SUGGESTS: pv
# PKG_MAINTAINER: Manzolo <manzolo@libero.it>
# PKG_DESCRIPTION: Clone disks between physical and virtual formats
# PKG_LONG_DESCRIPTION: Advanced disk cloning tool with dry-run mode and smart cloning.
#  .
#  Features:
#  - Clone virtual to physical disks
#  - Clone physical to virtual images
#  - Virtual to virtual conversion with compression
#  - LUKS encryption support with UUID preservation
#  - GPT and MBR partition table support
#  - Dry-run mode for testing
#  - Uses partclone for efficient space usage
# PKG_HOMEPAGE: https://github.com/manzolo/BashCollection
set -euo pipefail

# ╔══════════════════════════════════════════════╗
# ║        Manzolo Disk Cloner                   ║
# ║     With Dry Run & Enhanced Structure        ║
# ╚══════════════════════════════════════════════╝

# shellcheck disable=SC2034  # read by the sourced modules
SHOW_HIDDEN=false
# shellcheck disable=SC2034  # read by the sourced modules
SELECTED_FILE=""
# shellcheck disable=SC2034  # set by the sourced modules
GPT_SUPPORT=false
DRY_RUN=false
OPERATION_STATUS=0

SCRIPT_DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")

# The menus in the style of the Manzolo tools, when manzolo-dialog is installed
eval "$(manzolo-dialog --functions 2>/dev/null || true)"
readonly SCRIPT_DIR
SCRIPT_VERSION=$(grep '^# PKG_VERSION:' "${BASH_SOURCE[0]}" | awk '{print $3}') || true
readonly SCRIPT_VERSION

# ───────────────────────────────
# Load helper scripts
# ───────────────────────────────
load_modules() {
    for script in "$SCRIPT_DIR/manzolo-disk-clone/"*.sh; do
        if [ -f "$script" ]; then
            # shellcheck source=/dev/null
            source "$script"
        else
            echo "Error: missing module $script"
            exit 1
        fi
    done
}

load_modules

# ───────────────────────────────
# One operation of the menu
# ───────────────────────────────
# run_operation FUNCTION: the operation stops at its first command that fails, and the tool comes
# back to the menu.
#
# "FUNCTION || true" brought the tool back to the menu too, but bash turns "set -e" off in
# everything called on the left of "||": a copy that failed was followed by the resize, by
# "UUID preserved" and by the next partition. Here the operation runs in a subshell that is not
# part of a test, so "set -e" holds inside it; its status is read afterwards.
run_operation() {
    local status=0

    set +e
    # The subshell knows what it attached and which image is half written, this shell does not: it
    # is the subshell that lets go of them, on every way out. An image of a disk is private.
    ( set -e; umask 077
      trap p2v_release EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
      "$@" )
    status=$?
    set -e
    # shellcheck disable=SC2034  # read by batch_main, in batch.sh
    OPERATION_STATUS=$status
    # without menus, a question that waits for its yes is not a failure to tell about
    if [ "$BATCH" = true ] && [ -e "$BATCH_STATE/asked" ]; then cleanup_resources || true; return 0; fi

    if [ "$status" -ne 0 ]; then
        log "❌ $1 stopped before the end (status $status)"
        # what the operation had attached is released now, not when the tool exits
        cleanup_resources || true
        dialog --title "Operation not completed" \
            --msgbox "The operation stopped before the end: cancelled, refused or failed (status $status).\n\nNothing after the point where it stopped was done. The log has the details." 10 76 || true
    fi
    return 0
}

# ───────────────────────────────
# Main menu
# ───────────────────────────────
main_menu() {
    while true; do
        local menu_title="⚡ Manzolo Disk Cloner v${SCRIPT_VERSION} ✨"
        [ "$DRY_RUN" = true ] && menu_title="🧪 $menu_title - DRY RUN"

        local choice
        choice=$(dialog --clear --title "$menu_title" \
            --menu "Select cloning type:" 18 85 7 \
            "1" "📦 → 📼 Virtual to Physical" \
            "2" "📼 → 📦 Physical to Virtual" \
            "3" "💿 → 📦 Virtual to Virtual (Compress)" \
            "4" "📼 → 📼 Physical to Physical (Simple)" \
            "5" "📼 → 📼 Physical to Physical (UUID Preservation)" \
            "6" "📚  About & Features" \
            "0" "🚪 Exit" \
            3>&1 1>&2 2>&3) || true

        clear
        case $choice in
            1) run_operation clone_virtual_to_physical ;;
            2) run_operation clone_physical_to_virtual ;;
            3) run_operation clone_virtual_to_virtual ;;
            4) run_operation clone_physical_to_physical_simple ;;
            5) run_operation clone_physical_to_physical_with_uuid ;;
            6) show_about || true ;;
            0|"") break ;;
        esac
    done
}

# ───────────────────────────────
# About
# ───────────────────────────────
show_about() {
    local text="🚀 FEATURES:\n\n✓ Smart Cloning: Copies only used space\n✓ Physical to Physical: Direct device cloning\n✓ UUID Preservation\n✓ An image on a smaller disk, if its partitions fit\n✓ LUKS Support\n✓ DRY RUN Mode\n..."
    [ "$DRY_RUN" = true ] && text="$text\n\n🧪 DRY RUN MODE ACTIVE"
    dialog --title "About Manzolo Disk Cloner v${SCRIPT_VERSION}" --msgbox "$text" 26 85
}

# ───────────────────────────────
# Main execution
# ───────────────────────────────
main() {
    parse_args "$@"
    check_root "$@"
    if [ "$BATCH_OPERATION" = list ]; then list_disks; exit 0; fi
    if [ "$BATCH_OPERATION" = plan ]; then
        # measuring an XFS mounts it for a moment: let go on every way out, a stop too
        trap 'fit_release || true' EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
        if [ -b "$BATCH_SOURCE" ] && [ -e "/sys/class/block/${BATCH_SOURCE##*/}/partition" ]; then plan_partition; else plan_disks; fi
        exit
    fi
    if [ "$BATCH_OPERATION" = stop ]; then stop_run "$BATCH_NAME"; exit; fi
    trap cleanup EXIT INT TERM
    check_dependencies
    check_partclone_tools
    check_uuid_tools
    check_optional_tools
    if [ "$BATCH" = true ]; then
        local batch_status=0
        batch_main || batch_status=$?
        exit "$batch_status"
    fi

    print_banner
    [ "$DRY_RUN" = true ] && log "🧪 All operations will be simulated"

    main_menu

    log "=============================="
    [ "$DRY_RUN" = true ] && log "✅ DRY RUN finished at $(date)" || log "✅ Finished at $(date)"
    log "=============================="
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
