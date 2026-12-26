#!/usr/bin/env bash
# What ssh-manager must not do: run a host name as a command, take a reused PID for its tunnel,
# say "saved" of a change that was not written, forget a folder that is still mounted.
# shellcheck disable=SC2034,SC2329,SC2154  # read, called and set by the modules
set -uo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
modules="${MODULES:-$repo_dir/network/ssh-manager/ssh-manager}"
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT
CONFIG_DIR="$work"; CONFIG_FILE="$work/config.json"; RED="" GREEN="" YELLOW="" BLUE="" NC=""
# shellcheck source=/dev/null
for f in "$modules"/*.sh; do source "$f"; done
CONFIG_DIR="$work"; CONFIG_FILE="$work/config.json"
PF_DIR="$work"; PF_PIDS_FILE="$work/active_pids"; PF_IDENTITY_FILE="$work/active_identities"

fail=0
check() { local what=$1; shift; if "$@"; then echo "  ok   $what"; else echo "  FAIL $what"; fail=1; fi; }
not() { ! "$@"; }
print_message() { echo "$2" >> "$work/said"; }
log_message() { :; }
dialog() { echo "dialog $*" >> "$work/said"; }
ssh() { return 0; }

echo "the health check"
printf '{"servers":[{"name":"bad","host":"localhost/22; touch %s/run #","user":"u","port":22}]}' "$work" > "$CONFIG_FILE"
check "it fails" not run_server_health_check 0
check "the name of the host is not run" test ! -e "$work/run"

echo "a tunnel and its PID"
sleep 60 & pid=$!
remember_tunnel "$pid"
check "it is ours" tunnel_is_running "$pid"
sed -i 's/[0-9]*$/1/' "$PF_IDENTITY_FILE"
check "the same number started at another time is not" not tunnel_is_running "$pid"
remember_tunnel "$pid"; sed -i 's/ [^ ]* / 00000000-boot /' "$PF_IDENTITY_FILE"
check "nor one of an earlier boot" not tunnel_is_running "$pid"
remember_tunnel "$pid"; kill "$pid"; wait "$pid" 2>/dev/null
check "nor one that ended" not tunnel_is_running "$pid"

echo "a change that is not written"
echo '{"servers":[]}' > "$CONFIG_FILE"; : > "$work/said"
mv() { return 1; }
check "it is an error" not change_config '.servers += [1]'
unset -f mv
check "it is said" grep -q "NOT saved" "$work/said"
check "the configuration is as before" test "$(cat "$CONFIG_FILE")" = '{"servers":[]}'
check "a good one is written" change_config '.servers += [1]'

echo "a folder of sshfs"
sleep() { :; }
fusermount3() { echo busy >&2; return 1; }; fusermount() { return 1; }; mountpoint() { return 0; }
check "still mounted is an error" not unmount_sshfs /mnt/x
fusermount3() { gone=1; }; mountpoint() { [ -z "${gone:-}" ]; }
check "unmounted with fusermount3 is done" unmount_sshfs /mnt/x

[ "$fail" -eq 0 ] && echo "all ok"
exit "$fail"
