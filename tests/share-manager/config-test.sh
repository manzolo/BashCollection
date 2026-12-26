#!/usr/bin/env bash
# The configuration survives a write that fails, and a share is recognized by what is mounted, not
# by the folder. Nothing is mounted: findmnt is a function that answers what the test says.
# shellcheck disable=SC2034,SC2329  # read, and called, by the modules
set -uo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
modules="${MODULES:-$repo_dir/network/share-manager/share-manager}"
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT
RED="" GREEN="" NC=""
# shellcheck source=/dev/null
for f in config utils mount; do source "$modules/$f.sh"; done

fail=0
check() { local what=$1; shift; if "$@"; then echo "  ok   $what"; else echo "  FAIL $what"; fail=1; fi; }
not() { ! "$@"; }
CONFIG_FILE="$work/shares.conf"
start() {
    printf '# mine\n\n[one]\ntype=cifs\nhost=nas\nshare=docs\nusername=me\npassword=a\\tb\nmountpoint=/mnt/x\n\n[two]\ntype=nfs\nhost=nas\nshare=/export\nmountpoint=/mnt/x\n\n[three]\ntype=sshfs\nhost=srv\nshare=/home/me\nmountpoint=/mnt/x\n' > "$CONFIG_FILE"
    cp "$CONFIG_FILE" "$work/before"
}

echo "an edit"
start
check "it is written" update_section one uno cifs nas docs me 'p,w' "" /mnt/uno "" "$CONFIG_FILE"
check "the new name is there" section_exists uno
check "the old one is not" not section_exists one
check "the others are" section_exists three
check "with the password as it was typed" test "$(get_field uno password)" = 'p,w'

echo "a write that fails"
for broken in cp awk mv; do
    start
    eval "$broken() { return 1; }"
    check "$broken: it is an error" not update_section one uno cifs nas docs me pw "" /mnt/uno "" "$CONFIG_FILE"
    unset -f "$broken"
    check "$broken: the shares are as before" cmp -s "$CONFIG_FILE" "$work/before"
    check "$broken: nothing is left around" test "$(find "$work" -name 'shares.conf.*' | wc -l)" = 0
done

echo "three shares on the same folder"
start
mounted=""
findmnt() { [ -n "$mounted" ] || return 1; case "$*" in *FSTYPE,SOURCE*) echo "$mounted" ;; *) echo "${mounted#* }" ;; esac; }
sudo() { echo "sudo $*" >> "$work/calls"; }
who() { local s; for s in one two three; do share_is_mounted "$s" && printf '%s ' "$s"; done; }
mounted="cifs //NAS/docs";              check "the CIFS one"  test "$(who)" = "one "
mounted="nfs4 nas:/export";             check "the NFS one"   test "$(who)" = "two "
mounted="fuse.sshfs me@srv:/home/me";   check "the SSHFS one" test "$(who)" = "three "
mounted="ext4 /dev/sdz1";               check "a disk of someone else is none of them" test -z "$(who)"
: > "$work/calls"
check "it is not unmounted" not do_umount one
check "and nothing is mounted over it" not do_mount one
check "no command was given" test ! -s "$work/calls"
mounted="cifs //nas/docs"
check "its own is unmounted" do_umount one
check "with the command" grep -q "sudo umount /mnt/x" "$work/calls"

echo "the password while the mount is waiting"
export XDG_RUNTIME_DIR="$work/run"; mkdir "$work/run"
sudo() { ls "$work/run" > "$work/seen"; kill -TERM "$BASHPID"; sleep 1; }
_mount_cifs one nas docs me secret "" /mnt/x
check "it was in a file" test -s "$work/seen"
check "which goes away when it is interrupted" test -z "$(ls "$work/run")"

[ "$fail" -eq 0 ] && echo "all ok"
exit "$fail"
