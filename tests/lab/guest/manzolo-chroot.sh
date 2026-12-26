#!/bin/bash
# mchroot on systems that are really there: a Debian on a disk and in an image, one on LVM inside
# LUKS, one on btrfs. It goes in, what is done there stays, and nothing is left mounted after.
#
# image: debian
# disks:
#   DEB scsi debian
#   CRY scsi 4G
#   OTH scsi 1G
#
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
TOOL=${TOOL:-$SRC/vm/chroot/manzolo-chroot.sh}
DEB=$(by DEB) CRY=$(by CRY) OTH=$(by OTH)
mkdir -p /work && cd /work || exit 1
modprobe nbd max_part=16
want() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }
clean() { is "$1: nothing stays mounted or open" "$(findmnt -rno TARGET | grep -E '/mnt/chroot|/mnt/other' ; dmsetup ls 2>/dev/null | grep -vE '^No devices|vgother|luks_mine'; ls /sys/block/nbd[1-9]*/pid 2>/dev/null)" ""; }
inside() { local n; for ((n = 0; n < 300; n++)); do screen | grep -q "Press Enter to continue" && { keys Enter; break; }; screen | grep -q "$1" && break; sleep 0.2; done; see "$1" 60; sleep 1; line "echo made-by-the-test > /root/$2; echo in: \$(. /etc/os-release; echo \$ID) \$(id -u) \$(ls /proc/1 >/dev/null 2>&1 && echo proc) \$(getent hosts localhost >/dev/null && echo names)"; see "in: debian 0 proc names"; result "$2: a root shell inside, with proc and names" $?; line exit; ended 60 > /tmp/st; is "$2: it ends well" "$(cat /tmp/st)" 0; }

if want disk; then
section "a system on a disk"
ui mch "cd /work; bash $TOOL"; see "A system on the disks" && pick "A system on the disks"; see "Debian" 30; screen > "$SCREENS/choice.txt"; result "the system is recognised by name" $?
pick "Debian" && see "Graphical programs" && keys Enter; see "Where to mount" && keys Enter
for ((n = 0; n < 40; n++)); do screen | grep -q "Mount the EFI" && { no; sleep 0.5; }; screen | grep -q "partition of its own" && { no; break; }; screen | grep -q 'root@' && break; sleep 0.3; done
inside 'root@' disk; clean disk
m=$(mktemp -d); mount -o ro "$(part "$DEB" 1)" "$m"; is "what was written is there" "$(cat "$m/root/disk" 2>/dev/null)" made-by-the-test; is "the root of the system still belongs to root" "$(stat -c '%u:%g %a' "$m")" "0:0 755"; umount "$m"; rmdir "$m"
e2fsck -fn "$(part "$DEB" 1)" >/dev/null 2>&1; result "e2fsck" $?
boots "the system, after" "$DEB" bios
fi

if want config; then
section "a system from a configuration file"
printf 'ROOT_DEVICE=%s\nROOT_MOUNT=/mnt/other\nEFI_PART=%s\n' "$(part "$DEB" 1)" "$(part "$DEB" 15)" > /work/c.conf
ui mch "cd /work; bash $TOOL -q -c /work/c.conf"; for ((n = 0; n < 300; n++)); do screen | grep -q "Press Enter to continue" && { keys Enter; break; }; screen | grep -q 'root@' && break; sleep 0.2; done; see 'root@' 60; sleep 1; line 'ls /boot/efi/EFI | tr "\n" " "; echo listed'; see listed; screen | grep -qi 'BOOT.*listed\|debian.*listed'; result "the EFI partition is in its place" $?; inside 'root@' config; clean config
printf 'ROOT_DEVICE=/dev/nothing\n' > /work/bad.conf; bash "$TOOL" -q -c /work/bad.conf </dev/null >/dev/null 2>&1; [ $? != 0 ]; result "a device that is not there: it fails" $?; clean bad
bash "$TOOL" -q -c "/work/c.conf" </dev/null >/dev/null 2>&1; clean "no terminal"
fi

if want busy; then
section "a folder where somebody else already is"
o=$(part "$DEB" 1); blank "$OTH"; mkfs.ext4 -q "$OTH"; mkdir -p /mnt/chroot; mount "$OTH" /mnt/chroot; mkdir -p /mnt/chroot/etc /mnt/chroot/bin; echo theirs > /mnt/chroot/etc/hosts;
cp -L --parents $(ldd /bin/sleep | grep -o '/[^ ]*') /bin/sleep /mnt/chroot/ 2>/dev/null; chroot /mnt/chroot /bin/sleep 500 & them=$!; sleep 1
kill -0 $them; result "(someone is in there)" $?; printf 'ROOT_DEVICE=%s\nROOT_MOUNT=/mnt/chroot\n' "$o" > /work/t.conf
bash "$TOOL" -q -c /work/t.conf < /dev/null > /tmp/o 2>&1; [ $? != 0 ] && grep -q "already has something mounted" /tmp/o; result "it is refused" $? "$(tail -n 3 /tmp/o | tr '\n' ' ')"
kill -0 $them; result "who was in there is not killed" $?; is "and its files are as they were" "$(cat /mnt/chroot/etc/hosts) $(ls /mnt/chroot/etc)" "theirs hosts"
ui mch "cd /work; bash $TOOL"; see "A system on the disks"; keys Escape; ended 20 >/dev/null; kill -0 $them; result "nor when one leaves from the first menu" $?; mountpoint -q /mnt/chroot; result "the disk of the other is still mounted" $?
kill $them; wait $them 2>/dev/null; umount /mnt/chroot
section "the files of the system that are lent"
m=$(mktemp -d); mount "$o" "$m"; rm -f "$m/etc/resolv.conf"; ln -s /run/somewhere/resolv.conf "$m/etc/resolv.conf"; rm -f "$m/etc/hosts"; ln -s /etc/hostname "$m/etc/hosts"; was=$(sha256sum < /etc/hostname); umount "$m"
printf 'ROOT_DEVICE=%s\nROOT_MOUNT=/mnt/other\n' "$o" > /work/c2.conf; ui mch "cd /work; bash $TOOL -q -c /work/c2.conf"
for ((n = 0; n < 200; n++)); do screen | grep -q "Press Enter to continue" && { keys Enter; break; }; screen | grep -q 'root@' && break; sleep 0.2; done; see 'root@' 60; sleep 1
line 'cmp /etc/hosts /etc/hostname && echo linked; [ -L /etc/resolv.conf ] || echo "real one"'; see "real one"; result "inside there is the resolv.conf of this PC" $?; line exit; ended 60 > /dev/null; clean lent
is "a link to a file of this PC did not write on it" "$(sha256sum < /etc/hostname)" "$was"
mount -o ro "$o" "$m"; is "outside, the two are what they were" "$(readlink "$m/etc/resolv.conf") $(readlink "$m/etc/hosts") $(ls "$m/etc" | grep -c mchroot)" "/run/somewhere/resolv.conf /etc/hostname 0"; umount "$m"; rmdir "$m"
fi

if want image; then
section "a system in an image, with someone else's NBD device in use"
cp /var/tmp/debian.qcow2 theirs.qcow2; cp /var/tmp/debian.qcow2 mine.qcow2
qemu-nbd -f qcow2 -c /dev/nbd0 theirs.qcow2; sleep 1; settle /dev/nbd0; mkdir -p /mnt/theirs; mount /dev/nbd0p1 /mnt/theirs; pid=$(cat /sys/block/nbd0/pid)
pvcreate -qq -ff -y "$OTH"; vgcreate -qq vgother "$OTH"; lvcreate -qq -y -L 100M -n rootish vgother
ui mch "cd /work; bash $TOOL -v /work/mine.qcow2"; inside 'root@' image; clean image
is "the device of the other is still attached" "$(cat /sys/block/nbd0/pid 2>/dev/null)" "$pid"; [ -s /mnt/theirs/etc/debian_version ]; result "and its files are still there" $?
[ -b /dev/vgother/rootish ]; result "the volume group of the other is still active" $?
umount /mnt/theirs; qemu-nbd -d /dev/nbd0 >/dev/null; sleep 1; vgchange -qq -an vgother
qemu-nbd -r -f qcow2 -c /dev/nbd8 mine.qcow2; sleep 1; settle /dev/nbd8; m=$(mktemp -d); mount -o ro /dev/nbd8p1 "$m"; is "what was written is in the image that was asked for" "$(cat "$m/root/image" 2>/dev/null)" made-by-the-test; umount "$m"; rmdir "$m"; qemu-nbd -d /dev/nbd8 >/dev/null; sleep 1
boots "the image, after" /work/mine.qcow2 bios qcow2
qemu-img convert -O vpc mine.qcow2 mine.vhd; qemu-img convert -O raw mine.qcow2 mine.img; qemu-img convert -O vmdk mine.qcow2 mine.vmdk
for f in mine.vhd mine.img mine.vmdk; do ui mch "cd /work; bash $TOOL -v /work/$f"; see "Press Enter to continue" 60 && keys Enter; see 'root@' 60; result "$f: inside" $?; line exit; ended 60 >/dev/null; clean "$f"; done; rm -f mine.vhd mine.img mine.vmdk
bash "$TOOL" -q -v /work/not-there.qcow2 </dev/null >/dev/null 2>&1; [ $? != 0 ]; result "an image that is not there: it fails" $?; clean "no image"
fi

if want crypt; then
section "a system on LVM inside LUKS, and one on btrfs"
blank "$CRY"; sgdisk -n1:0:+1800M -n2:0:0 "$CRY" >/dev/null; settle "$CRY"
echo -n secret | cryptsetup luksFormat -q --pbkdf pbkdf2 --pbkdf-force-iterations 1000 "$(part "$CRY" 1)" -; echo -n secret | cryptsetup open "$(part "$CRY" 1)" make -
pvcreate -qq -y /dev/mapper/make; vgcreate -qq vgcry /dev/mapper/make; lvcreate -qq -y -l 100%FREE -n root vgcry; mkfs.ext4 -q /dev/vgcry/root; mkfs.btrfs -qf "$(part "$CRY" 2)"
mkdir -p /mnt/a /mnt/b; mount -o ro "$(part "$DEB" 1)" /mnt/a
mount /dev/vgcry/root /mnt/b; rsync -aHAX --exclude=/usr/share/doc --exclude=/usr/lib/modules /mnt/a/ /mnt/b/; umount /mnt/b
mount "$(part "$CRY" 2)" /mnt/b; btrfs -q subvolume create /mnt/b/@; rsync -aHAX --exclude=/usr/share/doc --exclude=/usr/lib/modules /mnt/a/ /mnt/b/@/; umount /mnt/b /mnt/a
vgchange -qq -an vgcry; cryptsetup close make; settle "$CRY"
printf 'ROOT_DEVICE=%s\nROOT_MOUNT=/mnt/other\n' "$(part "$CRY" 2)" > /work/b.conf; ui mch "cd /work; bash $TOOL -q -c /work/b.conf"; inside 'root@' btrfs; clean btrfs
ui mch "cd /work; bash $TOOL"; see "A system on the disks" && pick "A system on the disks"; see "$(part "${CRY#/dev/}" 1)" 30; screen > "$SCREENS/choice-crypt.txt"; pick "$(part "${CRY#/dev/}" 1)"
see "Graphical programs" 30 && keys Enter; see "Where to mount" && keys Enter
for ((n = 0; n < 60; n++)); do s=$(screen); case $s in *"Mount the EFI"*|*"partition of its own"*) no; sleep 0.5 ;; *assword*|*assphrase*) line secret; break ;; *root@*) break ;; esac; sleep 0.3; done; sleep 2; screen > "$SCREENS/crypt.txt"
inside 'root@' crypt; clean crypt
fi
finish
