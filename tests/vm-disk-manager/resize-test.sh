#!/usr/bin/env bash
# shellcheck disable=SC2034  # globals set here are read by the sourced module
# vm-disk-manager resize: growing a partition must not change what it is,
# and a failed step must stop the flow and reach the caller.
#
# Works on real partition tables, in plain image files: sgdisk and parted
# run for real, without root and without NBD. Only the UI (whiptail), sleep,
# partprobe and qemu-img are replaced.
#
# Usage: tests/vm-disk-manager/resize-test.sh
#   RESIZE_SH=<file>  test a different copy of resize.sh (mutation testing)
# Needs: gdisk (sgdisk), parted
# No `set -o pipefail` here, on purpose: vm-disk-manager.sh runs without it,
# and with it `( work ) | whiptail --gauge; $?` would hide the very bug this
# test is about (the status of the gauge taken for the status of the work).
set -u

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
RESIZE_SH="${RESIZE_SH:-$repo_dir/vm/vm-disk-manager/disk/resize.sh}"
PATH="$PATH:/usr/sbin:/sbin"
for tool in sgdisk parted; do
    command -v "$tool" >/dev/null || { echo "missing $tool (apt install gdisk parted)"; exit 2; }
done
work=$(mktemp -d) || exit 1
export VMDM_RUN_DIR="$work"    # the files of a run of the tool
[ -d "$work" ] || exit 1
trap 'rm -rf "$work"' EXIT

pass=0; fail=0
check() {
    local desc="$1"; shift
    if "$@"; then pass=$((pass+1)); echo "  ok   $desc"
    else fail=$((fail+1)); echo "  FAIL $desc"; fi
}
is()  { [ "$1" = "$2" ] || { echo "       got:      $1"; echo "       expected: $2"; return 1; }; }
gt()  { [ "$1" -gt "$2" ]; }

LOG_FILE="$work/log"; : > "$LOG_FILE"
log() { echo "$1" >> "$LOG_FILE"; }

# shellcheck source=/dev/null
source "$RESIZE_SH"

# Overrides after sourcing
sleep()     { :; }
partprobe() { :; }
WHIPTAIL_ANSWER=1
whiptail()  { case " $* " in *" --gauge "*) cat >/dev/null; return 0 ;; esac; return "$WHIPTAIL_ANSWER"; }
detect_format()        { echo raw; }
detect_windows_image() { return 1; }
gparted_boot()         { echo "gparted" >> "$work/calls"; }
resize_filesystem_on_partition() { echo "fs-resize" >> "$work/calls"; return 0; }

field() { sgdisk --info="$2" "$1" | awk -v k="$3" 'index($0, k) == 1 {sub(k ": ", ""); print}'; }
first() { field "$1" "$2" "First sector" | awk '{print $1}'; }
last()  { field "$1" "$2" "Last sector"  | awk '{print $1}'; }
guid()  { field "$1" "$2" "Partition unique GUID"; }
ptype() { field "$1" "$2" "Partition GUID code" | awk '{print $1}'; }
pname() { field "$1" "$2" "Partition name"; }

make_gpt() {   # 64 MiB: 1 EFI (8 MiB) + 2 Linux LVM named "root data"
    truncate -s 64M "$1"
    sgdisk --clear --new=1:2048:18431 --typecode=1:ef00 --change-name=1:EFI \
           --new=2:18432:0 --typecode=2:8e00 --change-name=2:"root data" "$1" >/dev/null
}
LVM_TYPE="E6D6D379-F507-44C2-A23C-238F2A3DF928"
EFI_TYPE="C12A7328-F81F-11D2-BA4B-00A0C93EC93B"

# ---- 1. GPT, last partition: grows, identity untouched ----------------
echo "== GPT: grow the last partition"
img="$work/gpt.img"; make_gpt "$img"
g_before=$(guid "$img" 2); l_before=$(last "$img" 2); g1_before=$(guid "$img" 1)
truncate -s 128M "$img"
NBD_DEVICE="$img"; selected_partition=2
resize_partition_table >/dev/null; rc=$?
check "returns success"                         is "$rc" 0
check "start sector unchanged"                  is "$(first "$img" 2)" 18432
check "type still Linux LVM (not 0700)"         is "$(ptype "$img" 2)" "$LVM_TYPE"
check "unique GUID unchanged"                   is "$(guid "$img" 2)" "$g_before"
check "name unchanged"                          is "$(pname "$img" 2)" "'root data'"
check "partition actually grew"                 gt "$(last "$img" 2)" "$l_before"
check "it reaches the end of the 128M disk"     gt "$(last "$img" 2)" 260000
check "EFI partition untouched"                 is "$(first "$img" 1) $(last "$img" 1) $(ptype "$img" 1) $(guid "$img" 1)" "2048 18431 $EFI_TYPE $g1_before"
check "sgdisk verify finds no problems"         grep -q "No problems found" <(sgdisk --verify "$img" 2>&1)

# the table is written, the kernel does not read it again: the filesystem must not be resized
# against the old size
img="$work/gpt-noprobe.img"; make_gpt "$img"; truncate -s 128M "$img"
NBD_DEVICE="$img"; selected_partition=2
partprobe() { return 1; }
resize_partition_table >/dev/null; rc=$?
check "partprobe fails -> the partition step fails"   is "$rc" 1
partprobe() { :; }

# ---- 2. GPT, a partition that cannot grow: error, nothing changed -----
echo "== GPT: a partition that is not the last one"
img="$work/gpt2.img"; make_gpt "$img"; truncate -s 128M "$img"
snap_before="$(first "$img" 1) $(last "$img" 1) $(guid "$img" 1) | $(first "$img" 2) $(last "$img" 2) $(guid "$img" 2) $(ptype "$img" 2)"
NBD_DEVICE="$img"; selected_partition=1
resize_partition_table >/dev/null; rc=$?
snap_after="$(first "$img" 1) $(last "$img" 1) $(guid "$img" 1) | $(first "$img" 2) $(last "$img" 2) $(guid "$img" 2) $(ptype "$img" 2)"
check "returns failure"                         is "$rc" 1
check "no partition moved or changed"           is "$snap_after" "$snap_before"

# ---- 3. GPT entry that does not exist ---------------------------------
echo "== GPT: partition number that does not exist"
NBD_DEVICE="$img"; selected_partition=7
resize_partition_table >/dev/null; rc=$?
check "returns failure"                         is "$rc" 1
check "table still as before"                   is "$(first "$img" 2) $(last "$img" 2) $(guid "$img" 2)" "$(echo "$snap_before" | awk -F' [|] ' '{print $2}' | awk '{print $1, $2, $3}')"

# ---- 4. MBR: grows in place -------------------------------------------
echo "== MBR: grow the last partition"
img="$work/mbr.img"; truncate -s 64M "$img"
parted -s "$img" mklabel msdos mkpart primary ext4 1MiB 100% >/dev/null
mbr() { parted -sm "$img" unit s print | awk -F: -v f="$1" '$1 == "1" {gsub("s", "", $f); print $f}'; }
s_before=$(mbr 2); e_before=$(mbr 3)
truncate -s 128M "$img"
NBD_DEVICE="$img"; selected_partition=1
resize_partition_table >/dev/null; rc=$?
check "returns success"                         is "$rc" 0
check "start sector unchanged"                  is "$(mbr 2)" "$s_before"
check "partition grew"                          gt "$(mbr 3)" "$e_before"

# ---- 5. a failed step reaches the caller ------------------------------
echo "== errors are not swallowed by the progress gauge"
qemu-img() { return "$QEMU_IMG_RC"; }
timeout()  { shift; "$@"; }
QEMU_IMG_RC=1; resize_disk_image "$work/x.img" 10G >/dev/null; rc=$?
check "qemu-img failure -> resize_disk_image fails"   is "$rc" 1
QEMU_IMG_RC=0; resize_disk_image "$work/x.img" 10G >/dev/null; rc=$?
check "qemu-img success -> resize_disk_image succeeds" is "$rc" 0

: > "$work/calls"; is_last_partition=true; file="$work/x.img"
resize_partition_table() { return 1; }
resize_selected_partition >/dev/null; rc=$?
check "partition step fails -> caller sees failure"    is "$rc" 1
check "filesystem is not resized after a failure"      test ! -s "$work/calls"
resize_partition_table() { return 0; }
resize_selected_partition >/dev/null; rc=$?
check "partition step ok -> filesystem is resized"     grep -qx "fs-resize" "$work/calls"
check "and the caller sees success"                    is "$rc" 0

echo "== $pass ok, $fail failed"
[ "$fail" -eq 0 ]
