#!/usr/bin/env bash
# shellcheck disable=SC2034  # globals set here are read by the sourced module
# vm-disk-manager cleanup must only touch what this run owns.
#
# No real NBD device, mount or process is involved: the module under test is
# sourced and every side-effecting command (qemu-nbd, fuser, umount, mount,
# whiptail, ...) is replaced by a function that records the call.
#
# Scenario: this run tracks nbd0; nbd1 is connected by "someone else".
#
# Usage: tests/vm-disk-manager/test.sh
#   CLEANUP_SH=<file>  test a different copy of cleanup.sh (mutation testing)
set -uo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CLEANUP_SH="${CLEANUP_SH:-$repo_dir/vm/vm-disk-manager/utils/cleanup.sh}"
work=$(mktemp -d) || exit 1
export VMDM_RUN_DIR="$work"    # the files of a run of the tool
[ -d "$work" ] || exit 1
trap 'rm -rf "$work"' EXIT

pass=0; fail=0
check() {  # check "description" command...
    local desc="$1"; shift
    if "$@"; then pass=$((pass+1)); echo "  ok   $desc"
    else fail=$((fail+1)); echo "  FAIL $desc"; fi
}
called()     { grep -qxF -- "$1" "$CALLS"; }
not_called() { ! grep -qF -- "$1" "$CALLS"; }

# ---- fake world -------------------------------------------------------
export NBD_DEV_DIR="$work/dev" NBD_SYS_DIR="$work/sys"
CALLS="$work/calls"; LOG_FILE="$work/log"
WHIPTAIL_ANSWER=1          # 0 = yes, 1 = no

reset_world() {
    rm -rf "${work:?}/dev" "${work:?}/sys"; mkdir -p "$work/dev" "$work/sys/nbd0" "$work/sys/nbd1" "$work/sys/nbd2"
    touch "$work/dev/nbd0" "$work/dev/nbd0p1" "$work/dev/nbd1" "$work/dev/nbd1p1" "$work/dev/nbd2"
    echo 111 > "$work/sys/nbd0/pid"      # ours, connected
    echo 222 > "$work/sys/nbd1/pid"      # someone else's, connected
    : > "$CALLS"                         # nbd2: free, no pid
    {
        echo "$work/dev/nbd0p1 on /mnt/ours type ext4 (rw)"
        echo "$work/dev/nbd1p1 on /mnt/theirs type ext4 (rw)"
    } > "$work/mounts"
    NBD_DEVICE="$work/dev/nbd0"
    MOUNTED_PATHS=(); LVM_ACTIVE=(); VG_DEACTIVATED=(); LUKS_MAPPED=(); QEMU_PID=""; CLEANUP_DONE=false
}

# shellcheck source=/dev/null
source "$CLEANUP_SH"
# shellcheck source=/dev/null
source "$repo_dir/vm/vm-disk-manager/disk/luks.sh"

# Overrides come AFTER sourcing so they win over anything the module defines
_nbd_is_blockdev() { [ -e "$1" ]; }
mount()    { cat "$work/mounts"; }               # the fake mount table
umount()   {                                     # unmounting removes the line
    echo "umount $*" >> "$CALLS"
    grep -v " on ${!#} type " "$work/mounts" > "$work/mounts.new"; mv "$work/mounts.new" "$work/mounts"
}
fuser()    { echo "fuser $*" >> "$CALLS"; }
qemu-nbd() { echo "qemu-nbd $*" >> "$CALLS"; rm -f "$NBD_SYS_DIR/$(basename "$2")/pid"; }
whiptail() { echo "whiptail $*" >> "$CALLS"; return "$WHIPTAIL_ANSWER"; }
rmmod()    { echo "rmmod $*" >> "$CALLS"; }
lsmod()    { echo "nbd 65536 2"; }
ps()       { return 1; }
sleep()    { :; }
nbd-client() { return 1; }

# ---- 1. default: only the tracked device ------------------------------
echo "== cleanup_nbd_devices (default)"
reset_world
cleanup_nbd_devices
check "our nbd0 is disconnected"            called "qemu-nbd --disconnect $work/dev/nbd0"
check "our mount is unmounted"              called "umount /mnt/ours"
check "foreign nbd1 is never disconnected"  not_called "--disconnect $work/dev/nbd1"
check "foreign mount is never unmounted"    not_called "/mnt/theirs"
check "no process of nbd1 is killed"        not_called "fuser -km $work/dev/nbd1"
check "nobody is asked anything"            not_called "whiptail"
check "NBD_DEVICE is reset"                 test -z "$NBD_DEVICE"
check "foreign mount still in the table"    grep -q "/mnt/theirs" "$work/mounts"

# ---- 2. --all, answer no ----------------------------------------------
echo "== cleanup_nbd_devices --all, answer no"
reset_world; WHIPTAIL_ANSWER=1
cleanup_nbd_devices --all
check "the question names nbd1"             grep -q "whiptail.*$work/dev/nbd1" "$CALLS"
check "the question defaults to no"         grep -q "whiptail.*--defaultno" "$CALLS"
check "the free nbd2 is not listed"         not_called "nbd2"
check "foreign nbd1 left alone"             not_called "--disconnect $work/dev/nbd1"
check "our nbd0 still disconnected"         called "qemu-nbd --disconnect $work/dev/nbd0"

# ---- 3. --all, answer yes ---------------------------------------------
echo "== cleanup_nbd_devices --all, answer yes"
reset_world; WHIPTAIL_ANSWER=0
cleanup_nbd_devices --all
check "foreign nbd1 disconnected on request" called "qemu-nbd --disconnect $work/dev/nbd1"
check "foreign mount unmounted on request"   called "umount /mnt/theirs"
check "free nbd2 never touched"              not_called "nbd2"

# ---- 3b. --all, answer yes, but a LUKS mapping stands on the device ----
echo "== cleanup_nbd_devices --all, answer yes, volumes open on the device"
reset_world; WHIPTAIL_ANSWER=0
mkdir -p "$work/sys/nbd1/nbd1p1/holders/dm-3/dm"; echo luks_theirs > "$work/sys/nbd1/nbd1p1/holders/dm-3/dm/name"
cleanup_nbd_devices --all
check "the device is not pulled from under them" not_called "--disconnect $work/dev/nbd1"
check "nobody is killed for it"                  not_called "fuser -km $work/dev/nbd1"
check "nothing of it is unmounted"               not_called "/mnt/theirs"
check "the user is told which volume"            grep -q "whiptail.*Left attached.*luks_theirs" "$CALLS"
check "our nbd0 still disconnected"              called "qemu-nbd --disconnect $work/dev/nbd0"

# ---- 4. exit cleanup: temp NVRAM and kernel module --------------------
echo "== cleanup (exit trap)"
reset_world; WHIPTAIL_ANSWER=0
VMDM_RUN_DIR="$work/vm-disk-manager.mine"; mkdir -p "$VMDM_RUN_DIR" "$work/vm-disk-manager.theirs" "$work/state"
touch "$VMDM_RUN_DIR/OVMF_VARS.fd" "$work/vm-disk-manager.theirs/OVMF_VARS.fd"; echo "a line" > "$VMDM_RUN_DIR/log"
LOG_FILE="$VMDM_RUN_DIR/log" STATE_DIR="$work/state" cleanup
check "the files of this run are removed"    test ! -e "$work/vm-disk-manager.mine"
check "those of another run are kept"        test -e "$work/vm-disk-manager.theirs/OVMF_VARS.fd"
check "the log stays, as the last one"       grep -q "a line" "$work/state/last.log"
mkdir -p "$VMDM_RUN_DIR"; QEMU_LEFT=true; cleanup; QEMU_LEFT=false
check "with a machine left running, its files stay" test -d "$work/vm-disk-manager.mine"
VMDM_RUN_DIR="$work/elsewhere"; mkdir -p "$VMDM_RUN_DIR"; cleanup
check "a folder that is not of a run is never removed" test -d "$work/elsewhere"
VMDM_RUN_DIR="$work"; LOG_FILE="$work/log"
check "foreign nbd1 left alone on exit"      not_called "--disconnect $work/dev/nbd1"
check "nbd module is not unloaded"           not_called "rmmod"
check "our nbd0 disconnected on exit"        called "qemu-nbd --disconnect $work/dev/nbd0"

# ---- 5. still in use: nothing is pulled away, nothing is forgotten ----
echo "== our device while somebody writes on it"
reset_world; MOUNTED_PATHS=(/mnt/ours)
mountpoint() { grep -q " on ${!#} type " "$work/mounts"; }
umount() { echo "umount $*" >> "$CALLS"; return 1; }
cleanup_nbd_devices
check "the busy device is not disconnected"  bash -c "! grep -q '^qemu-nbd' '$CALLS'"
check "no lazy or forced unmount hides it"   not_called "umount -"
check "who is using it is not killed"        not_called "fuser -km"
check "the user is told"                     grep -q "whiptail.*still in use" "$CALLS"
check "the device stays recorded"            test "$NBD_DEVICE" = "$work/dev/nbd0"
check "the mount stays recorded"             test "${MOUNTED_PATHS[*]}" = /mnt/ours

# ---- 6. interrupted while connecting ----------------------------------
echo "== interrupted between the connection and the end of the gauge"
reset_world; NBD_DEVICE=""; unset -f umount; umount() { :; }
: > "$work/mounts"
bash -c 'exec -a "$0" sleep 30' "$work/disk.img" & server=$!
command sleep 0.3; echo "$server" > "$work/sys/nbd0/pid"
NBD_PENDING="$work/dev/nbd0" NBD_PENDING_FILE="$work/disk.img"
cleanup
check "our image is on it: disconnected"     called "qemu-nbd --disconnect $work/dev/nbd0"
reset_world; NBD_DEVICE=""; : > "$work/mounts"; echo "$server" > "$work/sys/nbd0/pid"
NBD_PENDING="$work/dev/nbd0" NBD_PENDING_FILE="$work/another.img"
cleanup
check "another image is on it: left alone"   not_called "--disconnect"
kill "$server" 2>/dev/null

echo "== $pass ok, $fail failed"
[ "$fail" -eq 0 ]
