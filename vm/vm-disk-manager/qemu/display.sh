# shellcheck shell=bash
# shellcheck disable=SC2034  # QEMU_ENV is read by qemu.sh and gparted.sh
# The window of QEMU under sudo. The desktop of the user does not let root in
# through X11, and QEMU dies with "gtk initialization failed": through the
# Wayland socket of the session it can. Without one, the X11 keys of the user.
#
# qemu_window_env: fills QEMU_ENV, to be put before the command of QEMU.
qemu_window_env() {
    QEMU_ENV=()
    [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_UID:-}" ] && [ "$SUDO_UID" != 0 ] || return 0
    local run="${RUN_USER_DIR:-/run/user}/$SUDO_UID" socket keys home
    socket=$(find "$run" -maxdepth 1 -type s -name 'wayland-*' 2>/dev/null | sort | head -n 1)
    if [ -n "$socket" ]; then
        QEMU_ENV=(env "XDG_RUNTIME_DIR=$run" "WAYLAND_DISPLAY=${socket##*/}" GDK_BACKEND=wayland)
        return 0
    fi
    [ -z "${XAUTHORITY:-}" ] || return 0
    home=$(getent passwd "$SUDO_UID" | cut -d: -f6)
    for keys in "$home/.Xauthority" "$run/gdm/Xauthority" "$run"/.mutter-Xwaylandauth* "$run"/xauth_*; do
        [ -f "$keys" ] || continue
        QEMU_ENV=(env "DISPLAY=${DISPLAY:-:0}" "XAUTHORITY=$keys")
        return 0
    done
}
