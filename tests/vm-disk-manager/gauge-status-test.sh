#!/usr/bin/env bash
# What a progress bar shows can fail: the user must be told, not "success".
# The functions run for real, with whiptail, qemu, apt... replaced; the bar
# always ends well, as the real one does.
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
whiptail() {
    case " $* " in
        *" --gauge "*) cat > /dev/null; return 0 ;;
        *" --yesno "*) return 0 ;;
        *" --menu "*) echo 1 >&2; return 0 ;;
        *) echo "$*" >> "$work/said"; return 0 ;;
    esac
}
said() { if grep -qi "$1" "$work/said" 2>/dev/null; then echo yes; else echo no; fi; rm -f "$work/said"; }
shopt -s globstar
for f in "$MODULES"/**/*.sh; do source "$f"; done

echo "backup"
echo data > "$work/disk.img"
cp() { echo "cp: No space left" >&2; : > "$3$2"; return 1; }
handle_backup "$work/disk.img"; check "a copy that failed stops the resize" $? 1
check "and it is said" "$(said 'error creating backup')" yes
unset -f cp
handle_backup "$work/disk.img"; check "a good copy goes on" $? 0
check "the copy is there" "$(cat "$work"/disk.img.backup.*)" data

echo "a name with a space and a comma"
configure_mbr_boot "/images/My VM, old.qcow2" qcow2 "" 512 none no
check "is one argument, with the comma written twice" "$(printf '%s\n' "${QEMU_ARGS[@]}" | grep -c '^file=/images/My VM,, old.qcow2,format=qcow2,')" 1

echo "QEMU"
detect_file_format() { echo raw; }; check_kvm_support() { echo; }; check_file_lock() { return 0; }
get_user_preferences() { echo "512|user|no"; }; configure_mbr_boot() { QEMU_ARGS=(-m 512); }
qemu-system-x86_64() { echo "gtk initialization failed" >&2; return 1; }
qemu_window_env() { QEMU_ENV=(); }
real_sleep() { command sleep "$1"; }; sleep() { real_sleep 0.2; }
name=$(grep -oE '^[a-z_]+\(\)' "$MODULES/qemu/qemu.sh" | tail -n 1); name=${name%()}
$name "$work/disk.img" > /dev/null 2>&1; check "one that died is an error" $? 1
check "with its reason" "$(said 'gtk initialization failed')" yes
qemu-system-x86_64() { command sleep 3; }
$name "$work/disk.img" > /dev/null 2>&1; check "one that runs is not" $? 0
check "and it is said" "$(said 'started successfully')" yes

echo "the window under sudo"
source "$MODULES/qemu/display.sh"
id() { echo "$fake_uid"; }
mkdir -p "$work/run/1000"; RUN_USER_DIR="$work/run"
python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$work/run/1000/wayland-1"
fake_uid=0 SUDO_UID=1000; qemu_window_env
check "the Wayland session of the user" "${QEMU_ENV[*]}" "env XDG_RUNTIME_DIR=$work/run/1000 WAYLAND_DISPLAY=wayland-1 GDK_BACKEND=wayland"
fake_uid=1000; qemu_window_env; check "nothing for who is not root" "${QEMU_ENV[*]:-}" ""

echo "no other gauge is asked how the work went"
check "\$? after a gauge" "$(grep -rA3 --include='*.sh' -- '--gauge ' "$MODULES" | grep -cE 'if \[ \$\? |=\$\?')" 0
[ $failed = 0 ] && echo "all ok"; exit $failed
