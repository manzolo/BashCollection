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
        # the instances survive a removal only in the snapshot snap takes of the data,
        # and snap can be set to take none
        if [ "$(snap get system snapshots.automatic.retention 2>/dev/null)" = "no" ]; then
            echo "snap is set to keep no snapshot (snapshots.automatic.retention=no): removing" >&2
            echo "multipass would delete the instances. Use --purge if that is what you want." >&2
            return 1
        fi
        run snap remove multipass
        echo "snap keeps a snapshot of the instances for as long as it is set to (31 days by default): snap saved."
    fi
}
