get_virtual_disk_info() {
    local file="$1"
    
    local info
    info=$(qemu-img info "$file" 2> >(tee -a "$LOGFILE" >&4))
    if [ $? -eq 0 ]; then
        echo "$info"
        return 0
    fi
    
    info=$(qemu-img info --format=vpc "$file" 2> >(tee -a "$LOGFILE" >&4))
    if [ $? -eq 0 ]; then
        echo "$info"
        return 0
    fi
    
    info=$(qemu-img info --format=vhdx "$file" 2> >(tee -a "$LOGFILE" >&4))
    if [ $? -eq 0 ]; then
        echo "$info"
        return 0
    fi
    
    return 1
}

# not_an_image FILE FORMAT: says why FILE, which qemu-img takes for FORMAT, is no image of a disk;
# fails when it can be one. Whatever is not known is "raw" for qemu-img, a text file as well, and
# it would be written over a disk as it is.
not_an_image() {
    local file="$1" size
    [ "$2" = raw ] || return 1
    size=$(stat -Lc %s "$file" 2>/dev/null) || { echo "It cannot be read."; return 0; }
    if [ "$size" -eq 0 ]; then echo "It is empty."; return 0; fi
    case "${file,,}" in
        *.vhd)
            # a VHD of fixed size says what it is at its end only
            [ "$(tail -c 512 "$file" 2>/dev/null | head -c 8 | tr -d '\0')" = conectix ] && return 1
            echo "It is called .${file##*.}, but there is no VHD in it."; return 0 ;;
        *.qcow2|*.vmdk|*.vdi|*.vhdx) echo "It is called .${file##*.}, but that is not what is in it."; return 0 ;;
    esac
    if [ $((size % 512)) -ne 0 ]; then echo "It is not made of whole sectors of 512 bytes, as a disk is."; return 0; fi
    return 1
}

# image_extension FORMAT: how a file of that format is called
image_extension() { case "$1" in vpc) echo vhd ;; *) echo "$1" ;; esac; }

# name_for_format NAME FORMAT: the name with the ending of its format. An image was a VHD and was
# called .qcow2: the name was asked before the format, and nobody looked at it again.
name_for_format() {
    local name="$1" want; want=$(image_extension "$2")
    case "${name,,}" in
        *."$want") echo "$name"; return ;;
        *.img) [ "$2" = raw ] && { echo "$name"; return; } ;;
    esac
    case "${name,,}" in *.qcow2|*.vmdk|*.vdi|*.vhd|*.raw|*.img) name=${name%.*} ;; esac
    echo "$name.$want"
}
