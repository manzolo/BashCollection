# manzolo-app module: the panel — fzf, one level inside the other
# Sourced by manzolo-app.sh — do not execute directly.
#
#   top             BashCollection · one entry per recipe category · Everything ·
#                   Refresh the lists (apt-get update)
#   BashCollection  its domains (vm, disk, system…) · All the tools
#   items           the tools or recipes of the entry: Enter acts on them
#
# Enter goes in, Esc goes back; typing filters at every level. Only options that
# the fzf of Ubuntu 22.04 (0.29) already has.

PANEL_ITEMS=""   # what "manzolo-app __items" prints, read again after every action

panel_reload() {
    # a new process: what was installed a moment ago must be seen
    PANEL_ITEMS="$("$SELF" __items)"
}

# The repository is configured and apt never downloaded its list: read from the
# files every time, because "Refresh the lists" changes the answer
panel_unfetched() {
    [ -z "$REPO" ] && [ -z "$(apt_lists)" ] && apt_repo_configured
}

panel_refresh() {
    clear 2>/dev/null || true
    echo "${C_BOLD}manzolo-app${C_NC} — refresh the lists"
    echo
    "$SELF" refresh
    panel_pause
    panel_reload
}

panel_title() {
    case "$1" in
        bashcollection) printf 'BashCollection' ;;
        *)              printf '%s' "${1^}" ;;
    esac
}

# "N of M installed" for the items of group $1 and of the groups under it (all for "")
panel_count() {
    awk -F'\t' -v g="$1" '
        g == "" || $3 == g || index($3, g "/") == 1 { m++; if ($4 != "missing") n++ }
        END { printf "%d of %d installed", n, m }' <<< "$PANEL_ITEMS"
}

# stdin: "key<TAB>text" lines. Prints the key chosen; returns 1 on Esc.
panel_pick() {
    local prompt="$1" header="$2" out
    out="$(fzf --color='bg+:236,fg+:215:bold,hl:215,hl+:215,pointer:215,marker:215,prompt:215,header:246,info:246,border:240' --ansi --no-multi --delimiter=$'\t' --with-nth=2 --layout=reverse \
        --height=100% --prompt="$prompt" --header="$header")" || return 1
    [ -n "$out" ] || return 1
    printf '%s' "${out%%$'\t'*}"
}

panel_top() {
    local group tools_note refresh_note
    tools_note="${C_DIM}my tools — $(panel_count bashcollection)${C_NC}"
    refresh_note="${C_DIM}apt-get update: what the repositories offer now${C_NC}"
    if panel_unfetched; then
        tools_note="${C_YELLOW}my tools — the list was never downloaded here: Refresh the lists${C_NC}"
        refresh_note="${C_YELLOW}apt-get update: downloads what is missing above${C_NC}"
    fi
    {
        printf 'bashcollection\t%-18s %s\n' "BashCollection" "$tools_note"
        while IFS= read -r group; do
            [ -n "$group" ] || continue
            printf '%s\t%-18s %s\n' "$group" "$(panel_title "$group")" "${C_DIM}$(panel_count "$group")${C_NC}"
        done < <(awk -F'\t' '$2 == "recipe" {print $3}' <<< "$PANEL_ITEMS" | sort -u)
        printf 'all\t%-18s %s\n' "Everything" "${C_DIM}tools and recipes together — $(panel_count "")${C_NC}"
        printf 'refresh\t%-18s %s\n' "Refresh the lists" "$refresh_note"
    } | panel_pick "manzolo-app > " "Enter: open · Esc: quit · type to filter"
}

panel_domains() {
    local group
    {
        while IFS= read -r group; do
            [ -n "$group" ] || continue
            printf '%s\t%-18s %s\n' "$group" "${group#bashcollection/}" "${C_DIM}$(panel_count "$group")${C_NC}"
        done < <(awk -F'\t' '$2 == "tool" {print $3}' <<< "$PANEL_ITEMS" | sort -u)
        printf 'bashcollection\t%-18s %s\n' "All the tools" "${C_DIM}$(panel_count bashcollection)${C_NC}"
    } | panel_pick "BashCollection > " "Enter: open · Esc: back · type to filter"
}

# The items of a group, one line each; prints the ids chosen, one per line
panel_items() {
    local group="$1" title="$2" id kind grp state name ver desc icon tail
    while IFS=$'\t' read -r id kind grp state name ver desc; do
        [ -n "$id" ] || continue
        if [ "$group" != "all" ] && [ "$grp" != "$group" ] && [[ "$grp" != "$group/"* ]]; then
            continue
        fi
        case "$state" in
            installed) icon="${C_GREEN}✓${C_NC}" ;;
            outdated)  icon="${C_YELLOW}↑${C_NC}" ;;
            *)         icon="${C_DIM}○${C_NC}" ;;
        esac
        tail=""
        if [ "$group" = "all" ] || [ "$group" = "bashcollection" ]; then
            tail="  ${C_DIM}[${grp#bashcollection/}]${C_NC}"
        fi
        # a version as long as 5:29.10.2-1~ubuntu.26.04~resolute would push the rest away
        [ "${#ver}" -gt 18 ] && ver="${ver:0:17}…"
        printf '%s\t%s %-24s %s%-18s%s %s%s\n' "$id" "$icon" "$name" "$C_DIM" "$ver" "$C_NC" "$desc" "$tail"
    done <<< "$PANEL_ITEMS" |
        fzf --color='bg+:236,fg+:215:bold,hl:215,hl+:215,pointer:215,marker:215,prompt:215,header:246,info:246,border:240' --ansi --multi --delimiter=$'\t' --with-nth=2 --layout=reverse --height=100% \
            --prompt="$title > " \
            --header="Enter: install ○ / update ↑ / uninstall ✓ · Tab: select more · Esc: back" \
            --preview="$(printf '%q' "$SELF") show {1}" --preview-window=right:50%:wrap |
        cut -f1
}

panel_pause() {
    echo
    read -r -p "Enter to go back to the panel… " _ || true
}

# What Enter does to the chosen items, after showing it and asking
panel_act() {
    local ids=("$@") id state answer purgeable=0
    local install=() remove=() extra=()
    for id in "${ids[@]}"; do
        state="$(awk -F'\t' -v id="$id" '$1 == id {print $4}' <<< "$PANEL_ITEMS")"
        if [ "$state" = "installed" ]; then
            remove+=("$id")
            if [ "${id%%:*}" = "r" ] && [ -n "$(recipe_list "${id#r:}" PURGES)" ]; then
                purgeable=1
            fi
        else
            install+=("$id")
        fi
    done

    clear 2>/dev/null || true
    echo "${C_BOLD}manzolo-app${C_NC}"
    echo
    [ "${#install[@]}" -gt 0 ] && echo "  ${C_GREEN}install / update:${C_NC} ${install[*]#?:}"
    [ "${#remove[@]}" -gt 0 ]  && echo "  ${C_RED}uninstall:${C_NC}        ${remove[*]#?:}"
    echo
    if [ "$purgeable" -eq 1 ]; then
        read -r -p "Proceed? [y] yes · [p] yes, and delete the data too (purge) · [N] no: " answer || answer=""
    else
        read -r -p "Proceed? [y/N] " answer || answer=""
    fi
    case "$answer" in
        y|Y|s|S)
            ;;
        p|P)
            [ "$purgeable" -eq 1 ] || return 0
            echo "${C_RED}${C_BOLD}Deleted for good:${C_NC}"
            for id in "${remove[@]}"; do
                [ "${id%%:*}" = "r" ] && echo "  ${id#r:}: $(recipe_field "${id#r:}" PURGES)"
            done
            if ! confirm_word purge; then
                echo "Nothing done."
                panel_pause
                return 0
            fi
            extra=(--purge)
            ;;
        *)
            return 0
            ;;
    esac

    # each in its own process: it asks sudo by itself, and one failing does not stop the other
    if [ "${#install[@]}" -gt 0 ]; then
        "$SELF" install --yes "${install[@]}"
    fi
    if [ "${#remove[@]}" -gt 0 ]; then
        "$SELF" uninstall --yes ${extra[@]+"${extra[@]}"} "${remove[@]}"
    fi
    panel_pause
}

cmd_panel() {
    local group sub ids answer
    have fzf || die "The panel needs fzf: sudo apt install fzf (or use 'manzolo-app list')."
    if [ ! -t 0 ] || [ ! -t 1 ]; then
        die "The panel needs a terminal. 'manzolo-app list' prints the same things."
    fi
    tools_load
    # the processes started from here (preview, install, uninstall) use the same checkout
    [ -n "$REPO" ] && export MANZOLO_REPO="$REPO"
    panel_reload

    # a live system starts here: say it once, the entry stays in the panel
    if panel_unfetched; then
        echo "The list of the BashCollection packages was never downloaded on this system,"
        echo "so there is nothing to choose from yet."
        read -r -p "Download it now (apt-get update)? [Y/n] " answer || answer="n"
        case "$answer" in
            n|N) ;;
            *)   panel_refresh ;;
        esac
    fi

    while true; do
        group="$(panel_top)" || return 0
        if [ "$group" = "refresh" ]; then
            panel_refresh
            continue
        fi
        while true; do
            sub="$group"
            if [ "$group" = "bashcollection" ]; then
                sub="$(panel_domains)" || break
            fi
            while true; do
                mapfile -t ids < <(panel_items "$sub" "$(panel_title "${sub#bashcollection/}")")
                [ "${#ids[@]}" -gt 0 ] || break
                panel_act "${ids[@]}"
                panel_reload
            done
            [ "$group" = "bashcollection" ] || break
        done
    done
}
