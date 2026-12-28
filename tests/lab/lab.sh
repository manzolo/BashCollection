#!/bin/bash
# The lab: the tools that touch disks, mounts and servers, tried for real in virtual machines
# that are thrown away. Nothing on this computer is written, except the cache directory.
#
#   tests/lab/lab.sh prepare          downloads the two images and builds the machine (once)
#   tests/lab/lab.sh run [SUITE...]   one machine per suite, from the same start; default: all
#   tests/lab/lab.sh shell SUITE      the machine of a suite, with its disks, and a shell in it
#
# Needs: qemu-system-x86_64 with KVM, qemu-img, cloud-localds, ssh, curl. No root.
# LAB_JOBS (3) machines at a time; LAB_DIR (~/.cache/bashcollection-lab) keeps images and logs.
# LAB_SOURCE: another checkout to test (a tool as it was, to see a test fail).
# LAB_SUITES: a directory of suites that live elsewhere, with the tool they try (its files are
#   put beside those of guest/, lib.sh is the one of here); LAB_SOURCE is then that tool's checkout.
# ONLY="mbr p2v": only those sections of a suite (the names are in its "want" lines).
set -uo pipefail

HERE=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
ROOT=$(cd "$HERE/../.." && pwd)
SOURCE=${LAB_SOURCE:-$ROOT}
DIR=${LAB_DIR:-$HOME/.cache/bashcollection-lab}
# LAB_SLOT=a: a run of its own, beside others of the same suite (each with other sections in ONLY)
RUN=$DIR/run${LAB_SLOT:+-$LAB_SLOT}
UBUNTU=https://cloud-images.ubuntu.com/resolute/current
DEBIAN=https://cloud.debian.org/images/cloud/trixie/latest
PACKAGES="tmux dialog whiptail fzf jq mc python3 pv parted gdisk kpartx bc file psmisc lsof rsync tree
    qemu-utils qemu-system-x86 ovmf partclone e2fsprogs dosfstools mtools exfatprogs ntfs-3g xfsprogs btrfs-progs
    cryptsetup lvm2 mdadm cloud-guest-utils guestfs-tools guestmount libguestfs-tools
    samba smbclient cifs-utils nfs-kernel-server nfs-common sshfs sshpass autossh openssh-server netcat-openbsd curl"

die() { echo "lab: $*" >&2; exit 1; }

# fetch FILE URL SUMS-URL TOOL NAME-IN-SUMS
fetch() {
    [ -f "$DIR/$1" ] && return
    echo "downloading $1"
    curl -fSL --progress-bar -o "$DIR/$1.part" "$2" || die "cannot download $2"
    local want
    want=$(curl -fsSL "$3" | awk -v n="$5" '{ sub(/^\*/, "", $2) } $2 == n { print $1 }')
    [ -n "$want" ] && [ "$("$4" "$DIR/$1.part" | cut -d' ' -f1)" = "$want" ] || die "$1 is not what the publisher signed for"
    mv "$DIR/$1.part" "$DIR/$1"
}

port_of() { echo $((22100 + $(cksum <<< "$1${LAB_SLOT:-}" | cut -d' ' -f1) % 800)); }

on() {    # on NAME COMMAND...: in the machine, as root
    local name=$1; shift
    ssh -q -i "$DIR/key" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=3 \
        -o ServerAliveInterval=15 -p "$(port_of "$name")" root@127.0.0.1 "$@"
}

# boot NAME DISK [QEMU ARGUMENTS...]: starts it in the background and waits for ssh
boot() {
    local name=$1 disk=$2; shift 2
    qemu-system-x86_64 -name "lab-$name" -machine q35,accel=kvm -cpu host -smp 4 -m "${LAB_MEMORY:-3072}" \
        -display none -serial "file:$RUN/$name/console.log" -pidfile "$RUN/$name/pid" -daemonize \
        -drive "file=$disk,if=none,id=sys,discard=unmap,cache=unsafe" -device virtio-blk-pci,drive=sys,bootindex=0 \
        -netdev "user,id=n,hostfwd=tcp:127.0.0.1:$(port_of "$name")-:22" -device virtio-net-pci,netdev=n \
        -object rng-random,id=r,filename=/dev/urandom -device virtio-rng-pci,rng=r "$@" || return 1
    local n
    for ((n = 0; n < 90; n++)); do on "$name" true 2>/dev/null && return 0; sleep 1; done
    echo "lab: $name does not answer: $RUN/$name/console.log" >&2
    return 1
}

# The Debian image as published is compressed: read through a machine inside a machine it gives
# 17 MiB/s. The disks of the lab stand on a copy that is not.
plain_debian() {
    [ -f "$DIR/debian-plain.qcow2" ] && return
    ( flock 9; [ -f "$DIR/debian-plain.qcow2" ] || { qemu-img convert -O qcow2 "$DIR/debian.qcow2" "$DIR/debian-plain.part" && mv "$DIR/debian-plain.part" "$DIR/debian-plain.qcow2"; } ) 9> "$DIR/.plain.lock"
}

halt() { [ -s "$RUN/$1/pid" ] && kill "$(cat "$RUN/$1/pid")" 2>/dev/null; rm -f "$RUN/$1/pid"; }

prepare() {
    mkdir -p "$DIR" "$RUN/prepare"
    fetch ubuntu.img "$UBUNTU/resolute-server-cloudimg-amd64.img" "$UBUNTU/SHA256SUMS" sha256sum resolute-server-cloudimg-amd64.img
    fetch debian.qcow2 "$DEBIAN/debian-13-nocloud-amd64.qcow2" "$DEBIAN/SHA512SUMS" sha512sum debian-13-nocloud-amd64.qcow2
    [ -f "$DIR/key" ] || ssh-keygen -q -t ed25519 -N '' -C lab -f "$DIR/key"
    [ -f "$DIR/machine.qcow2" ] && { echo "the machine is there: $DIR/machine.qcow2"; return; }

    echo "building the machine"
    cat > "$RUN/prepare/user-data" <<DATA
#cloud-config
disable_root: false
ssh_authorized_keys: ["$(cat "$DIR/key.pub")"]
users: [{name: root, ssh_authorized_keys: ["$(cat "$DIR/key.pub")"]}]
DATA
    cloud-localds "$RUN/prepare/seed.img" "$RUN/prepare/user-data"
    qemu-img convert -O qcow2 "$DIR/ubuntu.img" "$RUN/prepare/disk.qcow2" && qemu-img resize -q "$RUN/prepare/disk.qcow2" 24G
    boot prepare "$RUN/prepare/disk.qcow2" -drive "file=$RUN/prepare/seed.img,if=virtio,format=raw,readonly=on" || { halt prepare; exit 1; }
    on prepare "cloud-init status --wait >/dev/null; export DEBIAN_FRONTEND=noninteractive
        apt-get update -q && apt-get install -qy $(echo $PACKAGES) linux-image-generic
        useradd -m -s /bin/bash -G sudo lab; echo 'lab ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/lab
        systemctl disable smbd nmbd nfs-server apt-daily.timer apt-daily-upgrade.timer unattended-upgrades snapd.socket snapd 2>/dev/null
        touch /etc/cloud/cloud-init.disabled; apt-get clean; fstrim -a; sync; systemctl poweroff" > "$RUN/prepare/log" 2>&1
    local n; for ((n = 0; n < 60; n++)); do kill -0 "$(cat "$RUN/prepare/pid" 2>/dev/null)" 2>/dev/null || break; sleep 1; done
    grep -E '^E: ' "$RUN/prepare/log" && { halt prepare; die "the packages were not installed: $RUN/prepare/log"; }
    halt prepare; mv "$RUN/prepare/disk.qcow2" "$DIR/machine.qcow2"
    echo "ready"
}

# suite_of NAME: the file of a suite, here or in LAB_SUITES
suite_of() {
    local dir
    for dir in "$HERE/guest" ${LAB_SUITES:+"$LAB_SUITES"}; do [ -f "$dir/$1.sh" ] && { echo "$dir/$1.sh"; return 0; }; done
    return 1
}

# The disks of a suite: lines "NAME BUS SIZE|IMAGE" after "# disks:" in its file; BUS: scsi, nvme or usb.
# The name is the serial number: in the machine, /dev/disk/by-id tells which is which.
start() {
    local name=$1 suite disk bus what args=("-device" "virtio-scsi-pci,id=s")
    suite=$(suite_of "$name") || die "there is no suite $name"
    halt "$name"; rm -rf "${RUN:?}/$name"; mkdir -p "$RUN/$name"
    qemu-img create -q -f qcow2 -b "$DIR/machine.qcow2" -F qcow2 "$RUN/$name/disk.qcow2"
    while read -r _ disk bus what; do
        case $what in
            debian) plain_debian; qemu-img create -q -f qcow2 -b "$DIR/debian-plain.qcow2" -F qcow2 "$RUN/$name/$disk.qcow2" ;;
            *)      qemu-img create -q -f qcow2 "$RUN/$name/$disk.qcow2" "$what" ;;
        esac
        args+=(-drive "file=$RUN/$name/$disk.qcow2,if=none,id=$disk,discard=unmap,detect-zeroes=unmap,cache=unsafe")
        case $bus in
            usb)  args+=(-device "qemu-xhci,id=x$disk" -device "usb-storage,bus=x$disk.0,drive=$disk,serial=$disk,removable=on") ;;
            nvme) args+=(-device "nvme,drive=$disk,serial=$disk") ;;
            *)    args+=(-device "scsi-hd,bus=s.0,drive=$disk,serial=$disk,product=LAB-$disk") ;;
        esac
    done < <(sed -n '/^# disks:/,/^#$/{/^#   /p}' "$suite")
    boot "$name" "$RUN/$name/disk.qcow2" "${args[@]}" || return 1
    tar -C "$SOURCE" --exclude=.git --exclude=packages --exclude=dist --exclude=build -cf - . | on "$name" 'mkdir -p /src && tar -C /src -xf -'
    tar -C "$HERE" -cf - guest | on "$name" 'mkdir -p /lab && tar -C /lab -xf -'
    if [ -n "${LAB_SUITES:-}" ]; then
        tar -C "$LAB_SUITES" --exclude=lib.sh -cf - . | on "$name" 'tar -C /lab/guest -xf -'
        tar -C "$ROOT/system" -cf - manzolo-dialog | on "$name" 'tar -C /lab -xf -'
    fi
    if grep -q '^# image: debian' "$suite"; then on "$name" 'cat > /var/tmp/debian.qcow2' < "$DIR/debian.qcow2"; fi
}

run_one() {
    local name=$1 began=$SECONDS status
    if start "$name"; then
        on "$name" "cd /lab/guest && export ONLY=$(printf %q "${ONLY:-}") && { timeout ${LAB_TIMEOUT:-2400} bash $name.sh > /root/suite.log 2>&1 & }; p=\$!
            tail -n +1 -f --pid=\$p /root/suite.log; wait \$p" > "$RUN/$name/log" 2>&1    # through a file: a program left running would keep the connection open
        status=$?
        on "$name" 'tar -C /lab -cf - screens 2>/dev/null' | tar -C "$RUN/$name" -xf - 2>/dev/null
    else
        status=99
    fi
    halt "$name"; rm -f "$RUN/$name"/*.qcow2
    printf '%-20s %4s ok %3s FAIL  %4ss  %s\n' "$name" "$(grep -c '^  ok ' "$RUN/$name/log")" \
        "$(grep -c '^  FAIL' "$RUN/$name/log")" "$((SECONDS - began))" "$([ $status = 0 ] && echo passed || echo "NOT passed ($status): $RUN/$name/log")"
    return $status
}

case ${1:-} in
    prepare) prepare ;;
    run)
        shift
        [ -f "$DIR/machine.qcow2" ] || die "first: $0 prepare"
        [ $# -gt 0 ] || mapfile -t suites < <(cd "$HERE/guest" && for f in *.sh; do [ "$f" = lib.sh ] || echo "${f%.sh}"; done)
        [ $# -gt 0 ] && suites=("$@")
        failed=0 running=0
        for suite in "${suites[@]}"; do
            [ $running -ge "${LAB_JOBS:-3}" ] && { wait -n || failed=1; running=$((running - 1)); }
            run_one "$suite" & running=$((running + 1))
        done
        while [ $running -gt 0 ]; do wait -n || failed=1; running=$((running - 1)); done
        exit $failed ;;
    shell) [ -n "${2:-}" ] || die "which suite?"; start "$2" && on "$2" -t 'cd /lab/guest; exec bash'; halt "$2"; rm -f "$RUN/$2"/*.qcow2 ;;
    *) sed -n '2,/^set/{/^#/p}' "$0" | sed 's/^# \?//'; exit 2 ;;
esac
