#!/usr/bin/env bash
# manzolo-app: the list, the recipes and the actions, on a system made of files.
#
# Nothing is installed and nothing needs root: MANZOLO_APP_ROOT points the tool to a
# directory built here (os-release, /usr/local/bin, apt lists, state), dpkg-query,
# apt-cache and snap are stand-ins, and the real recipes only run with --dry-run.
# What runs for real are the recipes of this test, which touch files in the sandbox.
#
#   bash tests/manzolo-app/test.sh             on the sources
#   PKG_BIN=/usr/local/bin/manzolo-app bash …  on the installed package (CI)
#   UPDATE_EXPECTED=1 bash …                   rewrite expected/ from the current output
#
# Every defect the tool must see is put into a copy; the same copy without the
# defect is checked first, so a test that fails for another reason does not pass.
set -u

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
here="$repo_dir/tests/manzolo-app"
T=$(mktemp -d) || exit 1
[ -d "$T" ] || exit 1
trap 'rm -rf "$T"' EXIT

pass=0
fail=0
ok()  { pass=$((pass + 1)); echo "  ok    $1"; }
bad() { fail=$((fail + 1)); echo "  FAIL  $1"; [ $# -gt 1 ] && printf '%s\n' "$2" | sed 's/^/          /'; }

# ---- the tool under test: outside any checkout, so that it finds only what it is told
if [ -n "${PKG_BIN:-}" ]; then
    APP=("$PKG_BIN")
else
    mkdir -p "$T/tool"
    cp "$repo_dir/system/manzolo-app/manzolo-app.sh" "$T/tool/"
    cp -R "$repo_dir/system/manzolo-app/manzolo-app" "$T/tool/"
    APP=(bash "$T/tool/manzolo-app.sh")
fi
real_recipes="$repo_dir/system/manzolo-app/manzolo-app/recipes"

# ---- a checkout: four tools in three domains
R="$T/repo"
mkdir -p "$R/system/alpha" "$R/disk" "$R/vm" "$R/system/nvidia"
tool() {   # path name version description
    printf '#!/bin/bash\n# PKG_NAME: %s\n# PKG_VERSION: %s\n# PKG_DESCRIPTION: %s\n' "$2" "$3" "$4" > "$R/$1"
}
tool system/alpha/alpha.sh alpha 1.2.0 "The first tool"
tool disk/beta.sh beta-pkg 2.0.0 "The second tool"
tool vm/gamma.sh gamma 0.1.0 "The third tool"
tool system/nvidia/nvidia-manager.sh nvidia-manager 1.3.0 "Interactive NVIDIA driver and GPU management tool"
cat > "$R/catalog.tsv" <<'EOF'
# command	script	aliases	modules	ci
alpha	system/alpha/alpha.sh	al	-	pkg
beta	disk/beta.sh	beta-pkg	-	pkg
gamma	vm/gamma.sh	-	-	lint
nvidia-manager	system/nvidia/nvidia-manager.sh	-	-	pkg
EOF
cat > "$R/manage_scripts.sh" <<EOF
#!/bin/bash
echo "\$*" >> "$T/manage.log"
EOF
chmod +x "$R/manage_scripts.sh"

# ---- a system: Ubuntu noble; alpha linked from the checkout, beta an older package
S="$T/root"
mkdir -p "$S/etc/apt/sources.list.d" "$S/usr/local/bin" "$S/var/lib/apt/lists" "$S/opt"
ubuntu() { printf 'ID=ubuntu\nVERSION_CODENAME=noble\nUBUNTU_CODENAME=noble\n' > "$S/etc/os-release"; }
ubuntu
cp "$R/system/alpha/alpha.sh" "$S/opt/alpha.sh"
ln -s "$S/opt/alpha.sh" "$S/usr/local/bin/alpha"
printf '#!/bin/bash\n# beta-pkg wrapper - v1.9.0\nexec /usr/share/beta-pkg/beta.sh "$@"\n' > "$S/usr/local/bin/beta"

# ---- stand-ins: what dpkg, apt and snap know is what these files say
mkdir -p "$T/stubs" "$T/home"
: > "$T/dpkg.txt"         # lines "package version"
: > "$T/candidates.txt"   # packages apt can install
cat > "$T/stubs/dpkg-query" <<EOF
#!/bin/bash
# a third word "hold" makes the package one on hold (hi), still installed
while read -r pkg ver hold; do
    if [ -n "\$hold" ]; then printf 'hi \t%s\t%s\n' "\$pkg" "\$ver"; else printf 'ii \t%s\t%s\n' "\$pkg" "\$ver"; fi
done < "$T/dpkg.txt"
printf 'rc \tgone-pkg\t1.0\n'    # removed, configuration left: not installed
EOF
cat > "$T/stubs/apt-cache" <<EOF
#!/bin/bash
[ "\$1" = policy ] || exit 0
if grep -qxF "\$2" "$T/candidates.txt"; then echo "  Candidate: 9.9"; else echo "  Candidate: (none)"; fi
EOF
# apt-get update "downloads" the index the test prepared, when there is one; without
# it the update fails, as on a machine that is not on line
cat > "$T/stubs/apt-get" <<EOF
#!/bin/bash
echo "\$*" >> "$T/apt-get.log"
[ "\$1" = update ] || exit 0
[ -f "$T/index.txt" ] || { echo "E: could not resolve ubuntu-repo.manzolo.it"; exit 100; }
cp "$T/index.txt" "$S/var/lib/apt/lists/ubuntu-repo.manzolo.it_dists_noble_main_binary-all_Packages"
EOF
cat > "$T/stubs/snap" <<EOF
#!/bin/bash
# "snap get system snapshots.automatic.retention" answers what the file says
if [ "\$1" = get ] && [ -f "$T/snap-retention.txt" ]; then cat "$T/snap-retention.txt"; exit 0; fi
exit 1
EOF
chmod +x "$T/stubs/"*

SANDBOX="$T/sandbox"
mkdir -p "$SANDBOX"
export SANDBOX

# The tool, on that system. Every setting is passed here and nowhere else.
app() {
    ( cd "$T" && env -i PATH="$T/stubs:/usr/bin:/bin" HOME="$T/home" NO_COLOR=1 SUDO_USER=tester \
        MANZOLO_APP_ROOT="$S" SANDBOX="$SANDBOX" \
        ${APP_REPO+MANZOLO_REPO="$APP_REPO"} \
        ${APP_RECIPES+MANZOLO_APP_RECIPES_DIR="$APP_RECIPES"} \
        "${APP[@]}" "$@" 2>&1 )
}
APP_REPO="$R"

# expect NAME STATUS TEXT ARGS...: the exit status, and TEXT somewhere in the output
expect() {
    local name="$1" status="$2" text="$3" out rc
    shift 3
    out=$(app "$@" </dev/null); rc=$?
    if [ "$rc" -ne "$status" ]; then
        bad "$name" "exit $rc, expected $status"$'\n'"$out"
    elif [ -n "$text" ] && [[ "$out" != *"$text"* ]]; then
        bad "$name" "no '$text' in:"$'\n'"$out"
    else
        ok "$name"
    fi
}
refuse() {   # the opposite: TEXT must not be there
    local name="$1" text="$2" out
    shift 2
    out=$(app "$@" </dev/null)
    if [[ "$out" == *"$text"* ]]; then bad "$name" "'$text' in:"$'\n'"$out"; else ok "$name"; fi
}
# same NAME FILE ARGS...: the output is the file in expected/, the paths of this run aside
same() {
    local name="$1" file="$here/expected/$2" out rc
    shift 2
    if [ -n "${LIST_FROM:-}" ] && [ "${1:-} ${2:-}" = "list --tools" ]; then
        # how expected/list-tools*.txt were made: LIST_FROM is manzolo-app.sh 1.1.0 with
        # its INSTALL_DIR set to "$MANZOLO_APP_ROOT/usr/local/bin" (it had no "list" word)
        shift 2
        out=$(cd "$T" && env -i PATH="/usr/bin:/bin" HOME="$T/home" NO_COLOR=1 MANZOLO_APP_ROOT="$S" \
            MANZOLO_REPO="$R" bash "$LIST_FROM" "$@" 2>&1 </dev/null | sed -e "s|$R|REPO|g" -e "s|$S|ROOT|g")
    else
        out=$(app "$@" </dev/null); rc=$?
        if [ "$rc" -ne 0 ]; then
            bad "$name" "exit $rc"$'\n'"$out"; return
        fi
        out=$(printf '%s\n' "$out" | sed -e "s|$R|REPO|g" -e "s|$S|ROOT|g")
    fi
    if [ -n "${UPDATE_EXPECTED:-}" ]; then
        printf '%s\n' "$out" > "$file"; ok "$name (written)"
    elif [ "$out" == "$(cat "$file" 2>/dev/null)" ]; then
        ok "$name"
    else
        bad "$name" "$(diff <(printf '%s\n' "$out") "$file")"
    fi
}

echo "== the list of the tools is the one manzolo-app 1.1.0 printed"
# expected/list-tools.txt was written by the 1.1.0 script on this same system
same "list --tools" list-tools.txt list --tools
same "list --tools -m" list-tools-missing.txt list --tools -m
same "list --tools SEARCH" list-tools-search.txt list --tools second
expect "the 1.x form, options with no command" 0 "1 shown" -i first
expect "--help" 0 "uninstall" --help
expect "an unknown option" 2 "Unknown option" list --bogus

echo "== the real recipes: no defect, and the commands they would run"
expect "check" 0 "6 recipes, no defect" check
for recipe in "$real_recipes"/*.sh; do
    name=$(basename "$recipe" .sh)
    same "install --dry-run $name" "$name.install.txt" install --dry-run "$name"
    same "uninstall --dry-run $name" "$name.uninstall.txt" uninstall --dry-run --force "$name"
done
same "uninstall --dry-run --purge docker" docker.purge.txt uninstall --dry-run --force --purge docker
same "show docker" docker.show.txt show docker
# everything the dry-runs and the previews above could have written is under the root
# of the test, in the log of manage_scripts.sh or in the sandbox: all still empty
left=$(find "$S/etc" "$S/var" "$SANDBOX" -type f ! -name os-release 2>/dev/null; cat "$T/manage.log" 2>/dev/null)
if [ -z "$left" ]; then ok "the dry-runs and show wrote nothing and called nothing"; else bad "the dry-runs and show wrote nothing and called nothing" "$left"; fi

echo "== what a recipe finds on the system"
echo "docker.io 24.0" > "$T/dpkg.txt"
expect "the Docker of the distribution is there: removed first, and said" 0 "+ apt-get remove -y docker.io" install --dry-run docker
: > "$T/dpkg.txt"
refuse "it is not there: nothing to remove" "apt-get remove" install --dry-run docker
echo "docker-ce 5:29.0 hold" > "$T/dpkg.txt"
expect "a package on hold is installed" 0 "docker is already installed (5:29.0)" install --dry-run docker
: > "$T/dpkg.txt"
echo no > "$T/snap-retention.txt"
expect "snap keeps no snapshot: multipass is not removed without --purge" 1 "would delete the instances" uninstall --dry-run --force multipass
refuse "…no command printed" "+ snap remove" uninstall --dry-run --force multipass
expect "…with --purge it is" 0 "+ snap remove --purge multipass" uninstall --dry-run --force --purge multipass
rm -f "$T/snap-retention.txt"
repo_state() { app list --recipes manzolo-repo </dev/null | grep -c '✓'; }
src="$S/etc/apt/sources.list.d"
is() { if [ "$(repo_state)" = "$2" ]; then ok "$1"; else bad "$1" "$(app list --recipes manzolo-repo)"; fi; }
is "manzolo-repo: no file, not configured" 0
echo "# deb https://ubuntu-repo.manzolo.it/ noble main" > "$src/manzolo.list"
is "…a commented line is not a repository" 0
printf 'Types: deb\nURIs: https://ubuntu-repo.manzolo.it/\nSuites: noble\nEnabled: no\n' > "$src/manzolo.sources"
is "…nor a disabled entry" 0
echo "deb https://ubuntu-repo.manzolo.it/ noble main" > "$src/manzolo.list.save"
is "…nor a .save copy" 0
printf 'Types: deb\nURIs: https://ubuntu-repo.manzolo.it/\nSuites: noble\n' > "$src/manzolo.sources"
is "…an active entry is" 1
rm -f "$src"/manzolo.*

echo "== where a recipe may run"
expect "ubuntu: accepted" 0 "linux/ubuntu" install --dry-run docker
printf 'ID=linuxmint\nID_LIKE="ubuntu debian"\nVERSION_CODENAME=wilma\nUBUNTU_CODENAME=noble\n' > "$S/etc/os-release"
expect "built on ubuntu: its repository, its codename" 0 "Suites: noble" install --dry-run docker
printf 'ID=debian\nVERSION_CODENAME=trixie\n' > "$S/etc/os-release"
expect "debian: accepted by docker" 0 "linux/debian" install --dry-run docker
expect "debian: manzolo-repo takes the newest suite" 0 "Suites: resolute" install --dry-run manzolo-repo
refuse "…not the codename of debian" "dists/trixie" install --dry-run manzolo-repo
expect "debian: nvidia-driver accepted" 0 "nvidia-manager install-driver" install --dry-run nvidia-driver
expect "debian: nvidia-container-toolkit accepted" 0 "nvidia-manager install-toolkit" install --dry-run nvidia-container-toolkit
# a requirement that refuses debian: on a copy, manzolo-repo for ubuntu only
M="$T/ubuntu-only"
rm -rf "$M"; cp -R "$real_recipes" "$M"
sed -i 's/^# RECIPE_DISTROS:.*/# RECIPE_DISTROS: ubuntu/' "$M/manzolo-repo.sh"
APP_RECIPES="$M" expect "debian: a recipe whose requirement refuses it is refused whole" 1 "this recipe is for ubuntu" install --dry-run nvidia-container-toolkit
APP_RECIPES="$M" refuse "…before its first requirement is installed" "install docker" install --dry-run nvidia-container-toolkit
printf 'ID=manzolo\nID_LIKE=debian\nVERSION_ID="0.4.0"\n' > "$S/etc/os-release"
expect "built on debian with no codename: docker refused" 1 "names no release" install --dry-run docker
refuse "…before anything is changed" "apt-get" install --dry-run docker
expect "…manzolo-repo does not need it" 0 "Suites: resolute" install --dry-run manzolo-repo
printf 'ID=fedora\nVERSION_CODENAME=\n' > "$S/etc/os-release"
expect "fedora: refused" 1 "this recipe is for ubuntu debian, this system is fedora" install --dry-run docker
refuse "fedora: no command printed" "apt-get" install --dry-run docker
ubuntu

echo "== a defect in a recipe is seen (each on a copy of the real ones)"
mutate() {   # name, expected message, then the command that spoils the copy in $M
    local name="$1" text="$2"
    shift 2
    M="$T/mutant"
    rm -rf "$M"; cp -R "$real_recipes" "$M"
    APP_RECIPES="$M" expect "copy as it is: accepted ($name)" 0 "no defect" check
    "$@"
    APP_RECIPES="$M" expect "$name" 1 "$text" check
}
m_nofunc()  { sed -i 's/^recipe_uninstall()/recipe_removed()/' "$M/docker.sh"; }
m_ghost()   { sed -i 's/^# RECIPE_REQUIRES:.*/# RECIPE_REQUIRES: ghost/' "$M/libvirt.sh"; }
m_name()    { sed -i 's/^# RECIPE_NAME:.*/# RECIPE_NAME: podman/' "$M/docker.sh"; }
m_version() { sed -i 's/^# RECIPE_VERSION:.*/# RECIPE_VERSION: 1.0/' "$M/multipass.sh"; }
m_header()  { sed -i '/^# RECIPE_PURGES:/d' "$M/multipass.sh"; }
m_circle()  { sed -i 's/^# RECIPE_REQUIRES:.*/# RECIPE_REQUIRES: nvidia-container-toolkit/' "$M/docker.sh"; }
m_syntax()  { echo 'recipe_extra() {' >> "$M/libvirt.sh"; }
m_tool()    { sed 's/^# RECIPE_NAME:.*/# RECIPE_NAME: alpha/' "$M/multipass.sh" > "$M/alpha.sh"; }
mutate "a function is missing" "docker: function recipe_uninstall is missing" m_nofunc
mutate "a requirement that is not a recipe" "libvirt: requires 'ghost', which is not a recipe" m_ghost
mutate "the name is not the file" "docker: RECIPE_NAME is 'podman', the file is docker.sh" m_name
mutate "the version is not an integer" "multipass: RECIPE_VERSION is '1.0'" m_version
mutate "a header line is missing" "multipass: header RECIPE_PURGES is missing" m_header
mutate "requirements in a circle" "go round in a circle" m_circle
mutate "a syntax error" "libvirt: syntax error" m_syntax
mutate "a recipe with the name of a tool" "alpha: a tool has this name too" m_tool

echo "== installing and removing for real (recipes that touch files in a sandbox)"
F="$T/recipes"
mkdir -p "$F"
recipe() {   # name requires purges, body on stdin
    {
        printf '# RECIPE_NAME: %s\n# RECIPE_VERSION: 1\n# RECIPE_DESCRIPTION: test recipe %s\n' "$1" "$1"
        printf '# RECIPE_CATEGORY: test\n# RECIPE_DISTROS: ubuntu\n# RECIPE_REQUIRES: %s\n# RECIPE_PURGES: %s\n' "$2" "$3"
        cat
    } > "$F/$1.sh"
}
recipe base - "$SANDBOX/base.data" <<'EOF'
recipe_check()     { [ -f "$SANDBOX/base.installed" ] || return 1; echo 7.1; }
recipe_install()   {
    run touch "$SANDBOX/base.installed"; run touch "$SANDBOX/base.data"
    run_sh "printf 'a b\n' | tr a-z A-Z > '$SANDBOX/base.piped'"
    write_file /etc/base.conf <<CONF
name = base
user = $(target_user)
CONF
}
recipe_verify()    { run test -f "$SANDBOX/base.installed"; }
recipe_uninstall() { run rm -f "$SANDBOX/base.installed"; if [ "$PURGE" -eq 1 ]; then run rm -f "$SANDBOX/base.data"; fi; }
EOF
recipe top base - <<'EOF'
recipe_check()     { [ -f "$SANDBOX/top.installed" ]; }
recipe_install()   { run test -f "$SANDBOX/base.installed"; run touch "$SANDBOX/top.installed"; }
recipe_verify()    { run test -f "$SANDBOX/top.installed"; }
recipe_uninstall() { run rm -f "$SANDBOX/top.installed"; }
EOF
recipe broken - - <<'EOF'
recipe_check()     { [ -f "$SANDBOX/broken.installed" ]; }
recipe_install()   { run touch "$SANDBOX/broken.before"; run_sh "false | cat"; run touch "$SANDBOX/broken.installed"; }
recipe_verify()    { :; }
recipe_uninstall() { :; }
EOF
recipe liar - - <<'EOF'
recipe_check()     { return 1; }
recipe_install()   { run true; }
recipe_verify()    { :; }
recipe_uninstall() { :; }
EOF
recipe slow - - <<'EOF'
recipe_check()     { [ -f "$SANDBOX/slow.installed" ]; }
recipe_install()   { run touch "$SANDBOX/slow.installed"; ( sleep 3; touch "$SANDBOX/slow.ready" ) >/dev/null 2>&1 & }
recipe_verify()    { run_wait 20 test -f "$SANDBOX/slow.ready"; }
recipe_uninstall() { run rm -f "$SANDBOX/slow.installed" "$SANDBOX/slow.ready"; }
EOF
recipe never - - <<'EOF'
recipe_check()     { [ -f "$SANDBOX/never.installed" ]; }
recipe_install()   { run touch "$SANDBOX/never.installed"; }
recipe_verify()    { run_wait 2 test -f "$SANDBOX/never.ready"; }
recipe_uninstall() { run rm -f "$SANDBOX/never.installed"; }
EOF
recipe shaky - - <<'EOF'
recipe_check()     { [ -f "$SANDBOX/shaky.installed" ]; }
recipe_install()   { run touch "$SANDBOX/shaky.installed"; }
recipe_verify()    { run false; }
recipe_uninstall() { run rm -f "$SANDBOX/shaky.installed"; }
EOF
APP_RECIPES="$F"
state="$S/var/lib/manzolo-app/recipes"
there()  { if [ -e "$2" ]; then ok "$1"; else bad "$1" "missing: $2"; fi; }
absent() { if [ -e "$2" ]; then bad "$1" "still there: $2"; else ok "$1"; fi; }

expect "the test recipes are valid" 0 "no defect" check
expect "--dry-run prints the commands, the requirement first" 0 "▶ install base" install --dry-run top
absent "--dry-run installs nothing" "$SANDBOX/base.installed"
expect "no terminal and no -y: it does not go on" 1 "Not a terminal" install top
absent "…and nothing was installed" "$SANDBOX/base.installed"

out=$(app install -y top); rc=$?
if [ "$rc" -eq 0 ] && [[ "$out" == *"install base"*"required by top"*"install top"* ]]; then
    ok "install top: base first, as its requirement"
else
    bad "install top: base first, as its requirement" "exit $rc"$'\n'"$out"
fi
there "base is installed" "$SANDBOX/base.installed"
there "top is installed" "$SANDBOX/top.installed"
there "the version of the recipe is recorded" "$state/top"
if [ "$(cat "$SANDBOX/base.piped" 2>/dev/null)" = "A B" ]; then ok "run_sh ran the pipeline"; else bad "run_sh ran the pipeline"; fi
if [ "$(cat "$S/etc/base.conf" 2>/dev/null)" = $'name = base\nuser = tester' ]; then
    ok "write_file wrote the file, for the user who called sudo"
else
    bad "write_file wrote the file, for the user who called sudo" "$(cat "$S/etc/base.conf" 2>&1)"
fi
expect "it shows as installed, with the version recipe_check printed" 0 "(7.1)" list --recipes -i base
expect "installed already: nothing runs" 0 "base is already installed" install -y base
refuse "installed already: no command" "+ touch" install -y base

sed -i 's/^# RECIPE_VERSION:.*/# RECIPE_VERSION: 2/' "$F/base.sh"
expect "the recipe changed after the installation: flagged" 0 "[installed by recipe r1]" list --recipes base
expect "…and install runs it again" 0 "+ touch" install -y base
if [ "$(cut -d' ' -f1 "$state/base")" = "2" ]; then ok "the new version is recorded"; else bad "the new version is recorded" "$(cat "$state/base")"; fi

expect "base is required by top: not removed alone" 1 "base is required by top" uninstall -y base
there "…and it is still there" "$SANDBOX/base.installed"
out=$(app uninstall -y base top); rc=$?
if [ "$rc" -eq 0 ] && [[ "$out" == *"uninstall top"*"uninstall base"* ]]; then
    ok "uninstall base top: top first"
else
    bad "uninstall base top: top first" "exit $rc"$'\n'"$out"
fi
absent "base is removed" "$SANDBOX/base.installed"
absent "its record is removed" "$state/base"
there "without --purge the data stay" "$SANDBOX/base.data"

app install -y base >/dev/null
expect "--purge with no terminal and no -y: it does not go on" 1 "Not a terminal" uninstall --purge base
there "…and the data are still there" "$SANDBOX/base.data"
expect "--purge -y" 0 "base removed" uninstall --purge -y base
absent "--purge deletes the data" "$SANDBOX/base.data"

expect "a command fails: the recipe stops there" 1 "the installation stopped" install -y broken
there "the command before the failure ran" "$SANDBOX/broken.before"
absent "the command after the failure did not" "$SANDBOX/broken.installed"
absent "a failed installation is not recorded" "$state/broken"
expect "every command ends well but the software is not there" 1 "recipe_check does not find it" install -y liar
expect "installed, but the verification fails" 1 "the verification failed" install -y shaky
expect "…it shows as not completed, not as installed" 0 "installation not completed" list --recipes shaky
expect "…and install runs the recipe again instead of skipping it" 1 "+ touch" install -y shaky
sed -i 's/run false/run true/' "$F/shaky.sh"
expect "…once it verifies, it is installed" 0 "shaky installed and verified" install -y shaky
refuse "…and the mark is gone" "not completed" list --recipes shaky
expect "a service that answers after three seconds: run_wait waits for it" 0 "slow installed and verified" install -y slow
expect "a service that never answers: run_wait gives up" 1 "the verification failed" install -y never
expect "one fails: what follows is not installed" 1 "what comes after broken" install -y broken base
absent "…base was not installed" "$SANDBOX/base.installed"
unset APP_RECIPES

echo "== the tools: from apt when the package is there, from the checkout otherwise"
: > "$T/manage.log"
expect "gamma, not in apt: from the checkout" 0 "manage_scripts.sh install gamma" install --dry-run gamma
echo gamma > "$T/candidates.txt"
expect "gamma, in apt: apt-get" 0 "+ apt-get install -y gamma" install --dry-run gamma
: > "$T/candidates.txt"
expect "alpha is installed: nothing to do" 0 "alpha is already installed" install --dry-run alpha
expect "alpha, by its alias" 0 "alpha is already installed" install --dry-run al
expect "alpha was linked from the checkout: removed the same way" 0 "manage_scripts.sh uninstall alpha" uninstall --dry-run alpha
expect "show says the same as uninstall (the preview of the panel)" 0 "manage_scripts.sh uninstall alpha" show alpha
expect "show gamma: from the checkout" 0 "manage_scripts.sh install gamma" show gamma
expect "show, by the name the panel uses" 0 "manage_scripts.sh install gamma" show t:gamma
expect "beta is a file nobody installed: not touched" 1 "not touched" uninstall --dry-run beta
echo "beta-pkg 1.9.0" > "$T/dpkg.txt"
expect "beta, once dpkg knows the package: apt-get remove" 0 "+ apt-get remove -y beta-pkg" uninstall --dry-run beta
expect "beta is older than the checkout: updated with apt" 0 "+ apt-get install -y beta-pkg" install --dry-run beta
: > "$T/dpkg.txt"
[ -s "$T/manage.log" ] && bad "a dry-run called manage_scripts.sh" "$(cat "$T/manage.log")" || ok "a dry-run calls nothing"
expect "gamma for real: manage_scripts.sh is called" 0 "" install -y gamma
if [ "$(cat "$T/manage.log")" = "install gamma" ]; then ok "…with 'install gamma'"; else bad "…with 'install gamma'" "$(cat "$T/manage.log")"; fi
expect "a name that is nothing" 1 "No such tool or recipe: nothing" install --dry-run nothing
expect "what the panel lists: a tool" 0 "t:alpha	tool	bashcollection/system	installed" __items
expect "what the panel lists: a recipe" 0 "r:docker	recipe	containers	missing" __items

echo "== without a checkout: the packages of the APT repository"
unset APP_REPO
expect "no checkout, no repository: the tools cannot be listed" 1 "manzolo-app install manzolo-repo" list --tools
expect "…the recipes still can" 0 "6 recipes" list
cat > "$S/var/lib/apt/lists/ubuntu-repo.manzolo.it_dists_noble_main_binary-all_Packages" <<'EOF'
Package: git-info
Version: 2.4.0
Description: Show git repository information

Package: git-info
Version: 2.10.0
Description: Show git repository information

Package: mfirewall
Version: 1.3.2
Description: Firewall manager
EOF
echo "mfirewall 1.3.2" > "$T/dpkg.txt"
expect "the newest version of a package" 0 "v2.10.0" list --tools git-info
refuse "…and only that one" "v2.4.0" list --tools git-info
expect "installed, by what dpkg says" 0 "2 scripts · 1 installed · 1 not installed" list --tools
expect "install: apt-get" 0 "+ apt-get install -y git-info" install --dry-run git-info
echo "git-info 2.4.0" > "$T/dpkg.txt"
expect "an older package: flagged" 0 "[installed 2.4.0]" list --tools git-info
echo "git-info 3.0.0" > "$T/dpkg.txt"
refuse "a package ahead of the repository: not flagged" "[installed" list --tools git-info
: > "$T/dpkg.txt"
if [ -x /usr/lib/apt/apt-helper ]; then
    # apt keeps the indexes compressed on some systems (the Docker images of Ubuntu)
    gzip "$S/var/lib/apt/lists/ubuntu-repo.manzolo.it_dists_noble_main_binary-all_Packages"
    expect "a compressed index is read too" 0 "2 scripts · 0 installed · 2 not installed" list --tools
else
    echo "  skip  no apt-helper here: a compressed index is not tried"
fi
rm -f "$S/var/lib/apt/lists/"*

echo "== a live system: the repository is configured, its list was never downloaded"
printf 'Types: deb\nURIs: https://ubuntu-repo.manzolo.it/\nSuites: noble\nComponents: main\n' > "$S/etc/apt/sources.list.d/manzolo-repo.sources"
printf 'Package: git-info\nVersion: 2.10.0\nDescription: Show git repository information\n' > "$T/index.txt"
expect "the list says what to do" 0 "'manzolo-app refresh' downloads it" list
expect "…and so does the list of the tools alone" 1 "'manzolo-app refresh' downloads it" list --tools
refuse "…without sending to a repository that is already there" "install manzolo-repo" list
: > "$T/apt-get.log"
expect "refresh --dry-run: the command, printed" 0 "+ apt-get update" refresh --dry-run
if [ -s "$T/apt-get.log" ]; then bad "…and not run" "$(cat "$T/apt-get.log")"; else ok "…and not run"; fi
expect "still nothing to list" 1 "never downloaded" list --tools
mv "$T/index.txt" "$T/index.off"
expect "refresh with no network: an error, said" 1 "apt-get update failed" refresh
mv "$T/index.off" "$T/index.txt"
expect "refresh: apt-get update" 0 "+ apt-get update" refresh
expect "after it the tools are there" 0 "1 scripts · 0 installed · 1 not installed" list --tools
expect "'update' is the same command" 0 "+ apt-get update" update
rm -f "$S/var/lib/apt/lists/"*
# the same file with the entry disabled is not a repository: the old advice comes back
printf 'Enabled: no\n' >> "$S/etc/apt/sources.list.d/manzolo-repo.sources"
expect "a disabled entry is not a repository" 1 "manzolo-app install manzolo-repo" list --tools
expect "refresh there: done, and the repository named as missing" 0 "install manzolo-repo' adds it" refresh
rm -f "$S/etc/apt/sources.list.d/manzolo-repo.sources" "$S/var/lib/apt/lists/"*
expect "refresh with an option it does not have" 2 "Unknown option" refresh --purge
APP_REPO="$R"

echo "== the panel (fzf replaced by a stand-in that chooses, on a pseudo-terminal)"
if command -v script >/dev/null 2>&1; then
    # each call of fzf takes the next line of the queue: the entry whose key it names
    cat > "$T/stubs/fzf" <<EOF
#!/bin/bash
input=\$(cat)
want=\$(head -n 1 "$T/fzf.queue" 2>/dev/null)
sed -i 1d "$T/fzf.queue" 2>/dev/null
[ -n "\$want" ] || exit 130
printf '%s\n' "\$input" | grep -m1 -P "^\Q\$want\E\t" || exit 130
EOF
    chmod +x "$T/stubs/fzf"
    panel() {   # the answers typed after the choices are on stdin
        ( cd "$T" && env -i PATH="$T/stubs:/usr/bin:/bin" HOME="$T/home" NO_COLOR=1 SUDO_USER=tester TERM=dumb \
            MANZOLO_APP_ROOT="$S" SANDBOX="$SANDBOX" MANZOLO_REPO="$R" MANZOLO_APP_RECIPES_DIR="$F" \
            script -qec "$(printf '%q ' "${APP[@]}") panel" /dev/null ) >"$T/panel.out" 2>&1
    }
    printf 'test\nr:top\n' > "$T/fzf.queue"
    printf 'n\n' | panel
    absent "top chosen, answer no: nothing installed" "$SANDBOX/top.installed"
    printf 'test\nr:top\n' > "$T/fzf.queue"
    printf 'y\n\n' | panel
    there "category, then top, answer yes: top installed" "$SANDBOX/top.installed"
    there "…with its requirement" "$SANDBOX/base.installed"
    printf 'all\nr:top\n' > "$T/fzf.queue"
    printf 'y\n\n' | panel
    absent "Everything, then top again (now installed), answer yes: removed" "$SANDBOX/top.installed"
    printf 'bashcollection\nbashcollection/vm\nt:gamma\n' > "$T/fzf.queue"
    : > "$T/manage.log"
    rm -f "$S/usr/local/bin/gamma"
    printf 'y\n\n' | panel
    if [ "$(cat "$T/manage.log")" = "install gamma" ]; then
        ok "BashCollection, vm, gamma: installed from the checkout"
    else
        bad "BashCollection, vm, gamma: installed from the checkout" "$(cat "$T/panel.out")"
    fi
    printf 'all\nr:base\n' > "$T/fzf.queue"
    printf 'p\npurge\n\n' | panel
    absent "base, answer p and the word purge: removed" "$SANDBOX/base.installed"
    absent "…with its data" "$SANDBOX/base.data"

    # the entry of the panel, with a checkout: one apt-get update, then the panel again
    : > "$T/apt-get.log"
    printf 'refresh\n' > "$T/fzf.queue"
    printf '\n' | panel
    if [ "$(cat "$T/apt-get.log")" = "update" ]; then ok "Refresh the lists: apt-get update, once"; else bad "Refresh the lists: apt-get update, once" "$(cat "$T/panel.out")"; fi

    # a live system: no checkout, the repository configured, no list
    live_panel() {
        ( cd "$T" && env -i PATH="$T/stubs:/usr/bin:/bin" HOME="$T/home" NO_COLOR=1 SUDO_USER=tester TERM=dumb \
            MANZOLO_APP_ROOT="$S" SANDBOX="$SANDBOX" MANZOLO_APP_RECIPES_DIR="$F" \
            script -qec "$(printf '%q ' "${APP[@]}") panel" /dev/null ) >"$T/panel.out" 2>&1
    }
    lists="$S/var/lib/apt/lists/ubuntu-repo.manzolo.it_dists_noble_main_binary-all_Packages"
    printf 'Types: deb\nURIs: https://ubuntu-repo.manzolo.it/\nSuites: noble\nComponents: main\n' > "$S/etc/apt/sources.list.d/manzolo-repo.sources"
    rm -f "$lists"; : > "$T/apt-get.log"; : > "$T/fzf.queue"
    printf 'n\n' | live_panel
    absent "live system, answer no: nothing downloaded" "$lists"
    if grep -q "never downloaded on this system" "$T/panel.out"; then ok "…and it was asked"; else bad "…and it was asked" "$(cat "$T/panel.out")"; fi
    printf '\n\n' | live_panel
    there "live system, Enter: the list is downloaded" "$lists"
    : > "$T/apt-get.log"
    printf '\n' | live_panel
    if grep -q "never downloaded" "$T/panel.out" || [ -s "$T/apt-get.log" ]; then bad "the list is there: not asked again" "$(cat "$T/panel.out")"; else ok "the list is there: not asked again"; fi
    rm -f "$lists" "$S/etc/apt/sources.list.d/manzolo-repo.sources"
    : > "$T/apt-get.log"
    printf '\n' | live_panel
    if grep -q "never downloaded" "$T/panel.out" || [ -s "$T/apt-get.log" ]; then bad "no repository at all: not asked" "$(cat "$T/panel.out")"; else ok "no repository at all: not asked"; fi
else
    echo "  skip  no 'script' command here: the panel is not exercised"
fi

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
