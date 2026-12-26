#!/bin/bash
# The menu of mchroot says what is on each partition, and what a system has in its fstab is
# proposed. The real functions are used, on a made-up lsblk and with folders as file systems
# ("mounted" there): no root, no disk.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MODULES="${MODULES:-$ROOT/vm/chroot/manzolo-chroot}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
has() { if grep -qE -- "$2" "$TMP/menu"; then echo "  ok   $1"; else echo "  FAIL $1: no /$2/"; fail=1; fi; }
hasnt() { if grep -qE -- "$2" "$TMP/menu"; then echo "  FAIL $1"; fail=1; else echo "  ok   $1"; fi; }
same() { if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  FAIL $1: \"$2\", not \"$3\""; fail=1; fi; }

mkdir -p "$TMP"/debian/{etc,usr/lib} "$TMP"/fedora/root/{etc,usr/lib} "$TMP"/win/Windows/System32 "$TMP"/esp/EFI/{BOOT,debian} \
    "$TMP"/boot "$TMP"/data/{Foto,Musica} "$TMP"/here/{etc,usr/lib}
printf 'PRETTY_NAME="Debian GNU/Linux 13 (trixie)"\n' > "$TMP/debian/usr/lib/os-release"
ln -s ../usr/lib/os-release "$TMP/debian/etc/os-release"
echo old-server > "$TMP/debian/etc/hostname"
printf '# a comment /boot\nUUID=r1 / ext4 defaults 0 1\nUUID=b1 /boot ext4 defaults 0 2\nPARTUUID=pe1 /boot/efi vfat umask=0077 0 1\n' > "$TMP/debian/etc/fstab"
printf "PRETTY_NAME='Fedora Linux 43'\n" > "$TMP/fedora/root/usr/lib/os-release"; ln -s ../usr/lib/os-release "$TMP/fedora/root/etc/os-release"
printf 'PRETTY_NAME="Ubuntu 26.04"\n' > "$TMP/here/usr/lib/os-release"; ln -s /usr/lib/os-release "$TMP/here/etc/os-release"
: > "$TMP/boot/vmlinuz-6.9.1"; : > "$TMP/boot/vmlinuz-6.12.3"

part() { # name parent type size fstype label parttype mountpoint uuid partuuid
    printf 'NAME="%s" PATH="/dev/%s" PKNAME="%s" TYPE="%s" SIZE="%s" FSTYPE="%s" LABEL="%s" PARTLABEL="" PARTTYPENAME="%s" MOUNTPOINT="%s" TRAN="%s" VENDOR="%s" MODEL="%s" UUID="%s" PARTUUID="%s"\n' \
        "$1" "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "${11:-}" "${12:-}" "${13:-}" "$9" "${10}"
}
{
    part sda "" disk 232.9G "" "" "" "" "" "" sata "ATA     " "Samsung SSD 850"
    part sda1 sda part 512M vfat EFI "EFI System" "$TMP/esp" e1 pe1
    part sda2 sda part 1G ext4 "" "Linux filesystem" "$TMP/boot" b1 pb1
    part sda3 sda part 200G ext4 "MY ROOT" "Linux filesystem" "$TMP/debian" r1 pr1
    part sda4 sda part 8G swap "" "Linux swap" "" s1 ps1
    part sdb "" disk 1T "" "" "" "" "" "" usb "Maker   " "Box"
    part sdb1 sdb part 16M "" "" "Microsoft reserved" "" "" pm1
    part sdb2 sdb part 500G ntfs "" "Microsoft basic data" "$TMP/win" w1 pw1
    part sdb3 sdb part 100G btrfs "" "Linux filesystem" "$TMP/fedora" f1 pf1
    part sdb4 sdb part 100G ntfs "" "Microsoft basic data" "$TMP/data" d1 pd1
    part sdb5 sdb part 50G crypto_LUKS "" "Linux filesystem" "" l1 pl1
    part sdb6 sdb part 50G crypto_LUKS "" "Linux filesystem" "" l2 pl2
    part opened sdb6 crypt 50G ext4 SECRET "" "$TMP/data" o1 ""
    part sdb7 sdb part 50G LVM2_member "" "Linux LVM" "" v1 pv1
    part sdc "" disk 1T linux_raid_member "" "" "" m1 "" sata "" One
    part md0 sdc raid1 1T ext4 "" "" "$TMP/data" m2 ""
    part sdd "" disk 1T linux_raid_member "" "" "" m1 "" sata "" Two
    part md0 sdd raid1 1T ext4 "" "" "$TMP/data" m2 ""
    part nvme0n1 "" disk 1T "" "" "" "" "" "" nvme "" Fast
    part nvme0n1p1 nvme0n1 part 1T ext4 "" "Linux filesystem" "/" h1 ph1
    part zram0 "" disk 8G swap "" "" "" "" ""
    part loop0 "" loop 60M squashfs "" "" /snap/x "" ""
} > "$TMP/lsblk"

run() { # CODE: with the functions of mchroot; "dialog" writes its menu and answers $ANSWER
    TMP="$TMP" MODULES="$MODULES" bash -c '
        set -euo pipefail
        QUIET_MODE=false DEBUG_MODE=false; ACTIVATED_VGS=()
        debug() { :; }; error() { echo "error: $*" >&2; }
        source "$MODULES/inspect.sh"; source "$MODULES/device.sh"
        lsblk() { cat "$TMP/lsblk"; }
        eval "real_$(declare -f look_inside)"
        look_inside() { if [ "$3" = / ]; then real_look_inside "$1" "$2" "$TMP/here"; else real_look_inside "$@"; fi; }
        dialog() {
            case " $* " in *" --menu "*) ;; *) return 0 ;; esac
            { printf "default=%s\n" "$4"; shift 10; while [ $# -gt 0 ]; do printf "%s|%s\n" "$1" "$2"; shift 3; done; } > "$TMP/menu"
            sed -n 1p "$TMP/answers" >&2; sed -i 1d "$TMP/answers"
        }
        '"$1" 2>"$TMP/err"
}

echo "root"
printf '[sda]\n/dev/sda3\n' > "$TMP/answers"
got=$(run 'select_device Root false')
same "the name of a disk is not an answer, a partition is" "$got" /dev/sda3
has "the disk has its name" '^\[sda\]\|--- Samsung SSD 850, 232\.9G, SATA ---$'
has "an external one says so" '^\[sdb\]\|--- Maker Box, 1T, USB ---$'
has "a system: its name, the PC, the label" '^/dev/sda3\|\* +200G ext4 +Debian GNU/Linux 13 \(trixie\) "old-server".* \[MY ROOT\]'
has "a system in a btrfs subvolume" '^/dev/sdb3\|\* +100G btrfs Fedora Linux 43'
has "Windows" '^/dev/sdb2\|  +500G ntfs +Windows, '
has "an EFI partition, with what starts from it" '^/dev/sda1\|.*boot files \(EFI\): debian \[EFI\]'
has "a /boot, with its newest kernel" '^/dev/sda2\|.*kernel 6\.12\.3'
has "data, by the first names" '^/dev/sdb4\|.*Foto, Musica'
has "an encrypted one" '^/dev/sdb5\|.*encrypted \(LUKS\)'
has "one that is open, by what is in it" '^/dev/opened\|.*Foto, Musica.*\[SECRET\]'
hasnt "and not a second time as encrypted" '^/dev/sdb6'
has "LVM" '^/dev/sdb7\|.*LVM volumes, not active'
same "a RAID is there once" "$(grep -c '^/dev/md0' "$TMP/menu")" 1
has "the system in use" '^/dev/nvme0n1p1\|  .*THIS PC, running now'
hasnt "no swap, reserved partition, zram, snap" 'sda4|sdb1\||zram|loop0'
has "the first Linux that is not this one is proposed" '^default=\[sda\]$'
echo /dev/sda3 > "$TMP/answers"; run 'select_device Root false' > /dev/null
has "(before any answer)" '^default=/dev/sda3$'

echo "what the fstab says"
same "its /boot" "$(run 'fstab_partition /dev/sda3 boot')" /dev/sda2
same "its EFI partition" "$(run 'fstab_partition /dev/sda3 efi')" /dev/sda1
same "nothing for a system with no /boot" "$(run 'fstab_partition /dev/sdb3 boot || echo none')" none
echo None > "$TMP/answers"
same "skip" "$(run 'select_device EFI true /dev/sda1 || echo skipped')" skipped
hasnt "only FAT for the EFI partition" 'ext4|ntfs|btrfs'
has "and the one of the system is proposed" '^default=/dev/sda1$'

echo "commands run as root"
cat > "$TMP/id.sh" <<'S'
sed 's/\$EUID -eq 0/0 -eq 0/' "$MODULES/sudo.sh" > "$TMP/sudo.sh"
debug() { :; }; source "$TMP/sudo.sh"
fs=$(run_with_privileges echo crypto_LUKS); run_with_privileges false && bad=1
echo "$fs${bad:-}"
S
export TMP MODULES
same "their answer comes back" "$(bash "$TMP/id.sh")" crypto_LUKS
[ $fail = 0 ] && echo "all ok"
exit $fail
