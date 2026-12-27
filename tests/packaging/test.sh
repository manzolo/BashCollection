#!/bin/bash
# What a package and an installation are made of: the entry point of the tool and its
# directory of modules, as catalog.tsv gives them, and nothing else of the directory the
# script lives in. No root: packages are built into a temporary directory and unpacked,
# installations go to BASHCOLLECTION_BIN_DIR / BASHCOLLECTION_SHARE_DIR.
#   1. on a made-up checkout: the exact file list of two packages, the unpacked tool runs
#      with its module, and the same check fails when the catalogue forgets the modules
#      (while an untouched copy still passes: it is the missing module that is seen)
#   2. install / uninstall of one tool touch its files only
#   3. every package of this repository holds exactly its script and its modules
#   4. the two tools whose loader ignored links load their modules through a link
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
fail=0
ok()   { echo "  ok   $1"; }
bad()  { echo "  FAIL $1"; fail=1; }

# build CHECKOUT NAME: builds the package, unpacks it, prints the directory it was unpacked in
build() {
    local out="$TMP/out.$RANDOM$RANDOM"; mkdir -p "$out/deb" "$out/x"
    BASHCOLLECTION_PACKAGES_DIR="$out/deb" bash "$1/manage_scripts.sh" build "$2" >"$out/log" 2>&1 || { cat "$out/log" >&2; return 1; }
    dpkg-deb -x "$out"/deb/*.deb "$out/x" || return 1
    echo "$out/x"
}
files() { ( cd "$1" && find . -type f -o -type l | sed 's|^\./||' | sort | tr '\n' ' ' ); }

# ---- 1. a made-up checkout
G="$TMP/good"; mkdir -p "$G/dom/alpha"
tool() { printf '#!/bin/bash\n# PKG_NAME: %s\n# PKG_VERSION: 1.0.0\n# PKG_DESCRIPTION: made up\n%s\n' "$2" "$3" > "$1"; chmod +x "$1"; }
tool "$G/dom/alpha.sh" alpha 'source "$(dirname "$(readlink -f "$0")")/alpha/mod.sh" || exit 1; echo "alpha says $(word)"'
tool "$G/dom/beta.sh"  beta  'echo beta'
echo 'word() { echo one; }' > "$G/dom/alpha/mod.sh"
echo 'the directory, not a tool' > "$G/dom/README.md"; echo 'secret=1' > "$G/dom/local.conf"
printf 'alpha\tdom/alpha.sh\t-\tdom/alpha\t-\nb-tool\tdom/beta.sh\tbeta\t-\t-\n' > "$G/catalog.tsv"
cp "$ROOT/manage_scripts.sh" "$ROOT/LICENSE" "$G/"

# runs_alpha CHECKOUT: the unpacked package of alpha answers with the word of its module
runs_alpha() { local x; x=$(build "$1" alpha) && [ "$(bash "$x/usr/share/alpha/alpha.sh" 2>/dev/null)" = "alpha says one" ]; }

x=$(build "$G" alpha)
want="usr/local/bin/alpha usr/share/alpha/alpha.sh usr/share/alpha/alpha/mod.sh usr/share/doc/alpha/changelog.gz usr/share/doc/alpha/copyright "
[ "$(files "$x")" = "$want" ] && ok "package of a tool with modules: its script, its modules, wrapper and doc" || bad "alpha holds: $(files "$x")"
grep -qx 'exec /usr/share/alpha/alpha.sh "$@"' "$x/usr/local/bin/alpha" && ok "the wrapper runs the script of the package" || bad "wrapper: $(cat "$x/usr/local/bin/alpha")"
runs_alpha "$G" && ok "the unpacked tool finds its module" || bad "the unpacked alpha does not run"

x=$(build "$G" b-tool)
want="usr/local/bin/b-tool usr/local/bin/beta usr/share/beta/beta.sh usr/share/doc/beta/changelog.gz usr/share/doc/beta/copyright "
[ "$(files "$x")" = "$want" ] && ok "package of a tool without modules: nothing of its neighbour, a wrapper per name" || bad "b-tool holds: $(files "$x")"

# The licence: the text of LICENSE, line by line, once the indent and the " ." of the format are gone
has_licence() {
    [ "$(sed -n 's/^ //p' "$1" | sed 's/^\.$//')" = "$(sed -n '/^Permission is hereby/,$p' "$ROOT/LICENSE")" ] \
        && grep -qx "Copyright: $(sed -n 's/^Copyright (c) //p' "$ROOT/LICENSE")" "$1"
}
C="$(build "$G" alpha)/usr/share/doc/alpha/copyright"
cp "$C" "$TMP/c.same"; sed '/WITHOUT WARRANTY/d' "$C" > "$TMP/c.cut"
has_licence "$C" && has_licence "$TMP/c.same" && ok "the package carries the whole text of LICENSE" || bad "copyright: $(cat "$C")"
if has_licence "$TMP/c.cut"; then bad "a licence with a line missing went unnoticed"; else ok "a licence with a line missing is seen"; fi
cp -a "$G" "$TMP/nolicence"; rm "$TMP/nolicence/LICENSE"
if build "$TMP/nolicence" alpha >/dev/null 2>&1; then bad "a package was built without LICENSE"; else ok "without LICENSE no package is built"; fi

cp -a "$G" "$TMP/copy"
runs_alpha "$TMP/copy" && ok "an untouched copy of the checkout: still runs" || bad "the untouched copy does not run"
cp -a "$G" "$TMP/forgot"; sed -i 's|\tdom/alpha\t|\t-\t|' "$TMP/forgot/catalog.tsv"
if runs_alpha "$TMP/forgot"; then bad "a catalogue that forgets the modules went unnoticed"; else ok "a catalogue that forgets the modules: the package does not run, and the check sees it"; fi

# ---- 2. install / uninstall of one tool
BIN="$TMP/bin"; SHARE="$TMP/share/scripts"; mkdir -p "$BIN" "$TMP/share"
run() { PATH=/usr/bin:/bin BASHCOLLECTION_BIN_DIR="$BIN" BASHCOLLECTION_SHARE_DIR="$SHARE" bash "$G/manage_scripts.sh" "$@" >/dev/null 2>&1; }
run install b-tool; run install alpha
[ "$(files "$SHARE")" = "dom/alpha.sh dom/alpha/mod.sh dom/beta.sh " ] && [ "$("$BIN/alpha")" = "alpha says one" ] \
    && ok "install of single tools: their files only, and they run" || bad "installed: $(files "$SHARE")"
run uninstall alpha
[ "$(files "$SHARE")" = "dom/beta.sh " ] && [ ! -L "$BIN/alpha" ] && [ "$("$BIN/beta")" = beta ] \
    && ok "uninstall of one tool: its files and links go, the neighbour stays" || bad "after uninstall: $(files "$SHARE") / $(ls "$BIN")"
run install
[ "$(files "$SHARE")" = "dom/alpha.sh dom/alpha/mod.sh dom/beta.sh " ] && ok "install of everything: the tools, not the other files of their directories" || bad "full install: $(files "$SHARE")"

# ---- 3. every package of this repository
n=0; wrong=0
while read -r command script aliases modules _; do
    case "$command" in ''|\#*) continue ;; esac
    n=$((n + 1))
    if ! x=$(build "$ROOT" "$command"); then bad "$command: the package does not build"; wrong=1; continue; fi
    pkg=$(find "$x/usr/share" -mindepth 1 -maxdepth 1 -type d -not -name doc -printf '%f\n')
    want="$(basename "$script")"
    [ "$modules" != "-" ] && want="$want"$'\n'"$(cd "$ROOT/$(dirname "$modules")" && find "$(basename "$modules")" -type f -not -path '*/__pycache__/*')"
    got=$(cd "$x/usr/share/$pkg" && find . -type f | sed 's|^\./||')
    if [ "$(sort <<<"$want")" != "$(sort <<<"$got")" ]; then
        bad "$command: the package holds $(diff <(sort <<<"$want") <(sort <<<"$got") | grep '^[<>]' | tr '\n' ' ')"; wrong=1
    fi
    names="$command"; [ "$aliases" != "-" ] && names="$names ${aliases//,/ }"
    [ "$(ls "$x/usr/local/bin" | sort | tr '\n' ' ')" = "$(tr ' ' '\n' <<<"$names" | sort | tr '\n' ' ')" ] || { bad "$command: wrappers $(ls "$x/usr/local/bin" | tr '\n' ' ')"; wrong=1; }
    rm -rf "${x%/x}"
done < "$ROOT/catalog.tsv"
[ "$wrong" = 0 ] && ok "the $n packages of this repository: script, modules and one wrapper per name, nothing else"

# ---- 4. modules found through a link (what 'install' creates in /usr/local/bin)
L="$TMP/links"; mkdir -p "$L/home"
ln -s "$ROOT/network/share-manager/share-manager.sh" "$L/share-manager"
ln -s "$ROOT/network/network-viewer.sh" "$L/network-viewer"
out=$(HOME="$L/home" "$L/share-manager" info 2>&1 </dev/null)
grep -q '^Version: ' <<<"$out" && ! grep -qi 'not found\|non trovato' <<<"$out" && ok "share-manager through a link loads its modules" || bad "share-manager through a link: $out"
out=$("$L/network-viewer" --explain 127.0.0.1 2>&1 </dev/null)
grep -q 'Route Explanation for' <<<"$out" && ok "network-viewer through a link loads its modules" || bad "network-viewer through a link: $out"

[ "$fail" = 0 ] && echo "packaging: PASS" || echo "packaging: FAIL"
exit "$fail"
