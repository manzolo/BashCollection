#!/bin/bash
# ubuntu-usb-installer: a step that fails must end the installation, and nothing is written to the
# mount point unless the partition just made is what sits there. Every command that would touch a
# disk is a fake that records its call (no root, no real device); "sudo" never runs a real command.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${USB_INSTALLER:-$ROOT/disk/ubuntu-usb-installer/ubuntu-usb-installer.sh}"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
fail=0
DEV=/dev/fakeusb

mkdir -p "$TMP/bin"
# A fake records "name args" in $S/log and fails when a line of $S/fail is found in that text
cat > "$TMP/bin/_fake" <<'F'
#!/bin/bash
name=$(basename "$0"); call="$name $*"
echo "$call" >> "$S/log"
while IFS= read -r pattern; do
    [ -n "$pattern" ] && [[ "$call" == *"$pattern"* ]] && exit 1
done < "$S/fail"
case "$name" in
    sgdisk) # the kernel sees the new partition, unless the scenario hides it ("all" or its number)
            if [[ "$1" == --new=* ]]; then
                n=${1#--new=}; n=${n%%:*}; hidden=$(cat "$S/hidden-partitions" 2>/dev/null)
                [ "$hidden" = all ] || [ "$hidden" = "$n" ] || echo "${*: -1}$n" >> "$S/parts"
            fi ;;
    mount)  [ -e "$S/mount-lies" ] || echo "${*: -1} ${*: -2:1}" >> "$S/mounts" ;;
    umount) grep -v "^${*: -1} " "$S/mounts" > "$S/mounts.new" 2>/dev/null; mv "$S/mounts.new" "$S/mounts" ;;
esac
exit 0
F
for c in sgdisk partprobe mkfs.fat mkfs.ext4 mount umount debootstrap chroot; do ln -s _fake "$TMP/bin/$c"; done
cat > "$TMP/bin/sudo" <<'F'
#!/bin/bash
# Runs a fake when there is one; anything else (mkdir, cp, rm...) is recorded and not run
if [ -x "$FAKES/$1" ]; then exec "$FAKES/$1" "${@:2}"; fi
echo "sudo-other $*" >> "$S/log"
F
cat > "$TMP/bin/lsblk" <<'F'
#!/bin/bash
case "$*" in
    *MOUNTPOINT*) cat "$S/in-use" 2>/dev/null ;;
    *NAME*)       echo "${@: -1}"; cat "$S/parts" 2>/dev/null ;;
esac
F
cat > "$TMP/bin/findmnt" <<'F'
#!/bin/bash
target="${@: -1}"
awk -v t="$target" '$1 == t { print $2; found = 1 } END { exit !found }' "$S/mounts"
F
printf '#!/bin/bash\n' > "$TMP/bin/sleep"
chmod +x "$TMP/bin/"*

run() {  # scenario name -> exit status; the calls are in $S/log
    S="$TMP/$1"; export S FAKES="$TMP/bin"
    PATH="$TMP/bin:$PATH" bash -c '
        source "$1"
        # these two write their scripts to /tmp: out of this test
        configure_system() { echo "configure_system" >> "$S/log"; }
        install_desktop() { :; }
        DEVICE=$2; EFI_PARTITION=${2}1; ROOT_PARTITION=${2}2
        DISTRO=ubuntu; RELEASE=noble; USERNAME=tester; USER_PASSWORD=x
        trap cleanup EXIT
        install_to_device' _ "$SCRIPT" "$DEV" > "$S/out" 2>&1
}
scenario() { S="$TMP/$1"; mkdir -p "$S"; : > "$S/log"; : > "$S/fail"; : > "$S/mounts"; }
called() { grep -q -- "^$1" "$S/log"; }  # a call is named by how its line begins (a regex)

# name, what goes wrong, calls that must be there, calls that must not
check() {
    local name="$1" status="$2" must="$3" must_not="$4" rc=0 c problems=""
    run "$name" || rc=$?
    if [ "$status" = stop ] && [ $rc -eq 0 ]; then problems+=" [went on: exit 0]"; fi
    if [ "$status" = ok ] && [ $rc -ne 0 ]; then problems+=" [exit $rc]"; fi
    while IFS= read -r c; do [ -z "$c" ] || called "$c" || problems+=" [missing: $c]"; done <<< "${must//|/$'\n'}"
    while IFS= read -r c; do [ -z "$c" ] || ! called "$c" || problems+=" [ran: $c]"; done <<< "${must_not//|/$'\n'}"
    if [ -z "$problems" ]; then echo "  ok   $name"; else echo "  FAIL $name:$problems"; sed 's/^/         /' "$S/log"; fail=1; fi
}
AFTER_TABLE="mkfs.fat|mkfs.ext4|mount $DEV|debootstrap|chroot"

scenario all-good
check all-good ok "sgdisk --zap-all $DEV|mkfs.fat|mkfs.ext4 -F -L USB_ROOT ${DEV}2|mount ${DEV}2 /mnt/usb-install|debootstrap|configure_system|chroot /mnt/usb-install chpasswd|umount /mnt/usb-install$" ""

scenario still-mounted; echo "/media/someone/data" > "$S/in-use"
check still-mounted stop "" "sgdisk|$AFTER_TABLE"

scenario zap-fails; echo "sgdisk --zap-all" > "$S/fail"
check zap-fails stop "sgdisk --zap-all" "sgdisk --new|$AFTER_TABLE"

scenario efi-partition-fails; echo "sgdisk --new=1" > "$S/fail"
check efi-partition-fails stop "" "sgdisk --new=2|$AFTER_TABLE"

scenario root-partition-fails; echo "sgdisk --new=2" > "$S/fail"
check root-partition-fails stop "" "partprobe|$AFTER_TABLE"

scenario partprobe-fails; echo "partprobe" > "$S/fail"
check partprobe-fails stop "" "$AFTER_TABLE"

scenario partitions-do-not-appear; echo all > "$S/hidden-partitions"
check partitions-do-not-appear stop "partprobe" "$AFTER_TABLE"

scenario efi-partition-does-not-appear; echo 1 > "$S/hidden-partitions"
check efi-partition-does-not-appear stop "partprobe" "$AFTER_TABLE"

scenario root-partition-does-not-appear; echo 2 > "$S/hidden-partitions"
check root-partition-does-not-appear stop "partprobe" "$AFTER_TABLE"

scenario mkfs-fat-fails; echo "mkfs.fat" > "$S/fail"
check mkfs-fat-fails stop "" "mkfs.ext4|mount $DEV|debootstrap|chroot"

scenario mkfs-ext4-fails; echo "mkfs.ext4" > "$S/fail"
check mkfs-ext4-fails stop "" "mount $DEV|debootstrap|chroot"

scenario mount-root-fails; echo "mount ${DEV}2" > "$S/fail"
check mount-root-fails stop "" "debootstrap|chroot|mount ${DEV}1"

# mount says yes and nothing is there: debootstrap would fill the disk of this computer
scenario mount-root-lies; : > "$S/mount-lies"
check mount-root-lies stop "mount ${DEV}2" "debootstrap|chroot"

# someone else's filesystem is on the mount point: not ours to write to, nor to unmount
scenario mount-point-taken; echo "/mnt/usb-install /dev/other9" > "$S/mounts"
check mount-point-taken stop "" "mount $DEV|debootstrap|chroot|umount /mnt/usb-install$"
grep -q '^/mnt/usb-install /dev/other9$' "$S/mounts" || { echo "  FAIL mount-point-taken: the other filesystem was unmounted"; fail=1; }

scenario mount-efi-fails; echo "mount ${DEV}1" > "$S/fail"
check mount-efi-fails stop "umount /mnt/usb-install$" "debootstrap|chroot"

scenario debootstrap-fails; echo "debootstrap" > "$S/fail"
check debootstrap-fails stop "umount /mnt/usb-install$" "mount --bind|configure_system|chroot"

scenario bind-fails; echo "mount --bind /proc" > "$S/fail"
check bind-fails stop "umount /mnt/usb-install$" "mount --bind /sys|configure_system|chroot"

scenario password-fails; echo "chpasswd" > "$S/fail"
check password-fails stop "configure_system|umount /mnt/usb-install$" "chroot /mnt/usb-install passwd -l"

if [ $fail -eq 0 ]; then echo "ubuntu-usb-installer safety: PASS"; else echo "ubuntu-usb-installer safety: FAIL"; exit 1; fi
