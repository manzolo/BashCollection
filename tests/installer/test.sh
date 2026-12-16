#!/bin/bash
# manage_scripts.sh: install, list, uninstall on a small made-up checkout, in temporary
# directories (BASHCOLLECTION_BIN_DIR / BASHCOLLECTION_SHARE_DIR), without root.
# Looks for: only the directories of the tools get installed, a second install leaves nothing
# stale behind, "list" tells what is installed and what differs, foreign files are not touched.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
INSTALLER="${INSTALLER:-$ROOT/manage_scripts.sh}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
ok()   { echo "  ok   $1"; }
bad()  { echo "  FAIL $1"; fail=1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

R="$TMP/repo"; BIN="$TMP/bin"; SHARE="$TMP/share/scripts"
mkdir -p "$R/toolsA/alpha" "$R/toolsB" "$R/tests" "$R/docs/video" "$R/packages" "$R/.git" "$BIN" "$TMP/share"
cp "$INSTALLER" "$R/manage_scripts.sh"; ln -s manage_scripts.sh "$R/menage_scripts.sh"
cat > "$R/toolsA/alpha.sh" <<'F'
#!/bin/bash
source "$(dirname "$(readlink -f "$0")")/alpha/mod.sh"
echo "alpha says $(word)"
F
echo 'word() { echo one; }' > "$R/toolsA/alpha/mod.sh"
echo 'old() { :; }' > "$R/toolsA/alpha/old.sh"
printf '#!/bin/bash\necho beta\n' > "$R/toolsB/beta.sh"
printf '#!/bin/bash\necho a test\n' > "$R/tests/t.sh"
printf '#!/bin/bash\necho a helper\n' > "$R/docs/video/helper.sh"
echo deb > "$R/packages/x_1.0_all.deb"; echo history > "$R/.git/config"
chmod +x "$R/toolsA/alpha.sh" "$R/toolsB/beta.sh" "$R/tests/t.sh" "$R/docs/video/helper.sh"
printf 'alpha\ttoolsA/alpha.sh\t-\ttoolsA/alpha\t-\nb-tool\ttoolsB/beta.sh\tbeta\t-\t-\n' > "$R/catalog.tsv"

run() { BASHCOLLECTION_BIN_DIR="$BIN" BASHCOLLECTION_SHARE_DIR="$SHARE" bash "$R/$1" "${@:2}" 2>&1 | sed 's/\x1b\[[0-9;]*m//g'; }

# what a previous installation and the user may have left around
mkdir -p "$SHARE/.git" "$SHARE/tests" "$SHARE/packages"
ln -s "$SHARE/docs/video/helper.sh" "$BIN/helper"      # a command the old installer created
ln -s /bin/true "$BIN/foreign-link"; echo mine > "$BIN/foreign-file"

out=$(run manage_scripts.sh install)
check "installs the two directories of the tools and nothing else" '[ "$(ls -A "$SHARE" | sort | tr "\n" " ")" = "toolsA toolsB " ]'
check "the command runs from the installed copy, with its module" '[ "$("$BIN/alpha")" = "alpha says one" ] && [ "$(readlink "$BIN/alpha")" = "$SHARE/toolsA/alpha.sh" ]'
check "command and alias both linked" '[ "$("$BIN/b-tool")" = beta ] && [ "$("$BIN/beta")" = beta ]'
check "no command for the scripts outside the catalogue" '[ ! -e "$BIN/t" ] && [ ! -e "$BIN/helper" ] && [ ! -L "$BIN/helper" ]'
check "foreign link and file left alone" '[ "$(readlink "$BIN/foreign-link")" = /bin/true ] && [ "$(cat "$BIN/foreign-file")" = mine ]'
check "the manager installs itself under its real name" '[ "$(readlink "$BIN/manage_scripts")" = "$R/manage_scripts.sh" ]'

out=$(run manage_scripts.sh list)
check "list: everything installed" 'grep -q "2 installed, 0 installed but different from this checkout, 0 not installed" <<<"$out"'
check "list: the scripts outside the catalogue are not commands" '! grep -q "helper\|tests/t.sh" <<<"$out"'

echo 'word() { echo two; }' > "$R/toolsA/alpha/mod.sh"; rm "$R/toolsA/alpha/old.sh"
out=$(run manage_scripts.sh list)
check "list: a changed module makes its tool 'differs'" 'grep "alpha " <<<"$out" | grep -q "differs from here" && grep "b-tool" <<<"$out" | grep -q "✔ installed"'
run menage_scripts.sh install >/dev/null
check "reinstall (old file name of the manager): new content, removed file gone" '[ "$("$BIN/alpha")" = "alpha says two" ] && [ ! -e "$SHARE/toolsA/alpha/old.sh" ]'

rm -rf "$R/toolsB"; sed -i '/^b-tool/d' "$R/catalog.tsv"
out=$(run manage_scripts.sh install)
check "a tool removed upstream: its directory and both its commands go" '[ ! -e "$SHARE/toolsB" ] && [ ! -L "$BIN/b-tool" ] && [ ! -L "$BIN/beta" ] && [ -L "$BIN/alpha" ]'
out=$(run manage_scripts.sh list)
check "list after that: one script, installed" 'grep -q "(1 unique scripts): 1 installed" <<<"$out"'

before_broken=$("$BIN/alpha")
# a checkout that cannot be copied whole: the installation that works is not what pays for it
mv "$R/toolsA/alpha" "$R/toolsA/alpha.away"
out=$(run manage_scripts.sh install)
check "install from a checkout with a module directory missing: says it could not" 'grep -q "Could not copy toolsA/alpha.sh" <<<"$out" && ! grep -q "Installation complete" <<<"$out"'
check "...and the installed command still runs, with its module" '[ "$("$BIN/alpha")" = "$before_broken" ]'
check "...and nothing half-made is left in the share directory" '[ "$(ls -A "$SHARE" | sort | tr "\n" " ")" = "toolsA " ]'
mv "$R/toolsA/alpha.away" "$R/toolsA/alpha"
out=$(run manage_scripts.sh install)
check "the same install with the checkout whole: completes" 'grep -q "Installation complete" <<<"$out" && [ "$("$BIN/alpha")" = "$before_broken" ]'

run manage_scripts.sh uninstall >/dev/null
check "uninstall: commands and copies gone, foreign things still there" '[ ! -L "$BIN/alpha" ] && [ ! -e "$SHARE" ] && [ -L "$BIN/foreign-link" ] && [ -f "$BIN/foreign-file" ]'
out=$(run manage_scripts.sh list)
check "list after uninstall: not installed" 'grep -q "0 installed, 0 installed but different from this checkout, 1 not installed" <<<"$out"'

[ "$fail" = 0 ] && echo "installer: PASS" || echo "installer: FAIL"
exit "$fail"
