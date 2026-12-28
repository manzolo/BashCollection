# shellcheck shell=bash
# What the suites of the lab share. They run as root in a machine that is thrown away.
set -u    # no pipefail: "tool | grep -q" would fail when grep, satisfied, leaves first
SRC=/src SCREENS=/lab/screens
mkdir -p "$SCREENS"
export LC_ALL=C.UTF-8 TERM=xterm-256color
# manzolo-dialog: of the checkout that is tried, or (a suite from elsewhere) of the lab's own
DIALOG=$SRC/system/manzolo-dialog/manzolo-dialog.sh; [ -f "$DIALOG" ] || DIALOG=/lab/manzolo-dialog/manzolo-dialog.sh
ln -sf "$DIALOG" /usr/local/bin/manzolo-dialog
failures=0 checks=0
# where the suites are, whatever folder a suite moves to
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

ok()  { echo "  ok   $1"; checks=$((checks + 1)); }
bad() { echo "  FAIL $1"; failures=$((failures + 1)); checks=$((checks + 1)); }
result() { [ "$2" = 0 ] && ok "$1" || bad "$1${3:+: $3}"; }
is()  { [ "$2" = "$3" ] && ok "$1" || bad "$1: expected '$3', got '$2'"; }
section() { echo "== $1"; }
# a suite that checked nothing has not passed
finish() { [ $checks = 0 ] && { echo "NOTHING was checked"; exit 1; }; [ $failures = 0 ] && echo "all $checks ok" || echo "$failures FAILED of $checks"; [ $failures = 0 ]; exit; }

# by SERIAL: the device of a disk of the lab
by() { local d; for d in /dev/sd? /dev/nvme?n1; do [ -b "$d" ] && [ "$(lsblk -dno SERIAL "$d" | tr -d ' ')" = "$1" ] && { echo "$d"; return; }; done; return 1; }
# part DISK N
part() { case $1 in *[0-9]) echo "$1p$2" ;; *) echo "$1$2" ;; esac; }
settle() { sync; partprobe "$1" 2>/dev/null; udevadm settle; sleep 0.5; udevadm settle; }
blank() { local d; for d; do wipefs -qaf "$d"* 2>/dev/null; blkdiscard -f "$d" 2>/dev/null || dd if=/dev/zero of="$d" bs=1M count=32 status=none; settle "$d"; done; }
# hash of a device or of its first BYTES
hash() { head -c "${2:-$(blockdev --getsize64 "$1")}" "$1" | sha256sum | cut -d' ' -f1; }
# contents DIR: one number for names, modes, owners, links and bytes of what is in it
contents() { (cd "$1" && find . -path ./lost+found -prune -o -printf '%P %m %U %G %y %l\n' | LC_ALL=C sort; cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0r sha256sum) | sha256sum | cut -d' ' -f1; }
# contents_of DEVICE: the same, mounted read only for a moment
# (norecovery: XFS writes its log even when mounted read only)
contents_of() { local m o=ro; [ "$(blkid -p -o value -s TYPE "$1")" = xfs ] && o=ro,norecovery,nouuid; m=$(mktemp -d); mount -o $o "$1" "$m" 2>/dev/null || { rmdir "$m"; echo "does not mount"; return; }; contents "$m"; umount "$m"; rmdir "$m"; }
# fill DIR: some files whose bytes are always the same
fill() { mkdir -p "$1/a dir/deep"; head -c 3000000 /src/README.md > "$1/readme"; seq 1 400000 > "$1/a dir/numbers"; seq 5 300000 | gzip -n > "$1/a dir/deep/z.gz"; echo "è già" > "$1/perché.txt"; }

# --- a tool with menus, in a terminal of its own -------------------------------------------
# ui NAME COMMAND: starts it. The status of the command goes to /tmp/NAME.status
ui() {
    UI=$1; tmux -L lab kill-session -t "$UI" 2>/dev/null; rm -f "/tmp/$UI.status"
    printf '%s\n' "$2" > "/tmp/$UI.cmd"; chmod 644 "/tmp/$UI.cmd"
    tmux -L lab -f /dev/null new-session -d -s "$UI" -x 150 -y 45 "${UI_USER:+runuser -l $UI_USER --session-command }bash${UI_USER:+\\} /tmp/$UI.cmd; echo \$? > /tmp/$UI.status; sleep 600"
}
# the answer to a question: the letter chooses, Enter confirms
# A question that has just been drawn may not be reading the keyboard yet: if the screen is still
# the same a second later, the answer is given again.
answer() {
    local before n try
    for try in 1 2 3; do
        before=$(screen); keys "$1" Enter
        for ((n = 0; n < 8; n++)); do [ "$(screen)" != "$before" ] && return 0; sleep 0.2; done
    done
}
yes() { answer y; }
no() { answer n; }
# as_lab COMMAND...: as the user lab would from a terminal of its own (not through sudo)
as_lab() { runuser -l lab --session-command "$(printf '%q ' "$@")"; }
# the user lab mounts and unmounts as a user who has sudo without a password would
echo 'lab ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/lab-all 2>/dev/null
screen() { tmux -L lab capture-pane -p -t "$UI"; }
keys() { local k; for k; do tmux -L lab send-keys -t "$UI" "$k"; sleep "${KEY_WAIT:-0.15}"; done; }
text() { tmux -L lab send-keys -t "$UI" -l -- "$1"; sleep 0.2; }
line() { tmux -L lab send-keys -t "$UI" C-u; text "$1"; keys Enter; }
# see TEXT [SECONDS]: waits until it is on the screen; if not, says what was there
see() {
    local n
    for ((n = 0; n < ${2:-15} * 5; n++)); do screen | grep -qF -- "$1" && { sleep 0.2; return 0; }; [ -f "/tmp/$UI.status" ] && [ $n -gt 3 ] && break; sleep 0.2; done
    screen > "$SCREENS/$UI-missing.txt"
    bad "$UI: '$1' never came on the screen; there was:"; screen | grep -v '^ *$' | sed 's/^/       | /' | tail -n 25
    return 1
}
# pick TEXT: goes to the row of a menu that has it, and takes it
pick() {
    local n row key=Down
    for ((n = 0; n < 90; n++)); do
        row=$(tmux -L lab capture-pane -ep -t "$UI" | grep -F -- "$1" | head -1)
        case $row in *'48;5;215m'*|*'48;5;210m'*) keys Enter; return 0 ;; esac
        [ $n = 30 ] && key=Up    # a menu that opens on its last choice does not go round
        KEY_WAIT=0.05 keys $key
    done
    screen > "$SCREENS/$UI-pick.txt"; bad "$UI: no row '$1' to take in the menu"; screen | grep -v '^ *$' | sed 's/^/       | /' | head -30; return 1
}
# boots NAME DISK-OR-IMAGE bios|uefi: a nested machine starts from it, without writing on it, up to the login
# what a system that has started writes on its console: the login, or (the Debian image, the first
# time) the questions of systemd-firstboot. Both come after the root filesystem was mounted.
BOOTED='login:|Press any key to proceed'
# up SECONDS: waits for a started system on the screen of the tool
up() { local n; for ((n = 0; n < ${1:-150} * 2; n++)); do screen | grep -qE "$BOOTED" && return 0; [ -f "/tmp/$UI.status" ] && break; sleep 0.5; done; return 1; }
boots() {
    local log=/tmp/boot-$RANDOM.log fw=() pid n
    [ "$3" = uefi ] && { cp /usr/share/OVMF/OVMF_VARS_4M.fd "$log.vars"; fw=(-drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive "if=pflash,format=raw,file=$log.vars"); }
    qemu-system-x86_64 -machine q35,accel=kvm:tcg -m 700 -display none -no-reboot -serial "file:$log" "${fw[@]}" \
        -drive "file=$2,format=${4:-raw},if=virtio,snapshot=on" -nic none >/dev/null 2>&1 &
    pid=$!
    for ((n = 0; n < 100; n++)); do grep -qaE "$BOOTED" "$log" 2>/dev/null && break; kill -0 $pid 2>/dev/null || break; sleep 1; done
    grep -qaE "$BOOTED" "$log"; result "$1 starts ($3)" $? "$(tr -d '\0\r' < "$log" | grep -v '^ *$' | tail -n 2 | cut -c1-120)"
    kill $pid 2>/dev/null; wait $pid 2>/dev/null; rm -f "$log" "$log.vars"
}
ended() { local n; for ((n = 0; n < ${1:-15} * 5; n++)); do [ -f "/tmp/$UI.status" ] && { cat "/tmp/$UI.status"; return 0; }; sleep 0.2; done; echo running; }
