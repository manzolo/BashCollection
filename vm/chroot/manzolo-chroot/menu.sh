# The menus of mchroot, drawn here: one frame, a bar as wide as it on the chosen
# entry, titles that cannot be chosen, the details at the bottom. They are drawn
# on the terminal and the answer goes to stdout. Status 1: Esc.

ui_setup() {
    local probe='─'
    UI_LINES=24 UI_COLUMNS=80
    read -r UI_LINES UI_COLUMNS < <(stty size < /dev/tty 2>/dev/null || echo "24 80") || true
    [[ "$UI_LINES" -ge 10 && "$UI_COLUMNS" -ge 40 ]] || { UI_LINES=24; UI_COLUMNS=80; }
    if [[ ${#probe} -eq 1 ]]; then
        UI_BOX=(╭ ╮ ╰ ╯ ─ │ ├ ┤) UI_ARROWS="↑↓" UI_MORE=(▲ ▼) UI_DOTS=…
        # the font of the console has no round corners
        [[ "${TERM:-}" != linux ]] || UI_BOX=(┌ ┐ └ ┘ ─ │ ├ ┤)
    else
        UI_BOX=(+ + + + - '|' + +) UI_ARROWS="Up/Down" UI_MORE=('^' 'v') UI_DOTS=.
    fi
    case "${TERM:-}" in
        *256color*|*kitty*|*ghostty*|*alacritty*|foot*)
            UI_TEXT=$'\e[0;38;5;253;48;5;235m' UI_DIM=$'\e[0;38;5;246;48;5;235m'
            UI_LINE=$'\e[0;38;5;240;48;5;235m' UI_TITLE=$'\e[0;1;38;5;215;48;5;235m'
            UI_BAR=$'\e[0;1;38;5;234;48;5;215m' ;;
        *)
            UI_TEXT=$'\e[0;1;37;40m' UI_DIM=$'\e[0;37;40m' UI_LINE=$'\e[0;33;40m'
            UI_TITLE=$'\e[0;33;40m' UI_BAR=$'\e[0;30;43m' ;;
    esac
}

# ui_fit TEXT WIDTH: sets UI_FIT to the text in exactly that many characters
# (printf %-20s counts bytes)
ui_fit() {
    local text=$1 width=$2 pad
    [[ ${#text} -le $width ]] || text="${text:0:width-1}$UI_DOTS"
    printf -v pad '%*s' $((width - ${#text})) ''
    UI_FIT=$text$pad
}

# ui_key: sets UI_KEY to up, down, home, end, pgup, pgdn, enter, esc, back or the character
ui_key() {
    local char="" sequence=""
    IFS= read -rsn1 char < /dev/tty || { UI_KEY=esc; return 0; }
    case "$char" in
        '') UI_KEY=enter; return 0 ;;
        $'\x7f'|$'\b') UI_KEY=back; return 0 ;;
        $'\e') ;;
        *) UI_KEY=$char; return 0 ;;
    esac
    while IFS= read -rsn1 -t 0.05 char < /dev/tty; do
        sequence+=$char
        [[ "$sequence" == [\[O] || "$char" != [A-Za-z~] ]] || break
    done
    case "$sequence" in
        '') UI_KEY=esc ;;
        '[A'|OA) UI_KEY=up ;;
        '[B'|OB) UI_KEY=down ;;
        '[H'|OH|'[1~'|'[7~') UI_KEY=home ;;
        '[F'|OF|'[4~'|'[8~') UI_KEY=end ;;
        '[5~') UI_KEY=pgup ;;
        '[6~') UI_KEY=pgdn ;;
        *) UI_KEY=other ;;
    esac
}

# ui_frame TITLE KEYS LINES...: draws the whole box, in the middle. A line is a
# style (text, dim, title, bar, rule) and a text, with ":" between them.
ui_frame() {
    local title=$1 keys=$2 width=$UI_WIDTH top left out rule line row
    shift 2
    top=$(((UI_LINES - $# - 4) / 2 + 1)); [[ $top -ge 1 ]] || top=1
    left=$(((UI_COLUMNS - width - 2) / 2 + 1))
    printf -v rule '%*s' "$width" ''; rule=${rule// /${UI_BOX[4]}}
    out=$'\e[?25l\e[0m\e[2J'
    out+=$'\e['"$top;${left}H$UI_LINE${UI_BOX[0]}${UI_BOX[4]}$UI_TITLE $title $UI_LINE${rule:0:width-${#title}-3}${UI_BOX[1]}"
    row=$((top + 1))
    for line in "$@" "rule:" "dim:$keys"; do
        out+=$'\e['"$row;${left}H$UI_LINE"
        if [[ "$line" == rule:* ]]; then
            out+="${UI_BOX[6]}$rule${UI_BOX[7]}"
        else
            ui_fit "  ${line#*:}" "$width"
            out+="${UI_BOX[5]}"
            case "$line" in
                bar:*) out+=$UI_BAR ;;
                dim:*) out+=$UI_DIM ;;
                title:*) out+=$UI_TITLE ;;
                *) out+=$UI_TEXT ;;
            esac
            out+="$UI_FIT$UI_LINE${UI_BOX[5]}"
        fi
        row=$((row + 1))
    done
    out+=$'\e['"$row;${left}H${UI_BOX[2]}$rule${UI_BOX[3]}"$'\e[0m'
    printf '%s' "$out" > /dev/tty
}

# ui_menu TITLE HELP DEFAULT (ANSWER TEXT DETAILS)...: an entry with no answer is
# a title. A tab in the text: what follows goes to the right.
ui_menu() {
    local title=$1 help=$2 default=$3 answers=() texts=() details=() i
    shift 3
    while [[ $# -ge 3 ]]; do
        answers+=("$1"); texts+=("$2"); details+=("$3"); shift 3
    done
    local count=${#answers[@]} now=-1 first=0 rows moved step wide=52 any=false lines text style right
    for ((i = 0; i < count; i++)); do
        [[ -n "${answers[i]}" ]] || continue
        [[ $now -ge 0 ]] || now=$i
        [[ "${answers[i]}" != "$default" ]] || now=$i
    done
    [[ $now -ge 0 ]] || return 1
    for ((i = 0; i < count; i++)); do
        [[ ${#texts[i]} -le $wide ]] || wide=${#texts[i]}
        [[ -z "${details[i]}" ]] || any=true
    done
    while true; do
        ui_setup
        UI_WIDTH=$((wide + 8))
        [[ $UI_WIDTH -le $((UI_COLUMNS - 4)) ]] || UI_WIDTH=$((UI_COLUMNS - 4))
        rows=$((UI_LINES - 12)); [[ $rows -ge 3 ]] || rows=3
        [[ $rows -le $count ]] || rows=$count
        [[ $now -ge $first ]] || first=$now
        [[ $now -lt $((first + rows)) ]] || first=$((now - rows + 1))
        # the title above the first entry
        [[ $first -ne 1 || -n "${answers[0]}" ]] || [[ $now -ge $rows ]] || first=0

        text=""; [[ $first -eq 0 ]] || text="   ${UI_MORE[0]}"
        lines=("text:" "dim:$help$text" "text:")
        for ((i = first; i < first + rows; i++)); do
            text=${texts[i]} style=text
            [[ -n "${answers[i]}" ]] || style=title
            [[ $i -ne $now ]] || style=bar
            if [[ "$text" == *$'\t'* ]]; then
                right=${text#*$'\t'}
                ui_fit "${text%%$'\t'*}" $((UI_WIDTH - 6 - ${#right}))
                text="$UI_FIT  $right"
            fi
            lines+=("$style:$text")
        done
        text=""; [[ $((first + rows)) -ge $count ]] || text=${UI_MORE[1]}
        lines+=("dim:$text")
        if [[ "$any" == true ]]; then
            lines+=("rule:")
            text=${details[now]}; step=$((UI_WIDTH - 4)); right=""
            if [[ ${#text} -gt $step ]]; then
                right=${text:0:step}; right=${right% *}
                text=${text:${#right}}; text=${text# }
                lines+=("text:$right" "text:$text")
            else
                lines+=("text:$text" "text:")
            fi
        fi
        ui_frame "$title" "$UI_ARROWS choose    Enter confirm    Esc leave" "${lines[@]}"

        ui_key
        step=0 moved=$now
        case "$UI_KEY" in
            enter) printf '%s\n' "${answers[now]}"; return 0 ;;
            esc|q) return 1 ;;
            up|k) step=-1 moved=$((now - 1)) ;;
            down|j) step=1 moved=$((now + 1)) ;;
            pgup) step=-1 moved=$((now - rows)); [[ $moved -ge 0 ]] || { moved=0; step=1; } ;;
            pgdn) step=1 moved=$((now + rows)); [[ $moved -lt $count ]] || { moved=$((count - 1)); step=-1; } ;;
            home) step=1 moved=0 ;;
            end) step=-1 moved=$((count - 1)) ;;
        esac
        # past the titles
        while [[ $moved -ge 0 && $moved -lt $count && -z "${answers[moved]}" ]]; do moved=$((moved + step)); done
        [[ $moved -lt 0 || $moved -ge $count ]] || now=$moved
    done
}

# ui_yes TITLE QUESTION yes|no [DETAILS]: status 0 for yes. Esc is no.
ui_yes() {
    [[ "$(ui_menu "$1" "$2" "$3" yes "Yes" "${4:-}" no "No" "${4:-}")" == yes ]]
}

# ui_input TITLE HELP TEXT: a line to write
ui_input() {
    local title=$1 help=$2 value=$3 shown
    while true; do
        ui_setup
        UI_WIDTH=64; [[ $UI_WIDTH -le $((UI_COLUMNS - 4)) ]] || UI_WIDTH=$((UI_COLUMNS - 4))
        shown=$value
        [[ ${#shown} -le $((UI_WIDTH - 6)) ]] || shown=${shown: -$((UI_WIDTH - 6))}
        ui_frame "$title" "Enter confirm    Esc leave" "text:" "dim:$help" "text:" "bar:${shown}_" "text:"
        ui_key
        case "$UI_KEY" in
            enter) printf '%s\n' "$value"; return 0 ;;
            esc) return 1 ;;
            back) value=${value%?} ;;
            up|down|home|end|pgup|pgdn|other) ;;
            *) value+=$UI_KEY ;;
        esac
    done
}
