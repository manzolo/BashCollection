handle_luks_open() {
    local luks_parts="$1"
    IFS=',' read -ra parts <<< "$luks_parts"
    local idx=0
    
    for part in "${parts[@]}"; do
        [[ -z "$part" ]] && continue
        local name="luks$(date +%s)_$idx"
        log "Opening LUKS partition $part as /dev/mapper/$name"
        if run_with_privileges cryptsetup luksOpen "$part" "$name"; then
            LUKS_MAPPINGS+=("$name")
            OPEN_LUKS_PARTS+=("/dev/mapper/$name")
        else
            warning "Failed to open LUKS partition: $part"
        fi
        idx=$((idx+1))
    done
}

# Activates the volume groups that are on the disk being entered: the NBD device of the image, or
# a LUKS mapping opened from it. The others on this PC (the running system, the disks of another
# tool) are neither activated nor, at the end, deactivated.
handle_lvm_activate() {
    log "Scanning for LVM physical volumes"
    sudo pvscan --cache >/dev/null 2>&1 || true

    [[ -n "$NBD_DEVICE" ]] || return 0
    local pv vg
    while read -r pv vg; do
        [[ -n "$vg" ]] || continue
        sudo lsblk -nspo PATH "$pv" 2>/dev/null | grep -qx "$NBD_DEVICE" || continue
        [[ " ${ACTIVATED_VGS[*]} " == *" $vg "* ]] && continue
        log "Activating VG: $vg"
        if sudo vgchange -ay "$vg"; then
            ACTIVATED_VGS+=("$vg")
        fi
    done < <(sudo pvs --noheadings -o pv_name,vg_name 2>/dev/null)
}
