#!/bin/bash
# PKG_NAME: manzolo-dialog
# PKG_VERSION: 1.0.1
# PKG_SECTION: utils
# PKG_PRIORITY: optional
# PKG_ARCHITECTURE: all
# PKG_DEPENDS: bash (>= 4.0), python3
# PKG_RECOMMENDS: dialog, whiptail
# PKG_MAINTAINER: Manzolo <manzolo@libero.it>
# PKG_DESCRIPTION: The menus of the Manzolo tools: dialog and whiptail, drawn in one modern style
# PKG_LONG_DESCRIPTION: Takes the command lines of dialog and whiptail and answers as they do.
#  .
#  Menus, questions, messages, text and password fields, forms, lists to tick,
#  progress bars and files to read. What it does not know goes to the real program.
# PKG_HOMEPAGE: https://github.com/manzolo/BashCollection

# Usage:
#   manzolo-dialog dialog   ARGUMENTS OF DIALOG...
#   manzolo-dialog whiptail ARGUMENTS OF WHIPTAIL...
#   manzolo-dialog --functions     for a script: eval "$(manzolo-dialog --functions)"
#
# MANZOLO_DIALOG=off: the real programs, as if this were not installed.

set -uo pipefail
SCRIPT_DIR=$(dirname "$(readlink -f "$0")")

case "${1:-}" in
    dialog|whiptail)
        exec python3 -I -S "$SCRIPT_DIR/manzolo-dialog/box.py" "$@" ;;
    --functions)
        [ "${MANZOLO_DIALOG:-}" = off ] || cat <<'END'
dialog() { command manzolo-dialog dialog "$@"; }
whiptail() { command manzolo-dialog whiptail "$@"; }
END
        ;;
    --version|-V)
        echo "manzolo-dialog $(sed -n 's/^# PKG_VERSION: //p' "$(readlink -f "$0")")" ;;
    --help|-h)
        sed -n '/^# Usage:/,/^$/s/^# \{0,1\}//p' "$(readlink -f "$0")" ;;
    *)
        echo "Usage: manzolo-dialog dialog|whiptail ARGUMENTS... (--help)" >&2
        exit 2 ;;
esac
