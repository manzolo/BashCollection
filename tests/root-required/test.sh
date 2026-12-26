#!/bin/bash
# A tool that cannot work without root says so at once, on the terminal, with the command to run;
# --help and --version answer to anybody. Run as a normal user: as root there is nothing to refuse.
set -uo pipefail
ROOT="${REPO_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
[ "$(id -u)" -ne 0 ] || { echo "run this test as a normal user" >&2; exit 1; }
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
ok() { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; sed 's/^/         /' "$TMP/err" "$TMP/out"; fail=1; }

# a menu, or sudo, started before the refusal leaves a mark
mkdir "$TMP/bin"
for c in dialog whiptail sudo; do
    printf '#!/bin/bash\necho %s >> "%s/started"\nexit 1\n' "$c" "$TMP" > "$TMP/bin/$c"
    chmod +x "$TMP/bin/$c"
done
run() { rm -f "$TMP/started"; PATH="$TMP/bin:$PATH" timeout 10 "$@" > "$TMP/out" 2> "$TMP/err" < /dev/null; }

check() {  # command, script
    local name="$1" script="$ROOT/$2" version status
    version=$(grep -m1 '^# PKG_VERSION:' "$script" | awk '{print $3}')

    run bash "$script"; status=$?
    if [ "$status" -eq 1 ] && [ ! -e "$TMP/started" ] && cat "$TMP/out" "$TMP/err" | grep -qx "Run: sudo $name"
    then ok "$name: refused, with the command to run"; else bad "$name without root (status $status)"; fi

    if run bash "$script" --help && [ ! -e "$TMP/started" ] && grep -q "$name" "$TMP/out"
    then ok "$name --help"; else bad "$name --help"; fi

    if run bash "$script" --version && [ ! -e "$TMP/started" ] && grep -qF "$version" "$TMP/out"
    then ok "$name --version is $version"; else bad "$name --version is not $version"; fi
}

check mchroot            vm/chroot/manzolo-chroot.sh
check manzolo-disk-clone disk/disk-cloner/manzolo-disk-clone.sh
check vm-disk-manager    vm/vm-disk-manager.sh
check usb-boot-test      vm/ventoy/ventoy-usb-test.sh

# the arguments come back in the command to run, still in one piece
run bash "$ROOT/vm/chroot/manzolo-chroot.sh" -v "my disk.vhd"
if grep -qxF 'Run: sudo mchroot -v my\ disk.vhd' "$TMP/err"; then ok "mchroot: its arguments"; else bad "mchroot: its arguments"; fi

exit "$fail"
