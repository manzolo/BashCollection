#!/bin/bash
# one2code writes the files named by its input, and the input may come from anyone: whatever the
# paths say, nothing may be written outside the restore directory. Also: what code2one packs comes
# back identical. Everything happens in a temporary directory.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ONE2CODE="${ONE2CODE:-$ROOT/dev-tools/code2one/one2code.sh}"
CODE2ONE="${CODE2ONE:-$ROOT/dev-tools/code2one/code2one.sh}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
ok() { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; fail=1; }

# "date" is a fake, so that the name of the restore directory is known in advance
mkdir -p "$TMP/bin"
printf '#!/bin/bash\necho 20260101_000000\n' > "$TMP/bin/date"; chmod +x "$TMP/bin/date"
RESTORED=restored_20260101_000000
one2code() { ( cd "$1" && PATH="$TMP/bin:$PATH" bash "$ONE2CODE" "$2" ) > "$1/../out.txt" 2>&1; }
# every file under $TMP/<case>, except the input and the restore directory
outside() { ( cd "$TMP/$1" && find . -type f ! -path "./work/$RESTORED/*" ! -name input.txt ! -name out.txt | sort ); }
mkdir -p "$TMP/lists"

# code2one puts an empty line after each file and one before the next marker, and one2code gives
# them back as part of the content: the comparison is made without the empty lines at the end
without_trailing_blank_lines() { sed -e :a -e '/^\n*$/{$d;N;ba' -e '}' "$1"; }

echo "what code2one packs comes back (but for the empty lines at the end of each file)"
mkdir -p "$TMP/round/work/project/src/deep" "$TMP/round/work/project/docs"
printf 'echo hello\n' > "$TMP/round/work/project/src/main.sh"
printf 'line one\n\nline three\n' > "$TMP/round/work/project/src/deep/notes.txt"
printf '# Title\n' > "$TMP/round/work/project/docs/README.md"
( cd "$TMP/round/work" && bash "$CODE2ONE" -o ../input.txt project ) > /dev/null 2>&1
if [ ! -s "$TMP/round/input.txt" ]; then
    bad "code2one produced nothing"
else
    one2code "$TMP/round/work" ../input.txt; rc=$?
    [ $rc -eq 0 ] && ok "exit 0" || bad "exit $rc"
    for f in src/main.sh src/deep/notes.txt docs/README.md; do
        if [ -f "$TMP/round/work/$RESTORED/project/$f" ] &&
           diff <(without_trailing_blank_lines "$TMP/round/work/project/$f") \
                <(without_trailing_blank_lines "$TMP/round/work/$RESTORED/project/$f") > /dev/null; then
            ok "$f is back with its content"
        else
            bad "$f is missing or differs"
        fi
    done
    n=$(find "$TMP/round/work/$RESTORED" -type f | wc -l)
    [ "$n" -eq 3 ] && ok "three files, no more" || bad "$n files restored, expected 3"
fi

echo "a directory reached through ../ is packed with names that can be restored"
mkdir -p "$TMP/parent/work" "$TMP/parent/project/src"
printf 'echo hello\n' > "$TMP/parent/project/src/main.sh"
( cd "$TMP/parent/work" && bash "$CODE2ONE" -o ../input.txt ../project ) > /dev/null 2>&1
names=$(grep '^=== File: ' "$TMP/parent/input.txt" 2>/dev/null)
[ "$names" = "=== File: project/src/main.sh ===" ] && ok "code2one records project/src/main.sh" || bad "code2one recorded: '$names'"
one2code "$TMP/parent/work" ../input.txt; rc=$?
[ $rc -eq 0 ] && ok "one2code restores it (exit 0)" || bad "one2code exit $rc"
if [ -f "$TMP/parent/work/$RESTORED/project/src/main.sh" ] &&
   diff <(without_trailing_blank_lines "$TMP/parent/project/src/main.sh") \
        <(without_trailing_blank_lines "$TMP/parent/work/$RESTORED/project/src/main.sh") > /dev/null; then
    ok "project/src/main.sh is back with its content"
else
    bad "project/src/main.sh is missing or differs"
fi

echo "the output file is not packed into itself"
mkdir -p "$TMP/self/work"; printf 'echo hello\n' > "$TMP/self/work/main.sh"
( cd "$TMP/self/work" && bash "$CODE2ONE" -o merged.txt . && bash "$CODE2ONE" -o merged.txt . ) > /dev/null 2>&1
names=$(grep '^=== File: ' "$TMP/self/work/merged.txt" 2>/dev/null)
[ "$names" = "=== File: ./main.sh ===" ] && ok "packing the current directory twice gives main.sh only" || bad "packed: $(tr '\n' '|' <<< "$names")"

echo "-i packs the named directories only"
mkdir -p "$TMP/inc/p/src/deep" "$TMP/inc/p/docs" "$TMP/inc/p/my dir"
for f in c.sh src/a.sh src/deep/d.sh docs/b.sh "my dir/e.sh"; do echo "echo $f" > "$TMP/inc/p/$f"; done
packed() { ( cd "$TMP/inc/p" && bash "$CODE2ONE" -o "$TMP/inc/m.txt" "$@" . ) > /dev/null 2>&1; grep '^=== File: ' "$TMP/inc/m.txt" | sed 's/^=== File: //; s/ ===$//' | sort | tr '\n' ' '; }
got=$(packed -i src);          [ "$got" = "./src/a.sh ./src/deep/d.sh " ] && ok "-i src: the files under src, at any depth" || bad "-i src packed: $got"
got=$(packed -i "src,my dir"); [ "$got" = "./my dir/e.sh ./src/a.sh ./src/deep/d.sh " ] && ok "-i with two directories, one with a blank in the name" || bad "-i src,my dir packed: $got"
got=$(packed -i src -e deep);  [ "$got" = "./src/a.sh " ] && ok "-i src -e deep: the excluded directory stays out" || bad "-i src -e deep packed: $got"
got=$(packed);                 [ "$got" = "./c.sh ./docs/b.sh ./my dir/e.sh ./src/a.sh ./src/deep/d.sh " ] && ok "without -i: everything" || bad "without -i packed: $got"

echo "an input that tries to leave the restore directory"
mkdir -p "$TMP/evil/work"
cat > "$TMP/evil/input.txt" <<'INPUT'
=== File: ../escaped-one-level.txt ===
written outside
=== File: good/../../../escaped-through-a-directory.txt ===
written outside
=== File: /absolute/kept-inside.txt ===
absolute
=== File: good/plain.txt ===
plain
=== File: good/..two-dots-in-a-name/fine.txt ===
fine
=== File: .. ===
parent
=== File: ./ ===
nothing
INPUT
outside evil > "$TMP/lists/before.txt"
one2code "$TMP/evil/work" ../input.txt; rc=$?
outside evil > "$TMP/lists/after.txt"
if diff "$TMP/lists/before.txt" "$TMP/lists/after.txt" > "$TMP/lists/new.txt"; then
    ok "no file appeared outside the restore directory"
else
    bad "files appeared outside the restore directory:"; sed 's/^/         /' "$TMP/lists/new.txt"
fi
[ $rc -ne 0 ] && ok "exit status says something was refused ($rc)" || bad "exit 0 with refused entries"
R="$TMP/evil/work/$RESTORED"
[ "$(cat "$R/good/plain.txt" 2>/dev/null)" = plain ] && ok "the ordinary entry is restored" || bad "good/plain.txt is missing"
[ "$(cat "$R/absolute/kept-inside.txt" 2>/dev/null)" = absolute ] && ok "an absolute path is restored inside" || bad "absolute/kept-inside.txt is not inside"
[ "$(cat "$R/good/..two-dots-in-a-name/fine.txt" 2>/dev/null)" = fine ] && ok "a name that only begins with two dots is not refused" || bad "good/..two-dots-in-a-name/fine.txt is missing"
n=$(grep -c 'REFUSED' "$TMP/evil/out.txt")
[ "$n" -eq 4 ] && ok "the four bad entries are named as refused" || { bad "$n entries refused, expected 4"; sed 's/^/         /' "$TMP/evil/out.txt"; }

echo "a restore directory that is already there, as a link to somewhere else"
mkdir -p "$TMP/link/work" "$TMP/link/elsewhere"
ln -s ../elsewhere "$TMP/link/work/$RESTORED"
printf '=== File: good/plain.txt ===\nplain\n' > "$TMP/link/input.txt"
one2code "$TMP/link/work" ../input.txt; rc=$?
[ $rc -ne 0 ] && ok "refused (exit $rc)" || bad "exit 0"
[ -z "$(ls -A "$TMP/link/elsewhere")" ] && ok "nothing was written through the link" || bad "written through the link: $(ls -A "$TMP/link/elsewhere")"

echo "a .one2code_temp of the user in the current directory"
mkdir -p "$TMP/temp/work/.one2code_temp"; echo mine > "$TMP/temp/work/.one2code_temp/keep.txt"
printf '=== File: good/plain.txt ===\nplain\n' > "$TMP/temp/input.txt"
one2code "$TMP/temp/work" ../input.txt
[ "$(cat "$TMP/temp/work/.one2code_temp/keep.txt" 2>/dev/null)" = mine ] && ok "it is left alone" || bad "it was removed"

if [ $fail -eq 0 ]; then echo "one2code confinement: PASS"; else echo "one2code confinement: FAIL"; exit 1; fi
