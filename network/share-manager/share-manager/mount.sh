#!/bin/bash

# mount.sh - Mount/unmount dispatcher for CIFS, NFS, SSHFS

_mount_cifs() {
    local name="$1" host="$2" share="$3" username="$4" password="$5" options="$6" mp="$7"

    local opts=""
    if [ -n "$username" ]; then
        opts="username=$username,password=$password"
    else
        opts="guest"
    fi
    [ -n "$options" ] && opts="$opts,$options"

    sudo mount -t cifs "//${host}/${share}" "$mp" -o "$opts" || return 1
}

_mount_nfs() {
    local name="$1" host="$2" share="$3" options="$6" mp="$7"

    # host, share and options come from the configuration file: they are arguments, never shell code
    local -a cmd=(sudo mount -t nfs "${host}:${share}" "$mp")
    [ -n "$options" ] && cmd+=(-o "$options")

    "${cmd[@]}" || return 1
}

_mount_sshfs() {
    local name="$1" host="$2" share="$3" username="$4" options="$6" mp="$7"

    local -a cmd=(sshfs "${username}@${host}:${share}" "$mp")
    [ -n "$options" ] && cmd+=(-o "$options")

    "${cmd[@]}" || return 1
}

# Main mount dispatcher
do_mount() {
    local name="$1"

    local type host share username password options mp
    type=$(get_field "$name" "type" "$CONFIG_FILE")
    type="${type:-cifs}"
    host=$(get_field "$name" "host" "$CONFIG_FILE")
    share=$(get_field "$name" "share" "$CONFIG_FILE")
    username=$(get_field "$name" "username" "$CONFIG_FILE")
    password=$(get_field "$name" "password" "$CONFIG_FILE")
    options=$(get_field "$name" "options" "$CONFIG_FILE")
    mp=$(get_mountpoint "$name")

    if [ ! -d "$mp" ]; then
        echo "Creating mount directory: $mp"
        sudo mkdir -p "$mp" || {
            echo -e "${RED}Error: cannot create $mp${NC}"
            return 1
        }
    fi

    if is_mounted "$mp"; then
        echo "Share '$name' is already mounted at $mp"
        return 0
    fi

    # Prompt for missing credentials at runtime
    if [ "$type" == "sshfs" ] && [ -z "$username" ]; then
        read -r -p "Username for '$name': " username </dev/tty
    fi
    if [ "$type" == "cifs" ] && [ -z "$username" ]; then
        read -r -p "Username for '$name' (leave empty for guest): " username </dev/tty
    fi
    if [ "$type" == "cifs" ] && [ -n "$username" ] && [ -z "$password" ]; then
        read -r -s -p "Password for '$name' (user: $username): " password </dev/tty
        echo >&2
    fi

    echo "Mounting '$name' ($type) at $mp..."

    case "$type" in
        cifs)  _mount_cifs  "$name" "$host" "$share" "$username" "$password" "$options" "$mp" ;;
        nfs)   _mount_nfs   "$name" "$host" "$share" "$username" "$password" "$options" "$mp" ;;
        sshfs) _mount_sshfs "$name" "$host" "$share" "$username" "$password" "$options" "$mp" ;;
        *)
            echo -e "${RED}Error: unsupported type: $type${NC}"
            return 1
            ;;
    esac
}

# Unmount a share
do_umount() {
    local name="$1"

    local mp
    mp=$(get_mountpoint "$name")

    if ! is_mounted "$mp"; then
        echo "Share '$name' is not mounted"
        return 0
    fi

    echo "Unmounting '$name' from $mp..."
    local type
    type=$(get_field "$name" "type" "$CONFIG_FILE")
    type="${type:-cifs}"

    if [ "$type" = "sshfs" ]; then
        fusermount -u "$mp" || sudo umount "$mp" || return 1
    else
        sudo umount "$mp" || return 1
    fi
}
