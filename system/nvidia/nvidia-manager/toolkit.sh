# nvidia-manager module: container toolkit management
# Sourced by nvidia-manager.sh — do not execute directly.
check_and_install_toolkit() {
    # Check for container runtime (Docker or containerd)
    local runtime=""
    if command -v docker &> /dev/null; then
        runtime="docker"
    elif command -v containerd &> /dev/null; then
        runtime="containerd"
    else
        whiptail --title "Container Toolkit" --msgbox "No supported container runtime (Docker or containerd) found." 10 70
        return
    fi

    # Check if NVIDIA Container Toolkit is functional
    local toolkit_installed=false
    local test_image="nvidia/cuda:12.2.0-base-ubuntu22.04" # Specific version for broader compatibility
    if [ "$runtime" = "docker" ]; then
        # Attempt to pull the image first to avoid transient failures
        if docker pull "$test_image" &> /dev/null; then
            if docker run --rm --gpus all "$test_image" nvidia-smi &> /dev/null; then
                toolkit_installed=true
            fi
        fi
    elif [ "$runtime" = "containerd" ]; then
        if ctr images pull docker.io/"$test_image" && \
           ctr run --rm --gpus 0 docker.io/"$test_image" test nvidia-smi &> /dev/null; then
            toolkit_installed=true
        fi
    fi

    if $toolkit_installed; then
        local version
        version=$(nvidia-container-toolkit --version 2>/dev/null || echo "Unknown")
        whiptail --title "Container Toolkit" --msgbox "NVIDIA Container Toolkit is installed (Version: $version) and working." 10 70
        return
    fi

    # Prompt to install or update toolkit
    if whiptail --title "Install Container Toolkit" --yesno "NVIDIA Container Toolkit is not installed or not working. Install/update it?" 10 70; then
        toolkit_install "$runtime"
        case $? in
            0) whiptail --title "Container Toolkit" --msgbox "NVIDIA Container Toolkit installed and configured for $runtime." 10 70 ;;
            2) whiptail --title "Error" --msgbox "Could not add NVIDIA GPG key. Check your connection." 10 60; return ;;
            3) whiptail --title "Error" --msgbox "Could not add NVIDIA repository. Check your connection." 10 60; return ;;
            4) whiptail --title "Error" --msgbox "Error installing NVIDIA Container Toolkit." 10 60; return ;;
            5) whiptail --title "Warning" --msgbox "Toolkit installed, but $runtime configuration failed. Please check manually." 15 70 ;;
        esac

        # Suggest reboot if needed
        if [ -f "/var/run/reboot-required" ]; then
            if whiptail --title "Reboot Required" --yesno "A system reboot is required to complete the installation. Reboot now?" 10 60; then
                reboot
            else
                whiptail --title "Reboot Required" --msgbox "Please reboot your system manually to complete the installation." 10 60
            fi
        fi
    else
        whiptail --title "Container Toolkit" --msgbox "Installation canceled." 10 60
    fi
}

# ---- the same operations without a dialog: the menu above and the sub-commands
# ---- of cli.sh (install-toolkit, remove-toolkit) both end here

TOOLKIT_KEYRING="/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg"
TOOLKIT_LIST="/etc/apt/sources.list.d/nvidia-container-toolkit.list"
TOOLKIT_SOURCES="/etc/apt/sources.list.d/nvidia-container-toolkit.sources"

# docker, containerd or nothing
toolkit_runtime() {
    if command -v docker &> /dev/null; then
        echo docker
    elif command -v containerd &> /dev/null; then
        echo containerd
    fi
}

# True when the deb822 file is there, names the NVIDIA repository and is not disabled
toolkit_sources_active() {
    [ -f "$TOOLKIT_SOURCES" ] || return 1
    grep -v '^[[:space:]]*#' "$TOOLKIT_SOURCES" | grep -q 'nvidia.github.io' || return 1
    ! grep -qiE '^Enabled:[[:space:]]*no' "$TOOLKIT_SOURCES"
}

# True when Docker starts every container with the nvidia runtime
toolkit_is_default_runtime() {
    grep -qE '"default-runtime"[[:space:]]*:[[:space:]]*"nvidia"' /etc/docker/daemon.json 2>/dev/null
}

# Adds the repository, installs the toolkit and configures RUNTIME.
# Returns 0 done, 2 key not added, 3 repository not added, 4 install failed,
# 5 installed but the runtime was not configured.
toolkit_install() {
    local runtime="$1"
    local repo_url="https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list"
    local gpg_key="https://nvidia.github.io/libnvidia-container/gpgkey"

    # the key is fetched with curl and converted with gpg: a minimal system has neither
    if ! command -v curl >/dev/null 2>&1 || ! command -v gpg >/dev/null 2>&1; then
        apt-get update && apt-get install -y ca-certificates curl gnupg || return 2
    fi

    echo "Setting up NVIDIA Container Toolkit repository..."
    if toolkit_sources_active; then
        # Already configured in the deb822 format: a second entry for the same
        # repository would only make apt complain
        echo "Repository already configured in $TOOLKIT_SOURCES. Leaving it as it is."
    else
        if [ -f "$TOOLKIT_KEYRING" ]; then
            echo "GPG key already exists at $TOOLKIT_KEYRING. Skipping key download."
        else
            # pipefail here only: without it a failed download is hidden by gpg
            if ! ( set -o pipefail; curl -fsSL "$gpg_key" | gpg --dearmor -o "$TOOLKIT_KEYRING" ); then
                rm -f "$TOOLKIT_KEYRING"
                return 2
            fi
        fi
        if ! ( set -o pipefail; curl -fsSL "$repo_url" | \
            sed "s|deb |deb [signed-by=$TOOLKIT_KEYRING] |" > "$TOOLKIT_LIST" ); then
            rm -f "$TOOLKIT_LIST"
            return 3
        fi
    fi

    echo "Installing NVIDIA Container Toolkit..."
    if ! { apt-get update && apt-get install -y nvidia-container-toolkit; }; then
        return 4
    fi
    if ! { nvidia-ctk runtime configure --runtime="$runtime" && systemctl restart "$runtime"; }; then
        return 5
    fi
    return 0
}

# Removes the toolkit, its repository and its key. The "nvidia" runtime that
# nvidia-ctk wrote into the configuration of Docker or containerd is left there:
# harmless as an extra runtime, but not as the default one, so that case is refused
# (returns 2) before anything is removed.
toolkit_remove() {
    if toolkit_is_default_runtime; then
        return 2
    fi
    apt-get remove --purge -y nvidia-container-toolkit nvidia-container-toolkit-base \
        'libnvidia-container*' || return 1
    rm -f "$TOOLKIT_LIST" "$TOOLKIT_SOURCES" "$TOOLKIT_KEYRING" || return 1
    apt-get update
}

# Troubleshooting NVIDIA
