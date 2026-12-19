# RECIPE_NAME: nvidia-container-toolkit
# RECIPE_VERSION: 1
# RECIPE_DESCRIPTION: NVIDIA Container Toolkit: the GPU inside Docker containers (through nvidia-manager)
# RECIPE_CATEGORY: gpu
# RECIPE_DISTROS: ubuntu debian
# RECIPE_REQUIRES: docker manzolo-repo
# RECIPE_PURGES: -
#
# The work is done by nvidia-manager (repository of NVIDIA, package, runtime of
# Docker configured and Docker restarted). The driver is not required here: the
# toolkit installs without it, and works once the driver is there.

recipe_check() {
    local version
    version="$(deb_version nvidia-container-toolkit)"
    [ -n "$version" ] || return 1
    echo "$version"
}

recipe_install() {
    require_tool nvidia-manager install-toolkit
    run nvidia-manager install-toolkit
}

recipe_verify() {
    run nvidia-ctk --version
    run_sh "docker info --format '{{json .Runtimes}}' | grep -q nvidia"
}

recipe_uninstall() {
    require_tool nvidia-manager remove-toolkit
    run nvidia-manager remove-toolkit
}
