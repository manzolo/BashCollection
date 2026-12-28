#!/bin/bash
# PKG_NAME: vm-disk-manager
# PKG_VERSION: 4.5.0
# PKG_SECTION: admin
# PKG_PRIORITY: optional
# PKG_ARCHITECTURE: all
# PKG_DEPENDS: bash (>= 4.0), qemu-utils, whiptail, gdisk, parted, jq, lsof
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
        echo "Usage: sudo vm-disk-manager [IMAGE]"
        echo
        echo "Manage virtual disk images (qcow2, raw, vdi, vmdk, vhd): resize, partitions, mount,"
        echo "compress, start in QEMU. Interactive. Without IMAGE it offers the last images used,"
        echo "those of this folder and those of libvirt, then the folders."
        echo
        echo "  -V, --version    Show the version"
        echo "  -h, --help       Show this help"
        exit 0
        ;;
    -V|--version)
        echo "vm-disk-manager $(grep -m1 '^# PKG_VERSION:' "$SCRIPT_PATH" | awk '{print $3}')"
        exit 0
        ;;
    -*)
        echo "vm-disk-manager: $1: unknown option (--help)" >&2
        exit 2
        ;;
esac

# On the terminal, not in a dialog: the command to run can be read and copied
if [ "$EUID" -ne 0 ]; then
    echo "vm-disk-manager must be run as root: it attaches and mounts disk images." >&2
    echo "Run: sudo vm-disk-manager" >&2
    exit 1
fi

# The image on the command line: the menus that choose one are skipped
IMAGE_ARGUMENT=""
if [ $# -gt 0 ]; then
    if [ ! -f "$1" ]; then
        echo "vm-disk-manager: $1: there is no such file" >&2
        exit 1
    fi
    IMAGE_ARGUMENT=$(readlink -f -- "$1")
fi

# Global variables
# shellcheck disable=SC2034  # read by the sourced modules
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
# The files of this run (log, what QEMU writes, results of the steps), in a folder of its own
# that only root can enter: a name in /tmp that anybody can guess is a place where anybody can
# put a link, and root then writes where the link goes. The cleanup removes it, and keeps the log
# as last.log beside the last images used.
VMDM_RUN_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vm-disk-manager.XXXXXXXX") || { echo "vm-disk-manager: cannot make a temporary folder" >&2; exit 1; }
# shellcheck disable=SC2034  # read by the sourced modules
QEMU_LEFT=false
LOG_FILE="$VMDM_RUN_DIR/log"
# The last images used and the folder of the last one. In the home of root, whatever HOME sudo
# has kept: not in /tmp nor in a folder of a user, where others could write what root then reads
# (or put a link where root then writes)
STATE_DIR="$(getent passwd 0 | cut -d: -f6)"
STATE_DIR="${STATE_DIR:-/root}/.local/share/vm-disk-manager"
mkdir -p "$STATE_DIR" 2>/dev/null || STATE_DIR=""
# shellcheck disable=SC2034  # read by the sourced modules
LAST_DIR_FILE="${STATE_DIR:+$STATE_DIR/last-dir}"
# shellcheck disable=SC2034  # read by the sourced modules
RECENT_FILE="${STATE_DIR:+$STATE_DIR/recent}"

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

# One cleanup, at the exit. A signal ends the tool, and so reaches it: it does not clean up and
# then let the operation that was interrupted go on, on devices that are no longer there.
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

log "Checking dependencies..."
check_and_install_dependencies

if [ -n "$IMAGE_ARGUMENT" ]; then
    file=$IMAGE_ARGUMENT
    remember_image "$file"
else
    # leaving without an image is not an error
    file=$(select_file) || exit 0
fi

main_menu "$file"

log "Script terminated."
