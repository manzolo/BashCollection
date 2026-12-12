# Helpers to explore a whiptail/dialog tool by hand before writing its clip: the tool runs in a
# tmux session inside the recording VM, these read its screen and send it keys.
#
#   . ~/lab/BashCollection/docs/video/stage/walk.sh      (as the user the clip will use)
#   start "sudo vm-disk-manager"; w "ALWAYS BACK UP"; k Enter; cap first-menu
#
# cap NAME      prints the screen, without its empty lines
# k KEY...      sends keys (tmux names: Enter, Down, Escape, ...)
# w TEXT [N]    waits until TEXT is on screen (N tries, half a second each; default 40)
# start CMD     a fresh 110x32 session running CMD in ~/lab/demo
cap() { echo "=========== $1"; tmux capture-pane -t t -p | grep -v "^ *$"; }
k() { tmux send-keys -t t "$@"; sleep 0.6; }
w() { for _ in $(seq 1 "${2:-40}"); do tmux capture-pane -t t -p | grep -q -- "$1" && return 0; sleep 0.5; done; echo "!! timeout waiting for: $1"; cap timeout; return 1; }
start() { tmux kill-server 2>/dev/null; sleep 1; cd ~/lab/demo || return; tmux new-session -d -s t -x 110 -y 32 "export LC_ALL=C.UTF-8; $1; sleep 600"; }
