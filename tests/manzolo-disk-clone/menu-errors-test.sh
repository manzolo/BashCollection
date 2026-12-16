#!/bin/bash
# An operation chosen in the menu of manzolo-disk-clone stops at its first command that fails, and
# the tool comes back to the menu. The real menu and the real run_operation are used; the
# operations are stand-ins (the real ones need block devices), written like the real ones: a copy,
# then what follows a copy. No root, no disk.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TOOL="${TOOL:-$ROOT/disk/disk-cloner/manzolo-disk-clone.sh}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
ok()  { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; fail=1; }

# session CHOICES...: the menu answers with each choice in turn, then with 0 (exit).
# COPY_FAILS=1 makes the copy of the stand-in operation fail.
cat > "$TMP/session.sh" <<'S'
cd "$WORK" || exit 1
source "$TOOL"
set +u
printf '%s\n' "$@" 0 > "$WORK/answers"
dialog() {
    case "$*" in
        *--menu*) local a; a=$(head -1 "$WORK/answers"); sed -i 1d "$WORK/answers"; echo "$a" >&2 ;;
        *"Operation not completed"*) echo told >> "$WORK/told" ;;
    esac
    return 0
}
clear() { :; }
cleanup_resources() { echo cleaned >> "$WORK/cleaned"; }
copy_tool() { [ -z "${COPY_FAILS:-}" ]; }
# like clone_partitions_with_uuid_preservation: the copy, then what must not happen without it
clone_physical_to_physical_with_uuid() {
    echo started >> "$WORK/started"
    copy_tool
    echo "UUID preserved" >> "$WORK/after-copy"
}
clone_virtual_to_virtual() { echo second >> "$WORK/second"; }
main_menu
echo "menu left" >> "$WORK/left"
S
session() { WORK="$TMP/$1"; shift; rm -rf "$WORK"; mkdir -p "$WORK"; WORK="$WORK" TOOL="$TOOL" bash "$TMP/session.sh" "$@" > "$WORK/out" 2>&1; RC=$?; }
has() { [ -e "$WORK/$1" ]; }

echo "a copy that fails"
COPY_FAILS=1 session fails 5 3
has started   && ok "the operation was started" || bad "the operation was not started: $(tail -3 "$WORK/out")"
! has after-copy && ok "nothing after the failed copy is done" || bad "the steps after the failed copy were done"
has told      && ok "the user is told that the operation did not finish" || bad "no message after the failed operation"
has cleaned   && ok "what the operation had attached is released" || bad "no cleanup after the failed operation"
has second    && ok "the tool is back at the menu: the next choice runs" || bad "the next choice of the menu did not run"
has left && [ "$RC" = 0 ] && ok "the tool ends when asked to, with status 0" || bad "the tool ended badly: rc=$RC"

echo "the same copy when it works"
session works 5 3
has after-copy && ok "the steps after the copy are done" || bad "the steps after a good copy were not done: $(tail -3 "$WORK/out")"
! has told    && ok "no message" || bad "a message after an operation that finished"
has second && has left && [ "$RC" = 0 ] && ok "the menu goes on and ends with status 0" || bad "after a good copy: rc=$RC"

if [ "$fail" -eq 0 ]; then echo "disk-clone menu errors: PASS"; else echo "disk-clone menu errors: FAIL"; exit 1; fi
