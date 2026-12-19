# RECIPE_NAME: manzolo-repo
# RECIPE_VERSION: 1
# RECIPE_DESCRIPTION: The APT repository of the BashCollection packages (ubuntu-repo.manzolo.it)
# RECIPE_CATEGORY: repositories
# RECIPE_DISTROS: ubuntu debian
# RECIPE_REQUIRES: -
# RECIPE_PURGES: -
#
# The repository has one suite per Ubuntu release it was built for: the first
# command fails, before anything is written, when this release is not among them.
# Debian takes the newest suite: the packages are scripts (architecture all) and
# depend on packages Debian names the same way.

MANZOLO_REPO_URL="https://ubuntu-repo.manzolo.it"
MANZOLO_REPO_KEY="/etc/apt/keyrings/manzolo-repo.asc"
MANZOLO_REPO_SOURCES="/etc/apt/sources.list.d/manzolo-repo.sources"
MANZOLO_REPO_DEBIAN_SUITE="resolute"

# Configured means: in a file apt reads, on a line that is not a comment, in an
# entry that is not disabled. A .save copy or a commented line is not a repository.
recipe_check() {
    local f
    for f in "$ROOT/etc/apt/sources.list" "$ROOT/etc/apt/sources.list.d/"*.list \
             "$ROOT/etc/apt/sources.list.d/"*.sources; do
        [ -f "$f" ] || continue
        grep -v '^[[:space:]]*#' "$f" | grep -qF "ubuntu-repo.manzolo.it" || continue
        grep -qiE '^Enabled:[[:space:]]*no' "$f" && continue
        echo "configured"
        return 0
    done
    return 1
}

recipe_install() {
    local codename
    if [ "$(os_base)" = debian ]; then
        codename="$MANZOLO_REPO_DEBIAN_SUITE"
    else
        codename="$(os_codename_required)"
    fi
    run apt-get update
    run apt-get install -y ca-certificates curl
    run curl -fsSLo /dev/null "$MANZOLO_REPO_URL/dists/$codename/InRelease"
    run install -m 0755 -d /etc/apt/keyrings
    run curl -fsSL "$MANZOLO_REPO_URL/KEY.gpg" -o "$MANZOLO_REPO_KEY"
    run chmod a+r "$MANZOLO_REPO_KEY"
    write_file "$MANZOLO_REPO_SOURCES" <<EOF
Types: deb
URIs: $MANZOLO_REPO_URL/
Suites: $codename
Components: main
Signed-By: $MANZOLO_REPO_KEY
EOF
    run apt-get update
}

recipe_verify() {
    run apt-cache policy manzolo-app
}

recipe_uninstall() {
    run rm -f "$MANZOLO_REPO_SOURCES" "$MANZOLO_REPO_KEY"
    run apt-get update
    echo "The packages installed from it stay installed; they no longer get updates."
}
