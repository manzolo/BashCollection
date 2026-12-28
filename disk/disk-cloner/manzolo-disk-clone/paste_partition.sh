# shellcheck shell=bash
# One partition into the free space of a disk: a new partition of the same kind, with the same
# name, and in it what was in the first. Nothing else on the target is touched. The space may be
# smaller than the partition: an ext2/3/4 or an NTFS is then made smaller on the copy, never below
# what it holds (fit_minimum, fit_copy_shrunk), and a swap area is made again. The source is only read.
#
# The copy gets identifiers of its own, unless they are asked to be kept: two filesystems with the
# same UUID attached to one system are taken one for the other, at boot and by who mounts them.

# The partition being made: taken away again if the copy does not get to its end (p2v_release)
PASTE_DISK="" PASTE_NUMBER="" PASTE_START="" PASTE_TABLE=""    # PASTE_TABLE: the disk had no table, one was written

paste_error() { log "❌ $1"; dialog --title "Error" --msgbox "ERROR: $1" 12 74; return 1; }

# paste_start_of DISK NUMBER: the first sector of a partition, as its table has it
paste_start_of() {
    LC_ALL=C sfdisk -d "$1" 2>/dev/null | sed -nE "s#^$(partition_path "$1" "$2") *: *start= *([0-9]+).*#\1#p"
}

paste_undo() {
    local disk=$PASTE_DISK number=$PASTE_NUMBER made_table=$PASTE_TABLE part sector
    PASTE_NUMBER="" PASTE_TABLE=""
    if [ -n "$number" ] && [ "$(paste_start_of "$disk" "$number")" = "$PASTE_START" ]; then
        # only the one that was made here: the number was free before, and it begins where it was put
        log "The new partition $number of $disk was not finished: it is taken away"
        part=$(partition_path "$disk" "$number"); sector=$(blockdev --getss "$disk" 2>/dev/null || echo 512)
        # its device is wiped only if the kernel has it where the table does: one left from before
        # the table was read again would be another partition
        if [ -b "$part" ] && [ "$(cat "/sys/class/block/${part##*/}/start" 2>/dev/null)" = $((PASTE_START * sector / 512)) ]; then
            wipefs -qa "$part" 2>/dev/null || true
        else
            log "⚠ $part is not where the new partition was put: it is not wiped"
        fi
        sfdisk -q --delete "$disk" "$number" >> "$LOGFILE" 2>&1 || true
    fi
    # the table that was written on a disk that had none: taken away with it, if nothing else is in it
    if [ -n "$made_table" ] && [ -b "$disk" ] && ! LC_ALL=C sfdisk -d "$disk" 2>/dev/null | grep -q '^/dev/'; then
        log "The partition table written on $disk is taken away: the disk is as it was"
        wipefs -qa "$disk" 2>/dev/null || true
    fi
    [ -z "$number$made_table" ] || { partprobe "$disk" 2>/dev/null || true; udevadm settle 2>/dev/null || true; }
}

# paste_kind PARTITION FILESYSTEM TABLE: the type to give the new partition in a table of that
# kind ("gpt" or "dos"), as sfdisk wants it. Nothing, when the other kind of table has no such type.
paste_kind() {
    local kind
    kind=$(lsblk -dno PARTTYPE "$1" 2>/dev/null | tr -d ' ' | tr 'A-F' 'a-f')
    case "$3:$kind" in
        dos:0x*) echo "${kind#0x}" ;;
        gpt:0x*)
            case "${kind#0x}" in
                ef) echo c12a7328-f81f-11d2-ba4b-00a0c93ec93b ;;
                83) echo 0fc63daf-8483-4772-8e79-3d69d8477de4 ;;
                82) echo 0657fd6d-a4ab-43c4-84e5-0933c84b4f4f ;;
                8e) echo e6d6d379-f507-44c2-a23c-238f2a3df928 ;;
                fd) echo a19d880f-05fc-4d3b-a006-743f0f84911e ;;
                27) echo de94bba4-06d1-4d40-a16a-bfd50179d6ac ;;
                1|4|6|7|b|c|e) echo ebd0a0a2-b9e5-4433-87c0-68b6b72699c7 ;;
            esac ;;
        gpt:*) echo "$kind" ;;
        dos:*)
            case "$kind" in
                c12a7328-f81f-11d2-ba4b-00a0c93ec93b) echo ef ;;
                0657fd6d-a4ab-43c4-84e5-0933c84b4f4f) echo 82 ;;
                e6d6d379-f507-44c2-a23c-238f2a3df928) echo 8e ;;
                a19d880f-05fc-4d3b-a006-743f0f84911e) echo fd ;;
                de94bba4-06d1-4d40-a16a-bfd50179d6ac) echo 27 ;;
                ebd0a0a2-b9e5-4433-87c0-68b6b72699c7) if [ "$2" = vfat ]; then echo c; else echo 7; fi ;;
                0fc63daf-8483-4772-8e79-3d69d8477de4|933ac7e1-2eb4-4f13-b844-0e14e2aef915|4f68bce3-e8cd-4db1-96e7-fbcaf984b709|ca7d7ccb-63ed-4c53-861c-1742536059cc) echo 83 ;;
            esac ;;
    esac
}

# paste_regions DISK TABLE: the free spaces of a megabyte or more, "FIRST-SECTOR SECTORS" each.
# They begin on a megabyte; in an MBR, what is inside the extended partition is not counted.
paste_regions() {
    local disk="$1" sector total
    sector=$(blockdev --getss "$disk") || return 1
    total=$(( $(blockdev --getsize64 "$disk") / sector ))
    LC_ALL=C sfdisk -d "$disk" 2>/dev/null | awk -v table="$2" -v total="$total" -v mib=$((1048576 / sector)) '
        /^first-lba:/ { first = $2 }
        /^last-lba:/  { last = $2 }
        # from the head of the line only: a name in a GPT can hold "start=" and "size=" of its own
        /^[^:"]+: *start= *[0-9]+, *size= *[0-9]+/ { s = $0; sub(/^[^:]*: *start= */, "", s); z = s; sub(/,.*/, "", s); sub(/^[0-9]+, *size= */, "", z); sub(/,.*/, "", z); n++; from[n] = s + 0; len[n] = z + 0 }
        END {
            if (first == "") first = mib
            if (last == "") last = (table == "gpt") ? total - mib - 1 : total - 1
            for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (from[j] < from[i]) { t = from[i]; from[i] = from[j]; from[j] = t; t = len[i]; len[i] = len[j]; len[j] = t }
            at = first
            for (i = 1; i <= n + 1; i++) {
                end = (i <= n) ? from[i] : last + 1
                begin = int((at + mib - 1) / mib) * mib
                if (end - begin >= mib) print begin, end - begin
                if (i <= n && from[i] + len[i] > at) at = from[i] + len[i]
            }
        }' 2>/dev/null
}

# What gives a filesystem a new identifier, or nothing when its kind has none to change
paste_id_tool() {
    case "$1" in
        ext2|ext3|ext4) echo tune2fs ;;
        ntfs) echo ntfslabel ;;
        vfat) echo fatlabel ;;
        exfat) echo exfatlabel ;;
        xfs) echo xfs_admin ;;
        btrfs) echo btrfstune ;;
        crypto_LUKS) echo cryptsetup ;;
    esac
}

# new_filesystem_id PARTITION TYPE: an identifier of its own for a copy
new_filesystem_id() {
    local status=0
    case "$2" in
        ext2|ext3|ext4)
            # tune2fs wants a filesystem checked just now, or it asks
            e2fsck -fy "$1" >> "$LOGFILE" 2>&1 || status=$?
            [ "$status" -le 1 ] || return 1
            tune2fs -U random "$1" < /dev/null >> "$LOGFILE" 2>&1 ;;
        # forced: a volume that was grown just now is marked to be checked by Windows at its next start
        ntfs) ntfslabel -f --new-serial "$1" >> "$LOGFILE" 2>&1 ;;
        vfat) fatlabel -i -r "$1" >> "$LOGFILE" 2>&1 ;;
        exfat) exfatlabel -i "$1" "0x$(od -An -N4 -tx4 /dev/urandom | tr -d ' ')" >> "$LOGFILE" 2>&1 ;;
        xfs) xfs_admin -U generate "$1" >> "$LOGFILE" 2>&1 ;;
        btrfs) btrfstune -f -u "$1" < /dev/null >> "$LOGFILE" 2>&1 ;;
        crypto_LUKS) cryptsetup -q luksUUID --uuid "$(cat /proc/sys/kernel/random/uuid)" "$1" >> "$LOGFILE" 2>&1 ;;
    esac
}

# The reason is kept, and not shown, for who only asks (PLACE_QUIET)
place_why() { PLACE_WHY=$1; return 1; }

# free_place DISK TABLE-IF-NONE SECTORS WORDS: where a new partition of SECTORS or more can be made on
# the disk: in the free space BATCH_AT points at, or in the first with room. A disk with no table
# will be given one (TABLE-IF-NONE, "gpt" unless "dos"). WORDS say the size, for who is told no.
# Sets PLACE_TABLE, PLACE_NEW_TABLE (empty: it has one), PLACE_NUMBER, PLACE_START and PLACE_ROOM (sectors).
free_place() {
    local paste_error=paste_error
    if [ -n "${PLACE_QUIET:-}" ]; then paste_error=place_why; fi
    PLACE_WHY=""
    local target="$1" need="$3" sector table new_table="" number start="" room="" region_start region_room at_sector="" n
    sector=$(blockdev --getss "$target")
    table=$(blkid -p -o value -s PTTYPE "$target" 2>/dev/null || true)
    case "$table" in
        gpt|dos) ;;
        "")
            if [ -n "$(blkid -p -o value -s TYPE "$target" 2>/dev/null || true)" ]; then
                $paste_error "$target has a filesystem on the whole disk, with no partitions: there is no free space to use."; return 1
            fi
            new_table=gpt; [ "$2" = dos ] && new_table=dos
            table=$new_table ;;
        *) $paste_error "$target has a partition table of a kind this tool does not write ($table)."; return 1 ;;
    esac

    # the number it will have: the first that is free
    number=1
    while [ -n "$(paste_start_of "$target" "$number")" ]; do number=$((number + 1)); done
    if [ "$table" = dos ] && [ "$number" -gt 4 ]; then
        $paste_error "$target has an MBR table with its four partitions already: there is no place for another."; return 1
    fi

    if [ -n "${BATCH_AT:-}" ]; then
        [[ "$BATCH_AT" =~ ^[0-9]+$ ]] || { $paste_error "'$BATCH_AT' is not a place on the disk (--at wants a number of bytes)."; return 1; }
        at_sector=$(( BATCH_AT / sector ))
    fi
    while read -r region_start region_room; do
        if [ -n "$at_sector" ]; then
            # the one the byte is in; who drew the disk may have it begin a little before
            if [ "$region_start" -le $(( at_sector + 2 * 1048576 / sector )) ] && [ $(( region_start + region_room )) -gt "$at_sector" ]; then
                start=$region_start room=$region_room; break
            fi
        elif [ "$region_room" -ge "$need" ]; then
            start=$region_start room=$region_room; break
        fi
    done < <(if [ -n "$new_table" ]; then
                 n=$(( $(blockdev --getsize64 "$target") / sector ))
                 echo "$((1048576 / sector)) $(( n - 2 * 1048576 / sector ))"
             else paste_regions "$target" "$table"; fi)
    if [ -z "$start" ]; then
        if [ -n "$at_sector" ]; then $paste_error "There is no free space on $target at byte $BATCH_AT."
        else $paste_error "$target has no free space of $4."; fi
        return 1
    fi
    PLACE_TABLE=$table PLACE_NEW_TABLE=$new_table PLACE_NUMBER=$number PLACE_START=$start PLACE_ROOM=$room
}

# make_partition DISK TABLE NEW-TABLE NUMBER START SECTORS KIND: the entry in the table, and the
# device of it. From here to the end of the work it is taken away again if the run does not end.
make_partition() {
    local target="$1" table="$2" number="$4" part n
    PASTE_DISK=$target
    if [ -n "$3" ]; then
        PASTE_TABLE=$3
        echo "label: $3" | sfdisk -q "$target" >> "$LOGFILE" 2>&1 || { paste_error "The partition table could not be written on $target."; return 1; }
    fi
    PASTE_DISK=$target PASTE_START=$5 PASTE_NUMBER=$number
    if ! echo "start=$5, size=$6, type=$7" | sfdisk -q --wipe-partitions always -N "$number" "$target" >> "$LOGFILE" 2>&1; then
        paste_error "The new partition could not be made on $target (the log has the details)."; return 1
    fi
    partprobe "$target" 2>/dev/null || true; udevadm settle 2>/dev/null || sleep 2
    part=$(partition_path "$target" "$number")
    for ((n = 0; n < 20; n++)); do [ -b "$part" ] && break; sleep 0.5; partprobe "$target" 2>/dev/null || true; done
    if [ ! -b "$part" ]; then paste_error "The new partition $part did not come out as it was asked."; return 1; fi
}

# why_not_smaller PARTITION TYPE: the words for a partition this tool does not make smaller
why_not_smaller() {
    case "$2" in
        "") echo "$1 has no filesystem this tool knows: it can only be copied as it is, into a space at least as large" ;;
        crypto_LUKS|BitLocker) echo "$1 is encrypted ($2): what is in it cannot be made smaller from outside. It can only be copied as it is, into a space at least as large" ;;
        LVM2_member|linux_raid_member) echo "$1 is a part of something larger ($2): it can only be copied as it is, into a space at least as large" ;;
        *) echo "a $2 filesystem is not made smaller by this tool: $1 can only be copied as it is, into a space at least as large" ;;
    esac
}

# paste_measure SOURCE TARGET: where SOURCE would be pasted on TARGET, and how. Reads BATCH_AT and
# BATCH_SIZE. Nothing is written, nothing is shown: on failure the reason is in MEASURE_WHY.
# Sets the PLACE_ values of free_place, and MEASURE_SECTORS (the size of the new partition),
# MEASURE_HOW ("same", "grown" or "shrunk"), MEASURE_MIN and MEASURE_USED (bytes, when "shrunk").
paste_measure() {
    local source="$1" target="$2" source_disk sector source_bytes source_sectors fs_type want="" need min used
    MEASURE_WHY="" MEASURE_SECTORS="" MEASURE_HOW="" MEASURE_MIN="" MEASURE_USED=""
    source_disk=/dev/$(lsblk -dno PKNAME "$source" 2>/dev/null)
    sector=$(blockdev --getss "$target")
    if [ "$sector" != "$(blockdev --getss "$source_disk" 2>/dev/null)" ]; then
        MEASURE_WHY="$source_disk and $target have sectors of different size: a filesystem copied between the two would not be read."; return 1
    fi
    source_bytes=$(blockdev --getsize64 "$source")
    source_sectors=$(( (source_bytes + sector - 1) / sector ))
    fs_type=$(blkid -p -o value -s TYPE "$source" 2>/dev/null || true)
    # the least it can be: asked only when it is needed, it reads the filesystem
    least() {
        if [ "$fs_type" = swap ]; then min=1048576; return 0; fi
        case "$fs_type" in
            ext2|ext3|ext4|ntfs) ;;
            vfat|exfat|xfs)
                # not made smaller: made new, and its files copied (remake_files.sh)
                remake_minimum "$source" "$fs_type" || { MEASURE_WHY="$REMAKE_WHY."; return 1; }
                min=$REMAKE_MIN; return 0 ;;
            *) MEASURE_WHY="$(why_not_smaller "$source" "$fs_type")."; return 1 ;;
        esac
        if ! min=$(fit_minimum "$source" "$fs_type"); then
            MEASURE_WHY="$source ($fs_type) cannot be made smaller: ${min:-it cannot be measured}."; return 1
        fi
        if ! command -v dmsetup >/dev/null 2>&1; then
            MEASURE_WHY="dmsetup (package dmsetup) is not installed: it is needed to make a filesystem smaller on the copy."; return 1
        fi
    }
    case "${BATCH_SIZE:-}" in
        ""|max) need=$source_sectors ;;
        *[!0-9]*) MEASURE_WHY="'$BATCH_SIZE' is not a size (--size wants a number of bytes, or \"max\")."; return 1 ;;
        *) want=$(( (BATCH_SIZE + sector - 1) / sector )); need=$want ;;
    esac
    if ! PLACE_QUIET=1 free_place "$target" "$(blkid -p -o value -s PTTYPE "$source_disk" 2>/dev/null || true)" "$need" \
            "$(p2v_as_shown "$source_bytes"), the size of $source"; then
        MEASURE_WHY=$PLACE_WHY
        # "max" with no place told: the first free space the partition fits in when made smaller
        [ "${BATCH_SIZE:-}" = max ] && [ -z "${BATCH_AT:-}" ] && [[ "$PLACE_WHY" == *"has no free space of"* ]] || return 1
        least || { MEASURE_WHY="$PLACE_WHY $MEASURE_WHY"; return 1; }
        PLACE_QUIET=1 free_place "$target" "$(blkid -p -o value -s PTTYPE "$source_disk" 2>/dev/null || true)" "$((min / sector))" "$(p2v_as_shown "$min"), the least $source can be made" \
            || { MEASURE_WHY=$PLACE_WHY; return 1; }
    fi
    if [ "${BATCH_SIZE:-}" = max ]; then want=$PLACE_ROOM; fi
    [ -n "$want" ] || want=$source_sectors
    if [ "$want" -gt "$PLACE_ROOM" ]; then
        MEASURE_WHY="The free space on $target is $(p2v_as_shown $((PLACE_ROOM * sector))): $(p2v_as_shown $((want * sector))) do not fit."; return 1
    fi
    if [ "$want" -ge "$source_sectors" ]; then
        MEASURE_SECTORS=$want MEASURE_HOW=same
        if [ "$want" -gt "$source_sectors" ]; then MEASURE_HOW=grown; fi
        return 0
    fi
    least || return 1
    used=$(list_used "$source" "$fs_type" 2>/dev/null || true)
    if remake_kind "$fs_type"; then used=$REMAKE_USED; fi
    if [ $((want * sector)) -lt "$min" ]; then
        MEASURE_WHY="$source cannot be made as small as $(p2v_as_shown $((want * sector))): it needs $(p2v_as_shown "$min") at least"
        if [[ "$used" =~ ^[0-9]+$ ]] && [ "$fs_type" != swap ]; then MEASURE_WHY+=" ($(p2v_as_shown "$used") are in use, and its filesystem needs room to work in)"; fi
        MEASURE_WHY+="."; MEASURE_MIN=$min MEASURE_USED=$used; return 1
    fi
    MEASURE_SECTORS=$want MEASURE_HOW=shrunk MEASURE_MIN=$min MEASURE_USED=$used
    if remake_kind "$fs_type"; then MEASURE_HOW=remade; fi
}

# plan_partition: what "--batch partition" would do with --source PARTITION --target DISK [--at BYTE],
# on one line. "plan as-it-is START ROOM": it fits as it is. "plan shrink START ROOM LEAST USED": it
# fits made smaller, between LEAST and ROOM bytes; "plan remake", with the same numbers, when that
# is done by copying its files to a new filesystem. "plan no REASON", or "plan no REASON LEAST USED"
# when it could be made smaller, but not as small as that space. Nothing is written.
plan_partition() {
    local source="$BATCH_SOURCE" target="$BATCH_TARGET" sector
    if [ ! -b "$target" ] || [ -e "/sys/class/block/${target##*/}/partition" ]; then
        printf 'plan\tno\t%s\n' "A partition and a disk are needed: --source and --target."; return 1
    fi
    if is_extended_partition "$source"; then printf 'plan\tno\t%s\n' "$source is an extended partition, with nothing of its own to copy."; return 0; fi
    sector=$(blockdev --getss "$target")
    BATCH_SIZE=max
    if ! paste_measure "$source" "$target"; then
        # with the numbers after the reason, when it is only that the space is too small
        printf 'plan\tno\t%s%s\n' "$(tr -s '\n' ' ' <<< "$MEASURE_WHY" | sed 's/ *$//')" "${MEASURE_MIN:+$(printf '\t%s\t%s' "$MEASURE_MIN" "${MEASURE_USED:-0}")}"
        return 0
    fi
    if [ "$MEASURE_HOW" = remade ]; then
        printf 'plan\tremake\t%s\t%s\t%s\t%s\n' $((PLACE_START * sector)) $((MEASURE_SECTORS * sector)) "$MEASURE_MIN" "${MEASURE_USED:-0}"
    elif [ "$MEASURE_HOW" = shrunk ]; then
        printf 'plan\tshrink\t%s\t%s\t%s\t%s\n' $((PLACE_START * sector)) $((MEASURE_SECTORS * sector)) "$MEASURE_MIN" "${MEASURE_USED:-0}"
    else
        printf 'plan\tas-it-is\t%s\t%s\n' $((PLACE_START * sector)) $((PLACE_ROOM * sector))
    fi
}

paste_partition() {
    local source="$BATCH_SOURCE" target source_disk
    local sector source_bytes source_sectors want_sectors table new_table="" fs_type fs_uuid kind tool
    local start="" room="" number name attrs uuid identity part note="" same_id=false how
    REMAKE_NOTE=""

    if [ ! -b "$source" ] || [ ! -e "/sys/class/block/${source##*/}/partition" ]; then
        paste_error "${source:-(nothing)} is not a partition."; return 1
    fi
    target=$(batch_disk "$BATCH_TARGET") || return 1
    source_disk=/dev/$(lsblk -dno PKNAME "$source" 2>/dev/null)
    if is_extended_partition "$source"; then
        paste_error "$source is an extended partition: a box for the logical ones, with nothing of its own to copy."; return 1
    fi
    check_device_safety "$target" || return 1
    refuse_other_sectors "$source_disk" "$target" || return 1
    if [ "$BATCH_KEEP_IDS" = true ] && { [ "$source_disk" = "$target" ] || same_storage "$source_disk" "$target"; }; then
        paste_error "A copy on the same disk cannot keep the identifiers of the original: the two would be taken one for the other."; return 1
    fi
    identity=$(device_identity "$target")

    sector=$(blockdev --getss "$target")
    source_bytes=$(blockdev --getsize64 "$source")
    source_sectors=$(( (source_bytes + sector - 1) / sector ))
    fs_type=$(blkid -p -o value -s TYPE "$source" 2>/dev/null || true)
    fs_uuid=$(blkid -p -o value -s UUID "$source" 2>/dev/null || true)

    kind_of() { paste_kind "$source" "$fs_type" "$1"; }
    paste_measure "$source" "$target" || { paste_error "$MEASURE_WHY"; return 1; }
    want_sectors=$MEASURE_SECTORS how=$MEASURE_HOW
    table=$PLACE_TABLE new_table=$PLACE_NEW_TABLE number=$PLACE_NUMBER start=$PLACE_START room=$PLACE_ROOM
    kind=$(kind_of "$table")
    if [ -z "$kind" ]; then
        paste_error "The kind of $source has no equal in the partition table of $target ($table): not pasted."; return 1
    fi

    # an identifier of its own: with what, or why not
    if [ "$how" = remade ]; then
        # the new filesystem is born with the identifier that was asked
        [ "$BATCH_KEEP_IDS" != true ] || note="\n\nThe copy keeps the identifiers of the original: do not leave the two attached to the same system."
    elif [ "$BATCH_KEEP_IDS" != true ]; then
        tool=$(paste_id_tool "$fs_type")
        if [ -n "$tool" ]; then
            if ! command -v "$tool" >/dev/null 2>&1; then
                paste_error "$tool is needed to give the copy of a $fs_type filesystem an identifier of its own, and it is not installed."; return 1
            fi
        elif [ -n "$fs_type" ] && [ "$fs_type" != swap ]; then
            same_id=true
            note="\n\nA $fs_type cannot be given an identifier of its own: the copy will have the one of the original. Do not use the two on the same system."
        fi
    else
        note="\n\nThe copy keeps the identifiers of the original: do not leave the two attached to the same system."
    fi
    [ -z "$new_table" ] || note="\n\n$target has no partition table: a new one ($new_table) is written on it.$note"
    if [ "$how" = remade ]; then
        note="$note\n\nThe copy is made SMALLER than $source: $(p2v_as_shown $((want_sectors * sector))) for $(p2v_as_shown "$source_bytes"). A $fs_type cannot be made smaller: a NEW filesystem is made in the new partition, with the label of the original, and its files ($(p2v_as_shown "${MEASURE_USED:-0}") in use) are copied into it one by one, then compared with the originals. $(remake_lost "$fs_type") $source is only read."
    fi
    if [ "$how" = shrunk ]; then
        note="$note\n\nThe copy is made SMALLER than $source: $(p2v_as_shown $((want_sectors * sector))) for $(p2v_as_shown "$source_bytes")."
        if [ "$fs_type" = swap ]; then note="$note A swap area holds nothing to keep: a new one is made."
        else note="$note Its filesystem has $(p2v_as_shown "${MEASURE_USED:-0}") in use, and is made smaller on the copy. $source is only read."; fi
        if [ "$fs_type" = ntfs ]; then note="$note\nWindows checks a volume that was made smaller at its first start."; fi
    fi
    if [ "$how" = grown ]; then
        case "$fs_type" in
            ext2|ext3|ext4|ntfs|swap) ;;
            *) note="$note\n\nThe partition will be larger, what is in it keeps the size it has: it can be grown later, from the system that uses it." ;;
        esac
    fi

    dialog --title "Paste a partition" --yesno "Copy $source (${fs_type:-no filesystem}, $(p2v_as_shown "$source_bytes")) into the free space of $target?\n\nA new partition, number $number, of $(p2v_as_shown $((want_sectors * sector))) is made from byte $((start * sector)). The other partitions of $target are not touched.$note\n\nContinue?" 20 76 || return 1

    ensure_device_released "$target" || return 1
    ensure_source_quiet "$source" || return 1
    still_the_device "$target" "$identity" || return 1
    if [ "$DRY_RUN" = true ]; then
        log "🧪 DRY RUN - Would make partition $number on $target (start=$start, size=$want_sectors, type=$kind) and copy $source into it"
        dialog --title "Success" --msgbox "DRY RUN: nothing was written." 8 50
        return 0
    fi

    log "Pasting $source on $target: partition $number, start=$start, size=$want_sectors sectors, type=$kind"
    make_partition "$target" "$table" "$new_table" "$number" "$start" "$want_sectors" "$kind" || return 1
    if [ "$table" = gpt ] && [[ "$(lsblk -dno PARTTYPE "$source" | tr -d ' ')" != 0x* ]]; then
        name=$(lsblk -dno PARTLABEL "$source" 2>/dev/null || true)
        attrs=$(LC_ALL=C sfdisk --part-attrs "$source_disk" "$(partition_number "$source")" 2>/dev/null || true)
        [ -z "$name" ] || sfdisk -q --part-label "$target" "$number" "$name" >> "$LOGFILE" 2>&1
        [ -z "$attrs" ] || sfdisk -q --part-attrs "$target" "$number" "$attrs" >> "$LOGFILE" 2>&1
        if [ "$BATCH_KEEP_IDS" = true ]; then
            uuid=$(lsblk -dno PARTUUID "$source" 2>/dev/null || true)
            [ -z "$uuid" ] || sfdisk -q --part-uuid "$target" "$number" "$uuid" >> "$LOGFILE" 2>&1
        fi
    fi
    partprobe "$target" 2>/dev/null || true; udevadm settle 2>/dev/null || true
    part=$(partition_path "$target" "$number")
    # the very place and the very size that were asked: anything else is not written in
    if [ ! -b "$part" ] || [ "$(blockdev --getsize64 "$part")" != $((want_sectors * sector)) ] \
        || [ $(( $(cat "/sys/class/block/${part##*/}/start") * 512 )) != $((start * sector)) ]; then
        paste_error "The new partition $part did not come out as it was asked."; return 1
    fi

    if [ "$fs_type" = swap ] && { [ "$BATCH_KEEP_IDS" != true ] || [ "$how" = shrunk ]; }; then
        create_swap_partition "$source" "$part" "$BATCH_KEEP_IDS" || return 1
    else
        if [ "$how" = remade ]; then
            remake_copy "$source" "$part" "$fs_type" "$BATCH_KEEP_IDS" || return 1
            if [ "$BATCH_KEEP_IDS" != true ] && [ -n "$fs_uuid" ] && [ "$(blkid -p -o value -s UUID "$part" 2>/dev/null)" = "$fs_uuid" ]; then
                paste_error "The new filesystem came out with the identifier of the original."; return 1
            fi
        elif [ "$how" = shrunk ]; then fit_copy_shrunk "$source" "$part" "$fs_type" || return 1
        else copy_filesystem "$source" "$part" "$fs_type" "$fs_uuid" || return 1; fi
        if [ "$BATCH_KEEP_IDS" != true ] && [ "$same_id" = false ] && [ -n "$fs_type" ] && [ "$how" != remade ]; then
            log "Giving $part an identifier of its own"
            if ! new_filesystem_id "$part" "$fs_type" || [ "$(blkid -p -o value -s UUID "$part" 2>/dev/null)" = "$fs_uuid" ]; then
                paste_error "The copy could not be given an identifier of its own (the log has the details)."; return 1
            fi
        fi
        # an NTFS has written in it where its partition begins: here it is another place
        if [ "$fs_type" = ntfs ]; then ntfs_tell_start "$part" || return 1; fi
    fi
    sync "$part" 2>/dev/null || sync
    PASTE_NUMBER="" PASTE_TABLE=""
    udevadm settle 2>/dev/null || true
    log "✓ $source pasted on $part"
    dialog --title "Success" --msgbox "PARTITION PASTED!\n\nSource: $source\nCopy: $part (${fs_type:-no filesystem}, $(p2v_as_shown "$(blockdev --getsize64 "$part")"))\nIdentifier: $(blkid -p -o value -s UUID "$part" 2>/dev/null || echo none)${REMAKE_NOTE:+\n\n$REMAKE_NOTE}" 12 74
}
