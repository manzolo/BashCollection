# The menus have a screen of their own, as less and vim do: when they are over
# the terminal is as it was, with what was written in it before.
SCREEN_OPEN=false
CANCELLED=false

screen_open() {
    [[ "$SCREEN_OPEN" == false ]] || return 0
    SCREEN_OPEN=true
    tput smcup 2>/dev/null > /dev/tty || true
    stty -echo 2>/dev/null < /dev/tty || true    # keys pressed while a menu is drawn
}

# screen_message TEXT: while there is something to wait for
screen_message() {
    { clear; printf '\n  %s\n' "$1"; } 2>/dev/null > /dev/tty || true
}

screen_close() {
    [[ "$SCREEN_OPEN" == true ]] || return 0
    SCREEN_OPEN=false
    stty echo 2>/dev/null < /dev/tty || true
    tput cnorm 2>/dev/null > /dev/tty || true
    # the console has one screen only: there it is wiped
    if ! tput rmcup 2>/dev/null > /dev/tty; then clear > /dev/tty 2>/dev/null || true; fi
}

# Who presses Cancel made no error: one line, and the rest goes to the log file.
cancel() {
    screen_close
    # shellcheck disable=SC2034  # read by log.sh
    CANCELLED=true
    echo "Cancelled: no system was entered."
    exit 1
}
