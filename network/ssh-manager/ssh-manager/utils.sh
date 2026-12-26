#!/bin/bash
# Utility functions for SSH Manager
# Provides: prerequisite installation, dependency checking

# Changes a JSON file with jq: the new version takes its place only when it is complete
jq_inplace() {
    local file="$1"; shift
    local tmp
    tmp=$(mktemp "${file}.XXXXXX") || return 1
    jq "$@" "$file" > "$tmp" && mv "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

# The same on the configuration, for what the user asked: a change that was not written is said
change_config() {
    jq_inplace "$CONFIG_FILE" "$@" && return 0
    log_message "ERROR" "The configuration could not be written: $CONFIG_FILE"
    dialog --title "Error" --msgbox "The change was NOT saved: the configuration could not be written.\n\n$CONFIG_FILE\n\nIs the disk full, or read-only?" 11 70
    return 1
}

# Install prerequisites

install_prerequisites() {
    print_message "$BLUE" "🔧 Installing prerequisites..."

    if command -v dialog &> /dev/null && command -v jq &> /dev/null; then
        print_message "$GREEN" "✅ Prerequisites already installed"
        return 0
    fi

    local pkg_manager=""
    if command -v apt >/dev/null 2>&1; then
        pkg_manager="apt"
    elif command -v yum >/dev/null 2>&1; then
        pkg_manager="yum"
    elif command -v dnf >/dev/null 2>&1; then
        pkg_manager="dnf"
    elif command -v pacman >/dev/null 2>&1; then
        pkg_manager="pacman"
    else
        print_message "$RED" "❌ No supported package manager found (apt/yum/dnf/pacman)"
        return 1
    fi

    case "$pkg_manager" in
        "apt")
            sudo apt update -qq && sudo apt install -qqy dialog jq
            ;;
        "yum")
            sudo yum install -y dialog jq
            ;;
        "dnf")
            sudo dnf install -y dialog jq
            ;;
        "pacman")
            sudo pacman -Syu --noconfirm dialog jq
            ;;
    esac || {
        print_message "$RED" "❌ Error installing dialog and jq"
        return 1
    }

    print_message "$GREEN" "✅ Prerequisites installed successfully"
    log_message "INFO" "Prerequisites installed"
}

# Check for required packages
check_sshfs_mc() {
    local missing_packages=()

    if ! command -v sshfs &> /dev/null; then
        missing_packages+=("sshfs")
    fi

    if ! command -v mc &> /dev/null; then
        missing_packages+=("mc")
    fi

    if [[ ${#missing_packages[@]} -gt 0 ]]; then
        local packages_list=$(printf ", %s" "${missing_packages[@]}")
        packages_list=${packages_list:2}  # Remove leading ", "

        dialog --title "Missing Packages" --yesno \
            "The following packages are required for SSHFS+MC functionality:\n\n$packages_list\n\nWould you like to install them now?" \
            12 60

        if [[ $? -eq 0 ]]; then
            install_sshfs_mc_packages "${missing_packages[@]}"
            return $?
        else
            return 1
        fi
    fi

    return 0
}

# Install SSHFS and MC packages
install_sshfs_mc_packages() {
    local packages=("$@")

    print_message "$BLUE" "🔧 Installing packages: ${packages[*]}..."

    local pkg_manager=""
    if command -v apt >/dev/null 2>&1; then
        pkg_manager="apt"
    elif command -v yum >/dev/null 2>&1; then
        pkg_manager="yum"
    elif command -v dnf >/dev/null 2>&1; then
        pkg_manager="dnf"
    elif command -v pacman >/dev/null 2>&1; then
        pkg_manager="pacman"
    else
        print_message "$RED" "❌ No supported package manager found"
        return 1
    fi

    case "$pkg_manager" in
        "apt")
            sudo apt update -qq && sudo apt install -qqy "${packages[@]}"
            ;;
        "yum")
            sudo yum install -y "${packages[@]}"
            ;;
        "dnf")
            sudo dnf install -y "${packages[@]}"
            ;;
        "pacman")
            sudo pacman -Syu --noconfirm "${packages[@]}"
            ;;
    esac || {
        print_message "$RED" "❌ Error installing packages: ${packages[*]}"
        return 1
    }

    print_message "$GREEN" "✅ Packages installed successfully"
    return 0
}
