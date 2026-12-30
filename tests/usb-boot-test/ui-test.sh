#!/usr/bin/env bash
# Configuration and TUI actions without root, a display or a real target.
set -euo pipefail
TEST_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
WORK=$(mktemp -d) || exit 1
[ -d "$WORK" ] || exit 1
trap 'rm -rf "$WORK"' EXIT
export TMPDIR="$WORK" XDG_CONFIG_HOME="$WORK/config"
unset SUDO_USER
# shellcheck source=../../vm/ventoy/ventoy-usb-test.sh
source "$TEST_DIR/../../vm/ventoy/ventoy-usb-test.sh"
mkdir -p "$RUN_DIR"
# A firmware of its own: without one the wizard asks one question more
DEFAULT_BIOS="$WORK/OVMF.fd"; : > "$DEFAULT_BIOS"
fail() { echo "ASSERTION FAILED: $*" >&2; exit 1; }
log_info() { :; }
log_warn() { :; }

echo "→ profiles preserve target, boot mode and protection"
echo image > "$WORK/target.img"
DISK="$WORK/target.img" BIOS_MODE=bios SNAPSHOT=true NETWORK=true SOUND=true
apply_hardware_profile windows
[[ "$MEMORY/$VGA_MODE/$MOUSE_MODE/$DISPLAY_SCALE" == 8192/std/tablet/fit ]] || fail 'Windows defaults'
[[ "$DISK/$BIOS_MODE/$SNAPSHOT/$NETWORK/$SOUND" == "$WORK/target.img/bios/true/true/true" ]] || fail 'profile changed target or protection'
SNAPSHOT=false
apply_hardware_profile generic
[[ "$MEMORY/$VGA_MODE/$SNAPSHOT" == 2048/virtio/false ]] || fail 'Generic defaults or explicit write choice'

echo "→ new settings round-trip and legacy configuration compatibility"
MOUSE_MODE=relative DISPLAY_SCALE=native FULLSCREEN=true DUAL_TEST=true
save_config
reset_to_defaults
load_config
[[ "$MOUSE_MODE/$DISPLAY_SCALE/$FULLSCREEN/$DUAL_TEST" == relative/native/true/true ]] || fail 'settings round-trip'
printf 'MEMORY="4096"\nVGA_MODE="std"\n' > "$CONFIG_FILE"
reset_to_defaults
load_config
[[ "$MEMORY/$MOUSE_MODE/$DISPLAY_SCALE/$FULLSCREEN" == 4096/tablet/fit/false ]] || fail 'legacy config defaults'
printf 'MOUSE_MODE="broken"\nDISPLAY_SCALE="broken"\nFULLSCREEN="broken"\n' > "$CONFIG_FILE"
load_config
[[ "$MOUSE_MODE/$DISPLAY_SCALE/$FULLSCREEN" == tablet/fit/false ]] || fail 'invalid config accepted'

echo "→ cancelling profile and display dialogs preserves settings"
whiptail() { return 1; }
MEMORY=4096 MOUSE_MODE=relative DISPLAY_SCALE=native
profile_menu
display_menu
[[ "$MEMORY/$MOUSE_MODE/$DISPLAY_SCALE" == 4096/relative/native ]] || fail 'cancel changed settings'

echo "→ command preview matches TUI CPU topology without changing state"
DISK="$WORK/target.img" BIOS_MODE=bios THREADS=2 SOCKETS=2
SNAPSHOT=true FULLSCREEN=true
whiptail() {
    while [[ $# -gt 0 ]]; do
        if [[ "$1" == --textbox ]]; then
            cp "$2" "$WORK/preview.txt"
            return 0
        fi
        shift
    done
    return 1
}
preview_command
grep -qF 'cores=4,threads=2,sockets=2' "$WORK/preview.txt" || fail 'preview CPU topology'
grep -qF 'snapshot=on' "$WORK/preview.txt" || fail 'preview snapshot'
grep -qF 'zoom-to-fit=off,full-screen=on' "$WORK/preview.txt" || fail 'preview display'
[[ "$DISK/$BIOS_MODE/$THREADS/$SOCKETS" == "$WORK/target.img/bios/2/2" ]] || fail 'preview changed state'
DUAL_TEST=true
preview_command
[[ "$(grep -c '^qemu-system' "$WORK/preview.txt")" == 2 ]] || fail 'the preview of the dual test must have both commands'
DUAL_TEST=false
[[ -z "$(find "$RUN_DIR" -name 'preview.*' -print -quit)" ]] || fail 'preview temporary file leaked'

echo "→ under sudo the window goes to the Wayland of the user, also without OpenGL"
mkdir -p "$WORK/run/1234"
python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$WORK/run/1234/wayland-1"
# shellcheck disable=SC2034  # read by use_user_wayland
wayland_of() { ( unset WAYLAND_DISPLAY GDK_BACKEND; id() { echo "$FAKE_UID"; }; FAKE_UID=$1 VGA_MODE=$2 SUDO_UID=$3 RUN_USER_DIR="$WORK/run"; use_user_wayland; echo "${WAYLAND_DISPLAY:-none}/${GDK_BACKEND:-none}" ); }
[[ "$(wayland_of 0 virtio 1234)" == wayland-1/wayland ]] || fail 'virtio under sudo does not use the Wayland socket of the user'
[[ "$(wayland_of 0 virtio-gl 1234)" == wayland-1/wayland ]] || fail 'virtio-gl under sudo'
[[ "$(wayland_of 0 none 1234)" == none/none ]] || fail 'headless needs no window'
[[ "$(wayland_of 0 virtio 999)" == none/none ]] || fail 'no socket, no Wayland'
[[ "$(wayland_of 1000 virtio 1234)" == none/none ]] || fail 'who is not root keeps its own desktop'

# --- The guided test -------------------------------------------------------
# whiptail answers from a list, one line for each question: a tag, DEFAULT (the
# entry the menu opens on), ESC. Messages are closed without using an answer.
# Every question is written in $CALLS: title|entry it opens on|text, sizes and entries.
ANSWERS="$WORK/answers" CALLS="$WORK/calls" STARTED="$WORK/started"
answers() { printf '%s\n' "$@" > "$ANSWERS"; : > "$CALLS"; : > "$STARTED"; }
whiptail() {
    local title="" default="" answer
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --title) title="$2"; shift ;;
            --default-item) default="$2"; shift ;;
            --msgbox|--textbox) return 0 ;;
            --menu|--yesno|--inputbox) shift; break ;;
        esac
        shift
    done
    printf '%s|%s|%s\n' "$title" "$default" "$*" >> "$CALLS"
    answer=$(head -n 1 "$ANSWERS")
    sed -i 1d "$ANSWERS"
    case "$answer" in
        "")      echo "NO ANSWER LEFT for: $title" >> "$CALLS"; return 1 ;;
        ESC|NO)  return 1 ;;
        YES)     return 0 ;;
        DEFAULT) echo "$default" >&2 ;;
        *)       echo "$answer" >&2 ;;
    esac
}
titles() { cut -d'|' -f1 "$CALLS" | tr '\n' ' '; }
start_single_test() { echo "single $BIOS_MODE $MEMORY" >> "$STARTED"; }
start_dual_test() { echo "dual $BIOS_MODE $MEMORY" >> "$STARTED"; }
truncate -s 64M "$WORK/gpt.img" "$WORK/mbr.img"
printf 'label: gpt\nsize=32M, type=uefi\ntype=linux\n' | sfdisk -q "$WORK/gpt.img"
printf 'label: dos\ntype=83\n' | sfdisk -q "$WORK/mbr.img"
detect_usb_devices() { printf '%s\n' "$WORK/gpt.img" "a GPT image" "$WORK/mbr.img" "an MBR image" CUSTOM "Custom path..."; }
# In this shell, not in $(...): what the wizard changes must be seen afterwards.
wizard() { WIZARD_RC=0; wizard_run "$@" || WIZARD_RC=$?; }
T1='1/3 · What do you want to test?' T2='2/3 · How does it boot?' T3='3/3 · What is on it?'

echo "→ wizard: Enter all the way takes the mode from the target and starts"
reset_to_defaults; BIOS_MODE=bios
answers "$WORK/gpt.img" DEFAULT DEFAULT DEFAULT
wizard; [[ "$WIZARD_RC" == 0 ]] || fail 'wizard did not say it started'
[[ "$(titles)" == "$T1 $T2 $T3 Ready to start " ]] || fail "wizard questions: $(titles)"
[[ "$(cat "$STARTED")" == 'single uefi 2048' ]] || fail "GPT with an ESP must start in UEFI: $(cat "$STARTED")"
grep -qF 'EFI System Partition found' "$CALLS" || fail 'the reason of the suggested mode is not shown'
reset_to_defaults
answers "$WORK/mbr.img" DEFAULT DEFAULT DEFAULT
wizard
[[ "$(cat "$STARTED")" == 'single bios 2048' ]] || fail "MBR without an ESP must start in BIOS: $(cat "$STARTED")"

echo "→ wizard: the target of the last test is the one the list opens on"
answers ESC
wizard
[[ "$(cat "$CALLS")" == "$T1|$WORK/mbr.img|"* ]] || fail "list did not open on the last target: $(cut -d'|' -f1,2 "$CALLS")"

echo "→ wizard: Esc goes one question back, and on the first one leaves"
reset_to_defaults; BIOS_MODE=bios MEMORY=700
answers "$WORK/gpt.img" uefi ESC ESC ESC
wizard; [[ "$WIZARD_RC" == 1 ]] || fail 'wizard left but said it started'
[[ "$(titles)" == "$T1 $T2 $T3 $T2 $T1 " ]] || fail "Esc path: $(titles)"
[[ ! -s "$STARTED" ]] || fail 'a test started after Esc'
[[ "$MEMORY" == 700 ]] || fail 'Esc on the profile changed the hardware'
answers "$WORK/gpt.img" DEFAULT DEFAULT back ESC ESC ESC
wizard
[[ "$(titles)" == "$T1 $T2 $T3 Ready to start $T3 $T2 $T1 " ]] || fail "Back from the summary: $(titles)"
[[ ! -s "$STARTED" ]] || fail 'a test started after Back'

echo "→ wizard: both modes is an answer; the saved mode is not changed"
reset_to_defaults; BIOS_MODE=bios
answers "$WORK/gpt.img" both generic start
wizard
[[ "$(cat "$STARTED")" == 'dual bios 2048' && "$DUAL_TEST" == true ]] || fail "dual test: $(cat "$STARTED") / $DUAL_TEST"
grep -qF 'Mode: uefi, then bios' "$CALLS" || fail 'the summary does not say both modes'
answers start
wizard current; [[ "$WIZARD_RC" == 0 && "$(cat "$STARTED")" == 'dual bios 2048' ]] || fail 'current settings did not start the same dual test'
[[ "$(titles)" == 'Ready to start ' ]] || fail "current settings asked more than the summary: $(titles)"
answers bios
bios_menu
[[ "$DUAL_TEST" == false ]] || fail 'a single mode chosen in Settings left the dual test on'

echo "→ wizard: profiles, and hardware changed by hand is kept unless asked"
reset_to_defaults
[[ "$(current_profile)" == generic ]] || fail 'defaults are the generic profile'
apply_hardware_profile windows
[[ "$(current_profile)" == windows ]] || fail 'windows profile not recognised'
MEMORY=700 VGA_MODE=none
[[ "$(current_profile)" == custom ]] || fail 'changed hardware is custom'
[[ "$MEMORY/$VGA_MODE" == 700/none ]] || fail 'current_profile changed the settings'
answers "$WORK/gpt.img" DEFAULT DEFAULT start
wizard
[[ "$(cat "$STARTED")" == 'single uefi 700' && "$VGA_MODE" == none ]] || fail "custom hardware not kept: $(cat "$STARTED")"
grep -qF 'Keep my settings' "$CALLS" || fail 'no entry to keep the settings'
answers "$WORK/gpt.img" DEFAULT windows start
wizard
[[ "$(cat "$STARTED")" == 'single uefi 8192' ]] || fail "Windows profile not applied: $(cat "$STARTED")"
answers "$WORK/gpt.img" DEFAULT DEFAULT ESC ESC ESC ESC
wizard
grep -F "$T3" "$CALLS" | grep -qF 'Keep my settings' && fail 'Keep my settings offered when the hardware is a profile'

echo "→ wizard: Customize opens only what was not asked, then the summary again"
answers "$WORK/gpt.img" DEFAULT DEFAULT customize back start
wizard; [[ "$WIZARD_RC" == 0 ]] || fail 'customize then start'
[[ "$(titles)" == "$T1 $T2 $T3 Ready to start 🔧 Settings Ready to start " ]] || fail "customize path: $(titles)"
grep -F '🔧 Settings|' "$CALLS" | grep -qF 'Hardware' || fail 'Customize without hardware'
grep -F '🔧 Settings|' "$CALLS" | grep -qE 'Target & media|Boot & firmware|Saved configuration' && fail 'Customize asks again target, boot mode or configuration'
answers back
settings_menu
grep -qF 'Target & media' "$CALLS" && grep -qF 'Boot & firmware' "$CALLS" && grep -qF 'Saved configuration' "$CALLS" || fail 'Settings from the main menu must have everything'

echo "→ wizard: a path that is not there is asked again, not started"
reset_to_defaults
answers CUSTOM "$WORK/nothing.img" ESC
wizard; [[ "$WIZARD_RC" == 1 ]] || fail 'missing path'
[[ "$(titles)" == "$T1 Custom Path $T1 " ]] || fail "missing path: $(titles)"
[[ -z "$DISK" && ! -s "$STARTED" ]] || fail 'missing path kept or started'
! grep -q 'NO ANSWER LEFT' "$CALLS" || fail 'a question more than expected'

echo "→ current settings: Esc leaves, Customize has everything"
T0='What do you want to test?'
reset_to_defaults; DISK="$WORK/gpt.img" BIOS_MODE=bios MEMORY=700
answers ESC
wizard current; [[ "$WIZARD_RC" == 1 && "$(titles)" == 'Ready to start ' && ! -s "$STARTED" ]] || fail "Esc from the summary: $(titles)"
answers customize boot both back start
wizard current
[[ "$(titles)" == 'Ready to start 🔧 Settings Boot and Firmware 🔧 Settings Ready to start ' ]] || fail "customize the current settings: $(titles)"
[[ "$(cat "$STARTED")" == 'dual bios 700' ]] || fail "both modes from Settings: $(cat "$STARTED")"

echo "→ current settings: the target is asked only when it is missing"
reset_to_defaults; BIOS_MODE=bios MEMORY=700
answers "$WORK/gpt.img" start
wizard current
[[ "$(titles)" == "$T0 Ready to start " && "$(cat "$STARTED")" == 'single bios 700' ]] || fail "no target: $(titles) / $(cat "$STARTED")"
answers ESC
DISK="$WORK/unplugged.img"
wizard current; [[ "$WIZARD_RC" == 1 && "$(titles)" == "$T0 " && ! -s "$STARTED" ]] || fail "unplugged target: $(titles)"
# pulled out while the summary is on the screen
cp "$WORK/gpt.img" "$WORK/pulled.img"; DISK="$WORK/pulled.img"
wizard_summary() { rm -f "$WORK/pulled.img"; return 0; }
answers ESC
wizard current; [[ "$WIZARD_RC" == 1 && ! -s "$STARTED" ]] || fail 'started a target that was pulled out'
# shellcheck source=../../vm/ventoy/usb-boot-test/wizard.sh
source "$TEST_DIR/../../vm/ventoy/usb-boot-test/wizard.sh"

echo "→ the summary warns when the guest writes to the target"
# shellcheck disable=SC2034  # MEDIA is read by test_summary
DISK="$WORK/gpt.img" MEDIA=disk SNAPSHOT=false
[[ "$(test_summary)" == *'THE GUEST WRITES TO THE TARGET'* ]] || fail 'no warning with the snapshot off'
SNAPSHOT=true
[[ "$(test_summary)" != *'THE GUEST WRITES'* ]] || fail 'warning with the snapshot on'
answers YES; toggle_snapshot; [[ "$SNAPSHOT" == false ]] || fail 'snapshot not switched off'
answers NO;  toggle_snapshot; [[ "$SNAPSHOT" == true && ! -s "$CALLS" ]] || fail 'switching the snapshot on must not ask'
answers NO;  toggle_snapshot; [[ "$SNAPSHOT" == true ]] || fail 'No switched the snapshot off'

echo "→ main menu: the second entry is always there, and selected when it can start"
clear() { :; }
menu() { ( main_menu ) >/dev/null; }
reset_to_defaults
answers 0; menu
grep -qF '|1|' "$CALLS" && grep -qF 'Use current settings · choose a target' "$CALLS" || fail "menu without a target: $(cat "$CALLS")"
DISK="$WORK/gpt.img" DUAL_TEST=true
answers DEFAULT start 0; menu
head -n 1 "$CALLS" | grep -qF '|2|' && grep -qF 'Use current settings · gpt.img, uefi + bios, 2048 MB' "$CALLS" || fail "menu with a target: $(cat "$CALLS")"
[[ "$(cat "$STARTED")" == 'dual uefi 2048' ]] || fail "Enter twice must start: $(cat "$STARTED")"
reset_to_defaults

echo "→ dashboard sizes follow terminal dimensions"
tput() { [[ "$1" == lines ]] && echo 24 || echo 80; }
ui_dimensions
[[ "$UI_HEIGHT/$UI_WIDTH/$UI_LIST_HEIGHT" == 22/76/11 ]] || fail '80x24 dashboard'
tput() { [[ "$1" == lines ]] && echo 50 || echo 160; }
ui_dimensions
[[ "$UI_HEIGHT/$UI_WIDTH/$UI_LIST_HEIGHT" == 28/100/11 ]] || fail 'large dashboard'
echo "usb-boot-test configuration/TUI test: PASS"
