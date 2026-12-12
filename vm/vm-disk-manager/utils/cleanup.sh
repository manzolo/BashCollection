#!/bin/bash

# Helper function for logging
log() {
    echo "[$(date '+%H:%M:%S')] $1" >> "$LOG_FILE"
}

# Comprehensive cleanup function
cleanup() {
    log "Starting cleanup"
    
    # Terminate QEMU if active
    if [ -n "$QEMU_PID" ] && kill -0 "$QEMU_PID" 2>/dev/null; then
        log "Terminating QEMU (PID: $QEMU_PID)"
        kill "$QEMU_PID" 2>/dev/null
        sleep 2
        kill -9 "$QEMU_PID" 2>/dev/null
    fi
    
    # Unmount all mounted paths
    for path in "${MOUNTED_PATHS[@]}"; do
        if mountpoint -q "$path" 2>/dev/null; then
            log "Unmounting $path"
            for i in {1..3}; do
                if umount "$path" 2>/dev/null || umount -f "$path" 2>/dev/null; then
                    break
                fi
                sleep 1
            done
            if mountpoint -q "$path" 2>/dev/null; then
                umount -l "$path" 2>/dev/null
            fi
            rmdir "$path" 2>/dev/null
        fi
    done
    
    # Deactivate LVM
    for lv in "${LVM_ACTIVE[@]}"; do
        log "Deactivating LV $lv"
        lvchange -an "$lv" 2>/dev/null
    done
    
    # Deactivate VG
    for vg in "${VG_DEACTIVATED[@]}"; do
        log "Deactivating VG $vg"
        vgchange -an "$vg" &>/dev/null
    done
    
    # Close LUKS
    for luks in "${LUKS_MAPPED[@]}"; do
        log "Closing LUKS $luks"
        cryptsetup luksClose "$luks" 2>/dev/null
    done
    
    # Disconnect only the NBD device this run connected. Devices attached by
    # other tools (another vm-disk-manager, manzolo-chroot, a running backup)
    # are not ours to touch: see cleanup_nbd_devices.
    cleanup_nbd_devices

    # Remove only the temporary NVRAM file this process created
    # (qemu_utils.sh: /tmp/OVMF_VARS_$$.fd). A glob here used to delete the
    # NVRAM of other running instances.
    local own_nvram="${VMDM_TMP_DIR:-/tmp}/OVMF_VARS_$$.fd"
    if [ -f "$own_nvram" ]; then
        rm -f "$own_nvram" 2>/dev/null && log "Removed temporary NVRAM: $own_nvram"
    fi

    # The nbd kernel module is left loaded on purpose: unloading it here could
    # break another tool that has just loaded it and not connected yet.

    log "Cleanup completed"
    CLEANUP_DONE=true
}

# Overridable for tests (tests/vm-disk-manager/test.sh)
: "${NBD_DEV_DIR:=/dev}"
: "${NBD_SYS_DIR:=/sys/block}"
_nbd_is_blockdev() { [ -b "$1" ]; }

# List NBD devices that are currently in use (connected or mounted),
# excluding the one tracked by this run.
_nbd_foreign_active() {
    local d
    for d in "$NBD_DEV_DIR"/nbd[0-9]*; do
        [ -e "$d" ] || continue
        case "$(basename "$d")" in *p[0-9]*) continue ;; esac   # partitions
        [ "$d" = "$NBD_DEVICE" ] && continue
        if mount | grep -q "^$d" || [ -e "$NBD_SYS_DIR/$(basename "$d")/pid" ]; then
            echo "$d"
        fi
    done
}

# Detach NBD devices.
#   cleanup_nbd_devices         only the device tracked in $NBD_DEVICE (what this
#                               run connected). This is what exit traps call.
#   cleanup_nbd_devices --all   also every other active /dev/nbdN, after an
#                               explicit confirmation that lists them. Only for
#                               the "NBD Cleaner" menu entry: those devices may
#                               belong to other running tools, and detaching
#                               them kills the processes that use them.
cleanup_nbd_devices() {
    local all=false
    [ "${1:-}" = "--all" ] && all=true
    log "Starting NBD device cleanup (all=$all)"
    local cleaned=0
    local failed=()

    # Helper: detach one NBD device robustly
    _detach_one_nbd() {
        local dev="$1"            # e.g. /dev/nbd0
        _nbd_is_blockdev "$dev" || return 0

        log "Detaching $dev"

        # 1) Unmount anything on its partitions (hard → lazy)
        local m
        while read -r m; do
            [ -n "$m" ] || continue
            log "Unmounting $m"
            umount "$m" 2>/dev/null || umount -f "$m" 2>/dev/null || umount -l "$m" 2>/dev/null
        done < <(mount | awk -v d="^${dev}p[0-9]+$" '$1 ~ d {print $3}')

        # 2) Kill any process using the mounts or the block device
        #    (ignore errors if fuser not available)
        command -v fuser >/dev/null 2>&1 && {
            # partitions
            for p in "${dev}"p*; do
                _nbd_is_blockdev "$p" && fuser -km "$p" 2>/dev/null || true
            done
            # device itself
            fuser -km "$dev" 2>/dev/null || true
        }

        # 3) Try to disconnect repeatedly
        local i
        for i in $(seq 1 10); do
            if qemu-nbd --disconnect "$dev" >/dev/null 2>&1; then
                # Wait until the kernel drops the pid file (if present)
                local base; base=$(basename "$dev")
                local pidf="$NBD_SYS_DIR/${base}/pid"
                local j
                for j in $(seq 1 10); do
                    if [ ! -e "$pidf" ] || ! ps -p "$(cat "$pidf" 2>/dev/null)" >/dev/null 2>&1; then
                        break
                    fi
                    sleep 0.3
                done
                # Double-check not mounted anymore
                if ! mount | grep -q "^$dev"; then
                    log "Successfully disconnected $dev"
                    cleaned=$((cleaned+1))
                    return 0
                fi
            fi
            sleep 0.5
        done

        # 4) Fallback with kernel tool if available
        if command -v nbd-client >/dev/null 2>&1; then
            if nbd-client -d "$dev" >/dev/null 2>&1; then
                log "Disconnected $dev via nbd-client"
                cleaned=$((cleaned+1))
                return 0
            fi
        fi

        log "Failed to disconnect $dev"
        failed+=("$dev")
        return 1
    }

    # The tracked device: always ours
    if [ -n "$NBD_DEVICE" ] && _nbd_is_blockdev "$NBD_DEVICE"; then
        _detach_one_nbd "$NBD_DEVICE" || true
        NBD_DEVICE=""
    fi

    # Any other active device: only on explicit request, and only after the
    # user has seen which ones and said yes (default: no)
    if $all; then
        local foreign=()
        mapfile -t foreign < <(_nbd_foreign_active)
        if [ ${#foreign[@]} -eq 0 ]; then
            log "No other active NBD devices"
        elif whiptail --title "NBD Cleaner" --defaultno --yesno \
            "These NBD devices are in use and were NOT connected by this session:\n\n  ${foreign[*]}\n\nThey may belong to another running tool (another VM, a chroot, a backup). Detaching them unmounts their filesystems and kills the processes using them.\n\nDetach them anyway?" 16 72; then
            local d
            for d in "${foreign[@]}"; do
                _detach_one_nbd "$d" || true
            done
        else
            log "Left untouched: ${foreign[*]}"
        fi
    fi

    local msg="NBD cleanup finished. Disconnected: $cleaned"
    if [ ${#failed[@]} -gt 0 ]; then
        msg="$msg. Still in use (could not disconnect):"
        for f in "${failed[@]}"; do msg="$msg $f"; done
        msg="$msg. Tip: if this persists after chroot, something is still running from the chroot (e.g., udev/dbus)."
        whiptail --msgbox "$msg" 16 70
    fi
    log "$msg"
}