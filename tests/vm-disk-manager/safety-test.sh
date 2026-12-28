#!/usr/bin/env bash
# What is cancelled does not start, what could not be undone is not called done, and nothing of
# an image or of a machine is handed to the other users of the computer. The functions run for
# real, with whiptail, guestmount and the rest replaced.
set -uo pipefail
MODULES="${MODULES:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/vm/vm-disk-manager}"
work=$(mktemp -d) || exit 1
export VMDM_RUN_DIR="$work"    # the files of a run of the tool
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
all_answers() { ANSWERS=(["Memory Configuration"]=4096 ["Network Configuration"]=none ["Audio Configuration"]=no ["Graphics Configuration"]=3d); }
qemu_has_3d() { return 0; }; all_answers
check "answered: the four answers" "$(get_user_preferences 2048 3>&1)" "4096|none|no|3d"
for asked in "Memory Configuration" "Network Configuration" "Audio Configuration" "Graphics Configuration"; do
    all_answers; ANSWERS[$asked]="-"
    out=$(get_user_preferences 2048 3>&1); check "Esc at \"$asked\": nothing to start with" "$? [$out]" "1 []"
done
qemu_has_3d() { return 1; }; all_answers; rm -f "$work/said"
check "a QEMU without the 3D card: the plain one" "$(get_user_preferences 2048 3>&1)" "4096|none|no|std"
check "and no question about it" "$(said 'Graphics Configuration')" no

echo "the firmware a machine starts with"
command() { [ "$2" = qemu-system-x86_64 ] || builtin command "$@"; }
started=""; detect_file_format() { echo raw; }; check_kvm_support() { echo; }
get_user_preferences() { started+="asked "; return 1; }    # as far as the questions: which mode it is, is known by then
for row in BIOS UEFI Headless Debug; do
    ANSWERS=(["Start in QEMU"]=$row); rm -f "$work/said"; : > "$LOG_FILE"
    test_vm_qemu "$work/disk.img" > /dev/null 2>&1
    case $row in BIOS) want=MBR ;; UEFI) want=UEFI ;; Headless) want=Headless ;; Debug) want=Debug ;; esac
    check "the row $row is the mode $want" "$(grep -c " $want .*preferences cancelled" "$LOG_FILE")" 1
done
check "every row tells its firmware" "$(grep -c -- '--menu .* BIOS legacy boot.* UEFI UEFI firmware.* Headless BIOS,.* Debug BIOS,.* Custom BIOS,' "$work/said")" 1
ANSWERS=(["Start in QEMU"]="-"); started=""; rm -f "$work/said"
test_vm_qemu "$work/disk.img" > /dev/null 2>&1; check "Esc: nothing is asked, nothing starts" "$? [$started]" "1 []"
check "and no box to close for it" "$(said 'cancelled')" no
unset -f command get_user_preferences
for f in "$MODULES"/qemu/*.sh; do source "$f"; done

echo "the arguments of QEMU"
check "no network is no network card, not the default one" "$(setup_network_args none)" "-nic none"
configure_headless_boot "$work/disk.img" raw "" 1024 none
check "headless: no monitor on a port of the computer" "$(printf '%s\n' "${QEMU_ARGS[@]}" | grep -ciE 'telnet|tcp:|:4444')" 0
check "headless: console and monitor on the terminal" "$(printf '%s\n' "${QEMU_ARGS[@]}" | grep -cx 'mon:stdio')" 1
# a firmware of this test: the UEFI machine is put together also where OVMF is not installed
echo code > "$work/code.fd"; echo vars > "$work/ovmf-vars.fd"
find_ovmf_firmware() { echo "$work/code.fd|$work/ovmf-vars.fd"; }
args() { printf '%s\n' "${QEMU_ARGS[@]}" | tr '\n' ' '; }
for boot in configure_mbr_boot configure_uefi_boot configure_debug_boot; do
    $boot "$work/disk.img" raw "" 2048 none no 3d
    check "$boot, 3D: the card that has OpenGL, in a window that has it" "$(args | grep -c -- '-device virtio-vga-gl -display gtk,gl=on')" 1
    check "$boot, 3D: and no second card" "$(args | grep -c -- '-vga ')" 0
    $boot "$work/disk.img" raw "" 2048 none no
    check "$boot, not asked: the plain card" "$(args | grep -c -- '-vga virtio -display gtk,show-cursor=on') $(args | grep -c 'gl')" "1 0"
done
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

echo "an image somebody has open"
for f in "$MODULES"/utils/*.sh; do source "$f"; done    # the real check_file_lock again
NBD_DEVICE=""; MOUNTED_PATHS=(); QEMU_PID=""; killed=""
kill() { case "$1" in -0) [ "$2" = "${alive:-}" ] ;; *) killed+="$* " ;; esac; }
lsof() { printf 'COMMAND PID USER\n%s' "$open_by"; }
open_by=""; rm -f "$work/said"; check_file_lock "$work/disk.img"; check "nobody: free, and nothing is asked" "$? $(said .)" "0 no"
open_by=$'qemu-nbd 4242 root\nvirt-manager 77 andrea\n'; rm -f "$work/said"
check_file_lock "$work/disk.img"; check "somebody else: not free" $? 1
check "they are named" "$(said '4242 (qemu-nbd)') $(said '77 (virt-manager)')" "yes yes"
check "no offer to terminate them" "$(said 'terminate')" no
check "and nobody is killed" "[$killed]" "[]"
NBD_DEVICE=/dev/nbd5; MOUNTED_PATHS=(/mnt/mine); _nbd_serves() { return 0; }; released=""
release_nbd_session() { released=yes; open_by=""; NBD_DEVICE=""; }
ANSWERS=(["Image in use"]="-"); rm -f "$work/said"; check_file_lock "$work/disk.img"
check "attached by this run, answer no: it stays as it is" "$? [$released] [$killed]" "1 [] []"
check "the question names what is mounted" "$(said 'attached on /dev/nbd5.*/mnt/mine')" yes
ANSWERS=(); check_file_lock "$work/disk.img"
check "answer yes: let go of in order, never killed" "$? [$released] [$killed]" "0 [yes] []"
NBD_DEVICE=""; MOUNTED_PATHS=(); QEMU_PID=900; open_by=$'qemu-system 900 root\n'; rm -f "$work/said"
check_file_lock "$work/disk.img"; check "the machine of this run: not free, and not killed" "$? [$killed]" "1 []"
check "it says to shut it down" "$(said 'machine started from this image is still running')" yes
unset -f lsof _nbd_serves release_nbd_session; for f in "$MODULES"/utils/*.sh; do source "$f"; done

echo "a machine still running when the image is left"
QEMU_PID=900; alive=900; QEMU_LEFT=false; killed=""
ANSWERS=(["The machine is still running"]="-"); settle_running_qemu; check "Esc: stay, the machine goes on" "$? $QEMU_PID [$killed]" "1 900 []"
ANSWERS=(["The machine is still running"]="Back"); settle_running_qemu; check "Back: the same" "$? $QEMU_PID [$killed]" "1 900 []"
ANSWERS=(["The machine is still running"]="Leave"); settle_running_qemu
check "Leave: go on, it is not killed and no longer of this run" "$? [$QEMU_PID] [$killed] $QEMU_LEFT" "0 [] [] true"
QEMU_PID=900; alive=900; QEMU_LEFT=false; kill() { case "$1" in -0) [ "$2" = "${alive:-}" ] ;; *) killed+="$* "; alive="" ;; esac; }
ANSWERS=(["The machine is still running"]="Stop"); settle_running_qemu
check "Stop: stopped, seen gone, then forgotten" "$? [$QEMU_PID] [$killed]" "0 [] [900 ]"
QEMU_PID=900; alive=900; killed=""; kill() { case "$1" in -0) [ "$2" = "${alive:-}" ] ;; *) killed+="$* " ;; esac; }    # one that does not die
stop_qemu; check "one that does not stop is not forgotten" "$? $QEMU_PID [$killed]" "1 900 [900 -9 900 ]"
QEMU_PID=901; alive=""; rm -f "$work/said"; settle_running_qemu; check "one that has already ended: nothing is asked" "$? [$QEMU_PID] $(said .)" "0 [] no"
unset -f kill; QEMU_PID=""

echo "the password of an encrypted partition"
cryptsetup() {
    case "$1" in
        isLuks) return 0 ;; luksDump) echo "Version: 2" ;;
        luksOpen) cat > "$work/key"; echo "$*" > "$work/key-args"; return "${open_status:-0}" ;;
    esac
}
timeout() { shift; "$@"; }; mktemp() { echo "mktemp $*" >> "$work/mktemp-calls"; command mktemp "$@"; }
ANSWERS=(["LUKS Password - Attempt 1/3"]='s3cr3t with spaces'); LUKS_MAPPED=(); : > "$work/mktemp-calls"; before=$(ls -A "$work" | sort)
out=$(open_luks /dev/nbd9p1); check "opened: the mapping" "$? ${out##*/}" "0 luks_nbd9p1_$$"
check "the password reaches cryptsetup whole, through a pipe" "$(cat "$work/key")" 's3cr3t with spaces'
check "it is not among its arguments" "$(grep -c 's3cr3t' "$work/key-args") $(grep -c -- '--key-file -$' "$work/key-args")" "0 1"
check "no temporary file is made for it" "$(wc -l < "$work/mktemp-calls")" 0
check "and none is left behind" "$(grep -rl 's3cr3t' "$work" /tmp/vm-disk-manager.* 2>/dev/null | grep -vc "^$work/key$")" 0
unset -f cryptsetup timeout mktemp

echo "the volume groups of an image"
OWN_VGS=(); pvscan() { :; }; own_volume_groups() { echo vgimage; }; vgchange() { return 5; }    # some volumes on, one failed
activate_own_volume_groups; check "one activated only in part is an error" $? 1
check "and is still ours to close" "${OWN_VGS[*]}" vgimage
vgchange() { return 0; }; activate_own_volume_groups; check "one activated whole is recorded once" "$? ${OWN_VGS[*]}" "0 vgimage"
unset -f pvscan own_volume_groups vgchange

echo "the files of a run"
check "no module writes under a name of /tmp that can be guessed" "$(grep -rnE --include='*.sh' '/tmp/[A-Za-z_.-]*\$\$|"/tmp/[a-z]' "$MODULES" | grep -vc '^\S*:[0-9]*:\s*#')" 0

echo "what is in an image is not a program or a device of this computer"
check "every mount of a partition of an image is nosuid,nodev" "$(grep -rhE --include='*.sh' '\bmount (-t [^ ]+ )?(-o [^ ]+ )?"\$(device_to_mount|target_dev|part|part_dev)"' "$MODULES" | grep -vc 'nosuid,nodev\|safe_opts')" 0
check "(and the check sees them: there are seven)" "$(grep -rhcE --include='*.sh' '\bmount (-t [^ ]+ )?(-o [^ ]+ )?"\$(device_to_mount|target_dev|part|part_dev)"' "$MODULES" | awk '{ n += $1 } END { print n }')" 7
[ $failed = 0 ] && echo "all ok"; exit $failed
