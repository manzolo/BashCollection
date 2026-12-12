#!/usr/bin/env bash
# Put the recording VM back to the starting state of a clip (run before EVERY take:
# a rehearsal dirties the state too).
#
# Usage: TOUR_VM=user@ip docs/video/prepare.sh CLIP
#   CLIP  01-vm-create-disk | 02-vm-disk-manager | 03-manzolo-chroot | ...
set -euo pipefail
: "${TOUR_VM:?set TOUR_VM=user@ip}"
clip=${1:?clip name}

# The terminal of every clip: large font, no menu bar, no tab bar, no scrollbar
# (the VM's desktop is not in English, the clips are)
ssh "$TOUR_VM" 'pkill -x qterminal; mkdir -p ~/.config/qterminal.org && cat > ~/.config/qterminal.org/qterminal.ini' <<'INI'
[General]
fontFamily=DejaVu Sans Mono
fontSize=17
MenuVisible=false
HideTabBarWithOneTab=true
ScrollbarPosition=0
AskOnExit=false
ConfirmMultilinePaste=false
TrimPastedTrailingNewlines=false
INI

case "$clip" in
01-vm-create-disk)
    ssh "$TOUR_VM" 'bash -s' <<'REMOTE'
set -e
for d in /dev/nbd[0-9]; do sudo qemu-nbd --disconnect "$d" >/dev/null 2>&1 || true; done
mkdir -p ~/lab/demo && cd ~/lab/demo
sudo rm -rf ./* 
cat > demo.conf <<CONF
DISK_NAME="demo.qcow2"
DISK_SIZE="4G"
DISK_FORMAT="qcow2"
PARTITION_TABLE="gpt"
PREALLOCATION="off"
PARTITIONS=(
    "512M:fat32"
    "2G:ext4"
    "remaining:xfs"
)
CONF
REMOTE
    ;;
02-vm-disk-manager|03-manzolo-chroot)
    # The menus run as the VM's `demo` user (created by studio-install.sh): the tool prints the
    # invoking user and the home path in its dialogs.
    ssh "$TOUR_VM" 'bash -s' <<'REMOTE'
set -e
sudo pkill -f '[v]m-disk-manager' || true
sudo pkill -x whiptail || true
sudo pkill -f '[q]emu-system-x86_64' || true
sudo pkill -f '[m]anzolo-chroot' || true
sudo umount -R /mnt/chroot 2>/dev/null || true
for m in /mnt/vm_guest_*; do [ -d "$m" ] && { sudo guestunmount "$m" 2>/dev/null || sudo umount -l "$m" 2>/dev/null || true; }; done
for d in /dev/nbd[0-9]; do sudo qemu-nbd --disconnect "$d" >/dev/null 2>&1 || true; done
DISPLAY=:0 xhost +SI:localuser:root +SI:localuser:demo >/dev/null   # the QEMU window of the boot test
sudo rm -f /tmp/vm_disk_manager_last_dir          # the file browser remembers the last folder
sudo rm -rf /home/demo/lab/demo && sudo mkdir -p /home/demo/lab/demo
sudo cp ~/lab/assets/debian-12.qcow2 /home/demo/lab/demo/debian.qcow2
# the prompt stamp that the recorder waits for belongs to the recording user, and /tmp is sticky
# (fs.protected_regular): demo writes it through sudo
sed -e "s|^export BROWSER=.*||" \
    -e "s|^PROMPT_COMMAND=.*|PROMPT_COMMAND='date +%s.%N \| sudo -n -u $USER tee /tmp/demo-prompt >/dev/null'|" \
    ~/lab/video/demo.bashrc | sudo tee /home/demo/demo.bashrc >/dev/null
sudo chown -R demo:demo /home/demo/lab /home/demo/demo.bashrc
REMOTE
    ;;
*)  echo "unknown clip: $clip" >&2; exit 2 ;;
esac
echo "ready: $clip"
