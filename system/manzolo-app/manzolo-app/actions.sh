# manzolo-app module: the commands — list, show, install, uninstall, check
# Sourced by manzolo-app.sh — do not execute directly.

FILTER_STATE="all"   # all | installed | missing
SEARCH=""

# ---- names ------------------------------------------------------------------
# An item is a recipe or a tool. On the command line it is its name; the panel
# uses "r:name" and "t:name". resolve_item prints "recipe<TAB>name" or "tool<TAB>name".

resolve_item() {
    local wanted="$1" row
    case "$wanted" in
        r:*) recipe_exists "${wanted#r:}" && { printf 'recipe\t%s' "${wanted#r:}"; return 0; }; return 1 ;;
        t:*) wanted="${wanted#t:}" ;;
        *)   recipe_exists "$wanted" && { printf 'recipe\t%s' "$wanted"; return 0; } ;;
    esac
    row="$(tool_row "$wanted")" || return 1
    IFS=$'\t' read -r _ wanted _ <<< "$row"
    printf 'tool\t%s' "$wanted"
}

# Every item, one per line, tab separated:
# id kind group state name version description
#   group  bashcollection/<domain> for a tool, the RECIPE_CATEGORY for a recipe
items_list() {
    local row category name state repo_ver aliases inst_ver pkg method desc st ver
    tools_load
    for row in "${TOOL_ROWS[@]}"; do
        IFS=$'\t' read -r category name state repo_ver aliases inst_ver pkg method desc <<< "$row"
        printf 't:%s\ttool\tbashcollection/%s\t%s\t%s\tv%s\t%s\n' \
            "$name" "$category" "$state" "$name" "$repo_ver" "$desc"
    done | LC_ALL=C sort -t$'\t' -k3,3 -k5,5
    while IFS= read -r name; do
        IFS=$'\t' read -r st ver <<< "$(recipe_state "$name")"
        [ "$ver" = "-" ] && ver="recipe r$(recipe_field "$name" VERSION)"
        printf 'r:%s\trecipe\t%s\t%s\t%s\t%s\t%s\n' \
            "$name" "$(recipe_field "$name" CATEGORY)" "$st" "$name" "$ver" \
            "$(recipe_field "$name" DESCRIPTION)"
    done < <(recipe_names)
}

# ---- list ---------------------------------------------------------------------

recipes_render() {
    local total=0 n_installed=0 n_missing=0 n_shown=0 max_name=10
    local name st ver category desc hay search_lc="" shown=()
    [ -n "$SEARCH" ] && search_lc="${SEARCH,,}"

    while IFS= read -r name; do
        IFS=$'\t' read -r st ver <<< "$(recipe_state "$name")"
        category="$(recipe_field "$name" CATEGORY)"
        desc="$(recipe_field "$name" DESCRIPTION)"
        total=$((total + 1))
        if [ "$st" = "missing" ]; then
            n_missing=$((n_missing + 1))
        else
            n_installed=$((n_installed + 1))
        fi
        case "$FILTER_STATE" in
            installed) [ "$st" = "missing" ] && continue ;;
            missing)   [ "$st" != "missing" ] && continue ;;
        esac
        if [ -n "$search_lc" ]; then
            hay="${name,,} ${desc,,}"
            [[ "$hay" == *"$search_lc"* ]] || continue
        fi
        [ "${#name}" -gt "$max_name" ] && max_name="${#name}"
        n_shown=$((n_shown + 1))
        shown+=("${category}"$'\t'"${name}"$'\t'"${st}"$'\t'"${ver}"$'\t'"$(recipe_field "$name" VERSION)"$'\t'"$(recipe_recorded_version "$name")-"$'\t'"${desc}")
    done < <(recipe_names)

    echo "${C_BOLD}Recipes${C_NC} ${C_DIM}— software installed by a recipe${C_NC}"
    echo
    if [ "$n_shown" -eq 0 ]; then
        echo "${C_YELLOW}No recipes match the current filter.${C_NC}"
        echo
        return 0
    fi

    local name_w=$((max_name + 2)) cur_cat="" icon name_col note rver recorded
    while IFS=$'\t' read -r category name st ver rver recorded desc; do
        if [ "$category" != "$cur_cat" ]; then
            cur_cat="$category"
            echo "${C_BOLD}${C_CYAN}▸ ${category}${C_NC}"
        fi
        case "$st" in
            installed) icon="${C_GREEN}✓${C_NC}"; name_col="${C_GREEN}" ;;
            outdated)  icon="${C_YELLOW}↑${C_NC}"; name_col="${C_YELLOW}" ;;
            *)         icon="${C_DIM}○${C_NC}";   name_col="${C_DIM}" ;;
        esac
        note=""
        [ "$ver" != "-" ] && note=" ${C_DIM}(${ver})${C_NC}"
        if [ "$st" = "outdated" ]; then
            if recipe_is_incomplete "$name"; then
                note="${note} ${C_YELLOW}[installation not completed: install runs it again]${C_NC}"
            else
                note="${note} ${C_YELLOW}[installed by recipe r${recorded%-}]${C_NC}"
            fi
        fi
        printf '  %b  %b%-*s%b  %b%-9s%b %s%b\n' \
            "$icon" \
            "$name_col" "$name_w" "$name" "$C_NC" \
            "$C_DIM" "r${rver}" "$C_NC" \
            "$desc" "$note"
    done < <(printf '%s\n' "${shown[@]}" | LC_ALL=C sort -t$'\t' -k1,1 -k2,2)

    echo
    local summary="${C_BOLD}${total} recipes${C_NC} · ${C_GREEN}${n_installed} installed${C_NC} · ${C_DIM}${n_missing} not installed${C_NC}"
    if [ "$FILTER_STATE" != "all" ] || [ -n "$SEARCH" ]; then
        summary="${summary} · ${C_CYAN}${n_shown} shown${C_NC}"
    fi
    echo "$summary"
    echo
}

cmd_list() {
    local what="all"
    while [ $# -gt 0 ]; do
        case "$1" in
            -i|--installed) FILTER_STATE="installed" ;;
            -m|--missing)   FILTER_STATE="missing" ;;
            --tools)        what="tools" ;;
            --recipes)      what="recipes" ;;
            --)             shift; [ $# -gt 0 ] && SEARCH="$1"; break ;;
            -*)             echo "Unknown option: $1" >&2
                            echo "Try 'manzolo-app --help'." >&2; exit 2 ;;
            *)              SEARCH="$1" ;;
        esac
        shift
    done

    if [ "$what" != "recipes" ]; then
        tools_load
        if [ "$TOOLS_SOURCE" = "none" ]; then
            if [ "$what" = "tools" ]; then
                echo "${C_RED}✖ BashCollection repository not found.${C_NC}" >&2
                echo "  Set \$MANZOLO_REPO, run this from inside the repo, or add the APT" >&2
                echo "  repository with 'manzolo-app install manzolo-repo'." >&2
                exit 1
            fi
            echo
            echo "${C_DIM}BashCollection: no checkout and no APT repository here — 'manzolo-app install manzolo-repo' adds it.${C_NC}"
            echo
        elif [ "$TOOLS_SOURCE" = "unfetched" ]; then
            if [ "$what" = "tools" ]; then
                echo "${C_RED}✖ The list of the BashCollection packages was never downloaded here.${C_NC}" >&2
                echo "  'manzolo-app refresh' downloads it (apt-get update)." >&2
                exit 1
            fi
            echo
            echo "${C_YELLOW}BashCollection: the list of the packages was never downloaded here — 'manzolo-app refresh' downloads it.${C_NC}"
            echo
        else
            tools_render
        fi
    else
        echo
    fi
    [ "$what" != "tools" ] && recipes_render
    return 0
}

# ---- show ---------------------------------------------------------------------

cmd_show() {
    local kind name
    [ $# -eq 1 ] || die "Usage: manzolo-app show NAME"
    # here, not inside a $(…): the checkout found there would be lost with the sub-shell
    tools_load
    IFS=$'\t' read -r kind name <<< "$(resolve_item "$1")"
    [ -n "$kind" ] || die "No such tool or recipe: $1"
    DRY_RUN=1
    if [ "$kind" = "recipe" ]; then
        show_recipe "$name"
    else
        show_tool "$name"
    fi
}

show_recipe() {
    local name="$1" st ver recorded
    IFS=$'\t' read -r st ver <<< "$(recipe_state "$name")"
    recorded="$(recipe_recorded_version "$name")"
    echo "${C_BOLD}$name${C_NC} — $(recipe_field "$name" DESCRIPTION)"
    echo
    echo "kind      recipe r$(recipe_field "$name" VERSION), $(recipe_field "$name" CATEGORY)"
    case "$st" in
        installed) echo "state     ${C_GREEN}installed${C_NC}${recorded:+ by recipe r$recorded}" ;;
        outdated)
            if recipe_is_incomplete "$name"; then
                echo "state     ${C_YELLOW}installation not completed (it stopped, or the verification failed)${C_NC}"
            else
                echo "state     ${C_YELLOW}installed by recipe r$recorded, the recipe is now r$(recipe_field "$name" VERSION)${C_NC}"
            fi ;;
        *)         echo "state     not installed" ;;
    esac
    [ "$ver" != "-" ] && echo "version   $ver"
    echo "systems   $(recipe_field "$name" DISTROS)"
    echo "requires  $(recipe_field "$name" REQUIRES)"
    echo "--purge   deletes $(recipe_field "$name" PURGES)"
    echo
    echo "${C_BOLD}install runs:${C_NC}"
    recipe_call "$name" recipe_install
    echo
    echo "${C_BOLD}then verifies with:${C_NC}"
    recipe_call "$name" recipe_verify
    echo
    echo "${C_BOLD}uninstall runs:${C_NC}"
    recipe_call "$name" recipe_uninstall
}

show_tool() {
    local row category name state repo_ver aliases inst_ver pkg method desc
    row="$(tool_row "$1")"
    IFS=$'\t' read -r category name state repo_ver aliases inst_ver pkg method desc <<< "$row"
    echo "${C_BOLD}$name${C_NC} — $desc"
    echo
    echo "kind      BashCollection tool, $category"
    case "$state" in
        installed) echo "state     ${C_GREEN}installed${C_NC}" ;;
        outdated)  echo "state     ${C_YELLOW}installed $inst_ver, the newest is $repo_ver${C_NC}" ;;
        *)         echo "state     not installed" ;;
    esac
    echo "version   $repo_ver"
    echo "package   $pkg"
    [ "$aliases" != "-" ] && echo "aliases   $aliases"
    case "$method" in
        deb)  echo "installed as a package (apt)" ;;
        link) echo "installed from the checkout (manage_scripts.sh)" ;;
        file) echo "installed by hand: $BIN_DIR/$name" ;;
    esac
    echo
    echo "${C_BOLD}install runs:${C_NC}"
    tool_install "$name"
    if [ "$state" != "missing" ]; then
        echo
        echo "${C_BOLD}uninstall runs:${C_NC}"
        tool_uninstall "$name"
    fi
}

# ---- install and uninstall ----------------------------------------------------

parse_action_options() {
    NAMES=()
    while [ $# -gt 0 ]; do
        case "$1" in
            -n|--dry-run) DRY_RUN=1 ;;
            -y|--yes)     ASSUME_YES=1 ;;
            --purge)      PURGE=1 ;;
            --force)      FORCE=1 ;;
            -*)           echo "Unknown option: $1" >&2
                          echo "Try 'manzolo-app --help'." >&2; exit 2 ;;
            *)            NAMES+=("$1") ;;
        esac
        shift
    done
    [ "${#NAMES[@]}" -gt 0 ] || die "Which one? Give a name: 'manzolo-app list' shows them."
}

# Starts again under sudo when the commands are going to run for real
become_root() {
    local verb="$1"; shift
    [ "$DRY_RUN" -eq 1 ] && return 0
    [ -n "$ROOT" ] && return 0
    [ "$(id -u)" -eq 0 ] && return 0
    have sudo || die "This needs root, and there is no sudo: run it as root."
    echo "${C_DIM}root is needed: asking sudo${C_NC}"
    exec sudo env "MANZOLO_REPO=$REPO" "NO_COLOR=${NO_COLOR:-}" "$SELF" "$verb" --yes "$@"
}

cmd_install() {
    local wanted kind name step st ver failed=0
    local plan=() seen=" "
    parse_action_options "$@"
    tools_load

    for wanted in "${NAMES[@]}"; do
        IFS=$'\t' read -r kind name <<< "$(resolve_item "$wanted")"
        [ -n "$kind" ] || die "No such tool or recipe: $wanted"
        if [ "$kind" = "tool" ]; then
            IFS=$'\t' read -r _ _ st _ <<< "$(tool_row "$name")"
            if [ "$st" = "installed" ] && [ "$FORCE" -eq 0 ]; then
                echo "${C_DIM}$name is already installed.${C_NC}"
                continue
            fi
            [[ "$seen" == *" t:$name "* ]] || { plan+=("tool"$'\t'"$name"$'\t'""); seen="${seen}t:$name "; }
            continue
        fi
        recipe_order "$name" >/dev/null || die "$name: its requirements are broken. Run 'manzolo-app check'."
        while IFS= read -r step; do
            [[ "$seen" == *" r:$step "* ]] && continue
            # before anything runs: a requirement that cannot be installed here would
            # stop the chain half way
            recipe_allowed_here "$step" ||
                die "$step: this recipe is for $(recipe_field "$step" DISTROS), this system is $(os_base)."
            IFS=$'\t' read -r st ver <<< "$(recipe_state "$step")"
            if [ "$step" != "$name" ]; then
                # a requirement: only when it is not there
                [ "$st" = "missing" ] || continue
                plan+=("recipe"$'\t'"$step"$'\t'"required by $name")
            else
                if [ "$st" = "installed" ] && [ "$FORCE" -eq 0 ]; then
                    echo "${C_DIM}$name is already installed${ver:+ ($ver)}. --force runs the recipe again.${C_NC}"
                    continue
                fi
                plan+=("recipe"$'\t'"$step"$'\t'"")
            fi
            seen="${seen}r:$step "
        done < <(recipe_order "$name")
    done

    [ "${#plan[@]}" -gt 0 ] || return 0

    if [ "$DRY_RUN" -eq 0 ] && [ "$ASSUME_YES" -eq 0 ]; then
        echo "${C_BOLD}To install:${C_NC}"
        for step in "${plan[@]}"; do
            IFS=$'\t' read -r kind name wanted <<< "$step"
            echo "  $name${wanted:+ ${C_DIM}($wanted)${C_NC}}"
        done
        confirm "Proceed?" || { echo "Nothing done."; return 1; }
    fi
    local args=()
    [ "$FORCE" -eq 1 ] && args+=(--force)
    become_root install "${args[@]}" "${NAMES[@]}"
    apt_wait_for_lock

    for step in "${plan[@]}"; do
        IFS=$'\t' read -r kind name wanted <<< "$step"
        echo
        echo "${C_BOLD}▶ install $name${C_NC}${wanted:+ ${C_DIM}($wanted)${C_NC}}"
        if [ "$kind" = "recipe" ]; then
            recipe_install_one "$name"
        else
            tool_install "$name"
        fi
        # shellcheck disable=SC2181  # the two calls above must not sit inside "if"
        if [ $? -ne 0 ]; then
            failed=1
            [ "$step" = "${plan[-1]}" ] ||
                echo "${C_RED}Stopped: what comes after $name was not installed.${C_NC}" >&2
            break
        fi
    done
    return "$failed"
}

# ---- refresh ------------------------------------------------------------------
# What the repositories offer is what apt downloaded last. A live system, or one
# just written from an image, starts with no list at all: until this runs the
# BashCollection is empty and the recipes find no package.
cmd_refresh() {
    while [ $# -gt 0 ]; do
        case "$1" in
            -n|--dry-run) DRY_RUN=1 ;;
            -y|--yes)     ;;
            *)            echo "Unknown option: $1" >&2
                          echo "Try 'manzolo-app --help'." >&2; exit 2 ;;
        esac
        shift
    done
    tools_load
    become_root refresh
    apt_wait_for_lock
    run apt-get update || die "apt-get update failed: is this machine on line?"
    [ "$DRY_RUN" -eq 1 ] && return 0
    if [ "$TOOLS_SOURCE" = "none" ]; then
        echo "${C_DIM}The BashCollection repository is not configured here: 'manzolo-app install manzolo-repo' adds it.${C_NC}"
    elif [ "$TOOLS_SOURCE" != "checkout" ] && [ -z "$(apt_lists)" ]; then
        die "The list of $MANZOLO_APT_HOST did not arrive: see the messages of apt above."
    fi
    return 0
}

cmd_uninstall() {
    local wanted kind name step st dep failed=0 depth purges=""
    local plan=() chosen=" "
    parse_action_options "$@"
    tools_load

    for wanted in "${NAMES[@]}"; do
        IFS=$'\t' read -r kind name <<< "$(resolve_item "$wanted")"
        [ -n "$kind" ] || die "No such tool or recipe: $wanted"
        [[ "$chosen" == *" $kind:$name "* ]] && continue
        chosen="${chosen}$kind:$name "
        if [ "$kind" = "tool" ]; then
            IFS=$'\t' read -r _ _ st _ <<< "$(tool_row "$name")"
            if [ "$st" = "missing" ]; then
                echo "${C_DIM}$name is not installed.${C_NC}"
                continue
            fi
            plan+=("0"$'\t'"tool"$'\t'"$name")
        else
            if ! recipe_is_installed "$name" && [ "$FORCE" -eq 0 ]; then
                echo "${C_DIM}$name is not installed.${C_NC}"
                continue
            fi
            # who requires more goes first
            depth="$(recipe_order "$name" | wc -l)"
            plan+=("$depth"$'\t'"recipe"$'\t'"$name")
        fi
    done
    [ "${#plan[@]}" -gt 0 ] || return 0

    # A recipe that an installed one requires is removed only together with it
    for step in "${plan[@]}"; do
        IFS=$'\t' read -r depth kind name <<< "$step"
        [ "$kind" = "recipe" ] || continue
        while IFS= read -r dep; do
            [ -n "$dep" ] || continue
            [[ "$chosen" == *" recipe:$dep "* ]] ||
                die "$name is required by $dep, which is installed: remove $dep too, or first."
        done < <(recipe_dependents "$name")
        if [ "$PURGE" -eq 1 ]; then
            while IFS= read -r dep; do
                purges="$purges"$'\n'"  $dep  ($name)"
            done < <(recipe_list "$name" PURGES)
        fi
    done
    mapfile -t plan < <(printf '%s\n' "${plan[@]}" | sort -t$'\t' -k1,1nr)

    if [ "$DRY_RUN" -eq 0 ] && [ "$ASSUME_YES" -eq 0 ]; then
        echo "${C_BOLD}To remove:${C_NC}"
        for step in "${plan[@]}"; do
            IFS=$'\t' read -r depth kind name <<< "$step"
            echo "  $name"
        done
        if [ -n "$purges" ]; then
            echo "${C_RED}${C_BOLD}--purge also deletes, for good:${C_NC}$purges"
            confirm_word purge || { echo "Nothing done."; return 1; }
        else
            confirm "Proceed?" || { echo "Nothing done."; return 1; }
        fi
    fi
    local args=()
    [ "$FORCE" -eq 1 ] && args+=(--force)
    [ "$PURGE" -eq 1 ] && args+=(--purge)
    become_root uninstall "${args[@]}" "${NAMES[@]}"
    apt_wait_for_lock

    for step in "${plan[@]}"; do
        IFS=$'\t' read -r depth kind name <<< "$step"
        echo
        echo "${C_BOLD}▶ uninstall $name${C_NC}"
        if [ "$kind" = "recipe" ]; then
            recipe_uninstall_one "$name"
        else
            tool_uninstall "$name"
        fi
        # shellcheck disable=SC2181  # the two calls above must not sit inside "if"
        if [ $? -ne 0 ]; then
            failed=1
            [ "$step" = "${plan[-1]}" ] ||
                echo "${C_RED}Stopped: what comes after $name was not removed.${C_NC}" >&2
            break
        fi
    done
    return "$failed"
}

# ---- check ----------------------------------------------------------------------

cmd_check() {
    local problems name
    if ! problems="$(recipes_validate)"; then
        echo "${C_RED}✖ The recipes have defects:${C_NC}" >&2
        printf '%s\n' "$problems" | sed 's/^/  /' >&2
        return 1
    fi
    # a recipe must not take the name of a tool: "install NAME" would not know which
    tools_load
    problems=""
    while IFS= read -r name; do
        tool_row "$name" >/dev/null && problems="$problems"$'\n'"  $name: a tool has this name too"
    done < <(recipe_names)
    if [ -n "$problems" ]; then
        echo "${C_RED}✖ The recipes have defects:${C_NC}$problems" >&2
        return 1
    fi
    echo "${C_GREEN}✔ $(recipe_names | wc -l) recipes, no defect.${C_NC}"
}
