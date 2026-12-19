# RECIPE_NAME: docker
# RECIPE_VERSION: 1
# RECIPE_DESCRIPTION: Docker Engine with Compose and Buildx, from the Docker repository
# RECIPE_CATEGORY: containers
# RECIPE_DISTROS: ubuntu debian
# RECIPE_REQUIRES: -
# RECIPE_PURGES: /var/lib/docker /var/lib/containerd
#
# The steps of https://docs.docker.com/engine/install/ (repository in the deb822
# format, key in /etc/apt/keyrings), then the user goes into the docker group.

DOCKER_PACKAGES=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
DOCKER_KEY="/etc/apt/keyrings/docker.asc"
DOCKER_SOURCES="/etc/apt/sources.list.d/docker.sources"

recipe_check() {
    local version
    version="$(deb_version docker-ce)"
    [ -n "$version" ] || return 1
    echo "$version"
}

recipe_install() {
    local base user
    base="$(os_base)"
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
Suites: $(os_codename)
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
    run apt-get purge -y "${DOCKER_PACKAGES[@]}" docker-ce-rootless-extras
    run rm -f "$DOCKER_SOURCES" /etc/apt/sources.list.d/docker.list "$DOCKER_KEY"
    run apt-get update
    if [ "$PURGE" -eq 1 ]; then
        # images, containers, volumes and networks
        run rm -rf /var/lib/docker /var/lib/containerd
    else
        echo "Images, containers and volumes are still in /var/lib/docker (--purge deletes them)."
    fi
}
