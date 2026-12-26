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
: > "$TMP/data/DumpStack.log.tmp"; : > "$TMP/data/pagefile.sys"; : > "$TMP/boot/vmlinuz-6.9.1"; : > "$TMP/boot/vmlinuz-6.12.3"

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

ask() { printf '%s\n' "$@" > "$TMP/answers"; echo 0 > "$TMP/count"; }
look() { cp "$TMP/menu$1" "$TMP/menu"; }    # the menu the next checks are about
ask

run() { # CODE: with the functions of mchroot; ui_menu writes its menu and answers $ANSWER
    TMP="$TMP" MODULES="$MODULES" bash -c '
        set -euo pipefail
        QUIET_MODE=false DEBUG_MODE=false; ACTIVATED_VGS=()
        debug() { :; }; error() { echo "error: $*" >&2; }
        source "$MODULES/screen.sh"; source "$MODULES/inspect.sh"; source "$MODULES/device.sh"
        lsblk() { cat "$TMP/lsblk"; }
        eval "real_$(declare -f look_inside)"
        look_inside() { if [ "$3" = / ]; then real_look_inside "$1" "$2" "$TMP/here"; else real_look_inside "$@"; fi; }
        # one file for each menu shown: menu1, menu2...
        ui_menu() {
            n=$(($(cat "$TMP/count") + 1)); echo $n > "$TMP/count"
            printf "default=%s\n" "$3" > "$TMP/menu$n"; shift 3
            while [ $# -gt 0 ]; do printf "%s|%s|%s\n" "$1" "$2" "$3" | tr "\t" " "; shift 3; done >> "$TMP/menu$n"
            sed -n 1p "$TMP/answers"; sed -i 1d "$TMP/answers"
        }
        '"$1" 2>"$TMP/err"
}

echo "the systems"
ask all /dev/sda3
got=$(run 'select_device Root false')
same "every partition is one entry further" "$got" /dev/sda3
look 1
has "a system by its name and that of the PC, and where it is" '^/dev/sda3\|Debian GNU/Linux 13 \(trixie\) "old-server" +sda3, 200G\|'
has "the details in the line at the bottom" '\|/dev/sda3, ext4, "MY ROOT", .*used, .*on Samsung SSD 850, 232\.9G, SATA$'
has "a system in a btrfs subvolume" '^/dev/sdb3\|Fedora Linux 43 '
has "an encrypted one" '^/dev/sdb5\|Encrypted \(LUKS\)'
has "LVM" '^/dev/sdb7\|LVM volumes'
hasnt "nothing else: no Windows, data, boot files, nor the system in use" 'sdb2|sdb4|sda1|sda2|nvme|md0'
has "the first one is proposed" '^default=/dev/sda3$'

echo "every partition"
look 2
has "the disk has its name, and is not an answer" '^\|Samsung SSD 850, 232\.9G, SATA\|'
has "an external one says so" '^\|Maker Box, 1T, USB\|'
has "Windows" '^/dev/sdb2\| +sdb2 +500G +Windows\|'
has "an EFI partition, with what starts from it" '^/dev/sda1\|.*EFI boot files: debian\|'
has "a /boot, with its newest kernel" '^/dev/sda2\|.*/boot, kernel 6\.12\.3\|'
has "data, by its folders" '^/dev/sdb4\|.*  Foto, Musica\|'
hasnt "not by the files of the system" 'DumpStack|pagefile'
has "one that is open, by what is in it" '^/dev/opened\|.*SECRET: Foto, Musica\|'
hasnt "and not a second time as encrypted" '^/dev/sdb6'
same "a RAID is there once" "$(grep -c '^/dev/md0' "$TMP/menu")" 1
has "the system in use" '^/dev/nvme0n1p1\|.*This PC, running now: '
hasnt "no swap, reserved partition, zram, snap" 'sda4|sdb1\||zram|loop0'

echo "what the fstab says"
same "its /boot" "$(run 'fstab_partition /dev/sda3 boot')" /dev/sda2
same "its EFI partition" "$(run 'fstab_partition /dev/sda3 efi')" /dev/sda1
same "nothing for a system with no /boot" "$(run 'fstab_partition /dev/sdb3 boot || echo none')" none
ask None
same "skip" "$(run 'select_device EFI true /dev/sda1 || echo skipped')" skipped
look 1
has "the EFI partition of the system is proposed" '^default=/dev/sda1$'
hasnt "and nothing that is not one" 'sda2|sda3|sdb'

echo "a closed disk before the systems"
sed 's#^\(NAME="sda1".*\)FSTYPE="vfat"#\1FSTYPE="LVM2_member"#' "$TMP/lsblk" > "$TMP/lsblk2"; mv "$TMP/lsblk2" "$TMP/lsblk"
ask /dev/sda1; run 'select_device Root false' > /dev/null; look 1
has "it is the first of the list" '^/dev/sda1\|LVM'
has "but the system is proposed" '^default=/dev/sda3$'

echo "no system on the disks"
sed -i -E '/sda1|sda3|sdb3|sdb5|sdb7/d' "$TMP/lsblk"
ask /dev/sdb4
same "every partition at once" "$(run 'select_device Root false')" /dev/sdb4

echo "the keys"
if command -v tmux >/dev/null; then
    cat > "$TMP/keys.sh" <<'END'
source "$MODULES/menu.sh"
ui_menu Disks help "" "" "Disk 1" "" a1 "first" "" a2 "second" "" "" "" "" "" "Disk 2" "" b1 "third" "" > "$TMP/answer" || echo left > "$TMP/answer"
END
    keys() { # KEYS...: what the menu answers to them
        rm -f "$TMP/answer"
        tmux -L "mch$$" -f /dev/null new-session -d -x 90 -y 30 "TMP='$TMP' MODULES='$MODULES' bash '$TMP/keys.sh'"
        sleep 0.6
        local key
        for key in "$@"; do tmux -L "mch$$" send-keys "$key"; sleep 0.2; done
        sleep 0.4
        tmux -L "mch$$" kill-server 2>/dev/null || true
        cat "$TMP/answer" 2>/dev/null || echo nothing
    }
    same "Enter: the first that is not a title" "$(keys Enter)" a1
    same "down goes past a title" "$(keys Down Down Enter)" b1
    same "and up" "$(keys End Up Enter)" a2
    same "it stops at the ends" "$(keys Up Up Down Enter)" a2
    same "Home, End" "$(keys End Home Enter)" a1
    same "Esc" "$(keys Escape)" left
else
    echo "  tmux is not here: not tried"
fi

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
