# manzolo-app module: the recipes — reading them, checking them, running them
# Sourced by manzolo-app.sh — do not execute directly.
#
# A recipe is recipes/<name>.sh: a header of "# RECIPE_*:" lines and four functions.
#
#   # RECIPE_NAME: docker              the name of the file, without .sh
#   # RECIPE_VERSION: 1                an integer: add one when the recipe changes
#   # RECIPE_DESCRIPTION: one line
#   # RECIPE_CATEGORY: containers      the entry of the panel it goes under
#   # RECIPE_DISTROS: ubuntu debian    where it may run (os_base)
#   # RECIPE_REQUIRES: -               other recipes, installed first; - for none
#   # RECIPE_PURGES: /var/lib/docker   what --purge deletes; - for nothing
#
#   recipe_check      exit 0 when the software is installed; may print its version
#   recipe_install    installs it; every command through run, run_sh or write_file
#   recipe_uninstall  removes it; deletes the data only when $PURGE is 1
#   recipe_verify     proves that it works (it runs after the installation)
#
# The functions run in a sub-shell with "set -e": the first command that fails
# stops the recipe. Outside its functions a recipe only assigns variables.

RECIPE_FIELDS=(NAME VERSION DESCRIPTION CATEGORY DISTROS REQUIRES PURGES)
RECIPE_FUNCTIONS=(recipe_check recipe_install recipe_uninstall recipe_verify)

recipe_names() {
    local f
    for f in "$RECIPES_DIR"/*.sh; do
        [ -f "$f" ] && basename "$f" .sh
    done
}

recipe_exists() {
    [ -f "$RECIPES_DIR/$1.sh" ]
}

recipe_field() {
    local line
    line="$(grep -m1 -E "^#[[:space:]]*RECIPE_$2:" "$RECIPES_DIR/$1.sh" 2>/dev/null)" || return 0
    line="${line#*:}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    printf '%s' "$line"
}

# The names in a list field (REQUIRES, DISTROS, PURGES), one per line; "-" is none
recipe_list() {
    local value word
    value="$(recipe_field "$1" "$2")"
    for word in $value; do
        [ "$word" = "-" ] || printf '%s\n' "$word"
    done
}

# Runs one function of a recipe in a sub-shell. Not to be called inside "if" or
# before "||": there "set -e" is switched off and a failed command would be skipped.
recipe_call() {
    (
        set -e
        # what dpkg knew before the last command is not what it knows now
        DPKG_LOADED=0; DPKG_VERSIONS=()
        # shellcheck disable=SC1090  # the recipe is chosen at run time
        source "$RECIPES_DIR/$1.sh"
        "$2"
    )
}

recipe_has_function() {
    (
        # shellcheck disable=SC1090  # the recipe is chosen at run time
        source "$RECIPES_DIR/$1.sh" >/dev/null 2>&1
        declare -F "$2" >/dev/null
    )
}

# ---- state ----------------------------------------------------------------
# The version of the recipe that installed the software, written when the
# installation ended well. A recipe that has changed since then shows as outdated.

recipe_recorded_version() {
    local line=""
    [ -f "$STATE_DIR/recipes/$1" ] && read -r line _ < "$STATE_DIR/recipes/$1"
    printf '%s' "$line"
}

recipe_record() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    mkdir -p "$STATE_DIR/recipes" || return 1
    printf '%s %s\n' "$(recipe_field "$1" VERSION)" "$(date +%Y-%m-%d)" > "$STATE_DIR/recipes/$1"
}

recipe_forget() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    rm -f "$STATE_DIR/recipes/$1" "$STATE_DIR/recipes/$1.incomplete"
}

# An installation that stopped half way, or whose verification failed: the software
# may be there (recipe_check finds the package) and still not work. The mark makes
# it show as to be redone, and "install" runs the recipe again.
recipe_mark_incomplete() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    mkdir -p "$STATE_DIR/recipes" && date +%Y-%m-%d > "$STATE_DIR/recipes/$1.incomplete"
}

recipe_is_incomplete() {
    [ -f "$STATE_DIR/recipes/$1.incomplete" ]
}

# Prints "state<TAB>version": installed | outdated | missing, and what recipe_check
# printed (the version of the software), or "-"
recipe_state() {
    local found recorded rc
    found="$(recipe_call "$1" recipe_check 2>/dev/null)"
    rc=$?
    found="${found%%$'\n'*}"
    if [ "$rc" -ne 0 ]; then
        printf 'missing\t-'
        return
    fi
    recorded="$(recipe_recorded_version "$1")"
    if recipe_is_incomplete "$1"; then
        printf 'outdated\t%s' "${found:--}"
    elif [ -n "$recorded" ] && [ "$recorded" != "$(recipe_field "$1" VERSION)" ]; then
        printf 'outdated\t%s' "${found:--}"
    else
        printf 'installed\t%s' "${found:--}"
    fi
}

recipe_is_installed() {
    recipe_call "$1" recipe_check >/dev/null 2>&1
}

# ---- validation (manzolo-app check) ---------------------------------------
# Prints one line per defect; returns 1 when there is any.

recipes_validate() {
    local name field value fn dep errors=0
    local names=()
    mapfile -t names < <(recipe_names)
    if [ "${#names[@]}" -eq 0 ]; then
        echo "no recipe in $RECIPES_DIR"
        return 1
    fi
    for name in "${names[@]}"; do
        if ! bash -n "$RECIPES_DIR/$name.sh" 2>/dev/null; then
            echo "$name: syntax error"
            errors=1
            continue
        fi
        for field in "${RECIPE_FIELDS[@]}"; do
            if [ -z "$(recipe_field "$name" "$field")" ]; then
                echo "$name: header RECIPE_$field is missing"
                errors=1
            fi
        done
        value="$(recipe_field "$name" NAME)"
        if [ -n "$value" ] && [ "$value" != "$name" ]; then
            echo "$name: RECIPE_NAME is '$value', the file is $name.sh"
            errors=1
        fi
        value="$(recipe_field "$name" VERSION)"
        if [ -n "$value" ] && ! [[ "$value" =~ ^[1-9][0-9]*$ ]]; then
            echo "$name: RECIPE_VERSION is '$value', an integer is expected"
            errors=1
        fi
        for fn in "${RECIPE_FUNCTIONS[@]}"; do
            if ! recipe_has_function "$name" "$fn"; then
                echo "$name: function $fn is missing"
                errors=1
            fi
        done
        while IFS= read -r dep; do
            [ -n "$dep" ] || continue
            if ! recipe_exists "$dep"; then
                echo "$name: requires '$dep', which is not a recipe"
                errors=1
            fi
        done < <(recipe_list "$name" REQUIRES)
    done
    [ "$errors" -eq 0 ] || return 1
    # the chains of requirements must end
    for name in "${names[@]}"; do
        if ! recipe_order "$name" >/dev/null 2>&1; then
            echo "$name: its requirements go round in a circle"
            errors=1
        fi
    done
    return "$errors"
}

# ---- requirements -----------------------------------------------------------
# recipe_order NAME: NAME and what it requires, requirements first, each once.
# Returns 1 on a circle or on a requirement that is not a recipe.

recipe_order() {
    local -A _mark=()
    local _out=()
    _recipe_visit "$1" || return 1
    printf '%s\n' "${_out[@]}"
}

_recipe_visit() {
    local name="$1" dep
    case "${_mark[$name]:-}" in
        done)  return 0 ;;
        doing) return 1 ;;
    esac
    recipe_exists "$name" || return 1
    _mark[$name]="doing"
    while IFS= read -r dep; do
        [ -n "$dep" ] || continue
        _recipe_visit "$dep" || return 1
    done < <(recipe_list "$name" REQUIRES)
    _mark[$name]="done"
    _out+=("$name")
}

# The installed recipes that require NAME, one per line
recipe_dependents() {
    local other dep
    while IFS= read -r other; do
        [ "$other" = "$1" ] && continue
        while IFS= read -r dep; do
            if [ "$dep" = "$1" ] && recipe_is_installed "$other"; then
                printf '%s\n' "$other"
            fi
        done < <(recipe_list "$other" REQUIRES)
    done < <(recipe_names)
}

recipe_allowed_here() {
    local base distro
    base="$(os_base)"
    while IFS= read -r distro; do
        [ "$distro" = "$base" ] && return 0
    done < <(recipe_list "$1" DISTROS)
    return 1
}

# ---- for the recipes that call a tool of the BashCollection ---------------
# require_tool NAME [WORD]: installs the tool when its command is not there, then
# wants WORD in its --help (a sub-command that an older version does not have).
require_tool() {
    local name="$1" needs="${2:-}"
    if ! have "$name"; then
        # the list may be older than a repository added a moment ago
        TOOLS_LOADED=0; TOOL_ROWS=()
        if tool_row "$name" >/dev/null; then
            tool_install "$name"
        else
            apt_update_once
            run apt-get install -y "$name"
        fi
    fi
    [ "$DRY_RUN" -eq 1 ] && return 0
    [ -n "$needs" ] || return 0
    if ! "$name" --help 2>/dev/null | grep -q -- "$needs"; then
        echo "${C_RED}✖ $name is too old: it has no '$needs'. Update it (manzolo-app install $name).${C_NC}" >&2
        return 1
    fi
}

# ---- install and remove -------------------------------------------------

recipe_install_one() {
    local name="$1" rc
    if ! recipe_allowed_here "$name"; then
        echo "${C_RED}✖ $name: this recipe is for $(recipe_field "$name" DISTROS), this system is $(os_base).${C_NC}" >&2
        return 1
    fi
    recipe_call "$name" recipe_install
    rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "${C_RED}✖ $name: the installation stopped at the command above (exit $rc).${C_NC}" >&2
        [ "$DRY_RUN" -eq 1 ] ||
            echo "  What ran before it stays: 'manzolo-app uninstall --force $name' takes it away." >&2
        recipe_mark_incomplete "$name"
        return 1
    fi
    [ "$DRY_RUN" -eq 1 ] && return 0

    if ! recipe_is_installed "$name"; then
        echo "${C_RED}✖ $name: every command ended well, but recipe_check does not find it.${C_NC}" >&2
        return 1
    fi
    recipe_record "$name"
    echo "${C_DIM}verify:${C_NC}"
    recipe_call "$name" recipe_verify
    rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "${C_YELLOW}⚠ $name is installed, but the verification failed (exit $rc).${C_NC}" >&2
        recipe_mark_incomplete "$name"
        return 1
    fi
    rm -f "$STATE_DIR/recipes/$name.incomplete"
    echo "${C_GREEN}✔ $name installed and verified.${C_NC}"
}

recipe_uninstall_one() {
    local name="$1" rc
    recipe_call "$name" recipe_uninstall
    rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "${C_RED}✖ $name: the removal stopped at the command above (exit $rc).${C_NC}" >&2
        return 1
    fi
    [ "$DRY_RUN" -eq 1 ] && return 0
    recipe_forget "$name"
    if recipe_is_installed "$name"; then
        echo "${C_RED}✖ $name: every command ended well, but recipe_check still finds it.${C_NC}" >&2
        return 1
    fi
    echo "${C_GREEN}✔ $name removed.${C_NC}"
}
