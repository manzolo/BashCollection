#!/usr/bin/env bash
# manzolo-dialog must answer as dialog and whiptail do: each case is run with the
# real program and with ours, in a terminal of tmux, with the same keys; status
# and answer have to be the same. Then what only ours does.
#
# Usage: bash tests/manzolo-dialog/test.sh        (needs tmux, dialog, whiptail)
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
export MD="$ROOT/system/manzolo-dialog/manzolo-dialog.sh"
for tool in tmux dialog whiptail python3; do
    command -v $tool >/dev/null || { echo "$tool is needed"; exit 1; }
done
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export LANG=C.UTF-8 LC_ALL=C.UTF-8
printf 'one\ntwo\n' > "$TMP/file"

# show NAME TERM KEYS COMMAND: the command in a terminal, the keys (blank between them), the outcome in NAME.out
show() {
    local name=$1 term=$2 keys=$3 command=$4 key i
    printf '%s\n' "cd '$TMP'; export TERM=$term" "$command" 'echo "status $?" >> "'"$TMP/$name"'.out"' > "$TMP/$name.sh"
    : > "$TMP/$name.out"
    tmux -L "md$$$name" -f /dev/null new-session -d -x 100 -y 30 "bash '$TMP/$name.sh'"
    for ((i = 0; i < 40; i++)); do    # until it is drawn
        [ -z "$(tmux -L "md$$$name" capture-pane -p 2>/dev/null | tr -d ' \n')" ] || break
        sleep 0.05
    done
    sleep 0.3
    tmux -L "md$$$name" capture-pane -p > "$TMP/$name.screen" 2>/dev/null
    for key in $keys; do tmux -L "md$$$name" send-keys "$key" 2>/dev/null; sleep 0.12; done
    # as long as the slowest case takes (the bar: 2.5 s), and more: on a busy machine 2 s were not enough
    for ((i = 0; i < 200; i++)); do ! grep -q '^status\|[^ ]status ' "$TMP/$name.out" || break; sleep 0.05; done
    tmux -L "md$$$name" kill-server 2>/dev/null
    return 0
}

n=0
# as_real WHAT PROGRAM KEYS ARGUMENTS
as_real() {
    n=$((n + 1)); echo "$1" > "$TMP/c$n.what"
    (
        show "c${n}r" xterm-256color "$3" "$2 $4 2>'$TMP/c${n}r.out'" &
        show "c${n}o" xterm-256color "$3" "'$MD' $2 $4 2>'$TMP/c${n}o.out'" &
        wait
        if cmp -s "$TMP/c${n}r.out" "$TMP/c${n}o.out" && grep -q status "$TMP/c${n}r.out"; then
            echo "  ok   $2: $1"
        else
            echo "  FAIL $2: $1: real $(tr '\n' '~' < "$TMP/c${n}r.out"), ours $(tr '\n' '~' < "$TMP/c${n}o.out")"
        fi > "$TMP/c$n.result"
    ) &
    [ $((n % 6)) -ne 0 ] || wait
}

for p in dialog whiptail; do
    as_real "a menu, the first" $p "Enter" "--title T --menu 'Pick\none' 15 50 5 a1 first b2 'the second' c3 third"
    as_real "down" $p "Down Down Enter" "--menu Pick 15 50 5 a1 first b2 second c3 third"
    as_real "Esc" $p "Escape" "--menu Pick 15 50 5 a1 first b2 second"
    as_real "the entry proposed" $p "Enter" "--default-item b2 --menu Pick 15 50 5 a1 first b2 second"
    as_real "a letter" $p "c Enter" "--menu Pick 15 50 5 a1 first b2 second c3 third"
    as_real "a tag with blanks and quotes" $p "Enter" "--menu Pick 15 50 5 'my \"disk\" è 1' first b2 second"
    as_real "yes" $p "Enter" "--yesno 'Sure?' 10 40"
    as_real "no" $p "Right Enter" "--yesno 'Sure?' 10 40"
    as_real "no is proposed" $p "Enter" "--defaultno --yesno 'Sure?' 10 40"
    as_real "a question and Esc" $p "Escape" "--yesno 'Sure?' 10 40"
    as_real "a message" $p "Enter" "--msgbox 'Done\n\nAll of it' 10 40"
    as_real "a text" $p "D E S T R O Y Enter" "--inputbox 'Type it' 10 40"
    as_real "a text that was there, corrected" $p "BSpace BSpace 9 9 Enter" "--inputbox 'Size' 10 40 10G"
    as_real "nothing written" $p "Enter" "--inputbox 'Type it' 10 40"
    as_real "a text and Esc" $p "a Escape" "--inputbox 'Type it' 10 40"
    as_real "accents" $p "è ù Enter" "--inputbox 'Type it' 10 40"
    as_real "a password" $p "x y z Enter" "--passwordbox 'Secret' 10 40"
    as_real "ticks" $p "Space Down Down Space Enter" "--checklist Pick 15 50 5 a1 first off b2 second on 'c 3' third off"
    as_real "ticks, one for each line" $p "Space Enter" "--separate-output --checklist Pick 15 50 5 a1 first off b2 second on"
    as_real "no tick" $p "Enter" "--checklist Pick 15 50 5 a1 first off b2 second off"
    as_real "a file" $p "Enter" "--textbox '$TMP/file' 15 50"
    as_real "the answer on another descriptor" $p "Enter" "--output-fd 3 --menu Pick 15 50 5 a1 first 3>&2"
    as_real "one of a list" $p "Down Space Enter" "--radiolist Pick 15 50 5 a1 first on b2 second off"
done
as_real "options after the entries" whiptail "Enter" "--menu Pick 15 50 5 a1 first b2 second --default-item b2"
as_real "a form" dialog "Right Right Right Right x Down y Enter" "--form Data 15 60 2 Name: 1 1 home 1 10 20 0 Host: 2 1 '' 2 10 20 0"
as_real "the answer on stdout" dialog "Enter" "--stdout --menu Pick 15 50 5 a1 first 2>&1"
wait
for ((i = 1; i <= n; i++)); do cat "$TMP/c$i.result"; done | tee "$TMP/results"

echo "only ours"
result() { if [ "$2" = 0 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fi | tee -a "$TMP/results"; }
is() { [ "$(tr '\n' '~' < "$TMP/$2.out")" = "$3" ]; result "$1" $?; }
on_screen() { grep -qE -- "$3" "$TMP/$2.screen"; result "$1" $?; }
show capture xterm-256color "Down Enter" "a=\$('$MD' dialog --menu Pick 15 50 5 a1 x b2 y 2>&1 >/dev/tty); s=\$?; echo \"\$a \$s\" > '$TMP/capture.out'; true" &
show capture2 xterm-256color "Down Enter" "a=\$('$MD' whiptail --menu Pick 15 50 5 a1 x b2 y 3>&1 1>&2 2>&3); echo \"\$a \$?\" > '$TMP/capture2.out'" &
show gauge xterm-256color "" "(echo 10; sleep 1; printf 'XXX\n60\nSecond part\nXXX\n'; sleep 1.5) | '$MD' whiptail --gauge 'First part' 8 50 0" &
show heading xterm-256color "Down Enter" "'$MD' dialog --menu Pick 15 50 5 a1 first '---' '--- Disks ---' b2 second 2>'$TMP/heading.out'" &
show table xterm-256color "Enter" "'$MD' dialog --title 'Disks' --msgbox 'NAME   SIZE\nsda    100G\nsdb1    20G' 10 40" &
show bad xterm-256color "Enter" "'$MD' dialog --menu Pick 15 50 5 a1 \$'evil\e[2Jname'" &
wait
show console linux "Enter" "'$MD' whiptail --title '🔍 Tools' --menu Pick 15 50 5 1 '💾 → 📁 Copy it'" &
show after xterm-256color "Enter" "echo before; '$MD' whiptail --msgbox hello 10 40; tmux -L md$$after capture-pane -p > '$TMP/after.screen2'" &
show killed xterm-256color "C-c" "trap : INT; '$MD' dialog --yesno 'Sure?' 10 40" &
show typed xterm-256color "" "sleep 0.6; '$MD' dialog --yesno 'Sure?' 10 40" &
sleep 0.4; tmux -L "md$$typed" send-keys Enter 2>/dev/null
show disks xterm-256color "Enter" "'$MD' dialog --menu 'Which one\n       DEVICE       │ SIZE    │ MODEL' 22 98 12 0 '/dev/sda     │ 232,9G  │ Fast 850' 1 '/dev/nvme0n1 │ 1,8T    │ Big 990'" &
show folder xterm-256color "Enter" "'$MD' dialog --menu Pick 15 50 5 1 '📁 Musica' 2 '⚠️ party🎉.img' 3 'ok ✅'" &
show unknown xterm-256color "Enter" "'$MD' dialog --calendar 'A day' 0 0 5 6 2026 2>'$TMP/unknown.out'" &
wait
MANZOLO_DIALOG=off bash "$MD" --functions > "$TMP/off"
is "the answer with 2>&1 >/dev/tty" capture "b2 0~status 0~"
is "the answer with 3>&1 1>&2 2>&3" capture2 "b2 0~status 0~"
is "a bar that ends" gauge "status 0~"
on_screen "with its text and number" gauge 'First part|10%'
is "a line that divides is skipped" heading "b2status 0~"
on_screen "and shown as a title" heading '^ *│  Disks +│'
on_screen "the columns of a table stay" table 'sdb1    20G'
on_screen "no control characters from a name" bad 'evil\?\[2Jname'
on_screen "no emoji before the words" console '^[^0-9]*1   Copy it'
grep -q before "$TMP/after.screen2" && ! grep -q hello "$TMP/after.screen2"; result "the terminal is as it was" $?
on_screen "the emoji are there in a window" folder '1   📁 Musica'
on_screen "each row ends at the frame, with them too" folder '2   ⚠️ party🎉.img +│$'
on_screen "the names of the columns are over them" disks '^ *│ +DEVICE +SIZE +MODEL +│$'
r=$(grep -oE '^.*SIZE' "$TMP/disks.screen"); d=$(grep -oE '^.*1,8T' "$TMP/disks.screen"); [ $((${#r} - 4)) = $((${#d} - 4)) ]; result "in the same place" $?
is "Ctrl-C is not an answer" killed "status 130~"
is "an Enter pressed before the question does not answer it" typed ""
is "what it does not know is done by the real one" unknown "05/06/2026status 0~"
[ ! -s "$TMP/off" ]; result "MANZOLO_DIALOG=off" $?
setsid bash "$MD" dialog --menu x 10 40 2 a b < /dev/null > /dev/null 2>&1; [ $? = 255 ]; result "no terminal: an error, not an answer" $?
(echo 10; echo 20) | setsid bash "$MD" whiptail --gauge x 8 40 0 > /dev/null 2>&1; [ "${PIPESTATUS[*]}" = "0 0" ]; result "no terminal: a bar lets the work go on" $?

! grep FAIL "$TMP/results" >/dev/null && echo "all ok"
