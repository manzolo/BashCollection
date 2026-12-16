#!/bin/bash
# Names that come from a configuration file, a directory or a disk must reach the command as
# arguments, whatever they contain: never be run as shell code, never be split in two. Each tool
# gets a name with a blank and a command substitution in it; rsync, mount, sshfs and dialog are
# fakes that record what they receive, one argument per line.
set -uo pipefail
ROOT="${REPO_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
ok() { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; fail=1; }

mkdir -p "$TMP/bin"
cat > "$TMP/bin/_record" <<'F'
#!/bin/bash
{ echo "== $(basename "$0")"; printf '%s\n' "$@"; } >> "$RECORD"
F
for c in rsync sudo sshfs dialog vm-try vm-clone qemu-img; do ln -s _record "$TMP/bin/$c"; done
chmod +x "$TMP/bin/_record"
export RECORD="$TMP/record" PATH="$TMP/bin:$PATH"
# the name every tool is given: a blank, a quote, and a command that leaves a mark, in the current
# directory, if it is run
mkdir -p "$TMP/cwd"; cd "$TMP/cwd" || exit 1
MARK="$TMP/cwd/ran-as-code"
EVIL='my "files" $(touch ran-as-code); touch ran-as-code'

has_argument() { grep -qxF -- "$1" "$RECORD"; }
verdict() {  # label, then the arguments that must have arrived whole
    local label="$1" missing=""; shift
    [ ! -e "$MARK" ] || { bad "$label: the name was run as a command"; rm -f "$MARK"; return; }
    for a in "$@"; do has_argument "$a" || missing+=" [$a]"; done
    [ -z "$missing" ] && ok "$label" || { bad "$label: not received whole:$missing"; sed 's/^/         /' "$RECORD"; }
}

echo "manzolo-backup-home: source and destination directories"
: > "$RECORD"; mkdir -p "$TMP/src/$EVIL" "$TMP/dst"
( set +u; source "$ROOT/backup/manzolo-backup-home/backup.sh"
  perform_backup "$TMP/src/$EVIL" "$TMP/dst/$EVIL" "$TMP/rsync.log" true "$TMP/exclude list" \
      -a "--exclude-from=$TMP/exclude list" --dry-run ) > /dev/null 2>&1
verdict "the directories reach rsync as two arguments" "$TMP/src/$EVIL/" "--exclude-from=$TMP/exclude list"
grep -qxF -- "--dry-run" "$RECORD" && ok "the options reach rsync one by one" || bad "--dry-run did not reach rsync"

echo "share-manager: host, share and options of an NFS and an SSHFS share"
: > "$RECORD"
( set +u; source "$ROOT/network/share-manager/share-manager/mount.sh"
  _mount_nfs name "nas" "/export/$EVIL" "" "" "ro,soft" "$TMP/mnt/$EVIL"
  _mount_sshfs name "nas" "/home/$EVIL" "user" "" "reconnect" "$TMP/mnt/$EVIL" ) > /dev/null 2>&1
verdict "NFS: share and mount point are one argument each" "nas:/export/$EVIL" "$TMP/mnt/$EVIL" "ro,soft"
verdict "SSHFS: share and mount point are one argument each" "user@nas:/home/$EVIL" "reconnect"

echo "pi-emulate: an entry of a menu"
: > "$RECORD"
# the menus write to /dev/tty: "script" gives them one
cat > "$TMP/menu.sh" <<'MENU'
declare -A KERNEL_DB=(["$EVIL"]="http://example.invalid/k|raspbian|stable")
source "$ROOT/dev-tools/raspbian/pi-emulate/kernels.sh"
download_specific_kernel
MENU
EVIL="$EVIL" ROOT="$ROOT" script -qec "bash '$TMP/menu.sh'" /dev/null > /dev/null 2>&1 < /dev/null
verdict "the entry reaches dialog as one argument" "$EVIL - raspbian [stable]"

echo "vm-helper: the files chosen in its menus"
VM_HELPER="${VM_HELPER:-$ROOT/vm/vm-helper.sh}"
# whiptail says yes to everything; the pickers of the tool give back the name under test
cat > "$TMP/helper.sh" <<'HELPER'
set +eu
whiptail() {   # yes to the questions, qcow2 to the formats, the proposed name for the destination; like the real one, it answers on stderr
    case "$*" in
        *"Destination file"*) echo "${@: -1}" >&2 ;;
        *--inputbox*|*--menu*) echo qcow2 >&2 ;;
    esac
    return 0
}
source "$VM_HELPER"
set +e
select-directory() { echo "$PWD"; }
select-file() { echo "$PWD/$EVIL.$3"; }
"$1"
HELPER
helper() { : > "$RECORD"; HOME="$TMP" XDG_CONFIG_HOME="$TMP/cfg" EVIL="$EVIL" VM_HELPER="$VM_HELPER" bash "$TMP/helper.sh" "$1" > /dev/null 2>&1; }
helper handle-vm-try-with-iso
verdict "vm-try gets disk and ISO as two arguments" "$TMP/cwd/$EVIL.image" "$TMP/cwd/$EVIL.iso" "--uefi"
helper handle-vm-clone
verdict "vm-clone gets ISO, source and destination" "--src" "$TMP/cwd/$EVIL.image" "$TMP/cwd/$EVIL.iso"
helper handle-qemu-convert
verdict "qemu-img convert gets source and destination as two arguments" "$TMP/cwd/$EVIL.image" "$TMP/cwd/${EVIL}_converted.qcow2"
# what is written in the history can be pasted back: it is the same list of arguments
line=$(tail -1 "$TMP/.manzolo_vm_helper_history" | sed 's/^\[[^]]*\] //')
: > "$RECORD"; bash -c "$line" > /dev/null 2>&1
verdict "the line in the history, pasted in a shell, runs the same command" "$TMP/cwd/$EVIL.image" "$TMP/cwd/${EVIL}_converted.qcow2"

if [ $fail -eq 0 ]; then echo "argument safety: PASS"; else echo "argument safety: FAIL"; exit 1; fi
