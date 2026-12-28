#!/bin/bash

# Helper function for logging
log() {
    echo "[$(date '+%H:%M:%S')] $1" >> "$LOG_FILE"
}

# Lets go of what this run put on its NBD device, from the top: the mounts, the volume groups, the
# LUKS mappings. It stops at the first that is still in use, and what is left stays recorded: a
# lazy unmount would hide a filesystem that somebody is still writing, not close it.
release_own_mounts() {
    local path left=()
    for path in "${MOUNTED_PATHS[@]}"; do
        [ -n "$path" ] || continue
        if mountpoint -q "$path" 2>/dev/null; then
            log "Unmounting $path"
            if ! umount "$path" 2>>"$LOG_FILE"; then
                sleep 2
                if ! umount "$path" 2>>"$LOG_FILE"; then
                    log "$path is still in use"
                    left+=("$path")
                    continue
                fi
            fi
        fi
        rmdir "$path" 2>/dev/null
    done
    MOUNTED_PATHS=("${left[@]}")
    [ ${#MOUNTED_PATHS[@]} -eq 0 ] || return 1
    cleanup_lvm_volumes && cleanup_luks_mappings
}

# True when something still holds the device or one of its partitions: a mount, a device-mapper
# target (LVM, LUKS) or a process with it open
nbd_is_busy() {
    local device=$1 name pid
    name=$(basename "$device")
    _nbd_is_blockdev "$device" || return 1
    if mount | awk -v d="^${device}(p[0-9]+)?$" '$1 ~ d {found=1} END {exit !found}'; then return 0; fi
    if ls "$NBD_SYS_DIR/$name"/holders/* "$NBD_SYS_DIR/$name"/"$name"p*/holders/* >/dev/null 2>&1; then return 0; fi
    # who has it open; qemu-nbd, which serves it, always does
    if command -v fuser >/dev/null 2>&1; then
        for pid in $(fuser "$device" "$device"p* 2>/dev/null); do
            [ "$(ps -o comm= -p "$pid" 2>/dev/null)" = qemu-nbd ] || return 0
        done
    fi
    # What no list shows (a lazy unmount, a mount in the namespace of another program): the kernel
    # does not read the partitions again while one of them is in use
    if LC_ALL=C blockdev --rereadpt "$device" 2>&1 | grep -qi busy; then return 0; fi
    return 1
}

# Disconnects the NBD device this run connected, and forgets it only when it is gone. If something
# still holds it, it waits, then fails and leaves it attached: pulling the disk from under who is
# writing loses the data.
safe_nbd_disconnect() {
    local device=$1 mounted attempt busy=true

    if [ -z "$device" ]; then
        log "No NBD device specified for disconnect"
        return 0
    fi
    log "Starting safe disconnect for $device"

    while read -r mounted; do
        [ -n "$mounted" ] || continue
        log "Unmounting $mounted"
        umount "$mounted" 2>>"$LOG_FILE" || log "$mounted is still in use"
    done < <(mount | awk -v d="^${device}(p[0-9]+)?$" '$1 ~ d {print $3}')

    for attempt in 1 2 3 4 5; do
        # asked once each time: the question makes udev look at the partitions, and for a moment
        # that is somebody who has them open
        command -v udevadm >/dev/null 2>&1 && udevadm settle -t 5 2>/dev/null
        nbd_is_busy "$device" || { busy=false; break; }
        log "NBD device $device still in use, waiting... (attempt $attempt/5)"
        sleep 1
    done
    if $busy; then
        log "$device is still in use and stays attached: $(lsblk -nro NAME,TYPE,MOUNTPOINT "$device" 2>/dev/null | tr '\n' ';')"
        return 1
    fi

    if qemu-nbd --disconnect "$device" >>"$LOG_FILE" 2>&1; then
        log "NBD device $device disconnected"
        if [ "$device" = "$NBD_DEVICE" ]; then NBD_DEVICE=""; fi
        return 0
    fi
    log "Error disconnecting NBD device $device"
    return 1
}

# Everything this run has on its NBD device, then the device. When something is still in use it
# tells the user and fails: nothing is forgotten, so it can be tried again.
release_nbd_session() {
    local device="$NBD_DEVICE"
    [ -n "$device" ] || return 0
    if release_own_mounts && safe_nbd_disconnect "$device"; then
        return 0
    fi
    whiptail --title "Still in use" --msgbox "$device is still in use, and stays attached:\n\n${MOUNTED_PATHS[*]:-$device}\n\nA program has a file of the image open, or a shell is in its folder. Close it, then use Clean NBD in the main menu." 14 72
    return 1
}

# True when the NBD device is served by a qemu-nbd that was given that image
_nbd_serves() {
    local pid
    pid=$(cat "$NBD_SYS_DIR/$(basename "$1")/pid" 2>/dev/null)
    [ -n "$pid" ] && tr '\0' '\n' <"/proc/$pid/cmdline" 2>/dev/null | grep -qxF -- "$2"
}

# stop_qemu: the machine this run started is stopped, and it is seen to be gone before it is
# forgotten. Stopping it is pulling its plug. 1 if it is still there.
stop_qemu() {
    local n
    [ -n "${QEMU_PID:-}" ] || return 0
    if kill -0 "$QEMU_PID" 2>/dev/null; then
        log "Stopping QEMU (PID: $QEMU_PID)"
        kill "$QEMU_PID" 2>/dev/null
        for ((n = 0; n < 10; n++)); do kill -0 "$QEMU_PID" 2>/dev/null || break; sleep 0.5; done
        if kill -0 "$QEMU_PID" 2>/dev/null; then
            kill -9 "$QEMU_PID" 2>/dev/null
            for ((n = 0; n < 10; n++)); do kill -0 "$QEMU_PID" 2>/dev/null || break; sleep 0.5; done
        fi
        if kill -0 "$QEMU_PID" 2>/dev/null; then
            log "QEMU (PID: $QEMU_PID) is still running"
            return 1
        fi
    fi
    QEMU_PID=""
}

# Comprehensive cleanup function
cleanup() {
    log "Starting cleanup"
    
    # The machine of this run, if it is still there: one the user chose to leave running is no
    # longer recorded (see settle_running_qemu)
    stop_qemu
    
    # Interrupted while it was connecting: the device is ours if our image is on it
    if [ -z "$NBD_DEVICE" ] && [ -n "${NBD_PENDING:-}" ] && _nbd_serves "$NBD_PENDING" "$NBD_PENDING_FILE"; then
        NBD_DEVICE="$NBD_PENDING"
    fi

    # Disconnect only the NBD device this run connected. Devices attached by
    # other tools (another vm-disk-manager, manzolo-chroot, a running backup)
    # are not ours to touch: see cleanup_nbd_devices. Its mounts, volume groups
    # and LUKS mappings go first; guestmount has mounts and no device.
    cleanup_nbd_devices
    release_own_mounts || log "Left mounted, still in use: ${MOUNTED_PATHS[*]}"

    # The folder of the files of this run, and only that: a glob on /tmp used to delete the
    # NVRAM of other running instances. The log stays, as the last one. A machine left running
    # still writes its files there: then the folder stays too.
    log "Cleanup completed"
    if [ -n "${STATE_DIR:-}" ] && [ -f "$LOG_FILE" ]; then
        cp -f -- "$LOG_FILE" "$STATE_DIR/last.log" 2>/dev/null
    fi
    if [ "${QEMU_LEFT:-false}" != true ] && [ -d "${VMDM_RUN_DIR:-}" ] && [[ "$VMDM_RUN_DIR" == */vm-disk-manager.* ]]; then
        rm -rf -- "$VMDM_RUN_DIR"
    fi

    # The nbd kernel module is left loaded on purpose: unloading it here could
    # break another tool that has just loaded it and not connected yet.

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

# _nbd_holders DEVICE: what the device mapper has open on it or on its partitions (LUKS
# mappings, LVM volumes), by name
_nbd_holders() {
    local base holder name out=""
    base=$(basename "$1")
    for holder in "$NBD_SYS_DIR/$base"/holders/* "$NBD_SYS_DIR/$base/$base"p*/holders/*; do
        [ -e "$holder" ] || continue
        name=$(cat "$holder/dm/name" 2>/dev/null)
        out+="${name:-${holder##*/}} "
    done
    echo "${out% }"
}

# Detach NBD devices.
#   cleanup_nbd_devices         only the device tracked in $NBD_DEVICE (what this
#                               run connected). This is what exit traps call.
#   cleanup_nbd_devices --all   also every other active /dev/nbdN, after an
#                               explicit confirmation that lists them. Only for
#                               the "Clean NBD" menu entry: those devices may
#                               belong to other running tools, and detaching
#                               them kills the processes that use them.
cleanup_nbd_devices() {
    local all=false
    [ "${1:-}" = "--all" ] && all=true
    log "Starting NBD device cleanup (all=$all)"
    local cleaned=0
    local failed=()
    local held=()

    # Helper: detach one NBD device robustly
    _detach_one_nbd() {
        local dev="$1"            # e.g. /dev/nbd0
        _nbd_is_blockdev "$dev" || return 0

        # A LUKS mapping or an LVM volume on it may be mounted, and the unmount below looks only
        # at the partitions: the device is not pulled from under them, whatever was answered
        local holders
        holders=$(_nbd_holders "$dev")
        if [ -n "$holders" ]; then
            log "$dev left attached: $holders open on it"
            held+=("$dev ($holders)")
            return 1
        fi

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

    # The tracked device: always ours, but who is using it is not killed for it
    if [ -n "$NBD_DEVICE" ] && _nbd_is_blockdev "$NBD_DEVICE"; then
        if release_nbd_session; then cleaned=$((cleaned+1)); fi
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

    if [ ${#held[@]} -gt 0 ]; then
        whiptail --title "Left attached" --msgbox "These devices have encrypted or LVM volumes open on them, and were left as they are:\n\n$(printf '  %s\\n' "${held[@]}")\nUnmount what is on those volumes, close them (vgchange -an, cryptsetup close), then clean again." 16 72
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
