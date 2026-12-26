#!/bin/bash

# mount.sh - Mount/unmount dispatcher for CIFS, NFS, SSHFS

# In a subshell: its EXIT takes the credentials away also when the mount is interrupted
_mount_cifs() (
    local name="$1" host="$2" share="$3" username="$4" password="$5" options="$6" mp="$7"

    # The credentials go in a file only the user reads, not on the command line: there every
    # user of the PC would see the password (ps), and one with a comma in it would be cut.
    local opts credentials=""
    if [ -n "$username" ]; then
        trap '[ -z "$credentials" ] || rm -f "$credentials"' EXIT
        trap 'exit 130' INT
        trap 'exit 143' TERM HUP
        credentials=$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/share-manager.XXXXXX") || return 1
        printf 'username=%s\npassword=%s\n' "$username" "$password" > "$credentials" || return 1
        opts="credentials=$credentials"
    else
        opts="guest"
    fi
    [ -n "$options" ] && opts="$opts,$options"

    sudo mount -t cifs "//${host}/${share}" "$mp" -o "$opts" || return 1
)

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

    if is_mounted "$mp"; then
        if share_is_mounted "$name"; then
            echo "Share '$name' is already mounted at $mp"
            return 0
        fi
        echo -e "${RED}Error: $mp is taken by something else: $(findmnt -rn -o SOURCE "$mp" | tail -n 1)${NC}"
        echo "Unmount that, or give '$name' another mount point."
        return 1
    fi

    if [ ! -d "$mp" ]; then
        echo "Creating mount directory: $mp"
        # where the user can, without sudo (a folder in the home); elsewhere with it
        mkdir -p "$mp" 2>/dev/null || sudo mkdir -p "$mp" || {
            echo -e "${RED}Error: cannot create $mp${NC}"
            return 1
        }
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

    # sshfs mounts as the user, not as root: on a folder that is not theirs (one made with sudo
    # under /mnt) fusermount refuses with "user has no write access to mountpoint"
    if [ "$type" == "sshfs" ] && [ ! -w "$mp" ]; then
        sudo chown "$(id -u):$(id -g)" "$mp" || {
            echo -e "${RED}Error: $mp is not writable by $(id -un), and cannot be made so${NC}"
            return 1
        }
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

    if ! share_is_mounted "$name"; then
        if is_mounted "$mp"; then
            echo -e "${RED}Error: what is on $mp is not '$name': $(findmnt -rn -o SOURCE "$mp" | tail -n 1)${NC}"
            echo "It was not touched."
            return 1
        fi
        echo "Share '$name' is not mounted"
        return 0
    fi

    echo "Unmounting '$name' from $mp..."
    local type
    type=$(get_field "$name" "type" "$CONFIG_FILE")
    type="${type:-cifs}"

    if [ "$type" = "sshfs" ]; then
        fusermount3 -u "$mp" 2>/dev/null || fusermount -u "$mp" 2>/dev/null || sudo umount "$mp" || return 1
    else
        sudo umount "$mp" || return 1
    fi
}
