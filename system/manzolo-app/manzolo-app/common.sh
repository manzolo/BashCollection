# manzolo-app module: colours, the "run" every command goes through, system facts
# Sourced by manzolo-app.sh — do not execute directly.

# MANZOLO_APP_ROOT is a prefix for every path this tool reads or writes by itself
# (os-release, apt lists, /usr/local/bin, the state directory). It is empty in real
# use; the tests point it to a directory they made, and with it set nothing asks
# for root. MANZOLO_APP_RECIPES_DIR replaces the directory of the recipes (tests).
ROOT="${MANZOLO_APP_ROOT:-}"
BIN_DIR="$ROOT/usr/local/bin"
STATE_DIR="$ROOT/var/lib/manzolo-app"
RECIPES_DIR="${MANZOLO_APP_RECIPES_DIR:-$MODULE_DIR/recipes}"

DRY_RUN=0      # --dry-run: print the commands, run none
ASSUME_YES=0   # -y: do not ask
PURGE=0        # --purge: uninstall also deletes the data (recipes read it)
FORCE=0        # --force: run the recipe again even when it is installed

setup_colors() {
    if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
        C_GREEN=$'\033[0;32m'; C_YELLOW=$'\033[1;33m'; C_RED=$'\033[0;31m'
        C_CYAN=$'\033[0;36m';  C_DIM=$'\033[2m';       C_BOLD=$'\033[1m'
        C_NC=$'\033[0m'
    else
        C_GREEN=''; C_YELLOW=''; C_RED=''; C_CYAN=''; C_DIM=''; C_BOLD=''; C_NC=''
    fi
}

die() {
    echo "${C_RED}✖ $*${C_NC}" >&2
    exit 1
}

warn() {
    echo "${C_YELLOW}⚠ $*${C_NC}" >&2
}

have() {
    command -v "$1" >/dev/null 2>&1
}

# ---- run: the only way a recipe or an action touches the system ----------
# The command is printed as it could be typed, then executed; with --dry-run it is
# only printed. The preview of the panel and the tests are this output.

quote_args() {
    local arg out=""
    for arg in "$@"; do
        if [[ "$arg" =~ ^[A-Za-z0-9_./:=@%+,-]+$ ]]; then
            out="$out $arg"
        else
            out="$out $(printf '%q' "$arg")"
        fi
    done
    printf '%s' "${out# }"
}

run() {
    echo "${C_CYAN}+ $(quote_args "$@")${C_NC}"
    [ "$DRY_RUN" -eq 1 ] && return 0
    "$@"
}

# run_wait SECONDS CMD ARG…: a command that answers only when a service has started
# (a daemon just installed). Tried every two seconds until it succeeds or the time is over.
run_wait() {
    local limit="$1" waited=0
    shift
    echo "${C_CYAN}+ $(quote_args "$@")${C_NC}${C_DIM}   (tried again for up to ${limit}s)${C_NC}"
    [ "$DRY_RUN" -eq 1 ] && return 0
    while ! "$@" 2>/dev/null; do
        waited=$((waited + 2))
        if [ "$waited" -ge "$limit" ]; then
            "$@"      # once more, with its error message
            return
        fi
        sleep 2
    done
}

# A pipeline or a redirection, given as one string: run_sh 'curl … | gpg --dearmor -o …'
# It fails when any command of the pipeline fails.
run_sh() {
    echo "${C_CYAN}+ $1${C_NC}"
    [ "$DRY_RUN" -eq 1 ] && return 0
    bash -o pipefail -c "$1"
}

# write_file PATH <<EOF … EOF: creates PATH (mode 644) with the text on stdin
write_file() {
    local path="$1" content
    content="$(cat)"
    echo "${C_CYAN}+ write $path${C_NC}"
    printf '%s\n' "$content" | sed 's/^/    | /'
    [ "$DRY_RUN" -eq 1 ] && return 0
    mkdir -p "$(dirname "$ROOT$path")" || return 1
    printf '%s\n' "$content" > "$ROOT$path" || return 1
    chmod 644 "$ROOT$path"
}

# ---- questions ------------------------------------------------------------

confirm() {
    local answer
    [ "$ASSUME_YES" -eq 1 ] && return 0
    [ -t 0 ] || die "Not a terminal: nothing to ask. Use -y to go on without asking."
    read -r -p "$1 [y/N] " answer || answer=""
    case "$answer" in y|Y|yes|s|S|si) return 0 ;; esac
    return 1
}

# Deleting data wants the word typed, not a key pressed
confirm_word() {
    local word="$1" answer
    [ -t 0 ] || die "Not a terminal: nothing to ask. Use -y with --purge to go on without asking."
    read -r -p "Type '$word' to confirm: " answer || answer=""
    [ "$answer" = "$word" ]
}

# ---- system facts ---------------------------------------------------------

os_field() {
    local line
    line="$(grep -m1 -E "^$1=" "$ROOT/etc/os-release" 2>/dev/null)" || return 0
    line="${line#*=}"
    line="${line%\"}"; line="${line#\"}"
    printf '%s' "$line"
}

# ubuntu or debian, also for the distributions built on them (Mint, Pop!_OS…);
# anything else is returned as it is, and no recipe accepts it
os_base() {
    local id like
    id="$(os_field ID)"; like="$(os_field ID_LIKE)"
    case "$id" in ubuntu|debian) printf '%s' "$id"; return ;; esac
    case " $like " in
        *" ubuntu "*) printf 'ubuntu' ;;
        *" debian "*) printf 'debian' ;;
        *)            printf '%s' "${id:-unknown}" ;;
    esac
}

# The codename the repositories are named after (noble, resolute, trixie…)
os_codename() {
    local name
    name="$(os_field UBUNTU_CODENAME)"
    [ -n "$name" ] || name="$(os_field DEBIAN_CODENAME)"   # the distributions built on Debian
    [ -n "$name" ] || name="$(os_field VERSION_CODENAME)"
    printf '%s' "$name"
}

# The same, for a recipe that names a repository after it: an empty codename
# would write an apt source with no suite, and then every apt-get update fails
os_codename_required() {
    local name
    name="$(os_codename)"
    [ -n "$name" ] || die "/etc/os-release names no release (VERSION_CODENAME): a repository cannot be chosen for it."
    printf '%s' "$name"
}

# The person the installation is for: who called sudo, or who runs a dry-run.
# Empty when root logged in directly: then no user is added to any group.
target_user() {
    if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
        printf '%s' "$SUDO_USER"
    elif [ "$(id -u)" -ne 0 ]; then
        id -un
    fi
}

# What dpkg has installed: one dpkg-query for all the packages. A function that is
# called as $(…) runs in a sub-shell and what it loads is lost with it: who asks for
# many versions calls deb_load first, in its own shell.
declare -A DPKG_VERSIONS=()
DPKG_LOADED=0
deb_load() {
    local status pkg ver
    [ "$DPKG_LOADED" -eq 1 ] && return 0
    DPKG_LOADED=1
    while IFS=$'\t' read -r status pkg ver; do
        # the second letter is the state (i = installed); the first is what is wanted,
        # and it is "h" for a package on hold, which is installed all the same
        [ "${status:1:1}" = "i" ] && DPKG_VERSIONS[${pkg%%:*}]="$ver"
    done < <(dpkg-query -W -f='${db:Status-Abbrev}\t${Package}\t${Version}\n' 2>/dev/null)
    return 0
}

# Installed version of a .deb, empty when it is not installed
deb_version() {
    deb_load
    printf '%s' "${DPKG_VERSIONS[$1]:-}"
}

# "package version" of every installed .deb, one per line
deb_list() {
    local pkg
    deb_load
    for pkg in "${!DPKG_VERSIONS[@]}"; do
        printf '%s %s\n' "$pkg" "${DPKG_VERSIONS[$pkg]}"
    done
}

# True when apt can install PKG from a repository
apt_has_candidate() {
    local cand
    cand="$(LC_ALL=C apt-cache policy "$1" 2>/dev/null | awk '/Candidate:/ {print $2; exit}')"
    [ -n "$cand" ] && [ "$cand" != "(none)" ]
}

# Another apt may be at work (the updater of the desktop, unattended-upgrades): every
# apt-get started from here, also by the tools a recipe calls, waits for its lock for
# up to two minutes instead of failing at once. Through APT_CONFIG, so that the
# commands printed stay the ones one would type.
apt_wait_for_lock() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    [ -n "${APT_CONFIG:-}" ] && return 0
    APT_LOCK_CONF="$(mktemp)" || return 0
    echo 'DPkg::Lock::Timeout "120";' > "$APT_LOCK_CONF"
    export APT_CONFIG="$APT_LOCK_CONF"
    trap 'rm -f "$APT_LOCK_CONF"' EXIT
}

# apt-get update, once for the whole run
APT_UPDATED=0
apt_update_once() {
    [ "$APT_UPDATED" -eq 1 ] && return 0
    APT_UPDATED=1
    run apt-get update
}
