#!/bin/bash
# "build" and "publish" of manage_scripts.sh, on a made-up checkout. No network: ssh and scp
# are stand-ins that write down how they were called and fail when told to.
# Looks for:
#   build    stdout is the path of the .deb and nothing else, the log is on stderr; an unknown
#            name or a failing dpkg-deb gives a non-zero status and an empty stdout
#   publish  uploads the file that was just built (not a higher version lying in the staging
#            area), then imports; a failed connection, upload, import or build gives a non-zero
#            status, and a failed build reaches neither ssh nor scp
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
INSTALLER="${INSTALLER:-$ROOT/manage_scripts.sh}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
ok()   { echo "  ok   $1"; }
bad()  { echo "  FAIL $1"; fail=1; }

R="$TMP/repo"; PK="$TMP/packages"; MOCK="$TMP/mock"; CALLS="$TMP/calls"
mkdir -p "$R/dom" "$PK" "$MOCK"
printf '#!/bin/bash\n# PKG_NAME: alpha\n# PKG_VERSION: 1.0.0\n# PKG_DESCRIPTION: made up\necho alpha\n' > "$R/dom/alpha.sh"; chmod +x "$R/dom/alpha.sh"
printf 'alpha\tdom/alpha.sh\t-\t-\t-\n' > "$R/catalog.tsv"
cp "$INSTALLER" "$R/manage_scripts.sh"
cp "$ROOT/LICENSE" "$R/LICENSE"

# The stand-ins. FAIL_SSH_CONNECT, FAIL_SCP, FAIL_IMPORT, FAIL_DPKG make one of them fail;
# FAIL_REMOVE names the package whose removal fails.
cat > "$MOCK/ssh" <<'M'
#!/bin/bash
echo "ssh $*" >> "$CALLS"
case "$*" in
    *"echo 'Connected'"*) [ -n "${FAIL_SSH_CONNECT:-}" ] && exit 255 ;;
    *"repo.sh import"*)   [ -n "${FAIL_IMPORT:-}" ] && { echo "repo.sh: index broken"; exit 1; } ;;
    *"repo.sh remove '${FAIL_REMOVE:-no package}'"*) echo "repo.sh: no such package"; exit 1 ;;
esac
exit 0
M
cat > "$MOCK/scp" <<'M'
#!/bin/bash
echo "scp $*" >> "$CALLS"
[ -n "${FAIL_SCP:-}" ] && exit 1
exit 0
M
REAL_DPKG_DEB=$(command -v dpkg-deb)
cat > "$MOCK/dpkg-deb" <<M
#!/bin/bash
if [ -n "\${FAIL_DPKG:-}" ]; then echo "dpkg-deb: error: made-up failure" >&2; exit 2; fi
exec "$REAL_DPKG_DEB" "\$@"
M
chmod +x "$MOCK"/*

# run ARGS...: the manager with the stand-ins first in PATH; sets OUT (stdout), ERR, RC
run() {
    : > "$CALLS"
    OUT=$(env -u SUDO_USER PATH="$MOCK:$PATH" CALLS="$CALLS" REMOTE_SERVER=repo@test.invalid REMOTE_REPO_PATH=/srv/repo \
          BASHCOLLECTION_PACKAGES_DIR="$PK" bash "$R/manage_scripts.sh" "$@" 2>"$TMP/err"); RC=$?
    ERR=$(sed 's/\x1b\[[0-9;]*m//g' "$TMP/err"); OUT=$(sed 's/\x1b\[[0-9;]*m//g' <<<"$OUT")
}
called() { grep -c "^$1" "$CALLS"; }

# ---- build
run build alpha
[ "$RC" = 0 ] && [ "$OUT" = "$PK/alpha_1.0.0_all.deb" ] && [ -f "$OUT" ] \
    && ok "build: stdout is the path of the package, one line, and the file is there" || bad "build: rc=$RC stdout=[$OUT]"
grep -q "Building package" <<<"$ERR" && ok "build: the log is on stderr" || bad "build: stderr=[$ERR]"
[ "$(called ssh)" = 0 ] && [ "$(called scp)" = 0 ] && ok "build: no ssh, no scp" || bad "build reached the network: $(cat "$CALLS")"
run build nope
[ "$RC" != 0 ] && [ -z "$OUT" ] && ok "build of an unknown name: fails, stdout empty" || bad "build nope: rc=$RC stdout=[$OUT]"
rm -f "$PK"/*.deb
FAIL_DPKG=1 run build alpha
[ "$RC" != 0 ] && [ -z "$OUT" ] && [ -z "$(ls -A "$PK")" ] && grep -q "made-up failure" <<<"$ERR" \
    && ok "build with a failing dpkg-deb: fails, stdout empty, no package left, the error is shown" || bad "failing dpkg-deb: rc=$RC stdout=[$OUT] left=[$(ls -A "$PK")]"
run build alpha
[ "$RC" = 0 ] && [ -f "$PK/alpha_1.0.0_all.deb" ] && ok "the same build with dpkg-deb working: passes" || bad "control build: rc=$RC"

# ---- publish
echo stale > "$PK/alpha_9.9.9_all.deb"      # a higher version from another day
run publish alpha
[ "$RC" = 0 ] && ok "publish: succeeds when connection, upload and import do" || bad "publish: rc=$RC [$OUT]"
[ "$(grep '^scp' "$CALLS")" = "scp $PK/alpha_1.0.0_all.deb repo@test.invalid:/srv/repo/packages/" ] \
    && ok "publish: uploads the package just built, not the higher version in the staging area" || bad "scp calls: $(grep '^scp' "$CALLS")"
grep -q "^ssh repo@test.invalid cd '/srv/repo' && ./repo.sh import" "$CALLS" && ok "publish: then imports on the server" || bad "ssh calls: $(grep '^ssh' "$CALLS")"

FAIL_SSH_CONNECT=1 run publish alpha
[ "$RC" != 0 ] && [ "$(called scp)" = 0 ] && ok "publish, server unreachable: fails, nothing uploaded" || bad "unreachable: rc=$RC $(cat "$CALLS")"
FAIL_SCP=1 run publish alpha
[ "$RC" != 0 ] && ! grep -q "repo.sh import" "$CALLS" && ok "publish, upload fails: fails, no import" || bad "failed upload: rc=$RC $(cat "$CALLS")"
FAIL_IMPORT=1 run publish alpha
[ "$RC" != 0 ] && grep -q "index broken" <<<"$OUT" && ok "publish, import fails: fails and shows what the server said" || bad "failed import: rc=$RC [$OUT]"
FAIL_DPKG=1 run publish alpha
[ "$RC" != 0 ] && [ ! -s "$CALLS" ] && ok "publish, build fails: fails, neither ssh nor scp is reached" || bad "failed build: rc=$RC $(cat "$CALLS")"
run publish alp
[ "$RC" != 0 ] && [ ! -s "$CALLS" ] && ok "publish of a partial name: fails, nothing reached" || bad "partial name: rc=$RC $(cat "$CALLS")"
run publish alpha
[ "$RC" = 0 ] && ok "the same publish with nothing failing: passes" || bad "control publish: rc=$RC"

# ---- publish without a name: all the tools, from the menu (answer 1), deployed at once
all() { run publish <<< 1; }
export AUTO_DEPLOY=true
rm -f "$PK"/*.deb
all
[ "$RC" = 0 ] && [ "$(called scp)" = 1 ] && ok "publish of all: builds, uploads and succeeds" || bad "publish all: rc=$RC $(cat "$CALLS")"
FAIL_SCP=1 all
[ "$RC" != 0 ] && ok "publish of all, upload fails: fails" || bad "publish all, failed upload: rc=$RC"
FAIL_IMPORT=1 all
[ "$RC" != 0 ] && ok "publish of all, import fails: fails" || bad "publish all, failed import: rc=$RC"
FAIL_DPKG=1 all
[ "$RC" != 0 ] && [ "$(called scp)" = 0 ] && ok "publish of all, build fails: fails, nothing uploaded" || bad "publish all, failed build: rc=$RC $(cat "$CALLS")"
# the staging area cannot be written and holds a package of the same name from another day
echo stale > "$PK/alpha_1.0.0_all.deb"; chmod a-w "$PK" "$PK/alpha_1.0.0_all.deb"
all
chmod u+w "$PK" "$PK/alpha_1.0.0_all.deb"
if [ "$(id -u)" = 0 ]; then ok "(root writes anywhere: the read-only staging area is not tried)"
else [ "$RC" != 0 ] && [ "$(called scp)" = 0 ] && ok "publish of all, staging area not writable: fails, the stale package is not uploaded" || bad "read-only staging: rc=$RC $(cat "$CALLS")"; fi
rm -f "$PK"/*.deb
all
[ "$RC" = 0 ] && ok "the same publish of all with nothing failing: passes" || bad "control publish all: rc=$RC"
unset AUTO_DEPLOY

# ---- unpublish
run unpublish alpha
[ "$RC" = 0 ] && grep -q "^ssh repo@test.invalid cd '/srv/repo' && ./repo.sh remove 'alpha'" "$CALLS" \
    && ok "unpublish: removes the package on the server and succeeds" || bad "unpublish: rc=$RC $(cat "$CALLS")"
# the server imports its whole packages directory at every publish: a file left there puts the
# package back. What the server is asked is run here, on a made-up directory
SRV="$TMP/srv/repo"; mkdir -p "$SRV/packages"
for f in alpha_1.0.0_all.deb alpha_0.9.0_all.deb alpha-extra_1.0.0_all.deb beta_1.0.0_all.deb; do : > "$SRV/packages/$f"; done
printf '#!/bin/bash\nexit 0\n' > "$SRV/repo.sh"; chmod +x "$SRV/repo.sh"
asked=$(sed -n "s|^ssh repo@test.invalid \(cd '/srv/repo' && ./repo.sh remove .*\)$|\1|p" "$CALLS" | tail -1)
( cd "$TMP" && bash -c "${asked//\/srv\/repo/$SRV}" ) > /dev/null 2>&1
[ "$(ls "$SRV/packages" | tr '\n' ' ')" = "alpha-extra_1.0.0_all.deb beta_1.0.0_all.deb " ] \
    && ok "unpublish: every version of the package leaves the directory the server imports from, the others stay" \
    || bad "left in the import directory: $(ls "$SRV/packages" | tr '\n' ' ') (asked: $asked)"
run unpublish "alpha'; touch $TMP/ran-as-code; '"
[ "$RC" != 0 ] && [ ! -e "$TMP/ran-as-code" ] && ! grep -q "repo.sh remove" "$CALLS" && ok "unpublish of something that is not a package name: refused, the server is not asked" || bad "odd name: rc=$RC $(cat "$CALLS")"
FAIL_REMOVE=alpha run unpublish alpha
[ "$RC" != 0 ] && grep -q "no such package" <<<"$OUT" && ok "unpublish, removal fails: fails and shows what the server said" || bad "failed removal: rc=$RC [$OUT]"
FAIL_REMOVE=beta run unpublish alpha beta gamma
[ "$RC" != 0 ] && [ "$(grep -c 'repo.sh remove' "$CALLS")" = 3 ] && grep -q "Removed 2 package" <<<"$OUT" \
    && ok "unpublish of three, one fails: the other two are removed, and it fails" || bad "one of three: rc=$RC [$OUT]"
FAIL_SSH_CONNECT=1 run unpublish alpha
[ "$RC" != 0 ] && ! grep -q "repo.sh remove" "$CALLS" && ok "unpublish, server unreachable: fails, nothing removed" || bad "unreachable: rc=$RC $(cat "$CALLS")"

[ "$fail" = 0 ] && echo "publish: PASS" || echo "publish: FAIL"
exit "$fail"
