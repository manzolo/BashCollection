#!/bin/bash
# Choosing the image. First the images themselves: the last ones used, those of the folder the
# tool was started in and those of libvirt. For any other, the folders.
#
# In every menu the name of a row is what it is (a file, a folder, an action), so that its first
# letter goes to it; what a row stands for is kept in TARGET_OF.

IMAGE_EXTENSIONS='img|raw|qcow2|qcow|vmdk|vdi|iso|vhd|vhdx|vtoy|qed|vpc|parallels'
LIBVIRT_IMAGES="/var/lib/libvirt/images"
RECENT_MAX=10

# has_image_extension FILE: the name says it is a disk image. Nothing is opened: a folder with
# thousands of files is listed at once.
has_image_extension() {
    local name=${1##*/}
    [[ "${name,,}" =~ \.($IMAGE_EXTENSIONS)$ ]]
}

# list_images DIR: FOUND, the disk images of a folder (not of the folders in it)
list_images() {
    local base=${1%/} entry
    FOUND=()
    for entry in "$base"/*; do
        [ -f "$entry" ] && has_image_extension "$entry" && FOUND+=("$entry")
    done
}

# image_row FILE: "qcow2     1.2 GiB"
image_row() {
    local ext=${1##*.}
    [[ "$1" == *.* ]] || ext="-"
    printf '%-6s %10s' "${ext,,}" "$(human_size "$(stat -Lc %s -- "$1" 2>/dev/null)")"
}

# menu_box ROWS TEXT-LINES: BOX, the height, width and list height for whiptail on this terminal
menu_box() {
    local lines cols list=$1 room width
    lines=$(tput lines 2>/dev/null) || lines=24
    cols=$(tput cols 2>/dev/null) || cols=80
    room=$((lines - 9 - $2)); [ "$room" -ge 3 ] || room=3
    [ "$list" -le "$room" ] || list=$room
    width=$((cols - 4)); [ "$width" -le 100 ] || width=100
    BOX=($((list + 7 + $2)) "$width" "$list")
}

# menu_row NAME TEXT TARGET: a row of the menu that is being built (ROWS and TARGET_OF of the
# caller). A name whiptail would read as an option, or would not show, gets "./" before it; one
# that is already there is replaced by its target, which is unique.
menu_row() {
    local tag=$1
    if [[ "$tag" == -* || ! "$tag" =~ [[:alnum:]./~] ]]; then
        tag="./$tag"
    fi
    [ -z "${TARGET_OF[$tag]+x}" ] || tag=$3
    ROWS+=("$tag" "$2")
    TARGET_OF[$tag]=$3
}

# remember_image FILE: it becomes the first of the last images used, and its folder the one the
# browser opens in
remember_image() {
    local file=$1 line keep
    [ -n "${RECENT_FILE:-}" ] || return 0
    keep=("$file")
    if [ -f "$RECENT_FILE" ]; then
        while IFS= read -r line; do
            [ -z "$line" ] || [ "$line" = "$file" ] || keep+=("$line")
        done < "$RECENT_FILE"
    fi
    printf '%s\n' "${keep[@]:0:$RECENT_MAX}" > "$RECENT_FILE" 2>/dev/null
    [ -z "${LAST_DIR_FILE:-}" ] || dirname -- "$file" > "$LAST_DIR_FILE" 2>/dev/null
    return 0
}

# known_images: KNOWN, the images that can be offered without looking for them, each once: the
# last ones used that are still there, those of this folder, those of libvirt
known_images() {
    local line path
    local -A seen=()
    KNOWN=()
    if [ -n "${RECENT_FILE:-}" ] && [ -f "$RECENT_FILE" ]; then
        while IFS= read -r line; do
            [ -f "$line" ] && [ -z "${seen[$line]+x}" ] && { KNOWN+=("$line"); seen[$line]=1; }
        done < "$RECENT_FILE"
    fi
    for line in "$PWD" "$LIBVIRT_IMAGES"; do
        list_images "$line"
        for path in "${FOUND[@]}"; do
            path=$(readlink -f -- "$path")
            [ -n "$path" ] && [ -z "${seen[$path]+x}" ] && { KNOWN+=("$path"); seen[$path]=1; }
        done
    done
}

# browse_images DIR: PICKED, the file chosen going through the folders. 1 if nothing was chosen.
browse_images() {
    local dir=$1 all=false hidden=false came="" choice target entry name text count others images
    local ROWS BOX FOUND base entries
    local -A TARGET_OF
    [ -d "$dir" ] || dir=$PWD

    while true; do
        [ "$dir" = / ] || dir=${dir%/}
        base=${dir%/}
        ROWS=(); TARGET_OF=(); others=0; images=0
        [ "$dir" = / ] || menu_row ".." "" "$(dirname -- "$dir")"

        entries=("$base"/*)
        if $hidden; then
            entries=("$base"/.[!.]* "$base"/..?* "${entries[@]}")
        fi
        for entry in "${entries[@]}"; do
            [ -d "$entry" ] || continue
            list_images "$entry"
            count=${#FOUND[@]}; text=""
            [ "$count" -eq 0 ] || text="$count image$([ "$count" -eq 1 ] || echo s)"
            menu_row "${entry##*/}/" "$text" "$entry"
        done
        for entry in "${entries[@]}"; do
            [ -f "$entry" ] || continue
            if has_image_extension "$entry"; then
                images=$((images + 1))
            elif ! $all; then
                others=$((others + 1))
                continue
            fi
            menu_row "${entry##*/}" "$(image_row "$entry")" "$entry"
        done

        if $all; then
            menu_row "Only images..." "hide the files that are not disk images" "@all"
        elif [ "$others" -gt 0 ]; then
            menu_row "All files..." "$others more here, not disk images by their name" "@all"
        fi
        menu_row "Go to..." "another folder, a path to type, the hidden ones" "@goto"

        text=$dir
        [ "$images" -gt 0 ] || text+=$'\n'"No disk images in this folder."
        menu_box $((${#ROWS[@]} / 2)) $((2 - (images > 0)))
        choice=$(whiptail --title "Choose a disk image" ${came:+--default-item "$came"} \
            --menu "$text" "${BOX[@]}" "${ROWS[@]}" 3>&1 1>&2 2>&3) || return 1
        target=${TARGET_OF[$choice]:-}
        came=""

        case "$target" in
            "") : ;;
            @all)
                if $all; then all=false; else all=true; fi
                ;;
            @goto)
                ROWS=(); TARGET_OF=()
                menu_row "Type a path..." "of an image or of a folder" "@type"
                for entry in "$LIBVIRT_IMAGES" "$(getent passwd "${SUDO_USER:-${USER:-root}}" 2>/dev/null | cut -d: -f6)" "$PWD" /media /mnt /; do
                    [ -d "$entry" ] && [ "$entry" != "$dir" ] && [ -z "${TARGET_OF[$entry]+x}" ] && menu_row "$entry" "" "$entry"
                done
                menu_row "Hidden..." "folders and files that begin with a dot: $($hidden && echo shown || echo not shown)" "@hidden"
                menu_box $((${#ROWS[@]} / 2)) 1
                choice=$(whiptail --title "Go to" --menu "From $dir" "${BOX[@]}" "${ROWS[@]}" 3>&1 1>&2 2>&3) || continue
                target=${TARGET_OF[$choice]:-}
                case "$target" in
                    @hidden)
                        if $hidden; then hidden=false; else hidden=true; fi
                        ;;
                    @type)
                        name=$(whiptail --title "Go to" --inputbox "The path of an image or of a folder:" 10 76 "$base/" 3>&1 1>&2 2>&3) || continue
                        # shellcheck disable=SC2088  # the tilde the user typed, which no shell has expanded
                        case "$name" in "~") name=$HOME ;; "~/"*) name="$HOME/${name#"~/"}" ;; esac
                        [[ "$name" == /* ]] || name="$base/$name"
                        if [ -f "$name" ]; then
                            PICKED=$name; return 0
                        elif [ -d "$name" ]; then
                            dir=$name
                        elif [ -n "$name" ]; then
                            whiptail --title "Go to" --msgbox "There is no file or folder with this path:\n\n$name" 10 76
                        fi
                        ;;
                    "") : ;;
                    *) dir=$target ;;
                esac
                ;;
            *)
                if [ -d "$target" ]; then
                    [ "$choice" != ".." ] || came="${dir##*/}/"
                    dir=$target
                elif [ -f "$target" ]; then
                    PICKED=$target; return 0
                fi
                ;;
        esac
    done
}

# select_file: prints the image that was chosen. 1 if none was.
select_file() {
    local choice target path start text
    local ROWS BOX FOUND KNOWN PICKED=""
    local -A TARGET_OF

    start=$PWD
    if [ -n "${LAST_DIR_FILE:-}" ] && [ -f "$LAST_DIR_FILE" ]; then
        start=$(cat "$LAST_DIR_FILE")
        [ -d "$start" ] || start=$PWD
    fi

    while true; do
        known_images
        target="@browse"
        if [ ${#KNOWN[@]} -gt 0 ]; then
            ROWS=(); TARGET_OF=()
            for path in "${KNOWN[@]}"; do
                menu_row "${path##*/}" "$(image_row "$path")   $(dirname -- "$path")" "$path"
            done
            menu_row "Browse..." "another one, from $start" "@browse"
            text="The last ones used, those of this folder and those of libvirt."
            menu_box $((${#ROWS[@]} / 2)) 1
            choice=$(whiptail --title "Choose a disk image" --menu "$text" "${BOX[@]}" "${ROWS[@]}" 3>&1 1>&2 2>&3) || {
                log "File selection cancelled"
                return 1
            }
            target=${TARGET_OF[$choice]:-}
        fi

        case "$target" in
            "") continue ;;
            @browse)
                if browse_images "$start"; then
                    target=$PICKED
                elif [ ${#KNOWN[@]} -gt 0 ]; then
                    continue    # Esc in the folders: back to the images
                else
                    log "File selection cancelled"
                    return 1
                fi
                ;;
        esac
        [ -f "$target" ] || continue
        target=$(readlink -f -- "$target")
        remember_image "$target"
        echo "$target"
        return 0
    done
}
