#!/usr/bin/env bash
# shellcheck disable=SC2034  # globals set here are read by the sourced module
# vm-disk-manager, growing the filesystem after the partition: a tool that fails must reach the
# caller. The progress gauge, an "echo" or a "local" in between must not turn it into success.
#
# The real resize_filesystem_on_partition and the real functions for ext, NTFS, Btrfs and XFS run;
# the filesystem tools are functions that succeed or fail as the case says. No device, no root.
#   RESIZE_SH=<file>  test a different copy of resize.sh
# No pipefail, like the tool: with it "( work ) | whiptail --gauge; $?" would hide the bug.
set -u
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
RESIZE_SH="${RESIZE_SH:-$repo_dir/vm/vm-disk-manager/disk/resize.sh}"
work=$(mktemp -d) || exit 1
export VMDM_RUN_DIR="$work"    # the files of a run of the tool
[ -d "$work" ] || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
ok()  { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; fail=1; }

LOG_FILE="$work/log"; : > "$LOG_FILE"
log() { echo "$1" >> "$LOG_FILE"; }
# shellcheck source=/dev/null
source "$RESIZE_SH"

sleep() { :; }
_nbd_is_blockdev() { return 0; }
handle_unsupported_filesystem() { echo unsupported-told >> "$work/told"; }
# the gauge and every message succeed: only the work can fail. The messages are kept.
whiptail() { case " $* " in *" --gauge "*) cat > /dev/null ;; *) echo "$*" >> "$work/messages" ;; esac; return 0; }
blkid() { echo "$FS"; }
# FAILS names the tool call that fails, as a pattern on "name args"
# shellcheck disable=SC2254  # FAILS is a pattern on purpose
tool() { local call="$*"; echo "$call" >> "$work/calls"; case "$call" in $FAILS) return "${FAIL_STATUS:-1}" ;; esac; return 0; }
ntfsfix()    { tool ntfsfix "$@"; }
ntfsresize() { tool ntfsresize "$@" || return $?; echo "The read-only test run ended successfully."; }
btrfs()      { tool btrfs "$@"; }
xfs_growfs() { tool xfs_growfs "$@"; }
# btrfs and XFS are grown mounted: the mount is one more step that can fail
mount()      { tool mount "$@"; }
umount()     { tool umount "$@"; }
VMDM_MOUNT_BASE="$work"
e2fsck()     { tool e2fsck "$@"; }
resize2fs()  { tool resize2fs "$@"; }

NBD_DEVICE="$work/nbd9"; selected_partition=1
# grow FS FAILS -> RC, with the calls and the messages of this run in $work
grow() { FS="$1"; FAILS="$2"; : > "$work/calls"; : > "$work/messages"; : > "$work/told"; resize_filesystem_on_partition > /dev/null 2>&1; RC=$?; }
said_success() { grep -qi "resized successfully" "$work/messages"; }
expect_failure() {  # label
    if [ "$RC" -ne 0 ] && ! said_success; then ok "$1"; else bad "$1: rc=$RC, messages: $(tr '\n' '|' < "$work/messages" | cut -c1-120)"; fi
}
expect_success() {
    if [ "$RC" -eq 0 ] && said_success; then ok "$1"; else bad "$1: rc=$RC, messages: $(tr '\n' '|' < "$work/messages" | cut -c1-120)"; fi
}

echo "NTFS"
grow ntfs "ntfsresize --force $work/*";            expect_failure "ntfsresize fails on the real run: failure, no 'resized successfully'"
grow ntfs "ntfsresize --force --no-action *";       expect_failure "ntfsresize fails already on the simulation: failure"
grow ntfs "nothing";                                expect_success "ntfsresize works: success"

echo "Btrfs"
grow btrfs "btrfs filesystem resize *";             expect_failure "btrfs filesystem resize fails: failure"
grow btrfs "mount *";                               expect_failure "it cannot be mounted: failure"
grep -q '^btrfs filesystem resize' "$work/calls" && bad "the resize ran on a filesystem that is not mounted" || ok "...and the resize does not run"
grow btrfs "umount *";                              expect_failure "it cannot be unmounted after: failure"
grow btrfs "nothing";                               expect_success "btrfs works: success"
grep -q '^btrfs check' "$work/calls" && bad "btrfs check ran (with --repair it can break a sound filesystem)" || ok "nothing is repaired first"
grep -q "^btrfs filesystem resize max $work/vdm_grow_" "$work/calls" && ok "it is grown mounted, on a folder of this run" || bad "the resize was not on the mount point: $(grep '^btrfs' "$work/calls")"
[ -z "$(find "$work" -maxdepth 1 -name 'vdm_grow_*')" ] && ok "the folders of the mounts are removed" || bad "a mount folder was left"

echo "XFS"
grow xfs "xfs_growfs *";                            expect_failure "xfs_growfs fails: failure"
grow xfs "nothing";                                 expect_success "XFS works: success"

echo "ext4"
grow ext4 "resize2fs *";                            expect_failure "resize2fs fails: failure"
FAIL_STATUS=4 grow ext4 "e2fsck -f *";              expect_failure "e2fsck finds errors it cannot fix before the resize: failure"
grep -q '^resize2fs' "$work/calls" && bad "resize2fs ran on a filesystem that failed its check" || ok "...and resize2fs does not run on it"
FAIL_STATUS=1 grow ext4 "e2fsck -f *";              expect_success "e2fsck fixes something (status 1): the resize goes on"
grow ext4 "nothing";                                expect_success "ext4 works: success"

echo "filesystems the tool does not grow"
grow "" "nothing"
[ "$RC" -eq 2 ] && grep -q unsupported-told "$work/told" && ! said_success && ok "not recognized: the user is told, and it is not called done" || bad "unknown: rc=$RC"

if [ "$fail" -eq 0 ]; then echo "filesystem resize: PASS"; else echo "filesystem resize: FAIL"; exit 1; fi
