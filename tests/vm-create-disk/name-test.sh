#!/bin/bash
# vm-create-disk: the name of the disk reaches qemu-img as one argument, whatever it contains.
# Creates small images without partitions in a temporary directory: qemu-img only, no root, no NBD.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${VM_CREATE_DISK:-$ROOT/vm/vm-create-disk.sh}"
command -v qemu-img > /dev/null || { echo "qemu-img is needed (package qemu-utils)" >&2; exit 1; }
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
ok() { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; fail=1; }

NAME='my disk $(touch ran-as-code); touch ran-as-code.qcow2'

for mode in "quiet 0 off qcow2" "verbose 1 off qcow2" "preallocated 0 full raw"; do
    read -r label verbose prealloc format <<< "$mode"
    dir="$TMP/$label"; mkdir -p "$dir"
    cat > "$dir/config.sh" <<CONFIG
DISK_NAME='$NAME'
DISK_SIZE="16M"
DISK_FORMAT="$format"
PARTITION_TABLE="gpt"
PREALLOCATION="$prealloc"
PARTITIONS=()
CONFIG
    ( cd "$dir" && VERBOSE=$verbose timeout 120 bash "$SCRIPT" config.sh ) > "$dir.out" 2>&1 < /dev/null; rc=$?
    echo "$label"
    [ $rc -eq 0 ] && ok "exit 0" || { bad "exit $rc"; sed 's/^/         /' "$dir.out" | tail -5; }
    files=$(cd "$dir" && find . -mindepth 1 ! -name config.sh -printf '%P\n')
    [ "$files" = "$NAME" ] && ok "one file, with the name that was asked" || bad "files created: $(echo "$files" | tr '\n' '|')"
    info=$(qemu-img info "$dir/$NAME" 2>/dev/null)
    if grep -q "^file format: $format\$" <<< "$info" && grep -q '^virtual size: .*(16777216 bytes)' <<< "$info"; then
        ok "it is a $format image of 16M"
    else
        bad "not a $format image of 16M: $(tr '\n' '|' <<< "$info")"
    fi
done

echo "a format qemu-img refuses"
dir="$TMP/refused"; mkdir -p "$dir"
printf 'DISK_NAME="d.qcow2"\nDISK_SIZE="16M"\nDISK_FORMAT="no-such-format"\nPARTITION_TABLE="gpt"\nPREALLOCATION="off"\nPARTITIONS=()\n' > "$dir/config.sh"
for verbose in 0 1; do
    ( cd "$dir" && VERBOSE=$verbose timeout 120 bash "$SCRIPT" config.sh ) > "$dir.out" 2>&1 < /dev/null; rc=$?
    [ $rc -ne 0 ] && ok "VERBOSE=$verbose: the failure is reported (exit $rc)" || bad "VERBOSE=$verbose: exit 0 after a failed qemu-img"
done

echo "a user of Debian, who has no sbin in the PATH"
out=$(env PATH=/usr/bin:/bin bash "$SCRIPT" --info "$TMP/none.qcow2" 2>&1)
if [ -x /usr/sbin/parted ] && [ -x /usr/sbin/mkfs.ext4 ]; then
    grep -q "Missing required" <<< "$out" && bad "parted and mkfs.ext4 are called missing" || ok "the tools in /usr/sbin are found"
fi
grep -q "fuser -k" "$ROOT"/vm/vm-create-disk/*.sh && bad "a process that uses the device is killed" || ok "nobody is killed to free a device"

if [ $fail -eq 0 ]; then echo "vm-create-disk disk name: PASS"; else echo "vm-create-disk disk name: FAIL"; exit 1; fi
