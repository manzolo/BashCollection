find_available_nbd() {
    debug "Looking for available NBD devices..."
    
    # Ensure NBD module is loaded with enough devices
    if ! lsmod | grep -q nbd; then
        log "Loading NBD module..."
        if ! run_with_privileges modprobe nbd max_part=16 nbds_max=16; then
            error "Failed to load NBD module"
            return 1
        fi
        sleep 1
    fi
    
    # Check if we have NBD devices
    if ! ls /dev/nbd* >/dev/null 2>&1; then
        error "No NBD devices found. NBD module may not be loaded correctly."
        return 1
    fi
    
    # A device with a pid is connected: it belongs to someone (another mchroot, vm-disk-manager, a
    # backup) and is left alone. It is never disconnected to "see if it was free".
    local i
    for i in {0..15}; do
        local nbd_dev="/dev/nbd$i"
        [[ -b "$nbd_dev" && -e "/sys/block/nbd$i" ]] || continue
        if [[ -s "/sys/block/nbd$i/pid" ]]; then
            debug "Device $nbd_dev is in use"
            continue
        fi
        NBD_DEVICE="$nbd_dev"
        log "Found available NBD device: $NBD_DEVICE"
        return 0
    done

    error "No available NBD device found: all of them are in use, and none was touched."
    return 1
}

connect_nbd() {
    local image_file="$1"
    
    log "Connecting $image_file to $NBD_DEVICE..."
    
    local file_type=$(file "$image_file")
    local format=""
    
    # Determine format
    if [[ "$image_file" == *.vtoy ]] || [[ "$image_file" == *.vhd ]]; then
        format="vpc"
    elif [[ "$file_type" == *"QEMU QCOW"* ]]; then
        format="qcow2"
    elif [[ "$file_type" == *"VDI disk image"* ]]; then
        format="vdi"
    elif [[ "$image_file" == *.vmdk ]]; then
        format="vmdk"
    else
        format="raw"
    fi
    
    log "Attempting to connect with format: $format"
    
    # Use sudo directly for qemu-nbd commands (not run_with_privileges)
    if ! sudo qemu-nbd -c "$NBD_DEVICE" -f "$format" "$image_file" 2>/dev/null; then
        if [[ "$format" == "vpc" ]]; then
            log "Falling back to raw format..."
            format="raw"
            if ! sudo qemu-nbd -c "$NBD_DEVICE" -f "$format" "$image_file"; then
                error "Failed to connect $image_file"
                NBD_DEVICE=""    # nothing of ours is on it: cleanup must not disconnect it
                exit 1
            fi
        else
            error "Failed to connect $image_file with format $format"
            NBD_DEVICE=""    # nothing of ours is on it: cleanup must not disconnect it
            exit 1
        fi
    fi
    
    log "Successfully connected with format: $format"
    
    sleep 2
    sudo partprobe "$NBD_DEVICE" 2>/dev/null || true
    sleep 1
}

disconnect_nbd() {
    if [[ -z "$NBD_DEVICE" ]]; then
        debug "No NBD device recorded, skipping disconnect"
        return 0
    fi

    if [[ -n "$NBD_DEVICE" ]]; then
        log "Disconnecting NBD device: $NBD_DEVICE"
        sudo qemu-nbd --disconnect "$NBD_DEVICE" 2>/dev/null \
            || warning "Error disconnecting $NBD_DEVICE"
    fi
}

# True when something still holds the device: LVM or LUKS on it, or a filesystem that is still
# there after a lazy unmount (no list shows it, but the kernel does not reread the partitions)
nbd_is_busy() {
    local name=${1##*/} attempt
    for attempt in 1 2 3 4 5; do
        udevadm settle -t 5 2>/dev/null || true
        if ! compgen -G "/sys/block/$name/holders/*" >/dev/null \
            && ! compgen -G "/sys/block/$name/${name}p*/holders/*" >/dev/null \
            && ! sudo env LC_ALL=C blockdev --rereadpt "$1" 2>&1 | grep -qi busy; then
            return 1
        fi
        sleep 1
    done
    return 0
}
