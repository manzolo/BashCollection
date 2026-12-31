# manzolo-app module: the BashCollection tools — where the list comes from, their
# install state, how one is installed and removed
# Sourced by manzolo-app.sh — do not execute directly.

MANZOLO_APT_HOST="ubuntu-repo.manzolo.it"

REPO=""           # the checkout, when there is one
TOOLS_SOURCE=""   # checkout | apt | unfetched (repository configured, its list never downloaded) | none
TOOLS_LOADED=0
# One row per tool, tab separated, no empty field ("-" stands for none):
# category name state repo_ver aliases inst_ver package method desc
#   state   installed | outdated | missing
#   method  deb (dpkg knows the package) | link (manage_scripts.sh install) | file | -
TOOL_ROWS=()

# ---- repository discovery ----------------------------------------------
is_repo_root() {
    [ -f "$1/manage_scripts.sh" ] && [ -f "$1/catalog.tsv" ]
}

find_repo_upwards() {
    local dir="$1"
    while [ -n "$dir" ] && [ "$dir" != "/" ]; do
        if is_repo_root "$dir"; then
            printf '%s' "$dir"
            return 0
        fi
        dir="$(dirname "$dir")"
    done
    return 1
}

detect_repo() {
    local d cmd p

    if [ -n "${MANZOLO_REPO:-}" ] && is_repo_root "$MANZOLO_REPO"; then
        printf '%s' "$MANZOLO_REPO"; return 0
    fi

    if [ -n "$SELF" ] && d="$(find_repo_upwards "$(dirname "$SELF")")"; then
        printf '%s' "$d"; return 0
    fi

    if d="$(find_repo_upwards "$PWD")"; then
        printf '%s' "$d"; return 0
    fi

    for cmd in manage_scripts menage_scripts; do
        p="$(command -v "$cmd" 2>/dev/null)" || continue
        p="$(readlink -f "$p" 2>/dev/null)"
        [ -n "$p" ] || continue
        d="$(dirname "$p")"
        if is_repo_root "$d"; then
            printf '%s' "$d"; return 0
        fi
    done

    for d in "$HOME/Workspaces/BashCollection" "$HOME/BashCollection" \
             "$HOME/git/BashCollection" "$HOME/projects/BashCollection"; do
        if is_repo_root "$d"; then
            printf '%s' "$d"; return 0
        fi
    done

    return 1
}

# ---- PKG header parsing -------------------------------------------------
pkg_field() {
    local file="$1" field="$2" line
    line="$(grep -m1 -iE "^#[[:space:]]*PKG_${field}:" "$file" 2>/dev/null)" || return 0
    line="${line#*:}"
    line="${line#"${line%%[![:space:]]*}"}"   # trim leading whitespace
    line="${line%"${line##*[![:space:]]}"}"   # trim trailing whitespace
    printf '%s' "$line"
}

# ---- installed version detection ---------------------------------------
installed_version() {
    local bin="$1" real="" target ver
    if [ -L "$bin" ]; then
        real="$(readlink -f "$bin" 2>/dev/null)"
    elif [ -f "$bin" ]; then
        target="$(grep -m1 -oE '/[^ "]*\.sh' "$bin" 2>/dev/null)" || true
        real="$target"
    fi
    if [ -n "${real:-}" ] && [ -f "$real" ]; then
        ver="$(pkg_field "$real" VERSION)"
        [ -n "$ver" ] && { printf '%s' "$ver"; return; }
    fi
    ver="$(grep -m1 -oE 'wrapper - v[0-9][0-9.]*' "$bin" 2>/dev/null)" || true
    printf '%s' "${ver#wrapper - v}"
}

# ---- the list, from the checkout ----------------------------------------
# (command, script, aliases, modules, ci: the same file manage_scripts.sh installs from)
tools_load_checkout() {
    local name rel aliases _modules _ci _rest file category repo_ver desc pkg
    local inst_bin cand state inst_ver method
    deb_load
    while read -r name rel aliases _modules _ci _rest; do
        [ -n "$name" ] || continue
        case "$name" in \#*) continue ;; esac
        file="$REPO/$rel"
        [ -f "$file" ] || continue

        category="${rel%%/*}"
        [ "$aliases" = "-" ] && aliases=""
        aliases="${aliases//,/ }"

        repo_ver="$(pkg_field "$file" VERSION)"
        desc="$(pkg_field "$file" DESCRIPTION)"
        [ -n "$desc" ] || desc="—"
        pkg="$(pkg_field "$file" NAME)"
        [ -n "$pkg" ] || pkg="$name"

        inst_bin=""
        # shellcheck disable=SC2086  # aliases is a list of names
        for cand in "$name" $aliases; do
            if [ -e "$BIN_DIR/$cand" ] || [ -L "$BIN_DIR/$cand" ]; then
                inst_bin="$BIN_DIR/$cand"
                break
            fi
        done

        state="missing"; inst_ver=""; method="-"
        if [ -n "$inst_bin" ]; then
            inst_ver="$(installed_version "$inst_bin")"
            if [ -n "$inst_ver" ] && [ -n "$repo_ver" ] && [ "$inst_ver" != "$repo_ver" ]; then
                state="outdated"
            else
                state="installed"
            fi
            if [ -n "$(deb_version "$pkg")" ]; then
                method="deb"
            elif [ -L "$inst_bin" ]; then
                method="link"
            else
                method="file"
            fi
        fi

        TOOL_ROWS+=("${category}"$'\t'"${name}"$'\t'"${state}"$'\t'"${repo_ver:-?}"$'\t'"${aliases:--}"$'\t'"${inst_ver:--}"$'\t'"${pkg}"$'\t'"${method}"$'\t'"${desc}")
    done < "$REPO/catalog.tsv"
}

# ---- the list, from the APT repository (no checkout on this machine) ----
# The package indexes apt downloaded from the repository. apt may keep them
# compressed (_Packages.lz4, .gz, .xz: the Docker images of Ubuntu do).
apt_lists() {
    local f
    for f in "$ROOT/var/lib/apt/lists/${MANZOLO_APT_HOST}_"*_Packages \
             "$ROOT/var/lib/apt/lists/${MANZOLO_APT_HOST}_"*_Packages.*; do
        [ -f "$f" ] && printf '%s\n' "$f"
    done
}

# True when apt is told about the repository: in a file apt reads, on a line that is
# not a comment, in an entry that is not disabled. A .save copy or a commented line
# is not a repository.
apt_repo_configured() {
    local f
    for f in "$ROOT/etc/apt/sources.list" "$ROOT/etc/apt/sources.list.d/"*.list \
             "$ROOT/etc/apt/sources.list.d/"*.sources; do
        [ -f "$f" ] || continue
        grep -v '^[[:space:]]*#' "$f" | grep -qF "$MANZOLO_APT_HOST" || continue
        grep -qiE '^Enabled:[[:space:]]*no' "$f" && continue
        return 0
    done
    return 1
}

# Their text: apt's own helper reads every compression apt writes
apt_lists_text() {
    local f helper="/usr/lib/apt/apt-helper"
    while IFS= read -r f; do
        if [ -x "$helper" ]; then
            "$helper" cat-file "$f" 2>/dev/null
        else
            cat "$f"
        fi
        echo
    done < <(apt_lists)
}

tools_load_apt() {
    local pkg ver desc inst state method
    deb_load
    # Package, Version, Description of every stanza; the newest version of each package
    while IFS=$'\t' read -r pkg ver desc; do
        [ -n "$pkg" ] || continue
        inst="$(deb_version "$pkg")"
        state="missing"; method="-"
        if [ -n "$inst" ]; then
            method="deb"
            # older, not just different: a package built here may be ahead of the repository
            if dpkg --compare-versions "$inst" lt "$ver" 2>/dev/null; then state="outdated"; else state="installed"; fi
        fi
        TOOL_ROWS+=("apt"$'\t'"${pkg}"$'\t'"${state}"$'\t'"${ver:-?}"$'\t'"-"$'\t'"${inst:--}"$'\t'"${pkg}"$'\t'"${method}"$'\t'"${desc:-—}")
    done < <(awk '
        function flush() { if (p != "") print p "\t" v "\t" d; p = ""; v = ""; d = "" }
        /^Package: /     { p = substr($0, 10) }
        /^Version: /     { v = substr($0, 10) }
        /^Description: / { d = substr($0, 14) }
        /^$/             { flush() }
        END              { flush() }
    ' < <(apt_lists_text) | sort -t$'\t' -k1,1 -k2,2V | awk -F'\t' '
        { if ($1 != last && last != "") print row; last = $1; row = $0 }
        END { if (last != "") print row }')
}

tools_load() {
    [ "$TOOLS_LOADED" -eq 1 ] && return 0
    TOOLS_LOADED=1
    if REPO="$(detect_repo)"; then
        TOOLS_SOURCE="checkout"
        tools_load_checkout
    elif [ -n "$(apt_lists)" ]; then
        REPO=""
        TOOLS_SOURCE="apt"
        tools_load_apt
    elif apt_repo_configured; then
        # a live system, or one just written from an image: apt knows the repository
        # and has never asked it what it offers ('manzolo-app refresh')
        REPO=""
        TOOLS_SOURCE="unfetched"
    else
        REPO=""
        TOOLS_SOURCE="none"
    fi
}

# Row of a tool by command, alias or package name; returns 1 when there is none
tool_row() {
    local wanted="$1" row category name state repo_ver aliases inst_ver pkg method desc alias
    tools_load
    for row in "${TOOL_ROWS[@]}"; do
        IFS=$'\t' read -r category name state repo_ver aliases inst_ver pkg method desc <<< "$row"
        if [ "$name" = "$wanted" ] || [ "$pkg" = "$wanted" ]; then
            printf '%s' "$row"; return 0
        fi
        for alias in $aliases; do
            if [ "$alias" = "$wanted" ]; then
                printf '%s' "$row"; return 0
            fi
        done
    done
    return 1
}

# ---- install and remove -------------------------------------------------
# A tool already installed keeps the way it was installed; a new one comes from
# the APT repository when the package is there, from the checkout otherwise
# (the three tools that are not published are only in the checkout).

tool_install() {
    local row category name state repo_ver aliases inst_ver pkg method desc
    row="$(tool_row "$1")" || die "No such tool: $1"
    IFS=$'\t' read -r category name state repo_ver aliases inst_ver pkg method desc <<< "$row"

    if [ "$method" = "link" ] && [ -n "$REPO" ]; then
        run "$REPO/manage_scripts.sh" install "$name"
    elif [ "$method" = "deb" ] || [ "$TOOLS_SOURCE" = "apt" ] || apt_has_candidate "$pkg"; then
        apt_update_once || return 1
        run apt-get install -y "$pkg"
    elif [ -n "$REPO" ]; then
        run "$REPO/manage_scripts.sh" install "$name"
    else
        echo "${C_RED}✖ $pkg is not in the APT repository and there is no checkout to install it from.${C_NC}" >&2
        return 1
    fi
}

tool_uninstall() {
    local row category name state repo_ver aliases inst_ver pkg method desc
    row="$(tool_row "$1")" || die "No such tool: $1"
    IFS=$'\t' read -r category name state repo_ver aliases inst_ver pkg method desc <<< "$row"

    case "$method" in
        deb)
            run apt-get remove -y "$pkg"
            ;;
        link)
            if [ -z "$REPO" ]; then
                echo "${C_RED}✖ $name was installed from a checkout that is not here: remove its link in $BIN_DIR by hand.${C_NC}" >&2
                return 1
            fi
            run "$REPO/manage_scripts.sh" uninstall "$name"
            ;;
        file)
            echo "${C_RED}✖ $BIN_DIR/$name was not installed by apt nor by manage_scripts.sh: not touched.${C_NC}" >&2
            return 1
            ;;
        *)
            echo "${C_YELLOW}$name is not installed.${C_NC}"
            ;;
    esac
}

# ---- the list of the tools, as manzolo-app 1.x printed it ---------------
# FILTER_STATE (all | installed | missing) and SEARCH are set by the caller.
tools_render() {
    local total=0 n_installed=0 n_missing=0 n_shown=0 max_name=10
    local row category name state repo_ver aliases inst_ver pkg method desc hay
    local shown=() search_lc=""
    [ -n "$SEARCH" ] && search_lc="${SEARCH,,}"

    for row in "${TOOL_ROWS[@]}"; do
        IFS=$'\t' read -r category name state repo_ver aliases inst_ver pkg method desc <<< "$row"
        total=$((total + 1))
        if [ "$state" = "missing" ]; then
            n_missing=$((n_missing + 1))
        else
            n_installed=$((n_installed + 1))
        fi
        case "$FILTER_STATE" in
            installed) [ "$state" = "missing" ] && continue ;;
            missing)   [ "$state" != "missing" ] && continue ;;
        esac
        if [ -n "$search_lc" ]; then
            hay="${name,,} ${desc,,}"
            [[ "$hay" == *"$search_lc"* ]] || continue
        fi
        [ "${#name}" -gt "$max_name" ] && max_name="${#name}"
        n_shown=$((n_shown + 1))
        shown+=("$row")
    done

    echo
    echo "${C_BOLD}BashCollection${C_NC} ${C_DIM}— script catalog${C_NC}"
    if [ "$TOOLS_SOURCE" = "apt" ]; then
        echo "${C_DIM}repo: APT ($MANZOLO_APT_HOST), no checkout on this machine${C_NC}"
    else
        echo "${C_DIM}repo: $REPO${C_NC}"
    fi
    echo

    if [ "$n_shown" -eq 0 ]; then
        echo "${C_YELLOW}No scripts match the current filter.${C_NC}"
        echo
        return 0
    fi

    local name_w=$((max_name + 2)) cur_cat="" icon name_col note ver_disp
    while IFS=$'\t' read -r category name state repo_ver aliases inst_ver pkg method desc; do
        if [ "$category" != "$cur_cat" ]; then
            cur_cat="$category"
            echo "${C_BOLD}${C_CYAN}▸ ${category}${C_NC}"
        fi

        case "$state" in
            installed) icon="${C_GREEN}✓${C_NC}"; name_col="${C_GREEN}" ;;
            outdated)  icon="${C_YELLOW}↑${C_NC}"; name_col="${C_YELLOW}" ;;
            *)         icon="${C_DIM}○${C_NC}";   name_col="${C_DIM}" ;;
        esac

        note=""
        [ "$aliases" != "-" ] && note=" ${C_DIM}(alias: ${aliases})${C_NC}"
        [ "$state" = "outdated" ] && note="${note} ${C_YELLOW}[installed ${inst_ver}]${C_NC}"

        ver_disp="${repo_ver:-?}"
        printf '  %b  %b%-*s%b  %b%-9s%b %s%b\n' \
            "$icon" \
            "$name_col" "$name_w" "$name" "$C_NC" \
            "$C_DIM" "v${ver_disp}" "$C_NC" \
            "$desc" "$note"
    done < <(printf '%s\n' "${shown[@]}" | LC_ALL=C sort -t$'\t' -k1,1 -k2,2)

    echo
    local summary="${C_BOLD}${total} scripts${C_NC} · ${C_GREEN}${n_installed} installed${C_NC} · ${C_DIM}${n_missing} not installed${C_NC}"
    if [ "$FILTER_STATE" != "all" ] || [ -n "$SEARCH" ]; then
        summary="${summary} · ${C_CYAN}${n_shown} shown${C_NC}"
    fi
    echo "$summary"
    echo
}
