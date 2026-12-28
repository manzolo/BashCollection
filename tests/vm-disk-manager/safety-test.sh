#!/usr/bin/env bash
# What is cancelled does not start, what could not be undone is not called done, and nothing of
# an image or of a machine is handed to the other users of the computer. The functions run for
# real, with whiptail, guestmount and the rest replaced.
set -uo pipefail
MODULES="${MODULES:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/vm/vm-disk-manager}"
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT
failed=0
check() { if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  FAIL $1: \"$2\", not \"$3\""; failed=1; fi; }

LOG_FILE="$work/log"; : > "$LOG_FILE"
log() { echo "$*" >> "$LOG_FILE"; }
sleep() { :; }
# whiptail: a menu answers what ANSWERS has for its title ("-" is Esc); the rest is written down
declare -A ANSWERS=()
whiptail() {
    local title=""
    case " $* " in *" --gauge "*) cat > /dev/null; return 0 ;; esac
    echo "$*" >> "$work/said"
    while [ $# -gt 0 ]; do [ "$1" = "--title" ] && title=$2; shift; done
    title=${title:-untitled}
    [ "${ANSWERS[$title]:-}" != "-" ] || return 1
    printf '%s' "${ANSWERS[$title]:-}" >&2
}
said() { if grep -qi -- "$1" "$work/said" 2>/dev/null; then echo yes; else echo no; fi; }
shopt -s globstar
for f in "$MODULES"/**/*.sh; do source "$f"; done
HOME="$work/home"; mkdir -p "$HOME"

echo "the questions before a machine is started"
ANSWERS=(["Memory Configuration"]=4096 ["Network Configuration"]=none ["Audio Configuration"]=no)
check "answered: the three answers" "$(get_user_preferences 2048 3>&1)" "4096|none|no"
for asked in "Memory Configuration" "Network Configuration" "Audio Configuration"; do
    ANSWERS=(["Memory Configuration"]=4096 ["Network Configuration"]=none ["Audio Configuration"]=no); ANSWERS[$asked]="-"
    out=$(get_user_preferences 2048 3>&1); check "Esc at \"$asked\": nothing to start with" "$? [$out]" "1 []"
done

echo "the arguments of QEMU"
check "no network is no network card, not the default one" "$(setup_network_args none)" "-nic none"
configure_headless_boot "$work/disk.img" raw "" 1024 none
check "headless: no monitor on a port of the computer" "$(printf '%s\n' "${QEMU_ARGS[@]}" | grep -ciE 'telnet|tcp:|:4444')" 0
check "headless: console and monitor on the terminal" "$(printf '%s\n' "${QEMU_ARGS[@]}" | grep -cx 'mon:stdio')" 1
find_ovmf_firmware() { return 1; }; rm -f "$work/said"; QEMU_ARGS=()
configure_uefi_boot "$work/disk.img" raw "" 2048 none no; check "UEFI without its firmware: an error" $? 1
check "that says what to install" "$(said 'OVMF firmware not found')" yes
check "and no machine to start" "${#QEMU_ARGS[@]}" 0

echo "the UEFI settings of an image"
mkdir -p "$work/a" "$work/b"; : > "$work/a/disk.qcow2"; : > "$work/b/disk.qcow2"; echo template > "$work/vars.fd"
one=$(nvram_file_of "$work/a/disk.qcow2"); two=$(nvram_file_of "$work/b/disk.qcow2")
check "two images with one name in two folders: two files" "$([ "$one" != "$two" ] && echo two)" two
check "the same image, the same file" "$(nvram_file_of "$work/a/../a/disk.qcow2")" "$one"
check "created from the template" "$(get_persistent_nvram "$work/a/disk.qcow2" "$work/vars.fd") $(cat "$one")" "$one template"
reset_nvram "$work/b/disk.qcow2" 2>/dev/null; check "forgetting those of the other does not touch these" "$(cat "$one" 2>/dev/null)" template
reset_nvram "$work/a/disk.qcow2"; check "forgetting these does" "$([ -e "$one" ] || echo gone)" gone
echo old > "$HOME/.local/share/vm-disk-manager/nvram/disk.qcow2.nvram.fd"
check "those kept under the name alone are found again" "$(cat "$(nvram_file_of "$work/a/disk.qcow2")")" old
check "by one image only" "$([ -e "$(nvram_file_of "$work/b/disk.qcow2")" ] || echo none)" none

echo "guestmount"
check_file_lock() { return 0; }; who() { :; }; su() { return 0; }; df() { echo "fs 1G"; }
mkdir() { :; }; rmdir() { echo "rmdir $*" >> "$work/calls"; }
guestmount() { return 0; }; guestunmount() { return 1; }; fusermount() { return 1; }
mountpoint() { return 0; }    # still mounted, whatever was tried
MOUNTED_PATHS=(); rm -f "$work/said"; : > "$work/calls"
mount_with_guestmount "$work/disk.img"; check "an unmount that failed is an error" $? 1
check "it is not called completed" "$(said 'Unmounting completed')" no
check "it is said, with what to do" "$(said 'still mounted.*Clean NBD')" yes
check "the mount stays among those of this run" "${MOUNTED_PATHS[*]}" "/mnt/vm_guest_$$"
check "and its folder is not removed" "$(grep -c rmdir "$work/calls")" 0
guestunmount() { return 0; }; mountpoint() { return 1; }; MOUNTED_PATHS=(/mnt/other); rm -f "$work/said"
mount_with_guestmount "$work/disk.img"; check "one that worked is done" "$? $(said 'Unmounting completed')" "0 yes"
check "only its own mount is forgotten" "${MOUNTED_PATHS[*]}" "/mnt/other"
unset -f mkdir rmdir mountpoint df su who

echo "an ext filesystem that is larger and not sound"
e2fsck() { case " $* " in *" -n "*) return 4 ;; *) return 0 ;; esac; }; resize2fs() { return 0; }
rm -f "$work/said"; resize_ext_filesystem /dev/none; check "is an error" $? 1
check "that says to repair it first" "$(said 'found errors.*e2fsck -f')" yes
check "and is not called a success" "$(said 'resized successfully')" no

echo "what is in an image is not a program or a device of this computer"
check "every mount of a partition of an image is nosuid,nodev" "$(grep -rhE --include='*.sh' '\bmount (-t [^ ]+ )?(-o [^ ]+ )?"\$(device_to_mount|target_dev|part|part_dev)"' "$MODULES" | grep -vc 'nosuid,nodev\|safe_opts')" 0
check "(and the check sees them: there are seven)" "$(grep -rhcE --include='*.sh' '\bmount (-t [^ ]+ )?(-o [^ ]+ )?"\$(device_to_mount|target_dev|part|part_dev)"' "$MODULES" | awk '{ n += $1 } END { print n }')" 7
[ $failed = 0 ] && echo "all ok"; exit $failed
