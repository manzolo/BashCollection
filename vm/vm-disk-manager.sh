#!/bin/bash
# PKG_NAME: vm-disk-manager
# PKG_VERSION: 4.2.1
# PKG_SECTION: admin
# PKG_PRIORITY: optional
# PKG_ARCHITECTURE: all
# PKG_DEPENDS: bash (>= 4.0), qemu-utils, whiptail, gdisk, parted
# PKG_RECOMMENDS: qemu-system-x86, gparted, libguestfs-tools, manzolo-dialog
# PKG_MAINTAINER: Manzolo <manzolo@libero.it>
# PKG_DESCRIPTION: Comprehensive virtual disk management tool with TUI
# PKG_LONG_DESCRIPTION: Advanced tool for managing QEMU/KVM virtual disk images
#  with interactive text-based interface.
#  .
#  Features:
#  - Create, resize, and convert virtual disk images
#  - NBD mounting for direct filesystem access
#  - Partition management with GParted integration
#  - Snapshot management
#  - Format conversion (qcow2, raw, vdi, vmdk)
#  - Disk image optimization and compression
#  - Interactive file browser for image contents
#  - LUKS encryption support
#  - LVM management
#  - Enhanced UEFI support with persistent NVRAM storage
#  - Cross-distribution OVMF firmware detection
# PKG_HOMEPAGE: https://github.com/manzolo/BashCollection

# Main VM image management script
# Sources helper scripts from vm_disk_manager subdirectory relative to script location

# Determine the directory where the script is located (resolving symlinks)
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_DIR="$(dirname "$SCRIPT_PATH")"

# The menus in the style of the Manzolo tools, when manzolo-dialog is installed
eval "$(manzolo-dialog --functions 2>/dev/null || true)"

# These two answer without root
case "${1:-}" in
    -h|--help)
        echo "Usage: sudo vm-disk-manager"
        echo
        echo "Manage virtual disk images (qcow2, raw, vdi, vmdk, vhd): resize, partitions, mount,"
        echo "convert, compress, start in QEMU. Interactive: it asks for the image."
        echo
        echo "  -V, --version    Show the version"
        echo "  -h, --help       Show this help"
        exit 0
        ;;
    -V|--version)
        echo "vm-disk-manager $(grep -m1 '^# PKG_VERSION:' "$SCRIPT_PATH" | awk '{print $3}')"
        exit 0
        ;;
esac

# On the terminal, not in a dialog: the command to run can be read and copied
if [ "$EUID" -ne 0 ]; then
    echo "vm-disk-manager must be run as root: it attaches and mounts disk images." >&2
    echo "Run: sudo vm-disk-manager" >&2
    exit 1
fi

# Global variables
SCRIPT_NAME="VM Image Manager Pro"
# shellcheck disable=SC2034  # read by the sourced modules
NBD_DEVICE=""
# shellcheck disable=SC2034  # read by the sourced modules
MOUNTED_PATHS=()
# shellcheck disable=SC2034  # read by the sourced modules
LUKS_MAPPED=()
# shellcheck disable=SC2034  # read by the sourced modules
LVM_ACTIVE=()
# shellcheck disable=SC2034  # read by the sourced modules
VG_DEACTIVATED=()
# shellcheck disable=SC2034  # read by the sourced modules
OWN_VGS=()
# shellcheck disable=SC2034  # read by the sourced modules
QEMU_PID=""
# shellcheck disable=SC2034  # read by the sourced modules
INSTALLED_PACKAGES=()
# shellcheck disable=SC2034  # set by the sourced modules
CLEANUP_DONE=false
LOG_FILE="/tmp/vm_image_manager_log_$$.txt"
# shellcheck disable=SC2034  # read by the sourced modules
LAST_DIR_FILE="/tmp/vm_disk_manager_last_dir"

echo "Script started at $(date)" > "$LOG_FILE"

shopt -s globstar

# Scan and "source" .sh file recursive.
for script in "$SCRIPT_DIR/vm-disk-manager/"**/*.sh; do
    if [ -f "$script" ]; then
        # shellcheck source=/dev/null
        source "$script"
    else
        echo "Error: file script $script not found."
        exit 1
    fi
done

shopt -u globstar

configure_lsof_environment

# Trap for automatic cleanup on exit
trap cleanup EXIT INT TERM

whiptail --title "$SCRIPT_NAME" --msgbox "WARNING: This script performs advanced operations on disk images.\n\nThese operations carry the risk of data loss.\n\nYou are solely responsible for any damage or data loss that may occur.\n\nALWAYS BACK UP YOUR DISK IMAGES BEFORE USING THIS SCRIPT.\n\nUSE AT YOUR OWN RISK." 15 70

log "Checking dependencies..."
check_and_install_dependencies

echo "Starting interface..."
file=$(select_file)

if [ $? -ne 0 ] || [ ! -f "$file" ]; then
    whiptail --msgbox "No file selected or file not found. Exiting." 8 50
    exit 1
fi

main_menu "$file"

log "Script terminated."
