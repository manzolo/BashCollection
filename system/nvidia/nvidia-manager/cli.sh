# nvidia-manager module: the sub-commands that need no dialog
# Sourced by nvidia-manager.sh — do not execute directly.
#
# They do what the menu does (driver.sh, toolkit.sh) and answer with an exit
# status, so another program can call them: manzolo-app does, from its recipes.

cli_require_root() {
    if [[ $EUID -ne 0 ]]; then
        error "'$SCRIPT_NAME $1' must be run as root."
        exit 1
    fi
}

# On Debian the driver is in the contrib and non-free sections, which a fresh
# installation often does not have
no_driver_hint() {
    if grep -qsx 'ID=debian' /etc/os-release; then
        error "On Debian it is in 'contrib non-free': add them to the Components line of /etc/apt/sources.list.d/debian.sources."
    fi
}

# list-drivers: what apt offers, with the installed and the recommended one marked
cli_list_drivers() {
    local list recommended installed driver mark
    list=$(available_drivers)
    if [ -z "$list" ]; then
        error "No NVIDIA driver package found. Run 'apt-get update' and check the repositories."
        no_driver_hint
        return 1
    fi
    recommended=$(recommended_driver)
    installed=$(installed_drivers)
    while IFS= read -r driver; do
        mark=""
        grep -qxF "$driver" <<< "$installed" && mark="$mark installed"
        [ "$driver" = "$recommended" ] && mark="$mark recommended"
        printf '%-28s%s\n' "$driver" "$mark"
    done <<< "$list"
}

# install-driver [VERSION|PACKAGE]: 580, nvidia-driver-580, nvidia-driver (Debian), or nothing for the recommended one
cli_install_driver() {
    local wanted="${1:-}" driver
    cli_require_root install-driver
    case "$wanted" in
        "")
            apt-get update || { error "Could not update the package lists."; return 1; }
            driver=$(recommended_driver)
            if [ -z "$driver" ]; then
                error "No NVIDIA driver package found: nothing to recommend."
                no_driver_hint
                return 1
            fi
            log "Recommended driver: $driver"
            ;;
        nvidia-driver|nvidia-driver-*) driver="$wanted" ;;
        [0-9]*)          driver="nvidia-driver-$wanted" ;;
        *)
            error "Not a driver: '$wanted'. Give a version (580) or a package (nvidia-driver-580, nvidia-driver)."
            return 2
            ;;
    esac
    if ! apt_install_driver "$driver"; then
        error "Error installing $driver."
        return 1
    fi
    success "$driver installed. Reboot to load the new kernel module."
}

# remove-drivers [--yes]
cli_remove_drivers() {
    local answer
    cli_require_root remove-drivers
    if [ "${1:-}" != "--yes" ]; then
        read -r -p "This removes every NVIDIA driver package. Continue? [y/N] " answer || answer=""
        case "$answer" in
            y|Y|yes) ;;
            *) echo "Operation canceled."; return 1 ;;
        esac
    fi
    if ! apt_remove_drivers; then
        error "An error occurred while removing the drivers."
        return 1
    fi
    success "NVIDIA drivers removed."
}

# install-toolkit: repository, package and runtime configuration (Docker or containerd)
cli_install_toolkit() {
    local runtime
    cli_require_root install-toolkit
    runtime=$(toolkit_runtime)
    if [ -z "$runtime" ]; then
        error "No supported container runtime (Docker or containerd) found."
        return 1
    fi
    toolkit_install "$runtime"
    case $? in
        0) success "NVIDIA Container Toolkit installed and configured for $runtime." ;;
        2) error "Could not add the NVIDIA GPG key. Check your connection."; return 1 ;;
        3) error "Could not add the NVIDIA repository. Check your connection."; return 1 ;;
        4) error "Error installing NVIDIA Container Toolkit."; return 1 ;;
        *) error "Toolkit installed, but the $runtime configuration failed. Check it by hand."; return 1 ;;
    esac
}

# remove-toolkit
cli_remove_toolkit() {
    cli_require_root remove-toolkit
    toolkit_remove
    case $? in
        0) ;;
        2) error "Docker uses 'nvidia' as its default runtime (/etc/docker/daemon.json): without the toolkit no container would start. Remove \"default-runtime\" there, restart Docker, then run this again."
           return 1 ;;
        *) error "An error occurred while removing NVIDIA Container Toolkit."
           return 1 ;;
    esac
    success "NVIDIA Container Toolkit removed (the 'nvidia' runtime entry of Docker/containerd is left in place)."
}
