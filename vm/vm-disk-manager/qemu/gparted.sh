# The current stable GParted Live, as its own checksum file names it: prints "<sha256> <iso name>".
# The version used to be fixed here; as soon as upstream published a new one the checksum
# lookup found nothing and the feature stopped working.
gparted_stable_from_checksums() {
    awk '
        /^### SHA256SUMS:/ { found = 1; next }
        found && /^###/    { exit }
        found && $2 ~ /^gparted-live-[0-9][0-9.]*-[0-9]+-amd64\.iso$/ { print $1, $2; exit }
    ' "$1"
}

GPARTED_CHECKSUM_URL="https://gparted.org/gparted-live/stable/CHECKSUMS.TXT"

# Where an ISO of that name is downloaded from.
# tests/vm-disk-manager/gparted-upstream-check.sh asks both URLs every week, so that a change
# upstream is a red check on GitHub before it is a broken menu entry.
gparted_iso_url() {
    local name=$1 version
    version="${name#gparted-live-}"; version="${version%-amd64.iso}"
    echo "https://sourceforge.net/projects/gparted/files/gparted-live-stable/${version}/${name}/download"
}

gparted_boot() {
    local file=$1
    local gparted_dir="$HOME/.cache/manzolo_vm_disk_manager/gparted"
    local checksum_url="$GPARTED_CHECKSUM_URL"
    local checksum_file="$gparted_dir/CHECKSUMS.TXT"

    if ! command -v qemu-system-x86_64 &> /dev/null; then
        whiptail --msgbox "qemu-system-x86_64 not found.\nInstall with: apt install qemu-system-x86" 10 60
        return 1
    fi
    
    mkdir -p "$gparted_dir"
    log "Gparted location: $gparted_dir"
    
    # The checksum file says which release is the stable one: fetch it every time, and fall
    # back on the copy already here (offline, the ISO of that copy is still usable)
    log "Downloading checksum file..."
    if wget -q -O "$checksum_file.new" "$checksum_url" 2>>"$LOG_FILE" && [ -s "$checksum_file.new" ]; then
        mv "$checksum_file.new" "$checksum_file"
    else
        rm -f "$checksum_file.new"
        if [ ! -s "$checksum_file" ]; then
            log "Error downloading checksum file."
            whiptail --msgbox "Error downloading the GParted checksum file.\nCheck the network connection." 9 60
            return 1
        fi
        log "Checksum file not reachable, using the cached copy."
    fi

    local expected_sha256 gparted_iso_filename
    read -r expected_sha256 gparted_iso_filename < <(gparted_stable_from_checksums "$checksum_file")
    if [ -z "$expected_sha256" ] || [ -z "$gparted_iso_filename" ]; then
        log "No amd64 ISO with a SHA256 in the checksum file."
        whiptail --msgbox "Could not find the GParted Live ISO in the checksum file.\nIts format may have changed." 10 60
        return 1
    fi
    local gparted_iso_version="${gparted_iso_filename#gparted-live-}"
    gparted_iso_version="${gparted_iso_version%-amd64.iso}"
    local gparted_iso_url
    gparted_iso_url=$(gparted_iso_url "$gparted_iso_filename")
    local gparted_iso_file="$gparted_dir/$gparted_iso_filename"
    log "GParted Live stable: $gparted_iso_version, SHA256 $expected_sha256"

    # ISOs of earlier releases are of no use any more
    find "$gparted_dir" -maxdepth 1 -name 'gparted-live-*.iso' ! -name "$gparted_iso_filename" -delete

    # Verify if ISO exists and matches checksum
    if [ ! -f "$gparted_iso_file" ]; then
        log "ISO file not found, proceeding with download."
    else
        # Compute checksum of existing file
        local computed_sha256=$(cd "$gparted_dir" && sha256sum "$gparted_iso_filename" | cut -d' ' -f1)
        log "Computed SHA256: $computed_sha256, Expected: $expected_sha256"
        if [ "$computed_sha256" != "$expected_sha256" ]; then
            log "Checksum mismatch, removing existing file and downloading again."
            rm "$gparted_iso_file"
        else
            log "Checksum verified, using existing ISO file."
        fi
    fi
    
    if [ ! -f "$gparted_iso_file" ]; then
        # Download with a real percentage: wget's progress bar feeds the gauge
        wget --progress=dot:mega -O "$gparted_iso_file" "$gparted_iso_url" 2>&1 \
            | tee -a "$LOG_FILE" \
            | sed -u -n 's/.* \([0-9]\+\)%.*/\1/p' \
            | whiptail --gauge "Downloading GParted Live ${gparted_iso_version}..." 8 60 0

        if [ ! -s "$gparted_iso_file" ]; then
            log "Error downloading GParted ISO."
            whiptail --msgbox "Error downloading GParted ISO." 8 50
            rm -f "$gparted_iso_file"
            return 1
        fi
    fi

    # Verify checksum after download (or re-verify existing)
    (
        echo 0
        echo "# Verifying checksum..."
        cd "$gparted_dir"
        local computed_sha256=$(sha256sum "$gparted_iso_filename" | cut -d' ' -f1)
        if [ "$computed_sha256" = "$expected_sha256" ]; then
            echo 100
            echo "# Checksum verified successfully!"
            sleep 1
        else
            echo 100
            echo "# Checksum verification failed!"
            sleep 2
            exit 1
        fi
    ) | whiptail --gauge "Verifying GParted ISO..." 8 50 0
    
    # Status of the work, not of the gauge
    if [ "${PIPESTATUS[0]}" -ne 0 ]; then
        log "Checksum verification failed for GParted ISO."
        whiptail --msgbox "Checksum verification failed.\nThe downloaded file may be corrupted. Please try again." 10 60
        rm "$gparted_iso_file" "$checksum_file"
        return 1
    fi
    
    if ! check_file_lock "$file"; then
        return 1
    fi
    
    # Detect disk format
    local format=$(detect_format "$file")
    log "Detected disk format for $file: $format"
    
    # Validate format
    case "$format" in
        raw|qcow2|vpc|vhdx|vmdk)
            log "Supported format: $format"
            ;;
        *)
            log "Unsupported disk format: $format"
            whiptail --msgbox "Unsupported disk format: $format\nSupported formats: raw, qcow2, vpc, vhdx, vmdk" 10 60
            return 1
            ;;
    esac
    
    # Start QEMU with detected format and capture PID
    log "Starting QEMU with GParted Live, disk format: $format"
    (
        echo 0
        echo "# Starting QEMU with GParted Live..."
        qemu_window_env
        "${QEMU_ENV[@]}" qemu-system-x86_64 -drive "file=${file//,/,,},format=$format" -cdrom "$gparted_iso_file" -boot d -m 2048 -enable-kvm </dev/null >/dev/null 2>>"$LOG_FILE" &
        # Not recorded for cleanup on purpose: it may be moving partitions, and closing this tool
        # must not cut it in the middle. QEMU has its own lock on the image.
        local gparted_pid=$!
        sleep 3
        if kill -0 "$gparted_pid" 2>/dev/null; then
            echo 100
            echo "# QEMU started!"
            sleep 1
        else
            echo 100
            echo "# QEMU failed to start"
            sleep 2
            exit 1
        fi
    ) | whiptail --gauge "Starting QEMU with GParted Live..." 8 50 0
    
    # Status of the work, not of the gauge
    if [ "${PIPESTATUS[0]}" -eq 0 ]; then
        log "GParted QEMU started"
        whiptail --msgbox "QEMU started with GParted Live ${gparted_iso_version}.\n\nYou can now use GParted Live to resize the partitions inside the VM.\nLogin password: live\n\nIts window stays open when you leave this tool." 15 80
    else
        log "GParted QEMU start failed"
        whiptail --msgbox "Error starting QEMU.\n\n$(tail -n 2 "$LOG_FILE")" 12 70
        return 1
    fi
    
    return 0
}
