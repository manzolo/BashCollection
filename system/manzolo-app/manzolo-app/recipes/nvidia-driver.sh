# RECIPE_NAME: nvidia-driver
# RECIPE_VERSION: 1
# RECIPE_DESCRIPTION: NVIDIA driver, the one recommended for this card (through nvidia-manager)
# RECIPE_CATEGORY: gpu
# RECIPE_DISTROS: ubuntu debian
# RECIPE_REQUIRES: manzolo-repo
# RECIPE_PURGES: -
#
# The work is done by nvidia-manager, the BashCollection tool: this recipe installs
# it when it is missing and calls its sub-commands. To choose another version:
# sudo nvidia-manager install-driver 580 (nvidia-manager list-drivers shows them).
# nvidia-manager comes from the repository of manzolo-repo. Ubuntu names the driver
# by its branch (nvidia-driver-N); Debian has one, nvidia-driver, in the contrib
# and non-free sections, which have to be enabled first.

recipe_check() {
    local found
    # an upgrade leaves the older package as an empty one: the newest is the driver
    found="$(deb_list | awk '$1 ~ /^nvidia-driver(-[0-9]|$)/ {print $1}' | sort -V | tail -n 1)"
    [ -n "$found" ] || return 1
    echo "$found"
}

recipe_install() {
    require_tool nvidia-manager install-driver
    run nvidia-manager install-driver
    echo "Reboot to load the driver, then check with: nvidia-smi"
}

recipe_verify() {
    # nvidia-smi answers only after the reboot: here, that the package is there
    run nvidia-manager list-drivers
}

recipe_uninstall() {
    require_tool nvidia-manager remove-drivers
    run nvidia-manager remove-drivers --yes
}
