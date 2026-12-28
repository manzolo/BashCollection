#!/usr/bin/env bash
# shellcheck disable=SC2034  # globals set here are read by the sourced module
# vm-disk-manager, connecting an image to an NBD device: a device in use is someone else's.
# With every device taken nothing is connected and nothing is disconnected; a connection that
# fails is reported as failed and leaves no device marked as ours.
#
# No real NBD device: /dev and /sys/block are directories of the test, qemu-nbd a function.
#   NBD_SH=<file>  test a different copy of mount/nbd.sh
set -u   # no pipefail, like the tool: the status of a pipeline is the one of its last command
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
NBD_SH="${NBD_SH:-$repo_dir/vm/vm-disk-manager/mount/nbd.sh}"
work=$(mktemp -d) || exit 1
export VMDM_RUN_DIR="$work"    # the files of a run of the tool
[ -d "$work" ] || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
ok()  { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; fail=1; }

export NBD_DEV_DIR="$work/dev" NBD_SYS_DIR="$work/sys"
CALLS="$work/calls"; LOG_FILE="$work/log"

# world N BUSY...: N devices, the listed ones connected by someone else
world() {
    local n="$1" i; shift
    rm -rf "${work:?}/dev" "${work:?}/sys"; mkdir -p "$work/dev"
    for ((i = 0; i < n; i++)); do mkdir -p "$work/sys/nbd$i"; : > "$work/dev/nbd$i"; done
    for i in "$@"; do echo 999 > "$work/sys/nbd$i/pid"; done
    : > "$CALLS"; : > "$LOG_FILE"; NBD_DEVICE=""; QEMU_NBD_FAILS=""
}

# shellcheck source=/dev/null
source "$NBD_SH"
_nbd_is_blockdev() { [ -e "$1" ]; }
log() { :; }
check_file_lock() { return 0; }
lsmod() { echo nbd; }
sleep() { :; }
timeout() { shift; "$@"; }
whiptail() { case "$*" in *--gauge*) cat > /dev/null ;; esac; return 0; }
qemu-nbd() {
    echo "qemu-nbd $*" >> "$CALLS"
    case "$1" in
        --connect=*) [ -z "$QEMU_NBD_FAILS" ] || return 1
                     echo 4242 > "$NBD_SYS_DIR/$(basename "${1#--connect=}")/pid" ;;
        --disconnect) rm -f "$NBD_SYS_DIR/$(basename "$2")/pid" ;;
    esac
}
others_untouched() {  # every device that was someone else's still is
    local i; for i in "$@"; do [ "$(cat "$work/sys/nbd$i/pid" 2>/dev/null)" = 999 ] || return 1; done
}

echo "a free device among busy ones"
world 4 0 1
connect_nbd "$work/disk.img" raw; rc=$?
[ $rc -eq 0 ] && [ "$NBD_DEVICE" = "$work/dev/nbd2" ] && ok "connects the first free device and marks it as ours" || bad "rc=$rc NBD_DEVICE=$NBD_DEVICE"
others_untouched 0 1 && ! grep -q -- "--disconnect" "$CALLS" && ok "the busy devices are left alone" || bad "a busy device was touched: $(cat "$CALLS")"

echo "every device taken"
world 16 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15
connect_nbd "$work/disk.img" raw; rc=$?
[ $rc -ne 0 ] && ok "the connection is refused" || bad "connect_nbd says it connected"
[ ! -s "$CALLS" ] && ok "qemu-nbd is not called: nothing connected, nothing disconnected" || bad "qemu-nbd was called: $(tr '\n' ';' < "$CALLS")"
[ -z "$NBD_DEVICE" ] && ok "no device is marked as ours" || bad "NBD_DEVICE=$NBD_DEVICE"
others_untouched 0 5 15 && ok "the devices of the others are still connected" || bad "a device of someone else was disconnected"
find_free_nbd > "$work/free"; rc=$?
[ $rc -ne 0 ] && [ ! -s "$work/free" ] && ok "find_free_nbd fails and names no device" || bad "find_free_nbd gave '$(cat "$work/free")' rc=$rc"

echo "qemu-nbd cannot connect"
world 4 0
QEMU_NBD_FAILS=1
connect_nbd "$work/disk.img" raw; rc=$?
[ $rc -ne 0 ] && ok "the failure is reported, whatever the progress bar returns" || bad "a failed connection was reported as made"
[ -z "$NBD_DEVICE" ] && ok "no device is marked as ours" || bad "NBD_DEVICE=$NBD_DEVICE"
! grep -q -- "--disconnect" "$CALLS" && others_untouched 0 && ok "nothing is disconnected: nothing was ours" || bad "a disconnect was issued: $(tr '\n' ';' < "$CALLS")"
[ "$(grep -c -- '--connect=' "$CALLS")" = 3 ] && ok "three attempts were made" || bad "attempts: $(grep -c -- '--connect=' "$CALLS")"

if [ "$fail" -eq 0 ]; then echo "nbd connect: PASS"; else echo "nbd connect: FAIL"; exit 1; fi
