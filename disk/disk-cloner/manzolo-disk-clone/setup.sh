# ───────────────────────────────
# Argument parsing
# ───────────────────────────────
parse_args() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            --dry-run|-n)
                DRY_RUN=true
                [ "$BATCH" = true ] || echo -e "${CYAN}🧪 DRY RUN MODE ENABLED${NC}"
                ;;
            --help|-h)
                cat <<EOF
Manzolo Disk Cloner v$SCRIPT_VERSION

Usage: sudo manzolo-disk-clone [OPTIONS]

Options:
  --dry-run, -n    Enable dry run mode (log commands without executing)
  --version, -V    Show the version
  --help, -h       Show this help message

EOF
                batch_usage
                exit 0
                ;;
            --batch)
                BATCH=true; BATCH_OPERATION=${2:-}; shift ;;
            --list)
                BATCH=true; BATCH_OPERATION=list ;;
            --plan)
                BATCH=true; BATCH_OPERATION=plan ;;
            --stop)
                BATCH=true; BATCH_OPERATION=stop; BATCH_NAME=${2:-}; shift ;;
            --source) BATCH_SOURCE=${2:-}; shift ;;
            --target) BATCH_TARGET=${2:-}; shift ;;
            --image) BATCH_IMAGE=${2:-}; shift ;;
            --dir) BATCH_DIR=${2:-}; shift ;;
            --name) BATCH_NAME=${2:-}; shift ;;
            --at) BATCH_AT=${2:-}; shift ;;
            --fs) BATCH_FS=${2:-}; shift ;;
            --label) BATCH_LABEL=${2:-}; shift ;;
            --part-name) BATCH_PART_NAME=${2:-}; shift ;;
            --size) BATCH_SIZE=${2:-}; shift ;;
            --format) BATCH_FORMAT=${2:-}; shift ;;
            --full) BATCH_MODE=full ;;
            --keep-ids) BATCH_KEEP_IDS=true ;;
            --yes) BATCH_YES=true ;;
            --approve) BATCH_APPROVED+="${2:-} "; shift ;;
            --version|-V)
                echo "manzolo-disk-clone $SCRIPT_VERSION"
                exit 0
                ;;
            *)
                echo "Unknown option: $1"
                echo "Use --help for usage information"
                exit 1
                ;;
        esac
        shift
    done
}

# ───────────────────────────────
# Root check
# ───────────────────────────────
# check_root [ARGUMENTS OF THE TOOL...]
check_root() {
    if [ "$EUID" -ne 0 ]; then
        local command_line="sudo manzolo-disk-clone"
        [ $# -gt 0 ] && command_line+="$(printf ' %q' "$@")"
        echo "manzolo-disk-clone must be run as root: it reads and writes whole disks." >&2
        echo "Run: $command_line" >&2
        exit 1
    fi
}

# ───────────────────────────────
# Dependency check
# ───────────────────────────────
check_dependencies() {
    for cmd in qemu-img dialog lsblk blockdev dd pv parted; do
        if ! command -v "$cmd" &> /dev/null; then
            log "Error: $cmd not found!"
            case $cmd in
                pv)      echo "Install with: sudo apt-get install pv" ;;
                parted)  echo "Install with: sudo apt-get install parted" ;;
                *)       echo "Install with: sudo apt-get install qemu-utils dialog" ;;
            esac
            exit 1
        fi
    done

    if command -v sgdisk &> /dev/null; then
        GPT_SUPPORT=true
        log "✅ GPT support enabled"
    else
        log "⚠️  GPT optimization disabled (install gdisk for better support)"
    fi
}