#!/bin/bash
# manzolo-disk-clone on real disks, through its menus. A clone is good when what is in it is what
# was in the source, byte by byte or file by file, when it starts, and when the source is as before.
#
# disks:
#   DEB scsi debian
#   OUT scsi 5G
#   MIX scsi 2G
#   TWO scsi 2G
#   LIT scsi 512M
#   NVA nvme 2G
#   NVB nvme 2G
#
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
TOOL=${TOOL:-$SRC/disk/disk-cloner/manzolo-disk-clone.sh}
# shellcheck disable=SC2034  # read by disk-clone.cases
DEB=$(by DEB) OUT=$(by OUT) MIX=$(by MIX) TWO=$(by TWO) LIT=$(by LIT) NVA=$(by NVA) NVB=$(by NVB)
mkdir -p /work && cd /work || exit 1

clone() { ui clone "cd /work; bash $TOOL $*"; see "Select cloning type" 30; }
# to_disks MENU SOURCE TARGET: up to the question
to_disks() { pick "$1" && see "Select SOURCE" && pick "$2 " && see "DESTINATION" && pick "$3 "; }
leave() { see "Select cloning type" 30 && pick "Exit"; is "$1: the tool ends well" "$(ended)" 0; }
# p2p WORD MENU SOURCE TARGET NAME: a disk to disk clone, all the way
p2p() {
    clone; to_disks "$2" "$3" "$4" || return 1
    see "ontinue?" 5 >/dev/null || see "SOURCE" ; yes
    see "type exactly: $1" && line "$1"
    local n; for ((n = 0; n < 900; n++)); do screen | grep -qE 'Success|Cloning Complete|Error|not completed|still in use' && break; sleep 0.2; done
    screen > "$SCREENS/$5.txt"
}
uuid_clone() {    # NAME SOURCE TARGET
    clone; to_disks "UUID Preservation" "$2" "$3" || return 1
    see "WITH UUID" && yes; see "type exactly: CLONE" && line CLONE
    local n; for ((n = 0; n < 900; n++)); do screen | grep -qE 'Cloning Complete|Error|not completed|still in use|too small' && break; sleep 0.2; done
    screen > "$SCREENS/$1.txt"
}

# A disk with a bit of everything. The sizes are not round on purpose: a copy made of whole
# blocks of 1 or 4 MiB loses what is after the last one.
mixed_disk() {
    local d=$1 m; blank "$d"
    sgdisk -n1:2048:+100663s -t1:ef00 -c1:'EFI system' -n2:0:+307201s -t2:8300 -c2:'root of it' -n3:0:+204803s -t3:0700 -c3:windows \
        -n5:0:+655361s -t5:8300 -c5:xfs -n6:0:+409605s -t6:8300 -c6:btrfs -n7:0:+40961s -t7:8200 -c7:swap \
        -n8:0:+81921s -t8:8309 -c8:secret -n9:0:+204801s -t9:8e00 -c9:lvm -n12:0:+3073s -t12:8300 -c12:raw "$d" >/dev/null || return 1
    settle "$d"; m=$(mktemp -d)
    mkfs.vfat -F32 -n EFIPART "$(part "$d" 1)" >/dev/null; mkfs.ext4 -qL linux "$(part "$d" 2)"; mkfs.ntfs -Qq -L win "$(part "$d" 3)" >/dev/null
    mkfs.xfs -qf -L xdata "$(part "$d" 5)"; mkfs.btrfs -qf -L bdata "$(part "$d" 6)"; mkswap -L myswap "$(part "$d" 7)" >/dev/null
    echo -n secret | cryptsetup luksFormat -q --type luks2 --pbkdf pbkdf2 --pbkdf-force-iterations 1000 "$(part "$d" 8)" -
    pvcreate -qq -ff -y "$(part "$d" 9)"; vgcreate -qq "vg$2" "$(part "$d" 9)"; lvcreate -qq -y -L 60M -n data "vg$2"
    local n; for n in 1 2 3 5; do mount "$(part "$d" $n)" "$m"; if [ $n = 1 ]; then mkdir -p "$m/EFI/BOOT"; seq 1 90000 > "$m/EFI/BOOT/x.efi"; else fill "$m"; fi; umount "$m"; done
    mount "$(part "$d" 2)" "$m"; ln -s readme "$m/link"; chown 1000:44 "$m/readme"; chmod 4711 "$m/readme"; setfattr -n user.k -v v "$m/readme" 2>/dev/null; umount "$m"
    mount "$(part "$d" 6)" "$m"; btrfs -q subvolume create "$m/@"; btrfs -q subvolume create "$m/@home"; fill "$m/@"; seq 1 5000 > "$m/@home/h"; seq 1 77 > "$m/top"; umount "$m"
    mkfs.ext4 -q "/dev/vg$2/data"; mount "/dev/vg$2/data" "$m"; fill "$m"; umount "$m"; vgchange -qq -an "vg$2"
    # to the last byte of the partition
    head -c $((3073 * 512)) /dev/urandom > "$(part "$d" 12)"
    printf 'BOOT CODE OF THE MBR' | dd of="$d" conv=notrunc status=none
    rmdir "$m"; settle "$d"
}
same_partitions() {    # NAME SOURCE TARGET
    local n s t
    for n in $(sgdisk -p "$2" | awk '/^ +[0-9]/ { print $1 }'); do
        s=$(part "$2" "$n") t=$(part "$3" "$n")
        is "$1: partition $n, type, name and identifiers" "$(sgdisk -i "$n" "$3" | sort | sha1sum)" "$(sgdisk -i "$n" "$2" | sort | sha1sum)"
        is "$1: partition $n, uuid and label" "$(blkid -p -o value -s UUID -s LABEL -s TYPE "$t" | tr '\n' ' ')" "$(blkid -p -o value -s UUID -s LABEL -s TYPE "$s" | tr '\n' ' ')"
        case $(blkid -p -o value -s TYPE "$s") in
            ext4|vfat|ntfs|xfs|btrfs) is "$1: partition $n ($(blkid -p -o value -s TYPE "$s")), files" "$(contents_of "$t")" "$(contents_of "$s")" ;;
            swap) ;;
            *) is "$1: partition $n, every byte" "$(hash "$t")" "$(hash "$s")" ;;
        esac
        case $(blkid -p -o value -s TYPE "$t") in
            ext4) e2fsck -fn "$t" >/dev/null 2>&1; result "$1: partition $n, e2fsck" $? ;;
            xfs) xfs_repair -n "$t" >/dev/null 2>&1; result "$1: partition $n, xfs_repair" $? ;;
            btrfs) btrfs check --readonly "$t" >/dev/null 2>&1; result "$1: partition $n, btrfs check" $? ;;
            vfat) fsck.fat -n "$t" >/dev/null 2>&1; result "$1: partition $n, fsck.fat" $? ;;
        esac
    done
    is "$1: boot code" "$(hash "$3" 440)" "$(hash "$2" 440)"
    sgdisk -v "$3" | grep -q 'No problems found'; result "$1: the table is sound, backup included" $?
}
# image NAME IMAGE FORMAT SOURCE: an image of a disk has the partitions of the disk
# nbd_on FORMAT IMAGE / nbd_off: the image as /dev/nbd7, read only. The device is let go of all
# the way before it is taken again: one still closing answers I/O errors to who reads the next image.
nbd_off() {
    local n m
    for m in $(lsblk -nro MOUNTPOINT /dev/nbd7 2>/dev/null); do umount "$m" 2>/dev/null; done
    # an LVM in the image is activated by the system, and holds the device after the image is gone
    for m in /sys/block/nbd7/nbd7p*/holders/*/dm/name; do
        [ -r "$m" ] || continue
        echo "  --   a volume of the image was active: $(cat "$m")" >&2; dmsetup remove "$(cat "$m")" >&2
    done
    qemu-nbd -d /dev/nbd7 >/dev/null 2>&1
    for ((n = 0; n < 50; n++)); do [ -e /sys/block/nbd7/pid ] || break; sleep 0.2; done
    blockdev --flushbufs /dev/nbd7 2>/dev/null; udevadm settle
}
nbd_on() {
    local n
    modprobe nbd max_part=32; nbd_off
    qemu-nbd -r -f "$1" -c /dev/nbd7 "$2" || echo "  --   qemu-nbd could not open $2"
    for ((n = 0; n < 50; n++)); do [ "$(blockdev --getsize64 /dev/nbd7 2>/dev/null || echo 0)" -gt 0 ] && break; sleep 0.2; done
    settle /dev/nbd7
    head -c 512 /dev/nbd7 >/dev/null 2>&1 || { echo "  --   /dev/nbd7 does not read: $(dmesg | tail -n 5 | tr '\n' '|')" >&2; }
}
same_image() {
    nbd_on "$3" "$2"
    local n s t kind
    for n in $(lsblk -lnpo NAME,TYPE "$4" | awk '$2 == "part" { print $1 }'); do
        s=$n; t=/dev/nbd7p${n##*[!0-9]}; kind=$(blkid -p -o value -s TYPE "$s")
        [ -n "$(blkid -p -o value -s PTTYPE "$s")" ] && [ "$(blockdev --getsize64 "$s")" -le 1024 ] && continue    # extended
        case $kind in
            ext4|vfat|ntfs|xfs|btrfs) is "$1: $t ($kind), files" "$(contents_of "$t")" "$(contents_of "$s")" ;;
            *) is "$1: $t (${kind:-raw}), every byte" "$(hash "$t" 2>/dev/null)" "$(hash "$s")" ;;
        esac
    done
    nbd_off
}

. "$HERE/disk-clone.cases"
finish
