#!/usr/bin/env bash
# Put the recording VM back to the starting state of a clip (run before EVERY take:
# a rehearsal dirties the state too).
#
# Usage: TOUR_VM=user@ip docs/video/prepare.sh CLIP
#   CLIP  01-vm-create-disk | 02-vm-disk-manager | 03-manzolo-chroot | 04-ssh-manager | 05-luks-manager | ...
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
02-vm-disk-manager|03-manzolo-chroot|08-vm-disk-manager-tour)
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
04-ssh-manager)
    here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
    ssh "$TOUR_VM" 'bash -s up' < "$here/stage/ssh-servers.sh" >/dev/null     # web-01, db-01, backup
    ssh "$TOUR_VM" 'bash -s' <<'REMOTE'
set -e
sudo pkill -u demo -x dialog || true
sudo pkill -u demo -x mc || true
for m in /tmp/sshfs-*; do [ -d "$m" ] && { sudo fusermount -u "$m" 2>/dev/null || true; }; done
sed -e "s|^export BROWSER=.*||" \
    -e "s|^PROMPT_COMMAND=.*|PROMPT_COMMAND='date +%s.%N \| sudo -n -u $USER tee /tmp/demo-prompt >/dev/null'|" \
    ~/lab/video/demo.bashrc | sudo tee /home/demo/demo.bashrc >/dev/null
sudo chown demo:demo /home/demo/demo.bashrc
sudo -u demo mkdir -p /home/demo/lab/demo /home/demo/.config/manzolo/ssh-manager
sudo -u demo rm -rf /home/demo/.config/manzolo/ssh-manager/*
sudo -u demo tee /home/demo/.config/manzolo/ssh-manager/config.json >/dev/null <<'JSON'
{
  "servers": [
    { "name": "web-01", "host": "web-01.lab", "user": "admin", "port": 22, "description": "Web server" },
    { "name": "db-01", "host": "db-01.lab", "user": "admin", "port": 22, "description": "Database" },
    { "name": "backup", "host": "backup.lab", "user": "admin", "port": 22, "description": "Backup storage" }
  ]
}
JSON
sudo chmod 600 /home/demo/.config/manzolo/ssh-manager/config.json
sudo sh -c 'rm -rf /home/demo/lab/demo/*'
REMOTE
    ;;
05-luks-manager)
    ssh "$TOUR_VM" 'bash -s' <<'REMOTE'
set -e
sudo pkill -f '[l]uks-manager' || true
sudo pkill -x whiptail || true
mount | awk '$3 ~ "^/home/demo/luks_mounts/" {print $3}' | while read -r m; do sudo umount "$m" || sudo umount -l "$m"; done
for m in /dev/mapper/luks_*; do [ -e "$m" ] && sudo cryptsetup close "$(basename "$m")"; done
sudo losetup -a | grep '(/home/demo/' | cut -d: -f1 | while read -r l; do sudo losetup -d "$l"; done
sudo rm -f /home/demo/vault.luks
sudo sh -c 'rm -rf /home/demo/lab/demo/* /home/demo/.luksman /home/demo/luks_mounts'
sed -e "s|^export BROWSER=.*||" \
    -e "s|^PROMPT_COMMAND=.*|PROMPT_COMMAND='date +%s.%N \| sudo -n -u $USER tee /tmp/demo-prompt >/dev/null'|" \
    ~/lab/video/demo.bashrc | sudo tee /home/demo/demo.bashrc >/dev/null
sudo chown demo:demo /home/demo/demo.bashrc
sudo -u demo mkdir -p /home/demo/lab/demo
echo 'Quarterly numbers - draft' | sudo -u demo tee /home/demo/lab/demo/report.txt >/dev/null
REMOTE
    ;;
06-manzolo-disk-clone)
    # Two 1 GiB disks that live in RAM (scsi_debug): /dev/sda with an EFI and a data partition,
    # /dev/sdb empty. Nothing is attached to the VM and nothing survives the module's removal.
    ssh "$TOUR_VM" 'bash -s' <<'REMOTE'
set -e
sudo pkill -f '[m]anzolo-disk-clone' || true
sudo pkill -x dialog || true
mount | awk '$1 ~ "^/dev/sd[ab]" {print $3}' | while read -r m; do sudo umount "$m"; done
sudo modprobe -r scsi_debug 2>/dev/null || true
sudo modprobe scsi_debug add_host=2 per_host_store=1 dev_size_mb=1024
sleep 2; sudo udevadm settle
[ "$(lsblk -dno MODEL /dev/sda | tr -d ' ')" = scsi_debug ] && [ "$(lsblk -dno MODEL /dev/sdb | tr -d ' ')" = scsi_debug ]
sudo parted -s /dev/sda mklabel gpt mkpart EFI fat32 1MiB 101MiB set 1 esp on mkpart data ext4 101MiB 100%
sudo udevadm settle
sudo mkfs.vfat -n EFI /dev/sda1 >/dev/null
sudo mkfs.ext4 -q -L data /dev/sda2
sudo mkdir -p /mnt/stage && sudo mount /dev/sda2 /mnt/stage
sudo mkdir -p /mnt/stage/projects
sudo sh -c 'head -c 60M /dev/urandom > /mnt/stage/projects/archive.bin; echo "Quarterly numbers - draft" > /mnt/stage/projects/report.txt'
sudo umount /mnt/stage
sed -e "s|^export BROWSER=.*||" \
    -e "s|^PROMPT_COMMAND=.*|PROMPT_COMMAND='date +%s.%N \| sudo -n -u $USER tee /tmp/demo-prompt >/dev/null'|" \
    ~/lab/video/demo.bashrc | sudo tee /home/demo/demo.bashrc >/dev/null
sudo chown demo:demo /home/demo/demo.bashrc
sudo sh -c 'rm -rf /home/demo/lab/demo/*'; sudo -u demo mkdir -p /home/demo/lab/demo
REMOTE
    ;;
07-pi-emulate)
    # The base image and its kernel stay between takes (a 400 MB download, done once from the
    # tool's own catalogue URLs); instances and their disks are removed.
    ssh "$TOUR_VM" 'bash -s' <<'REMOTE'
set -e
sudo pkill -x qemu-system-arm || true
sudo pkill -f '[p]i-emulate' || true
sudo pkill -x dialog || true
W=/home/demo/.qemu-rpi-manager
sudo -u demo mkdir -p $W/images $W/kernels $W/configs
if ! sudo test -s $W/images/buster_2020_lite.img; then
    sudo -u demo sh -c "cd $W/images && wget -q http://downloads.raspberrypi.org/raspbian_lite/images/raspbian_lite-2020-02-14/2020-02-13-raspbian-buster-lite.zip -O b.zip && unzip -q -o b.zip && mv 2020-02-13-raspbian-buster-lite.img buster_2020_lite.img && rm b.zip"
fi
sudo test -s $W/kernels/kernel-qemu-5.4.51-buster || sudo -u demo wget -q -O $W/kernels/kernel-qemu-5.4.51-buster https://github.com/dhruvvyas90/qemu-rpi-kernel/raw/master/kernel-qemu-5.4.51-buster
sudo find $W/images -type f ! -name buster_2020_lite.img -delete
sudo test -f $W/configs/instances.db && sudo sed -i '/^[0-9]/d' $W/configs/instances.db
sudo rm -rf $W/snapshots/* $W/logs/*
DISPLAY=:0 xhost +SI:localuser:demo >/dev/null
sed -e "s|^export BROWSER=.*||" \
    -e "s|^PROMPT_COMMAND=.*|PROMPT_COMMAND='date +%s.%N \| sudo -n -u $USER tee /tmp/demo-prompt >/dev/null'|" \
    ~/lab/video/demo.bashrc | sudo tee /home/demo/demo.bashrc >/dev/null
sudo chown demo:demo /home/demo/demo.bashrc
sudo sh -c 'rm -rf /home/demo/lab/demo/*'; sudo -u demo mkdir -p /home/demo/lab/demo
REMOTE
    ;;
09-install)
    # Nothing installed, no checkout in demo's home. The clip types the real clone command:
    # git is told to take that URL from a copy of THIS checkout, so the take shows the
    # commits about to be pushed and not what is on GitHub today.
    here="$(cd "$(dirname "$0")/../.." && pwd)"
    rsync -a --delete --exclude packages --exclude docs/video/out "$here/" "$TOUR_VM:lab/BashCollection/"
    ssh "$TOUR_VM" 'bash -s' <<'REMOTE'
set -e
cd ~/lab/BashCollection
test -z "$(git status --porcelain --untracked-files=no)" || { echo "the checkout has uncommitted changes: the clone would not show them" >&2; exit 1; }
sudo ./manage_scripts.sh uninstall >/dev/null
sudo rm -rf /home/demo/BashCollection /srv/bashcollection.git ~/lab/bc.git
git clone -q --bare . ~/lab/bc.git
sudo mv ~/lab/bc.git /srv/bashcollection.git && sudo chown -R demo:demo /srv/bashcollection.git
sudo -iu demo git config --global url./srv/bashcollection.git.insteadOf https://github.com/manzolo/BashCollection.git
sudo -iu demo git config --global advice.detachedHead false
REMOTE
    ;;
*)  echo "unknown clip: $clip" >&2; exit 2 ;;
esac
if [ "$clip" = 08-vm-disk-manager-tour ]; then
    # the tour shows GParted Live being downloaded: no ISO left from the previous take.
    # And a fresh UEFI NVRAM: the one kept from an older copy of the image does not find the disk
    ssh "$TOUR_VM" "sudo pkill -f '^qemu-system-x86_64' ; sudo sh -c 'rm -f /root/.cache/manzolo_vm_disk_manager/gparted/*.iso /root/.local/share/vm-disk-manager/nvram/*.fd'; true"
fi
echo "ready: $clip"
