#!/usr/bin/env bash
# Choosing the image: what the menus offer, and that the row taken gives back the file it stands
# for, whatever its name. The functions run for real on folders made here; whiptail is replaced
# by one that writes down what it was asked and answers from a list.
set -uo pipefail
export LC_ALL=C    # the order of the names in a folder is that of the language: here, one for everybody
MODULES="${MODULES:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/vm/vm-disk-manager}"
work=$(mktemp -d) || exit 1
export VMDM_RUN_DIR="$work"    # the files of a run of the tool
trap 'rm -rf "$work"' EXIT
failed=0
check() { if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  FAIL $1: \"$2\", not \"$3\""; failed=1; fi; }

LOG_FILE="$work/log"; : > "$LOG_FILE"
log() { echo "$*" >> "$LOG_FILE"; }
# answers: one per line, in "$work/answers"; ESC is the Esc key. With no answer left, Esc: a menu
# that was not expected ends the choice, it does not hang the test.
whiptail() {
    local answer
    printf '%s\n' "--- $*" >> "$work/asked"
    # the rows as the menu has them, one per line: name<TAB>text
    case " $* " in *" --menu "*)
        while [ $# -gt 0 ] && [ "$1" != "--menu" ]; do shift; done; shift 5
        while [ $# -ge 2 ]; do printf '%s\t%s\n' "$1" "$2" >> "$work/rows"; shift 2; done ;;
    esac
    answer=$(head -n 1 "$work/answers" 2>/dev/null); sed -i 1d "$work/answers" 2>/dev/null
    [ -n "$answer" ] && [ "$answer" != ESC ] || return 1
    printf '%s' "$answer" >&2
}
shopt -s globstar
for f in "$MODULES"/**/*.sh; do source "$f"; done
LIBVIRT_IMAGES="$work/libvirt"; RECENT_FILE="$work/state/recent"; LAST_DIR_FILE="$work/state/last-dir"
# choose ANSWER...: what select_file prints with these answers; its status in "$work/status"
choose() {
    printf '%s\n' "$@" > "$work/answers"; rm -f "$work/asked" "$work/rows"
    (cd "$work/start" && select_file 3>&1; echo $? > "$work/status")
}
rows() { cut -f1 "$work/rows" 2>/dev/null | tr '\n' '|'; }
forget() { rm -rf "$work/state"; mkdir -p "$work/state"; }

mkdir -p "$work/start" "$work/libvirt" "$work/vms/sub" "$work/vms/none" "$work/state"
for f in vms/deb.qcow2 vms/win.VMDK "vms/my disk.img" vms/-odd.raw vms/sub/deb.qcow2 vms/sub/two.iso libvirt/guest.qcow2; do echo "$f" > "$work/$f"; done
echo text > "$work/vms/notes.txt"; echo text > "$work/vms/none/notes.txt"; echo raw > "$work/vms/disk-without-extension"
echo x > "$work/vms/.hidden.qcow2"

echo "the images, before the folders"
check "those of libvirt are offered at once" "$(choose guest.qcow2)" "$work/libvirt/guest.qcow2"
check "with the way to the folders" "$(rows)" "guest.qcow2|Browse...|"
check "the one taken is remembered" "$(cat "$RECENT_FILE")" "$work/libvirt/guest.qcow2"
check "and its folder" "$(cat "$LAST_DIR_FILE")" "$work/libvirt"
echo here > "$work/start/here.img"
choose ESC > /dev/null
check "the last one used first, then this folder; each once" "$(rows)" "guest.qcow2|here.img|Browse...|"
check "Esc: nothing is chosen" "$(cat "$work/status")" 1
check "Esc in the folders: back to the images, not out" "$(choose Browse... ESC here.img)" "$work/start/here.img"
forget; rm "$work/start/here.img" "$work/libvirt/guest.qcow2"
choose ESC > /dev/null
check "with no image to offer, the folders at once" "$(grep -c -- '--menu' "$work/asked") $(head -n 1 "$work/rows" | cut -f1)" "1 .."
check "and Esc there ends the choice" "$(cat "$work/status")" 1

echo "the folders"
echo "$work/vms" > "$LAST_DIR_FILE"
check "an image of the folder" "$(choose deb.qcow2)" "$work/vms/deb.qcow2"
check "the parent, the folders, the images; no other file, nothing hidden" "$(rows)" "..|none/|sub/|./-odd.raw|deb.qcow2|my disk.img|win.VMDK|All files...|Go to...|"
check "a folder says how many images it has" "$(grep -P '^sub/\t' "$work/rows" | cut -f2)" "2 images"
check "one without says nothing" "$(grep -P '^none/\t' "$work/rows" | cut -f2)" ""
check "the files left out are counted" "$(grep -P '^All files' "$work/rows" | cut -f2 | cut -d' ' -f1)" 2
forget; echo "$work/vms" > "$LAST_DIR_FILE"
check "a name with a space" "$(choose "my disk.img")" "$work/vms/my disk.img"
forget; echo "$work/vms" > "$LAST_DIR_FILE"
check "a name that begins with a dash" "$(choose "./-odd.raw")" "$work/vms/-odd.raw"
forget; echo "$work/vms" > "$LAST_DIR_FILE"
check "the same name in the folder below is another file" "$(choose sub/ deb.qcow2)" "$work/vms/sub/deb.qcow2"
forget; echo "$work/vms/sub" > "$LAST_DIR_FILE"
check "up, then an image" "$(choose .. win.VMDK)" "$work/vms/win.VMDK"
check "the menu comes back on the folder it came from" "$(grep -c -- "--default-item sub/ " "$work/asked")" 1
forget; echo "$work/vms" > "$LAST_DIR_FILE"
check "all files: one that is an image only for who knows it" "$(choose "All files..." disk-without-extension)" "$work/vms/disk-without-extension"
check "and the way back to the images only" "$(grep -c '^Only images' "$work/rows")" 1
forget; echo "$work/vms/none" > "$LAST_DIR_FILE"; choose ESC > /dev/null
check "a folder without images says so" "$(grep -c 'No disk images in this folder' "$work/asked")" 1
check "and offers its other files" "$(rows)" "..|All files...|Go to...|"

echo "go to"
forget; echo "$work/vms/none" > "$LAST_DIR_FILE"
check "a path that is typed: a file" "$(choose "Go to..." "Type a path..." "$work/vms/sub/two.iso")" "$work/vms/sub/two.iso"
forget; echo "$work/vms/none" > "$LAST_DIR_FILE"
check "a folder, then an image of it" "$(choose "Go to..." "Type a path..." "$work/vms/sub" two.iso)" "$work/vms/sub/two.iso"
forget; echo "$work/vms/none" > "$LAST_DIR_FILE"
check "a path from the folder shown" "$(choose "Go to..." "Type a path..." "../deb.qcow2")" "$work/vms/deb.qcow2"
forget; echo "$work/vms" > "$LAST_DIR_FILE"; choose "Go to..." "Type a path..." "$work/nothing" ESC > /dev/null
check "one that is not there is said, and nothing is chosen" "$(grep -c 'There is no file or folder' "$work/asked") $(cat "$work/status")" "1 1"
forget; echo "$work/vms" > "$LAST_DIR_FILE"
check "the hidden ones, when asked" "$(choose "Go to..." "Hidden..." .hidden.qcow2)" "$work/vms/.hidden.qcow2"

echo x > "$work/vms/..two-dots.img"; forget; echo "$work/vms" > "$LAST_DIR_FILE"
check "also one that begins with two dots" "$(choose "Go to..." "Hidden..." ..two-dots.img)" "$work/vms/..two-dots.img"
rm "$work/vms/..two-dots.img"

echo "another image"
current_file="$work/vms/deb.qcow2"; NBD_DEVICE=""; MOUNTED_PATHS=()
select_file() { echo "$work/vms/win.VMDK"; }
cleanup_all_state() { :; }; : > "$work/asked"
handle_change_image; check "with nothing left in use, it is the current one" "$current_file" "$work/vms/win.VMDK"
cleanup_all_state() { NBD_DEVICE=/dev/nbd3; MOUNTED_PATHS=(/mnt/held); }    # what could not be let go of
select_file() { echo "$work/vms/deb.qcow2"; }
handle_change_image; check "with the old one still in use, the old one stays" "$current_file" "$work/vms/win.VMDK"
check "and it is said, with what holds it" "$(grep -c 'stays the current image.*/mnt/held' "$work/asked")" 1
NBD_DEVICE=""; MOUNTED_PATHS=(); unset -f select_file cleanup_all_state
for f in "$MODULES"/menu/*.sh; do source "$f"; done

echo "the last images used"
forget
for n in 1 2 3 4 5 6 7 8 9 10 11 12; do echo x > "$work/vms/n$n.img"; remember_image "$work/vms/n$n.img"; done
remember_image "$work/vms/n5.img"
check "the last one first, each once, ten at most" "$(tr '\n' ' ' < "$RECENT_FILE" | sed "s|$work/vms/||g")" "n5.img n12.img n11.img n10.img n9.img n8.img n7.img n6.img n4.img n3.img "
rm "$work/vms/n12.img"; choose ESC > /dev/null
check "one that is no longer there is not offered" "$(head -n 2 "$work/rows" | cut -f1 | tr '\n' '|')" "n5.img|n11.img|"
forget; remember_image "$work/vms/sub/deb.qcow2"; remember_image "$work/vms/deb.qcow2"
check "two with the same name: the second has its path for a name, and is itself" "$(choose "$work/vms/sub/deb.qcow2")" "$work/vms/sub/deb.qcow2"
check "the first keeps its name" "$(head -n 2 "$work/rows" | cut -f1 | tr '\n' '|')" "deb.qcow2|$work/vms/sub/deb.qcow2|"
RECENT_FILE="" LAST_DIR_FILE="" remember_image "$work/vms/n3.img"; check "with nowhere to write it, nothing breaks" $? 0

echo "the names whiptail must not read as options or hide"
check "every row of every menu" "$(cut -f1 "$work/rows" | grep -cE '^-|^$')" 0
[ $failed = 0 ] && echo "all ok"; exit $failed
