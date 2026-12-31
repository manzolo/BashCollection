#!/bin/bash
# PKG_NAME: manzolo-app
# PKG_VERSION: 2.2.0
# PKG_SECTION: utils
# PKG_PRIORITY: optional
# PKG_ARCHITECTURE: all
# PKG_DEPENDS: bash (>= 4.4), coreutils (>= 8.0), findutils (>= 4.0), fzf
# PKG_RECOMMENDS: sudo, curl
# PKG_MAINTAINER: Manzolo <manzolo@libero.it>
# PKG_DESCRIPTION: Panel to install and remove my tools and my favourite software
# PKG_LONG_DESCRIPTION: One place for what I install on a machine: the tools of
#  the BashCollection and the software of others, each with its recipe
#  (Docker, libvirt, Multipass, the NVIDIA driver and container toolkit).
#  .
#  Features:
#  - Panel with fzf: categories, sub-categories, filter as you type
#  - Install status of every tool and recipe (installed / outdated / not installed)
#  - Preview of the exact commands before anything runs, and --dry-run
#  - Recipes with a version: a recipe changed after the installation is flagged
#  - Uninstall keeps the data unless --purge is given and confirmed
#  - Tools from the APT repository, or from the checkout when there is one
#  - Refresh of the package lists from the panel: a live system starts without them
# PKG_HOMEPAGE: https://github.com/manzolo/BashCollection

set -u


# The modules are next to the script; the installer links it into /usr/local/bin
# and the .deb starts it through a wrapper, so the real path is what counts.
SELF="$(readlink -f "${BASH_SOURCE[0]}")"
MODULE_DIR="$(dirname "$SELF")/manzolo-app"
readonly SELF MODULE_DIR
VERSION="$(grep -m1 '^# PKG_VERSION:' "$SELF" | awk '{print $3}')"

for _module in "$MODULE_DIR/"*.sh; do
    if [ -f "$_module" ]; then
        # shellcheck disable=SC1090  # dynamic module loader
        source "$_module"
    else
        echo "Error: module $_module not found." >&2
        exit 1
    fi
done
unset _module

show_help() {
    cat <<HELP
manzolo-app — what I install: BashCollection tools and software recipes

Usage: manzolo-app                      the panel (fzf); the list when not on a terminal
       manzolo-app list [OPTIONS] [SEARCH]
       manzolo-app show NAME
       manzolo-app install [OPTIONS] NAME...
       manzolo-app uninstall [OPTIONS] NAME...
       manzolo-app refresh
       manzolo-app check

A NAME is a tool of the BashCollection (git-info, mchroot…) or a recipe
(docker, libvirt, multipass, nvidia-driver, nvidia-container-toolkit, manzolo-repo).

Commands:
  panel               categories, then tools or recipes; Enter installs what is
                      missing (○), updates (↑), uninstalls what is there (✓),
                      after asking; Tab selects more than one, Esc goes back
  list                tools grouped by category, then the recipes
  show NAME           state of one item and the commands install and uninstall would run
  install NAME...     install; a recipe brings the recipes it requires
  uninstall NAME...   remove ("remove" is the same); the data stay unless --purge
  status              the same as 'list --installed'
  refresh             apt-get update: what the repositories offer now. A live system,
                      or one just written from an image, has no list until this runs
  check               validate the recipes (header, functions, requirements)

Options of list:
  -i, --installed     show only what is installed
  -m, --missing       show only what is not installed
      --tools         only the BashCollection tools (the list of manzolo-app 1.x)
      --recipes       only the recipes
  SEARCH              only names or descriptions containing SEARCH (case-insensitive)

Options of install and uninstall:
  -n, --dry-run       print the commands, run none
  -y, --yes           do not ask
      --force         run the recipe again even when the software is installed
      --purge         uninstall only: delete the data too (images, volumes, disks);
                      asks to type the word 'purge'

General options:
      --no-color      disable colored output
  -V, --version       print version and exit
  -h, --help          show this help and exit

Status legend:
  ${C_GREEN}✓${C_NC} installed        ${C_YELLOW}↑${C_NC} installed (older than repo, or recipe changed)        ${C_DIM}○${C_NC} not installed

Where the tools come from:
  1. the checkout: \$MANZOLO_REPO, the location of this script, the current
     directory, the installed 'manage_scripts' command, common paths
     (~/Workspaces/BashCollection, ~/BashCollection)
  2. without a checkout, the packages of the APT repository (ubuntu-repo.manzolo.it);
     'manzolo-app install manzolo-repo' adds it, 'manzolo-app refresh' downloads
     its list

Installing and removing need root: sudo is asked when the commands are about to run.
The recipes are the files in $MODULE_DIR/recipes.
HELP
}

# --no-color may be anywhere
ARGS=()
for _arg in "$@"; do
    if [ "$_arg" = "--no-color" ]; then
        export NO_COLOR=1
    else
        ARGS+=("$_arg")
    fi
done
unset _arg
set -- "${ARGS[@]+"${ARGS[@]}"}"
setup_colors

case "${1:-}" in
    -h|--help|help)   show_help; exit 0 ;;
    -V|--version)     echo "manzolo-app $VERSION"; exit 0 ;;
    list)             shift; cmd_list "$@" ;;
    status)           shift; cmd_list --installed "$@" ;;
    show)             shift; cmd_show "$@" ;;
    install)          shift; cmd_install "$@" ;;
    uninstall|remove) shift; cmd_uninstall "$@" ;;
    refresh|update)   shift; cmd_refresh "$@" ;;
    check)            shift; cmd_check ;;
    panel)            cmd_panel ;;
    __items)          items_list ;;
    "")
        if [ -t 0 ] && [ -t 1 ] && have fzf; then
            cmd_panel
        else
            cmd_list
        fi
        ;;
    *)                cmd_list "$@" ;;   # manzolo-app 1.x: options and SEARCH with no command
esac
exit $?
