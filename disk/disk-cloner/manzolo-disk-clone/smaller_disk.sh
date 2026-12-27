#!/bin/bash
# An image written on a disk smaller than the one it was made from. It can be done when the
# partitions end before the end of the new disk: they go where they were, none is resized, and
# only the table learns where the disk ends now. An image of 250 GB with 34 GB of partitions fits
# on a disk of 50.

# image_part FILE FORMAT FIRST SIZE: those bytes of the image, as qemu-img wants to be told
# (a comma in a name is written twice)
image_part() {
    printf 'driver=raw,offset=%s,size=%s,file.driver=%s,file.file.driver=file,file.file.filename=%s' "$3" "$4" "$2" "${1//,/,,}"
}

# image_bytes FILE FORMAT FIRST SIZE OUT: those bytes of the image, in a file
image_bytes() { qemu-img convert --image-opts "$(image_part "$1" "$2" "$3" "$4")" -O raw "$5" 2>/dev/null; }

# image_head FILE FORMAT SIZE OUT: an empty file as large as the disk of the image, with only its
# first 4 MiB: enough for sfdisk and sgdisk to read the table, and it takes no space
image_head() { [ "$3" -gt 4194304 ] && image_bytes "$1" "$2" 0 4194304 "$4" && truncate -s "$3" "$4"; }

# number FILE BYTE SIZE: the little-endian number written there
number() { od --endian=little -An "-tu$3" "-j$2" "-N$3" "$1" | tr -d ' \n'; }

# mbr_entries SECTOR-FILE: "type first sectors" of the four entries in that sector
mbr_entries() {
    local i at type
    [ "$(od -An -tx1 -j510 -N2 "$1" | tr -d ' \n')" = 55aa ] || return 1
    for i in 0 1 2 3; do
        at=$((446 + i * 16))
        type=$(od -An -tx1 -j$((at + 4)) -N1 "$1" | tr -d ' \n')
        [ "$type" = 00 ] || echo "$type $(number "$1" $((at + 8)) 4) $(number "$1" $((at + 12)) 4)"
    done
}

# logical_inside FILE FORMAT FIRST SECTORS WORK: the chain of the logical partitions starts at the
# sector FIRST; every link and every partition must be inside the extended one, or what is copied
# would not be all of them
logical_inside() {
    local file="$1" format="$2" base="$3" end=$(($3 + $4)) work="$5" at="$3" n type first count next entries
    for ((n = 0; n < 128; n++)); do
        [ "$at" -ge "$base" ] && [ "$at" -lt "$end" ] || return 1
        image_bytes "$file" "$format" $((at * 512)) 512 "$work" && [ "$(od -An -tx1 -j510 -N2 "$work" | tr -d ' \n')" = 55aa ] || return 1
        next=""; entries=$(mbr_entries "$work") || return 1
        while read -r type first count; do
            [ -n "$type" ] || continue    # no entry at all
            case "$type" in
                05|0f|85) next=$((base + first)) ;;
                *) [ $((at + first + count)) -le "$end" ] || return 1 ;;
            esac
        done <<< "$entries"
        [ -n "$next" ] || return 0
        [ "$next" -gt "$at" ] || return 1
        at=$next
    done
    return 1
}

# sectors_of_512 FILE FORMAT SIZE WORK ENTRIES: an MBR counts in sectors and does not say how large.
# With sectors of 4096 bytes everything would be eight times farther. Either that is impossible,
# or what is where a partition should start is something known.
sectors_of_512() {
    local file="$1" format="$2" size="$3" work="$4" entries="$5" type first count
    [ $(($(awk '$2 + $3 > max { max = $2 + $3 } END { printf "%.0f", max }' <<< "$entries") * 4096)) -le "$size" ] || return 0
    while read -r type first count; do
        case "$type" in 05|0f|85) continue ;; esac
        image_bytes "$file" "$format" $((first * 512)) $((count * 512 < 1048576 ? count * 512 : 1048576)) "$work" || return 1
        # the size is not looked at: this is only its beginning
        [ -z "$(blkid -p -o value -s TYPE "$work" 2>/dev/null)" ] || return 0
    done <<< "$entries"
    return 1
}

# image_fits FILE FORMAT SIZE HEAD ROOM: "gpt|dos first end", in bytes: what is compared and written
# goes up to END, where the last partition ends. When the disk, of ROOM bytes, cannot take them, or
# it is not sure, says why and answers 1.
image_fits() {
    local file="$1" format="$2" size="$3" head="$4" room="$5"
    local entries kind=dos first=512 end tail=0 dump work type start count
    entries=$(mbr_entries "$head") && [ -n "$entries" ] || { echo "The image has no partition table that can be read."; return 1; }
    if grep -q '^ee ' <<< "$entries"; then
        [ "$(wc -l <<< "$entries")" = 1 ] || { echo "The image has a hybrid table (GPT and MBR together)."; return 1; }
        command -v sgdisk >/dev/null 2>&1 || { echo "sgdisk (package gdisk) is needed."; return 1; }
        # the header is in the sector after the first: with sectors of 4096 bytes it is not at 512
        [ "$(dd if="$head" bs=1 skip=512 count=8 status=none | tr -d '\0')" = "EFI PART" ] && [ "$(number "$head" 584 8)" = 2 ] &&
            dump=$(LC_ALL=C sfdisk -d "$head" 2>/dev/null) && grep -q '^label: gpt' <<< "$dump" ||
            { echo "The GPT of the image is not one that can be moved (damaged, or with sectors that are not of 512 bytes)."; return 1; }
        kind=gpt
        # the entries: 128 of 128 bytes nearly always, but the header says how many. A copy of
        # them and of the header goes at the end of the disk.
        count=$(($(number "$head" 592 4) * $(number "$head" 596 4)))
        [ "$count" -ge 16384 ] && [ "$count" -le 2097152 ] || { echo "The GPT of the image has a size that is not expected."; return 1; }
        count=$(((count + 511) / 512))
        first=$(((2 + count) * 512)); tail=$(((count + 1) * 512))
        end=$(sed -nE 's/.*: start= *([0-9]+), size= *([0-9]+).*/\1 \2/p' <<< "$dump" | awk '$1 + $2 > max { max = $1 + $2 } END { printf "%.0f", max }')
    else
        ! grep -q '^42 ' <<< "$entries" || { echo "The image is of a Windows dynamic disk, which keeps its data at the end."; return 1; }
        work=$(mktemp "${TMPDIR:-/tmp}/manzolo_clone_work_XXXXXX") || return 1
        if ! sectors_of_512 "$file" "$format" "$size" "$work" "$entries"; then
            rm -f "$work"; echo "It is not sure how large the sectors of the disk of the image were."; return 1
        fi
        while read -r type start count; do
            case "$type" in 05|0f|85) ;; *) continue ;; esac
            if ! logical_inside "$file" "$format" "$start" "$count" "$work"; then
                rm -f "$work"; echo "The logical partitions of the image are not all inside the extended one."; return 1
            fi
        done <<< "$entries"
        rm -f "$work"
        end=$(awk '$2 + $3 > max { max = $2 + $3 } END { printf "%.0f", max }' <<< "$entries")
    fi
    [ "$end" -gt 0 ] || { echo "The image has no partitions."; return 1; }
    end=$((end * 512))
    [ "$end" -le "$size" ] || { echo "The partitions of the image go beyond its end."; return 1; }
    if [ $((end + tail)) -gt "$room" ]; then
        echo "The partitions of the image end at $(p2v_as_shown $end), and the disk has $(p2v_as_shown "$room"): they do not fit. They are not made smaller here: shrink the last one before making the image (GParted), or use a larger disk."
        return 1
    fi
    echo "$kind $first $end"
}

# table_lines DISK-OR-FILE: the partitions, without the name of the disk they are on
table_lines() { LC_ALL=C sfdisk -d "$1" 2>/dev/null | sed -nE 's/^(label-id: .*)/\1/p; s/^.*[^0-9]([0-9]+) : (start=.*)/\1 \2/p'; }

# moved_table_is_sound DISK HEAD: both copies of the GPT on the disk are good, for sgdisk and for
# sfdisk (which complain about one they had to rebuild), and say what the image says
moved_table_is_sound() {
    local disk="$1" head="$2" said mine wanted
    said=$(LC_ALL=C sgdisk -v "$disk" 2>&1) || return 1
    grep -q 'No problems found' <<< "$said" && ! grep -Eiq 'invalid|corrupt|damaged|warning|error' <<< "$said" || return 1
    said=$(LC_ALL=C sfdisk -d "$disk" 2>&1 >/dev/null) && [ -z "$said" ] || return 1
    mine=$(table_lines "$disk"); wanted=$(table_lines "$head")
    [ -n "$mine" ] && [ "$mine" = "$wanted" ]
}

# drop_cache DISK: what is read after this comes from the disk, not from the memory
drop_cache() { sync "$1" && blockdev --flushbufs "$1"; }

# write_on_smaller FILE FORMAT DISK HEAD KIND FIRST END: writes up to the end of the last partition,
# then the table for this disk, then reads all back. 1: not written, 2: written and not equal.
write_on_smaller() {
    local file="$1" format="$2" disk="$3" head="$4" kind="$5" first="$6" end="$7"
    run_log qemu-img convert -p --image-opts "$(image_part "$file" "$format" 0 "$end")" -O raw "$disk" || return 1
    if [ "$kind" = gpt ]; then
        # the copy of the table that is at the end of a disk goes to the end of this one
        log "Writing the partition table for the size of $disk"
        run_log sgdisk --replicate="$disk" "$head" && run_log sgdisk -e "$disk" || return 1
        drop_cache "$disk" || return 2
        moved_table_is_sound "$disk" "$head" || { log "Error: the table of $disk is not sound, or is not the one of the image"; return 2; }
        cmp -s -n 440 "$head" "$disk" || { log "Error: the boot code of $disk is not the one of the image"; return 2; }
    else
        drop_cache "$disk" || return 2
        cmp -s -n 512 "$head" "$disk" || { log "Error: the first sector of $disk is not the one of the image"; return 2; }
    fi
    log "Reading the disk back and comparing it with the image..."
    run_log qemu-img compare --image-opts "$(image_part "$file" "$format" "$first" $((end - first)))" \
        "driver=raw,offset=$first,size=$((end - first)),file.driver=host_device,file.filename=$disk" || return 2
    partprobe "$disk" 2>/dev/null || true
    udevadm settle 2>/dev/null || true
}
