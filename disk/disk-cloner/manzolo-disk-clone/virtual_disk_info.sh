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
