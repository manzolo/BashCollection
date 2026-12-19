# RECIPE_NAME: docker
# RECIPE_VERSION: 1
# RECIPE_DESCRIPTION: Docker Engine with Compose and Buildx, from the Docker repository
# RECIPE_CATEGORY: containers
# RECIPE_DISTROS: ubuntu debian
# RECIPE_REQUIRES: -
# RECIPE_PURGES: /var/lib/docker /var/lib/containerd /etc/docker
#
# The steps of https://docs.docker.com/engine/install/ (repository in the deb822
# format, key in /etc/apt/keyrings), then the user goes into the docker group.

DOCKER_PACKAGES=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
# The Docker of the distribution and what conflicts with the packages of Docker:
# the official steps remove them first
DOCKER_CONFLICTS=(docker.io docker-doc docker-compose docker-compose-v2 podman-docker containerd runc)
DOCKER_KEY="/etc/apt/keyrings/docker.asc"
DOCKER_SOURCES="/etc/apt/sources.list.d/docker.sources"

recipe_check() {
    local version
    version="$(deb_version docker-ce)"
    [ -n "$version" ] || return 1
    echo "$version"
}

recipe_install() {
    local base codename user pkg conflicts=()
    base="$(os_base)"
    codename="$(os_codename_required)"   # before anything is changed
    for pkg in "${DOCKER_CONFLICTS[@]}"; do
        [ -n "$(deb_version "$pkg")" ] && conflicts+=("$pkg")
    done
    if [ "${#conflicts[@]}" -gt 0 ]; then
        echo "Installed from the distribution, replaced by the packages of Docker (images and volumes stay):"
        run apt-get remove -y "${conflicts[@]}"
    fi
    run apt-get update
    run apt-get install -y ca-certificates curl
    run install -m 0755 -d /etc/apt/keyrings
    run curl -fsSL "https://download.docker.com/linux/$base/gpg" -o "$DOCKER_KEY"
    run chmod a+r "$DOCKER_KEY"
    # an older entry for the same repository, with another key path, makes apt refuse both
    run rm -f /etc/apt/sources.list.d/docker.list
    write_file "$DOCKER_SOURCES" <<EOF
Types: deb
URIs: https://download.docker.com/linux/$base
Suites: $codename
Components: stable
Signed-By: $DOCKER_KEY
EOF
    run apt-get update
    run apt-get install -y "${DOCKER_PACKAGES[@]}"
    run systemctl enable --now docker
    user="$(target_user)"
    if [ -n "$user" ]; then
        run usermod -aG docker "$user"
        echo "$user is in the docker group from the next login (or: newgrp docker)."
    fi
}

recipe_verify() {
    run docker compose version
    run docker run --rm hello-world
}

recipe_uninstall() {
    if [ "$PURGE" -eq 1 ]; then
        run apt-get purge -y "${DOCKER_PACKAGES[@]}" docker-ce-rootless-extras
    else
        run apt-get remove -y "${DOCKER_PACKAGES[@]}" docker-ce-rootless-extras
    fi
    run rm -f "$DOCKER_SOURCES" /etc/apt/sources.list.d/docker.list "$DOCKER_KEY"
    run apt-get update
    if [ "$PURGE" -eq 1 ]; then
        # images, containers, volumes, networks, and the configuration of the daemon
        run rm -rf /var/lib/docker /var/lib/containerd /etc/docker
    else
        echo "Images, containers and volumes (/var/lib/docker) and /etc/docker stay: --purge deletes them."
    fi
}
