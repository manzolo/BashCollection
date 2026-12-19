# RECIPE_NAME: multipass
# RECIPE_VERSION: 1
# RECIPE_DESCRIPTION: Multipass, Ubuntu virtual machines from one command (snap)
# RECIPE_CATEGORY: virtualization
# RECIPE_DISTROS: ubuntu debian
# RECIPE_REQUIRES: -
# RECIPE_PURGES: /var/snap/multipass

recipe_check() {
    local version
    have snap || return 1
    version="$(snap list multipass 2>/dev/null | awk 'NR == 2 {print $2}')"
    [ -n "$version" ] || return 1
    echo "$version"
}

recipe_install() {
    if ! have snap; then
        run apt-get update
        run apt-get install -y snapd
    fi
    run snap install multipass
}

recipe_verify() {
    # just after the installation the daemon has not written its certificate yet,
    # and the client fails for a few seconds
    run_wait 60 multipass version
}

recipe_uninstall() {
    if [ "$PURGE" -eq 1 ]; then
        # without --purge snap keeps a copy of the instances for a month
        run snap remove --purge multipass
    else
        run snap remove multipass
        echo "snap keeps a snapshot of the instances for 31 days (--purge keeps none)."
    fi
}
