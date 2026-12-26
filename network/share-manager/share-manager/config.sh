#!/bin/bash

# config.sh - INI parser and config file management

# Resolve real user home (works correctly with sudo)
_resolve_user_home() {
    if [ -n "$SUDO_USER" ]; then
        getent passwd "$SUDO_USER" | cut -d: -f6
    else
        echo "$HOME"
    fi
}

CONFIG_TEMPLATE='# manzolo/share-manager configuration
# Format: INI sections — one [section] per share
#
# Available fields:
#   description - Free-text label for this share (optional)
#   type        - Protocol: cifs | nfs | sshfs  (default: cifs)
#   host        - Hostname or IP address of the remote server
#   share       - Share name (CIFS), export path (NFS), or remote path (SSHFS)
#   username    - Login username  (CIFS and SSHFS only; ignored for NFS)
#   password    - Login password  (CIFS only; ignored for NFS and SSHFS)
#   options     - Extra mount options, comma-separated (optional)
#   mountpoint  - Local directory where the share will be mounted
#
# ─────────────────────────────────────────────────────────────────────────────
# CIFS (Windows / Samba) example
# Requires: cifs-utils   →   sudo apt install cifs-utils
# ─────────────────────────────────────────────────────────────────────────────
#
# [myshare]
# description=Software repository on the office NAS
# type=cifs
# host=fileserver.lan
# share=documents
# username=myuser
# password=mypassword
# options=vers=3.0
# mountpoint=/mnt/shares/myshare
#
# ─────────────────────────────────────────────────────────────────────────────
# NFS (Network File System) example
# Requires: nfs-common   →   sudo apt install nfs-common
# Note: username and password are not used for NFS
# ─────────────────────────────────────────────────────────────────────────────
#
# [backup]
# description=NAS backup volume
# type=nfs
# host=192.168.1.100
# share=/volume1/backup
# options=vers=4,rw
# mountpoint=/mnt/shares/backup
#
# ─────────────────────────────────────────────────────────────────────────────
# SSHFS (SSH Filesystem) example
# Requires: sshfs   →   sudo apt install sshfs
# Note: uses SSH key authentication; password field is not used
# ─────────────────────────────────────────────────────────────────────────────
#
# [docs]
# description=Remote documents folder via SSH
# type=sshfs
# host=192.168.1.100
# share=/home/user/docs
# username=user
# options=
# mountpoint=/mnt/shares/docs
'

init_config() {
    local user_home
    user_home=$(_resolve_user_home)

    CONFIG_DIR="$user_home/.config/manzolo/share-manager"
    CONFIG_FILE="$CONFIG_DIR/shares.conf"

    if [ ! -d "$CONFIG_DIR" ]; then
        mkdir -p "$CONFIG_DIR"
        chmod 700 "$CONFIG_DIR"
    fi

    if [ ! -f "$CONFIG_FILE" ]; then
        printf '%s' "$CONFIG_TEMPLATE" > "$CONFIG_FILE"
        chmod 600 "$CONFIG_FILE"
        echo "Created configuration file: $CONFIG_FILE"
    fi
}

# Rotate config backups — keeps the last 10 copies as shares.conf.1 … .10
rotate_config_backup() {
    local file="${1:-$CONFIG_FILE}"
    [ ! -f "$file" ] && return

    # Shift existing backups: .9 → .10, .8 → .9, … .1 → .2, current → .1
    local i
    for i in 9 8 7 6 5 4 3 2 1; do
        [ -f "${file}.${i}" ] && mv "${file}.${i}" "${file}.$((i + 1))"
    done
    cp "$file" "${file}.1"
    chmod 600 "${file}".{1..10} 2>/dev/null || true
}

# Get all section names
get_sections() {
    local file="${1:-$CONFIG_FILE}"
    [ ! -f "$file" ] && return
    grep -E '^\[[a-zA-Z0-9_-]+\]$' "$file" | sed 's/\[//g; s/\]//g'
}

# Get a field value from a section
get_field() {
    local section="$1"
    local key="$2"
    local file="${3:-$CONFIG_FILE}"

    [ ! -f "$file" ] && return 1

    awk -v section="$section" -v key="$key" '
        /^\[/ { current_section = $0; gsub(/\[|\]/, "", current_section) }
        current_section == section && $0 ~ key "=" {
            idx = index($0, "=")
            field_key = substr($0, 1, idx - 1)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", field_key)
            if (field_key == key) {
                value = substr($0, idx + 1)
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
                print value
                exit 0
            }
        }
    ' "$file"
}

# Get the mountpoint for a share, falling back to /mnt/shares/<name>
get_mountpoint() {
    local name="$1"
    local file="${2:-$CONFIG_FILE}"
    local mp
    mp=$(get_field "$name" "mountpoint" "$file")
    echo "${mp:-/mnt/shares/$name}"
}

# Puts the new version in the place of the file: whole or not at all
_replace_config() {
    if chmod 600 "$1" && mv "$1" "$2"; then return 0; fi
    rm -f "$1"
    return 1
}

# Set a field value in a section (atomic write)
set_field() {
    local section="$1"
    local key="$2"
    local value="$3"
    local file="${4:-$CONFIG_FILE}"

    [ ! -f "$file" ] && return 1

    local tmpfile
    tmpfile=$(mktemp "${file}.XXXXXX") || return 1

    # The value comes through the environment: with -v awk would read its backslashes as escapes
    # (a password "a\tb" would be saved with a tab). A field the section has not yet is added at
    # the end of that section, wherever the section is in the file.
    SM_VALUE="$value" awk -v section="$section" -v key="$key" '
        function add_missing() { if (inside && !found) { print key "=" ENVIRON["SM_VALUE"]; found = 1 } }
        /^\[/ {
            add_missing()
            current_section = $0; gsub(/\[|\]/, "", current_section)
            inside = (current_section == section)
            print $0; next
        }
        inside && index($0, "=") {
            idx = index($0, "=")
            field_key = substr($0, 1, idx - 1)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", field_key)
            if (field_key == key) { print key "=" ENVIRON["SM_VALUE"]; found = 1; next }
        }
        { print }
        END { add_missing() }
    ' "$file" > "$tmpfile" || { rm -f "$tmpfile"; return 1; }

    _replace_config "$tmpfile" "$file"
}

# True for a name a share can have: letters, digits, "_" and "-". It is the name of a section of
# the file and of a folder under /mnt/shares; any other would be written and never read again.
valid_share_name() {
    [[ "$1" =~ ^[a-zA-Z0-9_-]+$ ]]
}

# Add a new section
add_section() {
    update_section "" "$@"
}

# Writes a section in the place of OLD ("" = a new one). The file with the old section out and the
# new one in is made aside, and takes the place of the other only when it is complete: a disk that
# is full leaves the shares as they were.
# Usage: update_section OLD NAME TYPE HOST SHARE USERNAME PASSWORD [OPTIONS] [MOUNTPOINT] [DESCRIPTION] [FILE]
update_section() {
    local old="$1"
    shift
    local name="$1"
    local type="$2"
    local host="$3"
    local share="$4"
    local username="$5"
    local password="$6"
    local options="${7:-}"
    local mountpoint="${8:-}"
    local description="${9:-}"
    local file="${10:-$CONFIG_FILE}"

    [ ! -f "$file" ] && return 1
    valid_share_name "$name" || return 1
    [ -z "$mountpoint" ] && mountpoint=$(get_mountpoint "$name" "$file")

    local tmpfile
    tmpfile=$(mktemp "${file}.XXXXXX") || return 1
    if ! cp "$file" "$tmpfile" || { [ -n "$old" ] && ! delete_section "$old" "$tmpfile"; }; then
        rm -f "$tmpfile"
        return 1
    fi

    local text
    text=$(
        echo "[$name]"
        [ -n "$description" ] && echo "description=$description"
        echo "type=$type"
        echo "host=$host"
        echo "share=$share"
        [ "$type" != "nfs" ] && echo "username=$username"
        [ "$type" = "cifs" ] && echo "password=$password"
        echo "options=$options"
        echo "mountpoint=$mountpoint"
    )
    if ! printf '\n%s\n' "$text" >> "$tmpfile"; then
        rm -f "$tmpfile"
        return 1
    fi

    _replace_config "$tmpfile" "$file"
}

# Delete a section
delete_section() {
    local section="$1"
    local file="${2:-$CONFIG_FILE}"

    [ ! -f "$file" ] && return 1

    local tmpfile
    tmpfile=$(mktemp "${file}.XXXXXX") || return 1

    awk -v section="$section" '
        /^\[/ { current_section = $0; gsub(/\[|\]/, "", current_section) }
        current_section == section { next }
        { print }
    ' "$file" > "$tmpfile" || { rm -f "$tmpfile"; return 1; }

    _replace_config "$tmpfile" "$file"
}

# Check if a section exists
section_exists() {
    local section="$1"
    local file="${2:-$CONFIG_FILE}"

    [ ! -f "$file" ] && return 1
    get_sections "$file" | grep -qxF -- "$section"
}

# Validate config file — returns 0 if OK, prints errors and returns 1 if not
validate_config() {
    local file="${1:-$CONFIG_FILE}"
    local -a errors=()

    [ ! -f "$file" ] && { echo "File not found: $file"; return 1; }

    # Duplicate section names
    local dupes
    dupes=$(get_sections "$file" | sort | uniq -d)
    if [ -n "$dupes" ]; then
        while read -r d; do
            errors+=("Duplicate section: [$d]")
        done <<< "$dupes"
    fi

    # Per-section field checks
    while read -r name; do
        [ -z "$name" ] && continue

        local host share type username
        host=$(get_field "$name" "host" "$file")
        share=$(get_field "$name" "share" "$file")
        type=$(get_field "$name" "type" "$file"); type="${type:-cifs}"
        username=$(get_field "$name" "username" "$file")

        [ -z "$host" ]  && errors+=("[$name]: missing required field 'host'")
        [ -z "$share" ] && errors+=("[$name]: missing required field 'share'")

        case "$type" in
            cifs|nfs|sshfs) ;;
            *) errors+=("[$name]: invalid type '$type' (must be cifs, nfs, or sshfs)") ;;
        esac

        # username is optional: if missing it will be prompted at mount time

    done < <(get_sections "$file")

    if [ ${#errors[@]} -gt 0 ]; then
        printf '%s\n' "${errors[@]}"
        return 1
    fi

    return 0
}
