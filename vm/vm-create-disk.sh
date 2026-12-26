#!/bin/bash
# PKG_NAME: vm-create-disk
# PKG_VERSION: 2.0.4
# PKG_SECTION: admin
# PKG_PRIORITY: optional
# PKG_ARCHITECTURE: all
# PKG_DEPENDS: bash (>= 4.0), qemu-utils, parted, e2fsprogs, bc, psmisc, udev, whiptail
# PKG_RECOMMENDS: dosfstools, ntfs-3g, xfsprogs, btrfs-progs
# PKG_MAINTAINER: Manzolo <manzolo@libero.it>
# PKG_DESCRIPTION: Interactive virtual disk creation wizard
# PKG_LONG_DESCRIPTION: User-friendly tool for creating QEMU virtual disk images
#  with guided configuration for size, format, and options.
#  .
#  Features:
#  - Multiple format support (qcow2, raw, vdi, vmdk)
#  - MBR and GPT partition table support
#  - Automatic partition creation and formatting
#  - Interactive and batch modes
#  - NBD mounting for direct access
#  - Filesystem creation (ext4, btrfs, xfs, etc.)
#  - Preallocation options for performance
# PKG_HOMEPAGE: https://github.com/manzolo/BashCollection

# ==============================================================================
# IMPROVED CORE FUNCTIONS FOR VIRTUAL DISK CREATOR
# ==============================================================================

# Global cleanup variables
declare -g DEVICE=""
declare -g CLEANUP_REGISTERED=0

# ==============================================================================
# ERROR HANDLING & CLEANUP
# ==============================================================================

# Register cleanup trap handlers
register_cleanup() {
    if [ "$CLEANUP_REGISTERED" -eq 0 ]; then
        trap cleanup_on_exit EXIT INT TERM
        CLEANUP_REGISTERED=1
    fi
}

# Main cleanup function called on script exit
cleanup_on_exit() {
    local exit_code=$?
    
    if [ -n "$DEVICE" ]; then
        log "Cleaning up device $DEVICE..."
        cleanup_device "$DEVICE"
    fi
    
    # Clean up any temporary files
    rm -f /tmp/disk_creator_device_info 2>/dev/null
    
    exit $exit_code
}

# Define global variables for disk and partition configuration
# shellcheck disable=SC2034  # read by the sourced modules
DISK_NAME=""
# shellcheck disable=SC2034  # read by the sourced modules
DISK_SIZE=""
# shellcheck disable=SC2034  # read by the sourced modules
DISK_FORMAT=""
# shellcheck disable=SC2034  # read by the sourced modules
PARTITION_TABLE="mbr" # Default to MBR
# shellcheck disable=SC2034  # read by the sourced modules
PREALLOCATION="off"   # Default to sparse allocation
# shellcheck disable=SC2034  # read by the sourced modules
declare -a PARTITIONS=()
VERBOSE=${VERBOSE:-0} # Verbosity flag (0 = silent, 1 = verbose)

# Color codes for output
# shellcheck disable=SC2034  # read by the sourced modules
declare -r RED='\033[0;31m'
# shellcheck disable=SC2034  # read by the sourced modules
declare -r GREEN='\033[0;32m'
# shellcheck disable=SC2034  # read by the sourced modules
declare -r YELLOW='\033[1;33m'
# shellcheck disable=SC2034  # read by the sourced modules
declare -r BLUE='\033[0;34m'
# shellcheck disable=SC2034  # read by the sourced modules
declare -r GRAY='\033[0;37m'
# shellcheck disable=SC2034  # read by the sourced modules
declare -r NC='\033[0m'

# Determine the directory where the script is located (resolving symlinks)
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_DIR="$(dirname "$SCRIPT_PATH")"

export LC_ALL=C
# On Debian these are not in the PATH of a user: parted and mkfs looked as if they were missing
PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"

shopt -s globstar

# Scan and "source" .sh file recursive.
for script in "$SCRIPT_DIR/vm-create-disk/"**/*.sh; do
    if [ -f "$script" ]; then
        # shellcheck source=/dev/null
        source "$script"
    else
        echo "Error: file script $script not found."
        exit 1
    fi
done

shopt -u globstar

#demo_logging

# Main logic
case "${1:-}" in
    -h|--help)
        show_help
        exit 0
        ;;
    --reverse)
        if [ "$#" -ne 2 ]; then
            error "Usage: $0 --reverse <disk_image>"
            exit 1
        fi
        check_dependencies
        generate_config "$2"
        ;;
    --info)
        if [ "$#" -ne 2 ]; then
            error "Usage: $0 --info <disk_image>"
            exit 1
        fi
        check_dependencies
        info_disk "$2"
        ;;
    "")
        check_dependencies
        interactive_mode
        ;;
    *)
        if [ "$#" -eq 1 ]; then
            check_dependencies
            non_interactive_mode "$1"
        else
            error "Invalid arguments. Use -h for help."
            exit 1
        fi
        ;;
esac