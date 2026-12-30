#!/bin/bash
# usb-boot-test that really starts something: a Debian on a disk and in an image.
#
# image: debian
# disks:
#   USB usb debian
#
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
TOOL=${TOOL:-$SRC/vm/ventoy/ventoy-usb-test.sh}
USB=$(by USB); mkdir -p /work && cd /work || exit 1
cp /var/tmp/debian.qcow2 .; qemu-img convert -O raw debian.qcow2 deb.img; qemu-img convert -O vpc debian.qcow2 deb.vhd
want() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }
quit() { local s; for s in /tmp/usb-boot-test-*/monitor_*.sock; do [ -S "$s" ] && echo quit | nc -U -q1 "$s" >/dev/null 2>&1; done; }
# starts NAME ARGUMENTS...: the tool from the command line, up to the login of what it starts
starts() {
    local name=$1; shift
    ui usb "cd /work; bash $TOOL --vga none --ram 700 $*"; up "${UP:-150}"; result "$name: it starts, up to the login" $? "$(screen | grep -v '^ *$' | tail -n 2 | tr -s ' \n' ' ' | cut -c1-150)"
    quit; is "$name: it ends well when the machine is switched off" "$(ended 30)" 0
}

if want cli; then
section "from the command line"
before=$(hash "$USB")
starts "a disk, UEFI" --uefi "$USB"; starts "a disk, BIOS" --bios "$USB"; starts "a disk, by itself" "$USB"
is "the disk is as before: what the machine writes is thrown away" "$(hash "$USB")" "$before"
starts "a raw image" --bios /work/deb.img; starts "a qcow2 image" /work/debian.qcow2; starts "a VHD image" --bios /work/deb.vhd
starts "USB 2.0, machine pc" --bios --usb 2.0 --machine pc /work/deb.img; UP=400 starts "USB 1.1, with network" --bios --usb 1.1 --net /work/deb.img    # 12 Mbit/s: three minutes
h=$(sha256sum < /work/deb.img); starts "without the snapshot" --bios --no-snapshot /work/deb.img; [ "$(sha256sum < /work/deb.img)" != "$h" ]; result "without the snapshot the image is written" $?
section "what must not be done"
m=$(mktemp -d); mount "$(part "$USB" 1)" "$m"
bash "$TOOL" --vga none "$USB" < /dev/null > /tmp/o 2>&1; [ $? != 0 ] && mountpoint -q "$m"; result "a mounted disk is refused, and stays mounted" $? "$(tail -n 2 /tmp/o | tr '\n' ' ')"
starts "the same disk with --unmount" --bios --unmount "$USB"; ! mountpoint -q "$m"; result "and it was unmounted" $?; umount "$m" 2>/dev/null
sys=/dev/$(lsblk -nro PKNAME "$(findmnt -no SOURCE /)")
bash "$TOOL" --vga none --unmount "$sys" < /dev/null > /tmp/o 2>&1; [ $? != 0 ] && mountpoint -q /; result "the disk of the running system is refused" $? "$(tail -n 2 /tmp/o | tr '\n' ' ')"
bash "$TOOL" --vga none /work/nothing.img < /dev/null > /tmp/o 2>&1; [ $? != 0 ]; result "an image that is not there" $?
: > /work/empty.img; bash "$TOOL" --vga none /work/empty.img < /dev/null > /tmp/o 2>&1; [ $? != 0 ]; result "an empty image" $? "$(tail -n 1 /tmp/o)"
bash "$TOOL" --vga none --ram lots /work/deb.img < /dev/null > /tmp/o 2>&1; [ $? != 0 ]; result "memory that is not a number" $?
ui usb "cd /work; bash $TOOL --vga none --ram 700 --bios --machine nothing /work/deb.img"; s=$(ended 30); [ "$s" != 0 ] && [ "$s" != running ]; result "a machine QEMU refuses: the status says so" $? "$s"
is "no machine is left running" "$(pgrep -fc 'qemu-system.*USB Boot Test')" 0
fi

if want menu; then
section "from the menu"
before=$(hash "$USB")
main() { local n; for ((n = 0; n < ${1:-6}; n++)); do screen | grep -q "New test" && break; keys "${2:-Escape}"; sleep 0.7; done; }
ui usb "cd /work; bash $TOOL"; see "New test" 30
pick "Use current settings" && see "Select a USB device" 20; result "without a target, the current settings ask only that" $?; main
# the guided test, question after question
pick "New test" && see "Select a USB device" 20; screen > "$SCREENS/usb-select.txt"; grep -q "${USB#/dev/}" "$SCREENS/usb-select.txt"; result "the disk is among the choices" $?
pick "Custom path" && see "Enter the full path" && line "$USB"; for ((n = 0; n < 10; n++)); do screen | grep -q "How does it boot" && break; keys Enter; sleep 0.7; done
see "How does it boot" 10; result "after the target, the firmware is asked" $?; screen > "$SCREENS/usb-boot.txt"
keys Escape; see "Select a USB device" 10; result "Esc goes back to the question before" $?
pick "Custom path" && see "Enter the full path" && line "$USB"; for ((n = 0; n < 10; n++)); do screen | grep -q "How does it boot" && break; keys Enter; sleep 0.7; done
pick "BIOS ·" && see "What is on it" && pick "Linux and the rest"; see "Ready to start"; result "three questions, then the summary" $?
pick "Customize" && see "Settings" && pick "Display & mouse" && see "Video card and window" && pick "VGA:" && see "Select video mode" && pick "Headless"; see "VGA: none"; result "headless is kept" $?; pick "Back"
see "Settings" && pick "Hardware" && see "Virtual hardware" && pick "RAM:" && see "RAM in MB" && line 700; see "RAM: 700MB"; result "the memory is kept" $?
pick "RAM:" && see "RAM in MB" && line many; see "not valid"; result "memory that is not a number is refused" $?; keys Enter; see "RAM: 700MB"; result "and the one of before stays" $?; pick "RAM:" && see "RAM in MB" && keys Escape; see "RAM: 700MB"; result "Esc leaves it as it was" $?; pick "Back"
see "Settings" && pick "Back"; see "Ready to start" && screen > "$SCREENS/usb-confirm.txt"
grep -q "Mode: bios" "$SCREENS/usb-confirm.txt" && grep -q "RAM: 700MB" "$SCREENS/usb-confirm.txt" && grep -q "VGA: none" "$SCREENS/usb-confirm.txt" && grep -q "Snapshot: on" "$SCREENS/usb-confirm.txt"; result "the summary says what was chosen" $?
pick "Start the test"; up 150; result "it starts, up to the login" $?; quit; see "Press Enter to return" 20 && keys Enter
# again, without the questions; then both modes, an answer of the second question
see "Use current settings" && pick "Use current settings"; see "Ready to start" && see "Mode: bios"; result "the current settings go straight to the summary" $?
keys Escape; see "New test"; result "and Esc goes back to the menu" $?
pick "New test" && see "Select a USB device" 20 && pick "Custom path" && see "Enter the full path" && line "$USB"; for ((n = 0; n < 10; n++)); do screen | grep -q "How does it boot" && break; keys Enter; sleep 0.7; done
pick "Both ·"; see "What is on it" && see "Keep my settings" && keys Enter; see "uefi, then bios" && see "RAM: 700MB"; result "both modes, and the memory chosen by hand is kept" $?
pick "Start the test"; see "Starting UEFI mode" && keys Enter; up 150; result "dual test: the first" $?; quit
see "Press Enter for BIOS" 20 && keys Enter; see "Starting BIOS Legacy" && keys Enter; up 150; result "dual test: the second" $?; quit; see "return to the menu" 20 && keys Enter
see "New test" && pick "Tools & help" && see "Inspect the configuration" && pick "Preview QEMU command"; see "qemu-system-x86_64" 20; result "the command can be read before" $?
main
see "New test" && pick "Exit"; is "the tool ends well" "$(ended)" 0
is "the disk is as before" "$(hash "$USB")" "$before"
grep -q 'MEMORY=.*700' /root/.config/usb-boot-test/config 2>/dev/null; result "what was chosen is there the next time" $?
ui usb "cd /work; bash $TOOL"; see "uefi + bios, 700 MB" 30; result "both modes too, in the menu of the next time" $?; keys Enter; see "Ready to start"; result "and the bar is on them" $?
main; pick "Exit"; is "it ends well again" "$(ended)" 0
fi
finish
