#!/bin/bash
# System-disk guard of manzolo-disk-clone, against fake findmnt/lsblk/swapon (no root, no real disk).
# Each scenario states where the system lives; the guard must refuse those disks and allow the others.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MODULE="${SAFETY_MODULE:-$ROOT/disk/disk-cloner/manzolo-disk-clone/safety.sh}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0

# Fakes read the scenario from files: mounts (mountpoint source), swaps (device),
# tree (device: its ancestors up to the disk, as "name type" lines, the device first).
mkdir -p "$TMP/bin"
cat > "$TMP/bin/findmnt" <<'F'
#!/bin/bash
while [ $# -gt 0 ]; do [ "$1" = "--mountpoint" ] && mp="$2"; shift; done
awk -v mp="$mp" '$1 == mp { print $2; found = 1 } END { exit !found }' "$SCENARIO/mounts"
F
cat > "$TMP/bin/swapon" <<'F'
#!/bin/bash
cat "$SCENARIO/swaps" 2>/dev/null
F
cat > "$TMP/bin/lsblk" <<'F'
#!/bin/bash
dev="${@: -1}"; f="$SCENARIO/tree/$(basename "$dev")"
case "$1" in
    -nrso) [ -f "$f" ] && cat "$f" ;;
    -nro)  cat "$SCENARIO/holders/$(basename "$dev")" 2>/dev/null ;;
esac
F
chmod +x "$TMP/bin/"*

scenario() {  # name; then files are written by the caller into $SCENARIO
    SCENARIO="$TMP/$1"; export SCENARIO; mkdir -p "$SCENARIO/tree" "$SCENARIO/holders"; : > "$SCENARIO/swaps"
}
tree() { printf '%s\n' "${@:2}" > "$SCENARIO/tree/$1"; }
fake_block() { [ -e "$TMP/dev/$1" ] || { mkdir -p "$TMP/dev"; : > "$TMP/dev/$1"; }; }

verdict() {  # device -> "system" | "free"
    PATH="$TMP/bin:$PATH" bash -c '
        log() { :; }; dialog() { :; }; DRY_RUN=false
        # the fakes cannot create block devices: every scenario source counts as one
        source "$1"
        system_sources() { { awk "{print \$2}" "$SCENARIO/mounts"; cat "$SCENARIO/swaps"; } | sed "s/\[.*\]$//" | sort -u; }
        if is_system_device "$2"; then echo system; else echo free; fi' _ "$MODULE" "$1"
}
expect() {  # label device expected
    local got; got=$(verdict "$2")
    if [ "$got" = "$3" ]; then echo "  ok   $1: $2 is $got"; else echo "  FAIL $1: $2 is $got, expected $3"; fail=1; fi
}

echo "SATA, root on a plain partition"
scenario sata; printf '/ /dev/sda2\n/boot/efi /dev/sda1\n' > "$SCENARIO/mounts"
tree sda2 "sda2 part" "sda disk"; tree sda1 "sda1 part" "sda disk"; tree sda "sda disk"; tree sdb "sdb disk"; tree sdb1 "sdb1 part" "sdb disk"
expect sata /dev/sda system; expect sata /dev/sda2 system; expect sata /dev/sdb free; expect sata /dev/sdb1 free

echo "NVMe, root on nvme0n1p2 (stripping digits gave nvme0n1p)"
scenario nvme; printf '/ /dev/nvme0n1p2\n' > "$SCENARIO/mounts"
tree nvme0n1p2 "nvme0n1p2 part" "nvme0n1 disk"; tree nvme0n1 "nvme0n1 disk"; tree nvme1n1 "nvme1n1 disk"
expect nvme /dev/nvme0n1 system; expect nvme /dev/nvme1n1 free

echo "LVM on LUKS: root is /dev/mapper/vg-root, three layers above sda"
scenario lvm; printf '/ /dev/mapper/vg-root\n/boot /dev/sda1\n' > "$SCENARIO/mounts"
tree vg-root "vg-root lvm" "sda3_crypt crypt" "sda3 part" "sda disk"; tree sda1 "sda1 part" "sda disk"; tree sda "sda disk"; tree sdc "sdc disk"
expect lvm /dev/sda system; expect lvm /dev/sdc free

echo "Btrfs subvolume source and swap on a second disk"
scenario btrfs; printf '/ /dev/vda2[/@]\n/home /dev/vda2[/@home]\n' > "$SCENARIO/mounts"; echo /dev/vdb1 > "$SCENARIO/swaps"
tree vda2 "vda2 part" "vda disk"; tree vda "vda disk"; tree vdb1 "vdb1 part" "vdb disk"; tree vdb "vdb disk"; tree vdc "vdc disk"
expect btrfs /dev/vda system; expect btrfs /dev/vdb system; expect btrfs /dev/vdc free

echo "Holders: a mounted partition and an active volume block the target, a clean disk does not"
scenario holders; printf '/ /dev/sda1\n' > "$SCENARIO/mounts"
printf 'sdb disk \nsdb1 part /mnt/data\n' > "$SCENARIO/holders/sdb"
printf 'sdc disk \nsdc1 part \nvg-data lvm \n' > "$SCENARIO/holders/sdc"
printf 'sdd disk \nsdd1 part \n' > "$SCENARIO/holders/sdd"
for t in "sdb:held" "sdc:held" "sdd:clear"; do
    d=${t%%:*}; want=${t##*:}
    got=$(PATH="$TMP/bin:$PATH" bash -c 'log(){ :; }; dialog(){ :; }; DRY_RUN=false; source "$1"; if ensure_device_released "$2"; then echo clear; else echo held; fi' _ "$MODULE" "/dev/$d")
    if [ "$got" = "$want" ]; then echo "  ok   /dev/$d is $got"; else echo "  FAIL /dev/$d is $got, expected $want"; fail=1; fi
done

[ $fail -eq 0 ] && echo "manzolo-disk-clone safety: PASS" || echo "manzolo-disk-clone safety: FAIL"
exit $fail
