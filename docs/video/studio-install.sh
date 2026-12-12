#!/usr/bin/env bash
# Install BashCollection and the demo assets in the recording VM (rerunnable).
#
# Usage: TOUR_VM=user@ip docs/video/studio-install.sh
#   (in the author's setup: eval "$(mbot studio env)" after `mbot studio up`
#    and `mbot studio sudo on`)
#
# Copies this checkout to ~/lab/BashCollection in the VM, installs the
# dependencies of the filmed tools, runs the collection's own installer and
# fetches a small Debian cloud image used by the VM clips. Nothing here is
# needed to use the tools: it only sets the stage for docs/video/clips/.
set -euo pipefail
: "${TOUR_VM:?set TOUR_VM=user@ip}"
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)

rsync -a --delete --exclude .git --exclude packages "$repo/" "$TOUR_VM:lab/BashCollection/"

ssh "$TOUR_VM" 'bash -s' <<'REMOTE'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y -qq qemu-utils qemu-system-x86 ovmf whiptail dialog gdisk parted \
    cryptsetup fzf mc sshfs jq partclone rsync pv dosfstools ntfs-3g btrfs-progs xfsprogs \
    lvm2 docker.io wget libguestfs-tools tmux fonts-noto-color-emoji fonts-symbola autossh xfce4-terminal \
    qemu-system-arm unzip xz-utils >/dev/null

# The on-screen user: tools print the invoking user and its home in their dialogs, so the clips
# with menus run as `demo` (passwordless sudo inside this disposable recording VM only)
id demo >/dev/null 2>&1 || sudo useradd -m -s /bin/bash demo
echo "demo ALL=(ALL) NOPASSWD:ALL" | sudo tee /etc/sudoers.d/demo-video >/dev/null
sudo chmod 440 /etc/sudoers.d/demo-video
cd ~/lab/BashCollection
sudo ./manage_scripts.sh install >/tmp/bashcollection-install.log 2>&1 || { tail -20 /tmp/bashcollection-install.log; exit 1; }
mkdir -p ~/lab/assets
img=~/lab/assets/debian-12.qcow2
if [ ! -s "$img" ]; then
    wget -q -O "$img.part" https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-genericcloud-amd64.qcow2
    mv "$img.part" "$img"
fi
qemu-img info "$img" | sed -n 1,4p
for c in vm-create-disk vm-disk-manager manzolo-chroot ssh-manager luks-manager manzolo-disk-clone pi-emulate; do
    command -v "$c" >/dev/null && echo "ok $c" || echo "MISSING $c"
done
REMOTE
