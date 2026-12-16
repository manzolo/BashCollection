#!/bin/bash
# mfirewall builds a line of shell from what is typed in its dialogs and runs it with eval: what is
# typed must stay a value. A comment with an apostrophe must reach ufw whole, and one written to
# close the quote and add a command must not run anything.
#
# The real add_port_rule, custom_rule_builder and execute_command run; whiptail answers from a
# list, sudo records what it is given, one argument per line. No ufw, no root.
#   MFIREWALL_DIR=<dir>  test a different copy of the modules
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MFIREWALL_DIR="${MFIREWALL_DIR:-$ROOT/system/ufw/mfirewall}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
ok()  { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; fail=1; }

# session FUNCTION [ARG] -- ANSWERS...: every menu and input box takes the next answer, every
# question gets a yes
cat > "$TMP/session.sh" <<'S'
cd "$WORK" || exit 1
WT_HEIGHT=20; WT_WIDTH=70; WT_MENU_HEIGHT=10
source "$MFIREWALL_DIR/utils.sh"
source "$MFIREWALL_DIR/rules-add.sh"
show_progress() { :; }; show_message() { echo "message: $1" >> "$WORK/messages"; }; log_action() { :; }; backup_configuration() { :; }
whiptail() {
    case " $* " in
        *" --menu "*|*" --inputbox "*) head -1 "$WORK/answers" >&2; sed -i 1d "$WORK/answers" ;;
    esac
    return 0
}
sudo() { { echo "== sudo"; printf '%s\n' "$@"; } >> "$WORK/record"; }
call=(); while [ "$1" != "--" ]; do call+=("$1"); shift; done; shift
printf '%s\n' "$@" > "$WORK/answers"
"${call[@]}"
S
session() { WORK="$TMP/w"; rm -rf "$WORK"; mkdir -p "$WORK"; : > "$WORK/record"; WORK="$WORK" MFIREWALL_DIR="$MFIREWALL_DIR" bash "$TMP/session.sh" "$@" > "$WORK/out" 2>&1; }
received() { grep -qxF -- "$1" "$WORK/record"; }
# label, the comment typed, then the other arguments ufw must have received
verdict() {
    local label="$1" comment="$2" a problems=""; shift 2
    [ ! -e "$WORK/ran-as-code" ] || problems+=" [the text was run as a command]"
    received "$comment" || problems+=" [the comment did not arrive whole]"
    for a in "$@"; do received "$a" || problems+=" [missing: $a]"; done
    [ "$(grep -c '^== sudo$' "$WORK/record")" = 1 ] || problems+=" [sudo ran $(grep -c '^== sudo$' "$WORK/record") times, not once]"
    if [ -z "$problems" ]; then ok "$label"; else bad "$label:$problems"; sed 's/^/         /' "$WORK/record"; fi
}

APOSTROPHE="l'accesso SSH"
BREAKOUT="x'; touch ran-as-code; : '"
SUBSTITUTION='backup $(touch ran-as-code) "nightly"'

echo "a rule for a port, with a comment"
for comment in "$APOSTROPHE" "$BREAKOUT" "$SUBSTITUTION"; do
    session add_port_rule allow -- 22 tcp "$comment"
    verdict "comment [$comment]" "$comment" ufw allow 22/tcp comment
done
session add_port_rule allow -- 443 both "web"
verdict "a plain comment still works" "web" ufw allow 443 comment

echo "the custom rule builder"
for comment in "$APOSTROPHE" "$BREAKOUT" "$SUBSTITUTION"; do
    session custom_rule_builder -- allow in 192.168.1.0/24 any 22 tcp "$comment"
    verdict "comment [$comment]" "$comment" ufw allow in from 192.168.1.0/24 to any port 22 proto tcp comment
done
session custom_rule_builder -- allow in "10.0.0.1; touch ran-as-code" any 22 tcp ""
[ ! -e "$WORK/ran-as-code" ] && received "10.0.0.1; touch ran-as-code" && ok "an address with a command after it reaches ufw as one argument (ufw will refuse it)" \
    || { bad "an address with a command after it was run"; sed 's/^/         /' "$WORK/record"; }

if [ "$fail" -eq 0 ]; then echo "mfirewall quoting: PASS"; else echo "mfirewall quoting: FAIL"; exit 1; fi
