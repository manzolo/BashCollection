#!/bin/bash
# manzolo-disk-clone, disk to disk with the identifiers kept: the partition table goes to the
# target as it is, and a target that cannot hold it is refused. The real functions are used,
# with stand-ins for the commands that read and write disks. No root, no disk.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TOOL="${TOOL:-$ROOT/disk/disk-cloner/manzolo-disk-clone.sh}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
ok()  { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; fail=1; }
is()  { [ "$2" = "$3" ] && ok "$1" || bad "$1: expected '$3', got '$2'"; }

# A disk of 2097152 sectors whose last partition ends at sector 2095104 (GPT) or at the very
# end of the disk (MBR), as parted makes them.
cat > "$TMP/session.sh" <<'S'
cd "$WORK" || exit 1
source "$TOOL"
set +eu
log() { echo "$*" >> "$WORK/log"; }
blkid() { echo "$TABLE"; }
gdisk() { cat >/dev/null; echo "  GPT: not present"; }    # what gdisk prints on an MBR disk
parted() { echo "Partition Table: unknown"; }
fdisk() { :; }
lsblk() {
    case "$*" in
        *START,SIZE,TYPE*) printf '0 1073741824 disk\n2048 104857600 part\n206848 %s part\n' "$LAST_BYTES" ;;
        *) : ;;
    esac
}
wipefs() { echo "wipefs $*" >> "$WORK/cmds"; }
# SGDISK_FAILS=--replicate makes only that step fail
sgdisk() { echo "sgdisk $*" >> "$WORK/cmds"; [ -z "${SGDISK_FAILS:-}" ] || [[ "$*" != "$SGDISK_FAILS"* ]]; }
sfdisk() { echo "sfdisk $*" >> "$WORK/cmds"; [ "$1" = -d ] && printf 'label: dos\n/dev/sdx2 : start=      206848, size=100, type=83\n/dev/sdx1 : start=        2048, size=      204800, type=83, bootable\n'; return 0; }
copy_range() { echo "copy_range $*" >> "$WORK/cmds"; [ "$3" != "${COPY_FAILS:-none}" ]; }
partprobe() { echo "partprobe $*" >> "$WORK/cmds"; }
udevadm() { :; }
sleep() { :; }
DRY_RUN=false; TEMP_PREFIX="$WORK/tmp"
"$@"
echo "rc=$?"
S
run() { WORK="$TMP/w"; rm -rf "$WORK"; mkdir -p "$WORK"; : > "$WORK/cmds"; OUT=$(WORK="$WORK" TOOL="$TOOL" bash "$TMP/session.sh" "$@" 2>&1); }
GPT_LAST=966787072   # ends at sector 2095104
MBR_LAST=967835648   # ends at sector 2097152, the end of the disk

echo "the kind of table"
TABLE=gpt LAST_BYTES=$GPT_LAST run get_partition_table_type /dev/sdx; is "a GPT disk is a GPT disk" "$OUT" $'gpt\nrc=0'
TABLE=dos LAST_BYTES=$MBR_LAST run get_partition_table_type /dev/sdx; is "an MBR disk is not taken for a GPT one" "$OUT" $'mbr\nrc=0'

echo "the names of the partitions"
TABLE=gpt LAST_BYTES=$GPT_LAST run partition_path /dev/sdb 2;      is "/dev/sdb, 2" "$OUT" $'/dev/sdb2\nrc=0'
TABLE=gpt LAST_BYTES=$GPT_LAST run partition_path /dev/nvme0n1 2;  is "/dev/nvme0n1, 2" "$OUT" $'/dev/nvme0n1p2\nrc=0'
TABLE=gpt LAST_BYTES=$GPT_LAST run partition_number /dev/nvme0n1p12; is "the number of /dev/nvme0n1p12" "$OUT" $'12\nrc=0'
TABLE=gpt LAST_BYTES=$GPT_LAST run partition_number /dev/sda3;     is "the number of /dev/sda3" "$OUT" $'3\nrc=0'

echo "a target that can or cannot hold the table"
TABLE=gpt LAST_BYTES=$GPT_LAST run sectors_needed_on_target /dev/sdx 1073741824
is "GPT, a target of the same size: accepted" "$OUT" $'2095137\nrc=0'
TABLE=gpt LAST_BYTES=$GPT_LAST run sectors_needed_on_target /dev/sdx $((2095137 * 512))
is "GPT, a target of exactly the sectors needed: accepted" "$OUT" $'2095137\nrc=0'
TABLE=gpt LAST_BYTES=$GPT_LAST run sectors_needed_on_target /dev/sdx $((2095136 * 512))
is "GPT, one sector less: refused" "$OUT" $'2095137\nrc=1'
TABLE=dos LAST_BYTES=$MBR_LAST run sectors_needed_on_target /dev/sdx 1073741824
is "MBR filling the disk, a target of the same size: accepted" "$OUT" $'2097152\nrc=0'
TABLE=dos LAST_BYTES=$MBR_LAST run sectors_needed_on_target /dev/sdx $((1073741824 - 512))
is "MBR, one sector less: refused" "$OUT" $'2097152\nrc=1'

echo "the table is copied, not rebuilt"
TABLE=gpt LAST_BYTES=$GPT_LAST run replicate_partition_table /dev/sdx /dev/sdy
is "GPT: copied" "$OUT" "rc=0"
grep -qx "sgdisk --replicate=/dev/sdy /dev/sdx" "$WORK/cmds" && ok "sgdisk copies the table of the source onto the target" || bad "no sgdisk --replicate from source to target: $(cat "$WORK/cmds")"
grep -qx "sgdisk -e /dev/sdy" "$WORK/cmds" && ok "the backup table is moved to the end of the target" || bad "the backup table is not moved"
grep -q "^sgdisk" "$WORK/cmds" && ! grep -q "randomize\|-G" "$WORK/cmds" && ok "the identifiers are not made new" || bad "the identifiers are regenerated"
for step in --zap-all --replicate -e; do
    TABLE=gpt LAST_BYTES=$GPT_LAST SGDISK_FAILS=$step run replicate_partition_table /dev/sdx /dev/sdy
    is "GPT: sgdisk $step fails, the copy of the table fails" "$OUT" "rc=1"
    grep -q "^sgdisk $step" "$WORK/cmds" && ! grep -q partprobe "$WORK/cmds" && ok "and nothing goes on after it" || bad "the steps after the failed sgdisk $step were done"
done
TABLE=dos LAST_BYTES=$MBR_LAST run replicate_partition_table /dev/sdx /dev/sdy
is "MBR: copied" "$OUT" "rc=0"
grep -qx "sfdisk -d /dev/sdx" "$WORK/cmds" && grep -qx "sfdisk /dev/sdy" "$WORK/cmds" && ok "sfdisk dumps the source and writes the target" || bad "no sfdisk dump and restore: $(cat "$WORK/cmds")"
grep -qx "copy_range /dev/sdx /dev/sdy 0 440" "$WORK/cmds" && ok "the boot code goes too, the table (from byte 440) is not touched" || bad "the boot code is not copied"
grep -qx "copy_range /dev/sdx /dev/sdy 512 1048064" "$WORK/cmds" && ok "and what is between the table and the first partition (GRUB)" || bad "the sectors before the first partition are not copied: $(grep copy_range "$WORK/cmds")"
grep -q "^sfdisk" "$WORK/cmds" && ! grep -q "^sgdisk" "$WORK/cmds" && ok "no GPT tool touches an MBR disk" || bad "sgdisk was run on an MBR disk"

for from in 0 512; do
    TABLE=dos LAST_BYTES=$MBR_LAST COPY_FAILS=$from run replicate_partition_table /dev/sdx /dev/sdy
    is "MBR: the boot code from byte $from cannot be copied, the copy of the table fails" "$OUT" "rc=1"
done

[ "$fail" = 0 ] && echo "PASS" || { echo "FAILED"; exit 1; }
