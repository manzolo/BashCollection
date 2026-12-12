#!/usr/bin/env bash
# Put the recording VM back to the starting state of a clip (run before EVERY take:
# a rehearsal dirties the state too).
#
# Usage: TOUR_VM=user@ip docs/video/prepare.sh CLIP
#   CLIP  01-vm-create-disk | ...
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
*)  echo "unknown clip: $clip" >&2; exit 2 ;;
esac
echo "ready: $clip"
