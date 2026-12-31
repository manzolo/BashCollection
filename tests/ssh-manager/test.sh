#!/usr/bin/env bash
# Exercise direct connection routing without SSH connections or filesystem mounts.
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
test_dir=$(mktemp -d) || exit 1
[ -d "$test_dir" ] || exit 1
trap 'rm -rf "$test_dir"' EXIT
cp -R "$repo_dir/network/ssh-manager" "$test_dir/manager"
export SSH_MANAGER_TEST_DIR="$test_dir"

# Override only side effects; retain the real parser, lookup and action dispatcher.
cat > "$test_dir/manager/ssh-manager/zz-test.sh" <<'EOF'
CONFIG_DIR="$SSH_MANAGER_TEST_DIR"
CONFIG_FILE="$CONFIG_DIR/config.json"
init_config() { :; }
clear() { :; }
pause_for_key() { :; }
log_message() { :; }
record_server_usage() { :; }
check_sshfs_mc() { return 0; }
execute_sshfs_mc() {
    echo "SSHFS:$1"
    return "${TEST_STATUS:-0}"
}
# "ssh -G" answers what the test says ~/.ssh/config holds; anything else is a connection
ssh() {
    if [[ "$1" == -G ]]; then printf '%s\n' "${TEST_SSH_G:-connecttimeout none}"; return 0; fi
    echo "SSH:$*"
}
fzf() { cat >/dev/null; printf '1\tProduction Backup\n'; }
EOF

cat > "$test_dir/config.json" <<'EOF'
{"servers":[
  {"name":"Production Server","host":"prod.example.com","user":"deploy","port":2222},
  {"name":"Production Backup","host":"backup.example.com","user":"deploy"},
  {"name":"list","host":"list.example.com","user":"deploy"},
  {"name":"Patient","host":"slow.example.com","user":"deploy","ssh_options":"-o ConnectTimeout=60"}
]}
EOF

manager="$test_dir/manager/ssh-manager.sh"
assert_output() {
    local expected="$1" output
    shift
    output=$(bash "$manager" "$@")
    if [[ "$output" != *"$expected"* ]]; then
        printf 'Expected %s, got: %s\n' "$expected" "$output" >&2
        exit 1
    fi
}

assert_output 'SSHFS:0' sshfs 'Production Server'
assert_output 'SSHFS:0' sshfs 'tion ser'
assert_output 'SSHFS:1' sshfs Production
assert_output 'SSHFS:2' sshfs list
assert_output 'SSH:-p 2222 -o ConnectTimeout=10 -t deploy@prod.example.com' 'Production Server'
assert_output 'SSH:-p 22 -o ConnectTimeout=10 -t deploy@backup.example.com' Production
assert_output 'sshfs CONNECTION-NAME' --help
assert_output 'Production Server' list

# A host that does not answer: ssh gives up after 10 seconds, unless somebody decided otherwise
refute_output() {
    local unexpected="$1" output
    shift
    output=$(bash "$manager" "$@")
    if [[ "$output" == *"$unexpected"* ]]; then
        printf 'Unexpected %s in: %s\n' "$unexpected" "$output" >&2
        exit 1
    fi
}
assert_output 'SSH:-p 22 -o ConnectTimeout=60 -t deploy@slow.example.com' Patient
refute_output 'ConnectTimeout=10' Patient
SSH_MANAGER_CONNECT_TIMEOUT=4 assert_output 'SSH:-p 2222 -o ConnectTimeout=4 -t' 'Production Server'
SSH_MANAGER_CONNECT_TIMEOUT=0 assert_output 'SSH:-p 2222 -t deploy@prod.example.com' 'Production Server'
SSH_MANAGER_CONNECT_TIMEOUT=soon assert_output 'SSH:-p 2222 -t deploy@prod.example.com' 'Production Server'
TEST_SSH_G='connecttimeout 30' assert_output 'SSH:-p 2222 -t deploy@prod.example.com' 'Production Server'
TEST_SSH_G='connecttimeout none' assert_output 'ConnectTimeout=10' 'Production Server'

for args in missing extra; do

    if [[ "$args" == missing ]]; then
        command_args=(sshfs)
    else
        command_args=(sshfs 'Production Server' extra)
    fi
    if bash "$manager" "${command_args[@]}" >"$test_dir/output" 2>&1; then
        echo 'Invalid arguments unexpectedly succeeded' >&2
        exit 1
    fi
done

status=0
TEST_STATUS=7 bash "$manager" sshfs 'Production Server' >"$test_dir/output" 2>&1 || status=$?
[[ "$status" -eq 7 ]] || { echo "Lost SSHFS exit status: $status" >&2; exit 1; }
# Installed layout: manage_scripts.sh links the script into a bin directory, away from its modules.
mkdir -p "$test_dir/bin"
ln -s "$manager" "$test_dir/bin/ssh-manager"
manager="$test_dir/bin/ssh-manager"
assert_output 'Production Server' list
assert_output 'SSH:-p 2222 -o ConnectTimeout=10 -t deploy@prod.example.com' 'Production Server'
echo 'ssh-manager direct connections: PASS'
