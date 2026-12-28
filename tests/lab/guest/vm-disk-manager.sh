#!/bin/bash
# vm-disk-manager on real images, through its menus: what is grown still holds its files and
# starts, what is only looked at does not change, and what belongs to others is left alone.
#
# image: debian
# disks:
#   OTH scsi 1G
#
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
TOOL=${TOOL:-$SRC/vm/vm-disk-manager.sh}
mkdir -p /work && cd /work || exit 1
modprobe nbd max_part=16
want() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }

# The state of a run before is put away: every image is chosen from the folders, starting in /work
STATE=$HOME/.local/share/vm-disk-manager; MAIN="Other image"
start() { rm -f "$STATE/recent" "$STATE/last-dir"; ui vdm "cd ${2:-/work}; ${3:-}bash $TOOL ${1:-}"; }
# open IMAGE: the tool, up to its main menu, as "sudo" by the user lab would start it
open() { start "" /work "SUDO_USER=lab SUDO_UID=$(id -u lab) SUDO_GID=$(id -g lab) "; see "Choose a disk image" 20 && pick "$1 "; see "$MAIN" 20; }
leave() { see "$MAIN" 40 && pick "Exit"; is "$1: the tool ends well" "$(ended 40)" 0; is "$1: nothing stays attached or mounted" "$(busy)" ""; is "$1: no file of the run is left in /tmp, and its log is kept" "$(ls -d /tmp/vm-disk-manager.* /tmp/tmp.* /tmp/mount_result_* 2>/dev/null) $([ -s "$STATE/last.log" ] && echo log)" " log"; }
busy() { ls /sys/block/nbd[1-9]*/pid 2>/dev/null; mount | grep -E 'nbd_mount|vm_mount|guestmount'; [ -n "${FOREIGN:-}" ] || { ls /sys/block/nbd0/pid 2>/dev/null; dmsetup ls 2>/dev/null | grep -v '^No devices'; }; }
attach() { qemu-nbd ${3:-} -f "$2" -c /dev/nbd8 "$1"; sleep 1; settle /dev/nbd8; }
detach() { qemu-nbd -d /dev/nbd8 >/dev/null; sleep 1; }
# resize SIZE yes|no(backup) ROW-OF-THE-PARTITION TEXT-AT-THE-END
resize() {
    pick "Resize" && see "Select the new size" && pick "Enter custom" && see "Enter the size" && line "$1"
    see "irreversible" && yes; see "Highly recommended" && answer "$2"
    see "Select the partition" 60 && pick "$3"; see "$4" 90 && keys Enter
    see "Resizing completed" 40 && keys Enter
}
one_partition() {    # FILE FORMAT MKFS...: an image with a partition, whose filesystem has some files
    local f=$1 fmt=$2; shift 2; rm -f "$f"; qemu-img create -q -f "$fmt" "$f" 400M; attach "$f" "$fmt"
    printf 'label: gpt\n start=2048, size=300M, name=one\n' | sfdisk -q /dev/nbd8; settle /dev/nbd8; "$@" /dev/nbd8p1 >/dev/null 2>&1
    local m; m=$(mktemp -d); mount /dev/nbd8p1 "$m" && fill "$m"; umount "$m"; rmdir "$m"; settle /dev/nbd8; detach
}

if want resize; then
section "resize: a Debian that starts"
cp /var/tmp/debian.qcow2 deb.qcow2; attach deb.qcow2 qcow2 -r; was=$(contents_of /dev/nbd8p1); id=$(blkid -s PARTUUID -o value /dev/nbd8p1); detach
open deb.qcow2; resize 4G y "Partition 1 " "resized successfully"; leave resize
is "the image is larger" "$(qemu-img info --output=json deb.qcow2 | jq '."virtual-size"')" 4294967296
attach deb.qcow2 qcow2 -r
is "the partition reaches the end" "$(($(blockdev --getsize64 /dev/nbd8p1) > 3700000000))" 1
is "the filesystem too" "$(dumpe2fs -h /dev/nbd8p1 2>/dev/null | awk '/^Block count/ { print ($3 * 4096 > 3700000000) }')" 1
is "the files are the same" "$(contents_of /dev/nbd8p1)" "$was"; is "and the identifier" "$(blkid -s PARTUUID -o value /dev/nbd8p1)" "$id"
e2fsck -fn /dev/nbd8p1 >/dev/null 2>&1; result "e2fsck" $?; detach
b=$(ls deb.qcow2.backup.* 2>/dev/null); [ -n "$b" ] && cmp -s "$b" /var/tmp/debian.qcow2; result "the backup is the image as it was" $?; rm -f deb.qcow2.backup.*
boots "the grown Debian" /work/deb.qcow2 bios qcow2; boots "the grown Debian" /work/deb.qcow2 uefi qcow2
section "resize: other filesystems, other formats, sizes in M"
while IFS='|' read -r file format mkfs text; do
    # shellcheck disable=SC2086
    { one_partition "$file" "$format" $mkfs; attach "$file" "$format" -r; was=$(contents_of /dev/nbd8p1); detach
    open "$file"; resize 700M n "Partition 1 " "$text"; leave "$file"
    attach "$file" "$format" -r; is "$file: the files are the same" "$(contents_of /dev/nbd8p1)" "$was"
    is "$file: the partition grew" "$(($(blockdev --getsize64 /dev/nbd8p1) > 600000000))" 1
    m=$(mktemp -d); mount -o ro /dev/nbd8p1 "$m"; is "$file: the filesystem grew" "$(($(df -B1 --output=size "$m" | tail -1) > 550000000))" 1; umount "$m"; rmdir "$m"; detach; rm -f "$file"; } < /dev/null
done <<< $'ntfs.qcow2|qcow2|mkfs.ntfs -Qq|NTFS resized successfully\nbtrfs.qcow2|qcow2|mkfs.btrfs -qf|Btrfs filesystem resized\next3.raw|raw|mkfs.ext3 -q|resized successfully\nxfs.raw|raw|mkfs.xfs -qf|XFS filesystem resized'
for format in vdi vmdk; do    # what QEMU cannot resize is refused before the backup, and stays as it is
    qemu-img create -q -f $format "no.$format" 100M; h=$(sha256sum < "no.$format"); open "no.$format"
    pick "Resize" && see "Select the new size" && pick "Enter custom" && see "Enter the size" && line 700M; see "irreversible" && yes
    see "cannot be resized"; result "$format: refused, and says why" $?; keys Enter; leave "no.$format"
    is "$format: the image is as it was" "$(sha256sum < "no.$format")" "$h"; rm -f "no.$format"
done
fi

if want mount; then
section "mount: what is looked at does not change"
cp /var/tmp/debian.qcow2 deb.qcow2
open deb.qcow2; pick "Mount (NBD)" && see "Select the partition" 40 && pick "p1 -" && see "like to do" 40
m=$(findmnt -rno TARGET | grep nbd_mount); [ -f "$m/etc/debian_version" ]; result "the system is mounted" $?
is "its root still belongs to root" "$(stat -c '%u:%g %a' "$m")" "0:0 755"
findmnt -no OPTIONS "$m" | grep -q 'nosuid' && findmnt -no OPTIONS "$m" | grep -q 'nodev'; result "its setuid programs and device files do not count on this computer" $? "$(findmnt -no OPTIONS "$m")"
pick "Just mount" && see "mounted at" && keys Enter; see "$MAIN" && pick "Active mounts" && see "Currently active" && see "nbd_mount"; result "it is in the list of the mounts" $?; keys Enter
# to resize it the image must be free: this run has it mounted, and says so; nothing is pulled away
pid=$(cat /sys/block/nbd0/pid); see "$MAIN" && pick "Resize" && see "Select the new size" && pick "Enter custom" && see "Enter the size" && line 4G; see "irreversible" && yes
see "This run has the image attached"; result "mounted by this run: it asks before letting go of it" $?; no; sleep 2
mountpoint -q "$m" && [ "$(cat /sys/block/nbd0/pid 2>/dev/null)" = "$pid" ]; result "saying no leaves it mounted and attached" $?
is "and the image as large as it was" "$(qemu-img info -U --output=json deb.qcow2 | jq '."virtual-size"')" "$(qemu-img info --output=json /var/tmp/debian.qcow2 | jq '."virtual-size"')"; leave mount
open deb.qcow2; pick "Mount (NBD)" && see "Select the partition" 40 && pick "p1 -" && see "like to do" 40 && pick "Chroot into" && see "isolated chroot" && keys Enter
see "Entering isolated" 20; sleep 1; line 'echo "in: $(. /etc/os-release; echo $ID $VERSION_ID)"'; see "in: debian 13"; result "a shell inside the image" $?
line 'echo "op""ts: $(grep -c " / / [a-z,]*nosuid" /proc/self/mountinfo)"'; sleep 1; screen | grep -q '^opts: 0'; result "where they count again: it is its own system" $? "$(screen | grep '^opts: ')"; line exit; see "cleaned up" 40 && keys Enter; leave chroot
open deb.qcow2; pick "Mount (guestmount)"; for ((n = 0; n < 600; n++)); do screen | grep -qiE 'error|like to do|shell|mounted at' && break; sleep 0.2; done; screen > "$SCREENS/guestmount.txt"
! grep -qi error "$SCREENS/guestmount.txt"; result "guestmount" $? "$(grep -v '^ *$' "$SCREENS/guestmount.txt" | head -4 | tr -s ' \n' ' ')"
for ((n = 0; n < 8; n++)); do screen | grep -q "$MAIN" && break; keys Enter; sleep 1; screen | grep -q '[$#] *$' && line exit; sleep 2; done; leave guestmount
fi

if want busy; then
section "an image somebody is still writing on"
cp /var/tmp/debian.qcow2 deb.qcow2
open deb.qcow2; pick "Mount (NBD)" && see "Select the partition" 40 && pick "p1 -" && see "like to do" 40 && pick "Just mount" && see "mounted at" && keys Enter
m=$(findmnt -rno TARGET | grep nbd_mount); rm -f /tmp/stop; (n=0; while [ ! -f /tmp/stop ]; do echo "line $n"; n=$((n + 1)); sleep 0.1; done > "$m/root/diary"; echo "$n" > /tmp/lines) & writer=$!
see "$MAIN" && pick "Clean NBD"; see "is still in use" 40; result "the cleaner says it is in use" $?; keys Enter
kill -0 $writer 2>/dev/null; result "who writes is not killed" $?; mountpoint -q "$m"; result "the image is still mounted, in sight" $?; [ -s /sys/block/nbd0/pid ]; result "and attached" $?
for ((n = 0; n < 5; n++)); do screen | grep -q "$MAIN" && break; keys Enter; sleep 1; done
touch /tmp/stop; wait $writer; pick "Clean NBD"; for ((n = 0; n < 60; n++)); do [ -e /sys/block/nbd0/pid ] || break; sleep 0.5; done; is "when it has finished it can be let go of" "$(busy)" ""
for ((n = 0; n < 5; n++)); do screen | grep -q "$MAIN" && break; keys Enter; sleep 1; done; leave busy
attach deb.qcow2 qcow2 -r; m=$(mktemp -d); mount -o ro,noload /dev/nbd8p1 "$m"; is "every line it wrote is in the image" "$(wc -l < "$m/root/diary")" "$(cat /tmp/lines)"; umount "$m"; rmdir "$m"; e2fsck -fn /dev/nbd8p1 >/dev/null 2>&1; result "e2fsck" $?; detach
fi

if want crypt; then
section "mount: LVM inside LUKS"
rm -f luks.qcow2; qemu-img create -q -f qcow2 luks.qcow2 500M; attach luks.qcow2 qcow2; printf 'label: gpt\n start=2048\n' | sfdisk -q /dev/nbd8; settle /dev/nbd8
echo -n secret | cryptsetup luksFormat -q --pbkdf pbkdf2 --pbkdf-force-iterations 1000 /dev/nbd8p1 -; echo -n secret | cryptsetup open /dev/nbd8p1 make -
pvcreate -qq -y /dev/mapper/make; vgcreate -qq vgin /dev/mapper/make; lvcreate -qq -y -L 200M -n files vgin; mkfs.ext4 -q /dev/vgin/files; m=$(mktemp -d); mount /dev/vgin/files "$m"; fill "$m"; umount "$m"; rmdir "$m"; vgchange -qq -an vgin; cryptsetup close make; settle /dev/nbd8; detach
open luks.qcow2; pick "Mount (NBD)" && see "Select the partition" 40 && pick "p1 -" && see "want to unlock" && yes
see "Enter password" && line wrong; see "try again" 20 && yes; see "Enter password" && line secret
see "logical volume to mount" 30 && pick "vgin-files" && see "like to do" 40; m=$(findmnt -rno TARGET | grep nbd_mount); [ -f "$m/readme" ]; result "the files behind the password" $?
pick "Just mount" && see "mounted at" && keys Enter; leave luks
fi

if want others; then
section "what belongs to others"
o=$(by OTH); blank "$o"; pvcreate -qq -y "$o"; vgcreate -qq vgother "$o"; lvcreate -qq -y -L 100M -n idle vgother; lvcreate -qq -y -L 100M -n crypt vgother
echo -n x | cryptsetup luksFormat -q --pbkdf pbkdf2 --pbkdf-force-iterations 1000 /dev/vgother/crypt -; echo -n x | cryptsetup open /dev/vgother/crypt luks_mine -
one_partition theirs.qcow2 qcow2 mkfs.ext4 -q; qemu-nbd -f qcow2 -c /dev/nbd0 theirs.qcow2; sleep 1; settle /dev/nbd0; mkdir -p /mnt/theirs; mount /dev/nbd0p1 /mnt/theirs; FOREIGN=1
cp /var/tmp/debian.qcow2 deb.qcow2
others() { echo "nbd0 $([ -s /sys/block/nbd0/pid ] && echo on) mount $(mountpoint -q /mnt/theirs && [ -s /mnt/theirs/readme ] && echo on) idle $([ -b /dev/vgother/idle ] && echo on) luks $([ -b /dev/mapper/luks_mine ] && echo on)"; }
all="nbd0 on mount on idle on luks on"; is "(before)" "$(others)" "$all"
open deb.qcow2; pick "Mount (NBD)" && see "Select the partition" 40; is "after attaching an image" "$(others)" "$all"
pick "p1 -" && see "like to do" 40 && pick "Interactive shell" && see "Opening shell" && keys Enter; sleep 2; line exit; see "cleaned up" 40 && keys Enter; is "after the shell" "$(others)" "$all"
see "$MAIN" && pick "Clean NBD"; see "NOT connected by this" && keys Enter; sleep 1; is "after the NBD cleaner, answering as it proposes" "$(others)" "$all"
leave others; is "at the end" "$(others)" "$all"
umount /mnt/theirs; cryptsetup close luks_mine 2>/dev/null; qemu-nbd -d /dev/nbd0 >/dev/null; vgchange -qq -an vgother; unset FOREIGN; sleep 1
fi

if want small; then
section "compress, analyse, an image in use"
one_partition fat.qcow2 qcow2 mkfs.ext4 -q; mkdir -p sub; mv fat.qcow2 sub/; rm -f /work/*.qcow2 /work/*.raw
start; see "/work" 20 && pick "sub/"; see "/work/sub" && pick "fat.qcow2 "
see "$MAIN" && pick "Compress" && see "will be saved" && yes
for ((n = 0; n < 300; n++)); do screen | grep -qiE 'successfully compressed|error|failed' && break; sleep 0.2; done; keys Enter; sleep 1
[ -f sub/fat_compressed.qcow2 ] && [ "$(stat -c %U sub/fat_compressed.qcow2)" = "$(stat -c %U sub/fat.qcow2)" ]; result "the compressed image is beside the image" $? "$(ls /work /work/sub | tr '\n' ' ')"
qemu-img compare -q "$(find /work -name fat_compressed.qcow2)" sub/fat.qcow2; result "and is the same disk" $?
for ((n = 0; n < 5; n++)); do screen | grep -q "$MAIN" && break; keys Enter; sleep 1; done
h=$(sha256sum sub/fat.qcow2); see "$MAIN" && pick "Partitions" && see "PARTITIONS" 40; screen > "$SCREENS/analysis.txt"; grep -q "Partition table .*GPT\|Partition table .*MBR" "$SCREENS/analysis.txt" && grep -qE '^ *. *1 +[0-9.]+ [KMG]iB .*ext4' "$SCREENS/analysis.txt" && grep -qE -- '- +[0-9.]+ MiB +\(free space\)' "$SCREENS/analysis.txt"; result "the analysis: a table with the partition and its filesystem" $? "$(grep -v '^ *$' "$SCREENS/analysis.txt" | tr -s ' ' | head -12 | tr '\n' '|')"; keys Enter; see "$MAIN" && pick "Details"; see "Virtual size" 20; screen > "$SCREENS/details.txt"; grep -q "Format .*qcow2" "$SCREENS/details.txt" && grep -q "Folder .*/work/sub" "$SCREENS/details.txt"; result "the details: file, image and disk on one page" $?; keys Enter
is "looking at it does not change it" "$(sha256sum sub/fat.qcow2)" "$h"; leave small
qemu-nbd -f qcow2 -c /dev/nbd0 "$PWD/sub/fat.qcow2"; sleep 1; pid=$(cat /sys/block/nbd0/pid); FOREIGN=1
start "" /work/sub; see "Choose a disk image" 20 && pick "fat.qcow2 "; see "$MAIN" && pick "Mount (NBD)"; see "currently in use" 20; result "an image in use by somebody else: it is said, with who" $? ; screen | grep -q "qemu-nbd"; result "who is named" $?; keys Enter; sleep 2
[ "$(cat /sys/block/nbd0/pid 2>/dev/null)" = "$pid" ]; result "and is left alone" $?
for ((n = 0; n < 5; n++)); do screen | grep -q "$MAIN" && break; keys Enter; sleep 1; done; leave in-use; qemu-nbd -d /dev/nbd0 >/dev/null
fi
if want choose; then
section "the image: on the command line, and the last ones used"
one_partition arg.qcow2 qcow2 mkfs.ext4 -q; mkdir -p /work/far; mv arg.qcow2 /work/far/
start /work/far/arg.qcow2 /; see "$MAIN" 20; result "an image on the command line: the main menu at once" $?
screen | grep -q "arg.qcow2" && screen | grep -q "/work/far"; result "with its name and its folder" $?; leave argument
ui vdm "cd /; bash $TOOL"; see "Choose a disk image" 20 && pick "arg.qcow2 "; see "$MAIN" 20; result "the next time it is offered, from any folder" $?
pick "Other image" && see "Choose a disk image" && keys Escape; see "$MAIN" && screen | grep -q "arg.qcow2"; result "Esc while choosing another keeps this one" $?; leave recent
start /work/far/none.qcow2 /; is "one that is not there: an error, and no menu" "$(ended)" 1
screen | grep -q "there is no such file"; result "and it is said on the terminal" $?
start --frobnicate /; is "an option that does not exist is refused" "$(ended)" 2
rm -rf /work/far
fi
finish
