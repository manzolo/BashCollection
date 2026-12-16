#!/bin/bash
# catalog.tsv: the checker (.github/scripts/check-catalog.sh) and the installer's reading of it.
# On a small made-up checkout: a correct catalogue passes; each defect put into a copy of it
# is reported by name, while an untouched copy still passes (so the defect is what is seen,
# not the copying); the installer refuses a broken catalogue and installs nothing.
# Then the catalogue of this repository itself.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CHECK="$ROOT/.github/scripts/check-catalog.sh"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
ok()   { echo "  ok   $1"; }
bad()  { echo "  FAIL $1"; fail=1; }

G="$TMP/good"
mkdir -p "$G/dom/alpha" "$G/dom2" "$G/.github" "$G/tests"
tool() { printf '#!/bin/bash\n# PKG_NAME: %s\n# PKG_VERSION: 1.0.0\n# PKG_DESCRIPTION: made up\necho %s\n' "$2" "$2" > "$1"; chmod +x "$1"; }
tool "$G/dom/alpha.sh" alpha
tool "$G/dom2/beta.sh" beta
echo 'word() { echo one; }' > "$G/dom/alpha/mod.sh"
printf '#!/bin/bash\necho a test\n' > "$G/tests/t.sh"; chmod +x "$G/tests/t.sh"
printf '# command script aliases modules ci\nalpha\tdom/alpha.sh\t-\tdom/alpha\tpkg\nb-tool\tdom2/beta.sh\tbeta,b2\t-\tlint\n' > "$G/catalog.tsv"
printf 'alpha:\n  cmd: ["--help"]\n' > "$G/.github/smoke-tests.yaml"
cp "$ROOT/manage_scripts.sh" "$G/manage_scripts.sh"

# expect NAME DIR STATUS [TEXT]: the checker on DIR exits STATUS and, if given, says TEXT
expect() {
    local name="$1" dir="$2" want="$3" text="${4:-}" out rc
    out=$(bash "$CHECK" "$dir" 2>&1); rc=$?
    if [ "$rc" -ne "$want" ]; then bad "$name (exit $rc, wanted $want): $out"; return; fi
    if [ -n "$text" ] && ! grep -qF -- "$text" <<<"$out"; then bad "$name (message not found: $text): $out"; return; fi
    ok "$name"
}
# defect NAME TEXT COMMAND...: COMMAND run inside a fresh copy of the good checkout
defect() {
    local name="$1" text="$2"; shift 2
    local d="$TMP/case"; rm -rf "$d"; cp -a "$G" "$d"
    ( cd "$d" && "$@" )
    expect "$name" "$d" 1 "$text"
}

expect "a correct catalogue passes" "$G" 0 "ok (2 tools, 1 with a package in CI)"
rm -rf "$TMP/copy"; cp -a "$G" "$TMP/copy"
expect "an untouched copy passes too" "$TMP/copy" 0

defect "script that does not exist"        "no such script: dom/alpha.sh"            rm dom/alpha.sh
defect "script not executable"             "dom/alpha.sh is not executable"          chmod -x dom/alpha.sh
defect "script without PKG_VERSION"        "dom2/beta.sh has no PKG_VERSION header"  sed -i '/PKG_VERSION/d' dom2/beta.sh
defect "directory of modules missing"      "no such directory of modules: dom/alpha" rm -r dom/alpha
defect "modules not next to the script"    "must be next to the script"             bash -c 'mkdir -p dom2/alpha && mv dom/alpha/mod.sh dom2/alpha/ && sed -i "s|\tdom/alpha\t|\tdom2/alpha\t|" catalog.tsv'
defect "PKG_NAME that is not a name of the tool" "PKG_NAME 'other' is neither the command nor an alias" sed -i 's/^# PKG_NAME: beta/# PKG_NAME: other/' dom2/beta.sh
defect "aliases written in the script"     "has a PKG_ALIASES header"               sed -i '2a # PKG_ALIASES: x' dom/alpha.sh
defect "unknown ci value"                  "unknown ci value 'yes'"                  sed -i 's/\tlint$/\tyes/' catalog.tsv
defect "a row with four columns"           "five columns expected"                   sed -i 's/\t-\tlint$/\tlint/' catalog.tsv
defect "alias equal to another command"    "the name 'alpha' is already taken"       sed -i 's/beta,b2/beta,alpha/' catalog.tsv
defect "the same script twice"             "dom/alpha.sh is listed twice"            bash -c 'printf "a2\tdom/alpha.sh\t-\t-\t-\n" >> catalog.tsv'
defect "a tool that is not in the catalogue" "dom2/gamma.sh has a PKG_NAME header and no row" bash -c 'cp dom2/beta.sh dom2/gamma.sh'
defect "ci=pkg without a smoke entry"      "alpha is ci=pkg and has no entry"        bash -c ': > .github/smoke-tests.yaml'
defect "smoke entry for a row that is not ci=pkg" "has 'b-tool', which is not a ci=pkg command" bash -c 'printf "b-tool:\n  cmd: [\"--help\"]\n" >> .github/smoke-tests.yaml'

out=$(bash "$CHECK" --list pkg "$G" | tr '\t\n' ' ;')
[ "$out" = "alpha dom/alpha.sh;" ] && ok "--list pkg: the ci=pkg rows" || bad "--list pkg: $out"
out=$(bash "$CHECK" --list lint "$G" | cut -f1 | tr '\n' ' ')
[ "$out" = "alpha b-tool " ] && ok "--list lint: pkg and lint rows" || bad "--list lint: $out"

# the installer and a broken catalogue
BIN="$TMP/bin"; SHARE="$TMP/share/scripts"; mkdir -p "$BIN" "$TMP/share"
run() { BASHCOLLECTION_BIN_DIR="$BIN" BASHCOLLECTION_SHARE_DIR="$SHARE" bash "$1/manage_scripts.sh" "${@:2}" 2>&1 | sed 's/\x1b\[[0-9;]*m//g'; }
d="$TMP/broken"; cp -a "$G" "$d"; sed -i 's/beta,b2/beta,alpha/' "$d/catalog.tsv"
out=$(run "$d" install)
if grep -q "the name 'alpha' is already taken" <<<"$out" && [ -z "$(ls -A "$BIN")" ] && [ ! -e "$SHARE/dom" ]; then
    ok "installer: a duplicated name stops the installation before anything is written"
else bad "installer on a broken catalogue: $out / $(ls -A "$BIN")"; fi
out=$(run "$G" install)
if [ "$("$BIN/alpha")" = alpha ] && [ "$("$BIN/b-tool")" = beta ] && [ "$("$BIN/beta")" = beta ] && [ "$("$BIN/b2")" = beta ] && [ ! -e "$BIN/t" ]; then
    ok "installer: the command and every alias are linked, a script outside the catalogue is not"
else bad "installer on the good catalogue: $out / $(ls -A "$BIN")"; fi
out=$(run "$G" run be 2>&1)
grep -q "Script 'be' not found" <<<"$out" && ok "a partial name matches nothing" || bad "partial name: $out"
out=$(run "$G" run b2 2>&1)
grep -q "^beta$" <<<"$out" && ok "an alias runs its tool" || bad "alias: $out"

expect "the catalogue of this repository" "$ROOT" 0

[ "$fail" = 0 ] && echo "catalog: PASS" || echo "catalog: FAIL"
exit "$fail"
