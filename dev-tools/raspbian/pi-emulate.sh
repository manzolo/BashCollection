#!/bin/bash
# PKG_NAME: pi-emulate
# PKG_VERSION: 4.3.3
# PKG_SECTION: utils
# PKG_PRIORITY: optional
# PKG_ARCHITECTURE: all
# PKG_DEPENDS: bash (>= 4.0), whiptail, qemu-system-arm, qemu-utils, wget, unzip
# PKG_RECOMMENDS: qemu-system-gui, pulseaudio
# PKG_SUGGESTS: curl
# PKG_MAINTAINER: Manzolo <manzolo@libero.it>
# PKG_DESCRIPTION: Complete Raspberry Pi emulation manager for QEMU
# PKG_LONG_DESCRIPTION: Advanced TUI tool for managing Raspberry Pi OS emulation in QEMU.
#  .
#  Features:
#  - Download and manage Raspberry Pi OS images
#  - Auto-download compatible QEMU kernels and DTBs
#  - Create and manage VM instances with snapshots
#  - Configure memory, SSH, VNC, and audio settings
#  - Support for multiple Raspbian versions (Jessie to Bullseye)
#  - Instance cloning and snapshot management
#  - Interactive whiptail-based interface
#  - Comprehensive logging and error handling
# PKG_HOMEPAGE: https://github.com/manzolo/BashCollection

set -e

# ==============================================================================
# GLOBAL CONFIGURATION - v4.3 Enhanced Edition
# ==============================================================================

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
readonly SCRIPT_DIR
readonly VERSION="4.3"
readonly WORK_DIR="${HOME}/.qemu-rpi-manager"
# shellcheck disable=SC2034  # read by the sourced modules
readonly IMAGES_DIR="${WORK_DIR}/images"
# shellcheck disable=SC2034  # read by the sourced modules
readonly KERNELS_DIR="${WORK_DIR}/kernels"
# shellcheck disable=SC2034  # read by the sourced modules
readonly DTBS_DIR="${WORK_DIR}/dtbs"
# shellcheck disable=SC2034  # read by the sourced modules
readonly SNAPSHOTS_DIR="${WORK_DIR}/snapshots"
readonly CONFIGS_DIR="${WORK_DIR}/configs"
readonly LOGS_DIR="${WORK_DIR}/logs"
# shellcheck disable=SC2034  # read by the sourced modules
readonly TEMP_DIR="${WORK_DIR}/temp"
# shellcheck disable=SC2034  # read by the sourced modules
readonly CACHE_DIR="${WORK_DIR}/cache"
# shellcheck disable=SC2034  # read by the sourced modules
readonly MOUNT_DIR="${WORK_DIR}/mount"

# Configuration files
# shellcheck disable=SC2034  # read by the sourced modules
readonly INSTANCES_DB="${CONFIGS_DIR}/instances.db"

# Logging
# shellcheck disable=SC2034  # read by the sourced modules
LOG_FILE="${LOGS_DIR}/qemu-rpi-$(date +%Y%m%d-%H%M%S).log"
# shellcheck disable=SC2034  # read by the sourced modules
readonly LOG_FILE

# QEMU defaults
# shellcheck disable=SC2034  # read by the sourced modules
readonly DEFAULT_MEMORY="256"  # Fixed for VersatilePB limit
# shellcheck disable=SC2034  # read by the sourced modules
readonly DEFAULT_SSH_PORT="5022"
# shellcheck disable=SC2034  # read by the sourced modules
readonly FALLBACK_KERNEL="kernel-qemu-4.4.34-jessie"

# Enhanced Kernel Database
# shellcheck disable=SC2034  # read by the sourced modules
declare -A KERNEL_DB=(
    ["5.10.63"]="https://github.com/dhruvvyas90/qemu-rpi-kernel/raw/master/kernel-qemu-5.10.63-bullseye|bullseye|modern"
    ["5.4.51"]="https://github.com/dhruvvyas90/qemu-rpi-kernel/raw/master/kernel-qemu-5.4.51-buster|buster|modern"
    ["4.19.50"]="https://github.com/dhruvvyas90/qemu-rpi-kernel/raw/master/kernel-qemu-4.19.50-buster|buster|stable"
    ["4.14.79"]="https://github.com/dhruvvyas90/qemu-rpi-kernel/raw/master/kernel-qemu-4.14.79-stretch|stretch|stable"
    ["4.4.34"]="https://github.com/dhruvvyas90/qemu-rpi-kernel/raw/master/kernel-qemu-4.4.34-jessie|jessie|legacy"
)

# OS Catalog
# shellcheck disable=SC2034  # read by the sourced modules
declare -A OS_CATALOG=(
    ["jessie_2017_full"]="jessie|2017-04-10|4.4.34|full|http://downloads.raspberrypi.org/raspbian/images/raspbian-2017-04-10/2017-04-10-raspbian-jessie.zip"
    ["jessie_2017_lite"]="jessie|2017-04-10|4.4.34|lite|http://downloads.raspberrypi.org/raspbian_lite/images/raspbian_lite-2017-04-10/2017-04-10-raspbian-jessie-lite.zip"
    ["stretch_2018_full"]="stretch|2018-11-13|4.14.79|full|http://downloads.raspberrypi.org/raspbian/images/raspbian-2018-11-15/2018-11-13-raspbian-stretch.zip"
    ["stretch_2018_lite"]="stretch|2018-11-13|4.14.79|lite|http://downloads.raspberrypi.org/raspbian_lite/images/raspbian_lite-2018-11-15/2018-11-13-raspbian-stretch-lite.zip"
    ["buster_2020_full"]="buster|2020-02-13|5.4.51|full|http://downloads.raspberrypi.org/raspbian/images/raspbian-2020-02-14/2020-02-13-raspbian-buster.zip"
    ["buster_2020_lite"]="buster|2020-02-13|5.4.51|lite|http://downloads.raspberrypi.org/raspbian_lite/images/raspbian_lite-2020-02-14/2020-02-13-raspbian-buster-lite.zip"
    ["bullseye_2022_full"]="bullseye|2022-04-04|5.10.63|full|https://downloads.raspberrypi.org/raspios_armhf/images/raspios_armhf-2022-04-07/2022-04-04-raspios-bullseye-armhf.img.xz"
    ["bullseye_2022_lite"]="bullseye|2022-04-04|5.10.63|lite|https://downloads.raspberrypi.org/raspios_lite_armhf/images/raspios_lite_armhf-2022-04-07/2022-04-04-raspios-bullseye-armhf-lite.img.xz"
    ["bookworm_2025_full"]="bookworm|2025-05-13|4.4.34|full|https://downloads.raspberrypi.org/raspios_full_armhf/images/raspios_full_armhf-2025-05-13/2025-05-13-raspios-bookworm-armhf-full.img.xz"
    ["bookworm_2025_lite"]="bookworm|2025-05-13|4.4.34|lite|https://downloads.raspberrypi.org/raspios_lite_armhf/images/raspios_lite_armhf-2025-05-13/2025-05-13-raspios-bookworm-armhf-lite.img.xz"
)

# Audio backend options
# shellcheck disable=SC2034  # read by the sourced modules
declare -A AUDIO_BACKENDS=(
    ["none"]="No audio"
    ["pa"]="PulseAudio"
    ["alsa"]="ALSA"
    ["sdl"]="SDL"
    ["oss"]="OSS"
)

# ───────────────────────────────
# Load helper scripts
# ───────────────────────────────
load_modules() {
    for script in "$SCRIPT_DIR/pi-emulate/"*.sh; do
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

trap 'handle_error $LINENO' ERR
trap 'cleanup_and_exit' EXIT INT TERM

# ==============================================================================
# MAIN EXECUTION
# ==============================================================================

main() {
    if ! init_workspace; then
        echo "Failed to initialize workspace"
        exit 1
    fi
    
    log_init
    
    if ! check_dialog; then
        echo "Dialog is required but not available"
        exit 1
    fi
    
    if ! check_requirements; then
        echo "Failed to check/install requirements"
        exit 1
    fi
    
    while true; do
        # Cancel/Esc in a dialog is a non-zero exit: under set -e it used to end the whole tool.
        # Every entry handles an empty answer itself, so a failure here only means "back to the menu".
        choice=$(show_main_menu) || true
        
        case $choice in
            1) quick_start || true ;;
            2) create_instance || true ;;
            3) list_instances || true ;;
            4) download_os_image || true ;;
            5) manage_kernels || true ;;
            6) configure_audio || true ;;
            7) system_diagnostics || true ;;
            8) performance_monitor || true ;;
            9) view_logs || true ;;
            10) show_performance_tips || true ;;
            11) clean_workspace || true ;;
            0|"") break ;;
            *) dialog --msgbox "Invalid option!" 8 30 ;;
        esac
    done
    
    cleanup_and_exit
}

# ==============================================================================
# ENTRY POINT
# ==============================================================================

SUDO_CMD=""
if [ "$EUID" -ne 0 ]; then
    # shellcheck disable=SC2034  # read by the sourced modules
    SUDO_CMD="sudo"
fi

while [[ $# -gt 0 ]]; do
    case $1 in
        -h|--help)
            echo "QEMU Raspberry Pi Manager v${VERSION}"
            echo "Enhanced Edition with Audio & Modern Kernels"
            echo ""
            echo "Usage: $0 [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  -h, --help      Show this help"
            echo "  -v, --verbose   Enable verbose output"
            echo "  -d, --debug     Enable debug mode"
            echo "  --install-audio Install audio dependencies"
            echo ""
            echo "Features:"
            echo "  ✓ Modern kernel support (5.x series)"
            echo "  ✓ Audio emulation (PulseAudio/ALSA)"
            echo "  ✓ Performance monitoring"
            echo "  ✓ VNC support"
            echo "  ✓ Snapshot management"
            echo "  ✓ Auto-configuration"
            echo ""
            echo "Supported OS versions:"
            echo "  • Raspbian Jessie (2017)"
            echo "  • Raspbian Stretch (2018)"
            echo "  • Raspbian Buster (2020)"
            echo "  • Raspberry Pi OS Bullseye (2022)"
            exit 0
            ;;
        -v|--verbose)
            export VERBOSE=1
            shift
            ;;
        -d|--debug)
            export DEBUG=1
            export VERBOSE=1
            shift
            ;;
        --install-audio)
            install_audio_dependencies
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            echo "Use -h for help"
            exit 1
            ;;
    esac
done

if [ "$EUID" -ne 0 ]; then
    if ! sudo -n true 2>/dev/null; then
        echo "=================================================="
        echo " QEMU Raspberry Pi Manager v${VERSION}"
        echo " Enhanced Edition"
        echo "=================================================="
        echo ""
        echo "New in this version:"
        echo "  • Modern kernel support (5.x)"
        echo "  • Improved audio handling"
        echo "  • Performance monitoring"
        echo "  • Enhanced networking"
        echo "  • Kernel fallback on boot failure"
        echo "  • Log viewer"
        echo ""
        echo "Sudo privileges are required for:"
        echo "  • Package installation"
        echo "  • Audio configuration"
        echo ""
        echo "Press ENTER to continue or Ctrl+C to exit..."
        read -r
    fi
fi

main "$@"
