#!/bin/bash
# manzolo-disk-clone, an image on a disk smaller than its own: what fits and what is refused. The
# real functions on small files with real tables; no root, no disk.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
M="${M:-$ROOT/disk/disk-cloner/manzolo-disk-clone}"
PATH=$PATH:/usr/sbin:/sbin
for need in qemu-img sgdisk sfdisk mkfs.vfat blkid; do command -v $need >/dev/null || { echo "SKIP: $need is missing"; exit 0; }; done
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
cd "$TMP" || exit 1
fail=0
is() { [ "$2" = "$3" ] && echo "  ok   $1" || { echo "  FAIL $1: expected '$3', got '$2'"; fail=1; }; }
for m in clone_physical_to_virtual virtual_disk_info smaller_disk; do . "$M/$m.sh"; done
MIB=1048576 SIZE=$((1024 * 1048576))
# fits FILE ROOM: what the tool answers, the first words of it
fits() { local out; image_head "$1" raw "$(stat -c %s "$1")" head && out=$(image_fits "$1" raw "$(stat -c %s "$1")" head "$2") && echo "$out" || echo "no: ${out:0:${3:-40}}"; }
fresh() { rm -f "$1"; truncate -s $SIZE "$1"; }

fresh gpt; sgdisk -n1:2048:+100M -n2:0:+100M gpt >/dev/null
END=$(((2048 + 2 * 204800) * 512))
is "GPT: the end of the last partition" "$(fits gpt $((300 * MIB)))" "gpt 17408 $END"
is "GPT: room for the backup of the table, just" "$(fits gpt $((END + 33 * 512)))" "gpt 17408 $END"
is "GPT: one sector less" "$(fits gpt $((END + 32 * 512)) 29)" "no: The partitions of the image e"
cp --sparse=always gpt big-table; sgdisk -S 256 big-table >/dev/null
is "GPT of 256 entries: needs 65 sectors" "$(fits big-table $((END + 65 * 512)))" "gpt 33792 $END"
is "GPT of 256 entries: 64 are not enough" "$(fits big-table $((END + 64 * 512)) 29)" "no: The partitions of the image e"
cp --sparse=always gpt hybrid; sgdisk -h 1:2 hybrid >/dev/null
is "hybrid: refused" "$(fits hybrid $((300 * MIB)) 25)" "no: The image has a hybrid ta"
cp --sparse=always gpt broken; printf 'XXXX' | dd of=broken bs=1 seek=1030 conv=notrunc status=none
is "GPT with a wrong checksum: refused" "$(fits broken $((300 * MIB)) 20)" "no: The GPT of the image"

fresh dos; printf 'label: dos\nstart=2048, size=204800, type=c\nstart=206848, type=5\nstart=208896, size=102400, type=83\nstart=313344, size=102400, type=83\n' | sfdisk -q dos 2>/dev/null
truncate -s 100M fat; mkfs.vfat fat >/dev/null; dd if=fat of=dos bs=1M seek=1 conv=notrunc,sparse status=none
is "MBR: an extended partition as large as the disk does not fit" "$(fits dos $((300 * MIB)) 29)" "no: The partitions of the image e"
fresh dos; printf 'label: dos\nstart=2048, size=204800, type=c\nstart=206848, size=262144, type=5\nstart=208896, size=102400, type=83\nstart=313344, size=102400, type=83\n' | sfdisk -q dos 2>/dev/null
dd if=fat of=dos bs=1M seek=1 conv=notrunc,sparse status=none
is "MBR with logical partitions" "$(fits dos $((300 * MIB)))" "dos 512 $(((206848 + 262144) * 512))"
# the size of the extended one made smaller than what is in it: byte 446 + 16 + 12
cp --sparse=always dos cut; printf '\x00\x20\x00\x00' | dd of=cut bs=1 seek=474 conv=notrunc status=none
is "MBR: a logical partition out of the extended one" "$(fits cut $((300 * MIB)) 22)" "no: The logical partitions"
cp --sparse=always dos unknown; dd if=/dev/zero of=unknown bs=1M seek=1 count=100 conv=notrunc status=none
printf 'label: dos\nstart=2048, size=204800, type=c\n' | sfdisk -q unknown 2>/dev/null
is "MBR: nothing says how large the sectors were" "$(fits unknown $((300 * MIB)) 14)" "no: It is not sure"
fresh far; printf 'label: dos\nstart=2048, size=512000, type=83\n' | sfdisk -q far 2>/dev/null
is "MBR: with larger sectors it would not fit in its own disk" "$(fits far $((300 * MIB)))" "dos 512 $((514048 * 512))"
fresh ldm; printf 'label: dos\nstart=2048, size=512000, type=42\n' | sfdisk -q ldm 2>/dev/null
is "Windows dynamic disk: refused" "$(fits ldm $((300 * MIB)) 21)" "no: The image is of a Win"
fresh none
is "no table: refused" "$(fits none $((300 * MIB)) 25)" "no: The image has no partitio"

cp --sparse=always gpt "a, b"; is "a comma in the name" "$(fits "a, b" $((300 * MIB)))" "gpt 17408 $END"
is "the name takes the ending of the format" "$(name_for_format a.qcow2 vpc) $(name_for_format a vdi) $(name_for_format a.img raw) $(name_for_format A.VHD vpc) $(name_for_format v1.2 qcow2)" "a.vhd a.vdi a.img A.VHD v1.2.qcow2"

# the check of the table after it was moved
truncate -s 300M moved; image_head gpt raw $SIZE head; sgdisk --replicate=moved head >/dev/null 2>&1; sgdisk -e moved >/dev/null 2>&1
moved_table_is_sound moved head; is "a table that was moved is good" $? 0
cp --sparse=always moved bad; printf 'XXXX' | dd of=bad bs=1 seek=$((300 * MIB - 500)) conv=notrunc status=none
moved_table_is_sound bad head; is "with its backup damaged it is not" $? 1
sgdisk -c1:other moved >/dev/null; moved_table_is_sound moved head; is "with another name in it, it is not" $? 1
moved_table_is_sound /nonexistent /nonexistent2; is "two that cannot be read are not equal" $? 1
[ $fail = 0 ] && echo "manzolo-disk-clone smaller disk: PASS"; exit $fail
