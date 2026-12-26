#!/bin/bash

# utils.sh - Common utility functions

# Check if a mountpoint is currently mounted
is_mounted() {
    local mount_point="$1"
    findmnt -rn "$mount_point" >/dev/null 2>&1
}

# True when what is mounted on the folder of the share is that share. The folder alone does not say
# it: another share, or a disk of someone else, may be there.
share_is_mounted() {
    local name="$1" mp type host share username source fstype
    mp=$(get_mountpoint "$name")
    # the last mounted on a folder is the one that is seen
    read -r fstype source < <(findmnt -rn -o FSTYPE,SOURCE "$mp" 2>/dev/null | tail -n 1)
    [ -n "$fstype" ] || return 1
    source=$(printf '%b' "$source")    # findmnt -r writes a space as \x20

    type=$(get_field "$name" "type" "$CONFIG_FILE")
    host=$(get_field "$name" "host" "$CONFIG_FILE")
    share=$(get_field "$name" "share" "$CONFIG_FILE")
    username=$(get_field "$name" "username" "$CONFIG_FILE")
    while [[ "$share" == ?*/ ]]; do share="${share%/}"; done
    while [[ "$source" == ?*/ && "$source" != *:/ ]]; do source="${source%/}"; done

    case "${type:-cifs}:$fstype" in
        cifs:cifs|cifs:smb3) [[ "${source,,}" == "//${host,,}/${share,,}" ]] ;;
        nfs:nfs|nfs:nfs4)    [[ "$source" == "$host:$share" ]] ;;
        # without a username in the file, it was asked for at the mount
        sshfs:fuse.sshfs)    [[ "$source" == "${username:-*}@$host:$share" || ( -z "$username" && "$source" == *"@$host:$share" ) ]] ;;
        *) return 1 ;;
    esac
}

# Return a human-readable status string for a share
get_status() {
    if share_is_mounted "$1"; then
        echo "[MOUNTED]"
    elif is_mounted "$(get_mountpoint "$1")"; then
        echo "[folder taken]"
    else
        echo "[not mounted]"
    fi
}

# Check required dependencies based on configured share types
# True when the program is installed. The mount helpers live in /sbin, which on Debian is not in
# the PATH of a normal user: the mounts go through sudo, which finds them there.
has_program() {
    command -v "$1" &>/dev/null || [ -x "/usr/sbin/$1" ] || [ -x "/sbin/$1" ]
}

# Asks for the password of sudo once, before the mount, when one is needed. Who has sudo without
# a password is not asked: "sudo -v" alone asks anyway where sudo is sudo-rs (Ubuntu from 25.10),
# and from a script without a terminal that is a failure.
sudo_ready() {
    sudo -n true 2>/dev/null || sudo -v
}

check_dependencies() {
    local missing=()

    if ! command -v findmnt &>/dev/null; then
        missing+=("findmnt (util-linux)")
    fi

    # Check type-specific tools only for types actually configured
    local types_used
    types_used=$(get_sections "$CONFIG_FILE" | while read -r s; do
        local t
        t=$(get_field "$s" "type" "$CONFIG_FILE")
        echo "${t:-cifs}"
    done | sort -u)

    if echo "$types_used" | grep -q "cifs"; then
        if ! has_program mount.cifs; then
            missing+=("cifs-utils (for CIFS mounts)")
        fi
    fi

    if echo "$types_used" | grep -q "nfs"; then
        if ! has_program mount.nfs; then
            missing+=("nfs-common (for NFS mounts)")
        fi
    fi

    if echo "$types_used" | grep -q "sshfs"; then
        if ! command -v sshfs &>/dev/null; then
            missing+=("sshfs (for SSHFS mounts)")
        fi
    fi

    if [ ${#missing[@]} -gt 0 ]; then
        echo -e "${RED}Error: the following programs are not installed:${NC}"
        for prog in "${missing[@]}"; do
            echo "  - $prog"
        done
        exit 1
    fi
}

# Check that dialog is available
check_dialog() {
    if ! command -v dialog &>/dev/null; then
        echo -e "${RED}Error: 'dialog' is not installed${NC}"
        echo "Install with: sudo apt install dialog"
        exit 1
    fi
}
