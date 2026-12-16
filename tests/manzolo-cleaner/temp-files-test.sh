#!/bin/bash
# manzolo-cleaner writes the commands it is about to run in a file, then runs that file: the file
# must be where nobody else can write. Checks where the temporary files and the log are, that a
# multi-command still runs through them, and that nothing is left behind. dialog, sudo and bc are
# fakes; no cleaning command is run.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${CLEANER:-$ROOT/system/cleaner/manzolo-cleaner.sh}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
ok() { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; fail=1; }

mkdir -p "$TMP/bin" "$TMP/home" "$TMP/tmp"
for c in dialog sudo bc; do printf '#!/bin/bash\nexit 0\n' > "$TMP/bin/$c"; done
chmod +x "$TMP/bin/"*

# Runs the tool's own init and its command runner, and reports what it used
HOME="$TMP/home" TMPDIR="$TMP/tmp" XDG_STATE_HOME="" PATH="$TMP/bin:$PATH" bash -c '
    source "$1"
    init_script
    echo "command=$TEMP_COMMAND"
    echo "output=$TEMP_OUTPUT"
    echo "log=$LOG_FILE"
    echo "mode=$(stat -c %a "$(dirname "$TEMP_COMMAND")")"
    run_command_in_terminal "probe" "echo first-part; echo second-part" true
    echo "ran=$(tr "\n" " " < "$TEMP_OUTPUT")"
    echo "command-left=$([ -e "$TEMP_COMMAND" ] && echo yes || echo no)"
' _ "$SCRIPT" > "$TMP/report" 2> "$TMP/stderr"
rc=$?
value() { sed -n "s/^$1=//p" "$TMP/report"; }

[ $rc -eq 0 ] && ok "init and one command run (exit 0)" || { bad "exit $rc"; sed 's/^/         /' "$TMP/stderr"; }

for name in command output; do
    case "$(value $name)" in
        "$TMP/tmp/"?*/?*) ok "$name file is in a directory made for this run" ;;
        *) bad "$name file is '$(value $name)', not in a directory made for this run" ;;
    esac
done
[ "$(value mode)" = 700 ] && ok "that directory is closed to other users (700)" || bad "directory mode is '$(value mode)', expected 700"

case "$(value log)" in
    "$TMP/home/.local/state/manzolo-cleaner/"?*) ok "the log is in the state directory of the user" ;;
    *) bad "the log is '$(value log)'" ;;
esac
[ -s "$(value log)" ] && ok "the log was written" || bad "the log is empty or missing"

[ "$(value ran)" = "first-part second-part " ] && ok "a multi-command runs through the command file" || bad "output of the command: '$(value ran)'"
[ "$(value command-left)" = no ] && ok "the command file is removed after the run" || bad "the command file was left"
[ -z "$(ls -A "$TMP/tmp")" ] && ok "nothing is left in the temporary directory at exit" || bad "left behind: $(ls -A "$TMP/tmp")"

# No file of the tool may go back to a fixed name in /tmp
fixed=$(grep -rnE '(=|>|source |\. )"?/tmp/' "$(dirname "$SCRIPT")"/manzolo-cleaner.sh "$(dirname "$SCRIPT")"/manzolo-cleaner/ 2>/dev/null)
[ -z "$fixed" ] && ok "no fixed path under /tmp in the sources" || { bad "fixed path under /tmp:"; echo "$fixed" | sed 's/^/         /'; }

if [ $fail -eq 0 ]; then echo "manzolo-cleaner temporary files: PASS"; else echo "manzolo-cleaner temporary files: FAIL"; exit 1; fi
