# shellcheck shell=bash disable=SC2034
# A disk copied on a smaller one, when its partitions do not end before the end of the new disk:
# the partitions with data that can be made smaller (ext2/3/4 and NTFS, closed well) give up free
# space, each in proportion to the free space it has, never below what it holds plus a margin.
# The others keep their size: EFI, MSR, recovery, swap, a small /boot, and every filesystem this
# tool does not shrink. The order, the numbers, the kinds, the names and the identifiers stay.
#
# The source is only read. A filesystem is not shrunk where it is: its first part is copied to the
# new partition, and the tool of the filesystem then works on a device made of that new partition
# followed by the rest of the old one, seen through a snapshot: what it moves is read from the
# source and written to the target, and the little it writes after the new end goes to a file.

FIT_PLAN=()     # "NUMBER START SECTORS SECTORS-ON-THE-SOURCE kept|shrunk TYPE", in the order of the disk
FIT_WHY=""      # why there is no plan
FIT_NAMES=()    # the devices of the mapper that are up
FIT_LOOP="" FIT_DIR=""
FIT_MOUNTS=()    # what is mounted in FIT_DIR (remake_files.sh)

# Lets go of what a shrinking copy set up: on its end, and on every other way out (p2v_release)
fit_release() {
    local n try
    # what is mounted in the folder of the work goes first: the folder is removed, never what is in them
    for ((n = ${#FIT_MOUNTS[@]} - 1; n >= 0; n--)); do
        for ((try = 0; try < 75; try++)); do
            mountpoint -q "${FIT_MOUNTS[n]}" 2>/dev/null || break
            umount "${FIT_MOUNTS[n]}" 2>/dev/null || sleep 0.2
        done
        if mountpoint -q "${FIT_MOUNTS[n]}" 2>/dev/null; then
            log "⚠ ${FIT_MOUNTS[n]} could not be unmounted (umount ${FIT_MOUNTS[n]}): it is left as it is"
            return 1
        fi
    done
    FIT_MOUNTS=()
    if [ ${#FIT_NAMES[@]} -gt 0 ]; then udevadm settle 2>/dev/null || true; fi
    # after a stop, the program that was at work on them may not have gone yet
    for ((n = ${#FIT_NAMES[@]} - 1; n >= 0; n--)); do
        for ((try = 0; try < 75; try++)); do
            dmsetup remove "${FIT_NAMES[n]}" >/dev/null 2>&1 && break
            dmsetup info "${FIT_NAMES[n]}" >/dev/null 2>&1 || break
            sleep 0.2
        done
        if dmsetup info "${FIT_NAMES[n]}" >/dev/null 2>&1; then
            # still held by something: what is under it cannot go either. It is said, and the
            # file it stands on is left where it can be found.
            log "⚠ ${FIT_NAMES[n]} could not be let go (dmsetup remove ${FIT_NAMES[n]}); its file is in $FIT_DIR"
            return 1
        fi
    done
    if [ -n "$FIT_LOOP" ]; then losetup -d "$FIT_LOOP" 2>/dev/null || true; fi
    if [ -n "$FIT_DIR" ]; then
        # a loop that was being made when the stop came, and never told its name
        if [ -e "$FIT_DIR/after" ]; then
            for n in $(losetup -j "$FIT_DIR/after" 2>/dev/null | cut -d: -f1); do losetup -d "$n" 2>/dev/null || true; done
        fi
        rm -rf --one-file-system "$FIT_DIR"
    fi
    FIT_NAMES=() FIT_LOOP="" FIT_DIR="" REMAKE_ORIGIN=""
}

# fit_minimum PARTITION TYPE: the bytes its filesystem can be made as small as here, with room to
# work in (a tenth more, 256 MiB at least). Fails for what is not shrunk, and then says why when
# it is a filesystem that could have been (nothing for the kinds that never are). Nothing is written.
fit_minimum() {
    local part="$1" est="" block info margin said
    case "$2" in
        ext2|ext3|ext4)
            command -v resize2fs >/dev/null 2>&1 || { echo "resize2fs (package e2fsprogs) is not installed"; return 1; }
            if said=$(ext_whole_copy_reason "$part"); then echo "$said: check it first (e2fsck -f $part)"; return 1; fi
            info=$(LC_ALL=C dumpe2fs -h "$part" 2>/dev/null) || { echo "its superblock cannot be read"; return 1; }
            # the check that comes before the shrinking would open that journal where it is, on
            # the disk that is copied, and write in it
            if grep -Eq '^(Journal device|Journal UUID):' <<< "$info" && ! grep -Eq '^Journal UUID: *<none>' <<< "$info"; then
                echo "its journal is on another partition"; return 1
            fi
            block=$(sed -n 's/^Block size: *//p' <<< "$info")
            est=$(LC_ALL=C resize2fs -P "$part" 2>/dev/null | sed -n 's/^Estimated minimum size of the filesystem: *//p') || true
            # it wants a check done after the last mount, to say even this: asked again, it only reads
            [[ "$est" =~ ^[0-9]+$ ]] || est=$(LC_ALL=C resize2fs -f -P "$part" 2>/dev/null | sed -n 's/^Estimated minimum size of the filesystem: *//p') || true
            [[ "$block" =~ ^[0-9]+$ && "$est" =~ ^[0-9]+$ ]] || { echo "resize2fs does not say how small it can be made"; return 1; }
            est=$((est * block))
            # resize2fs says its guess can be wrong: never below the blocks that are in use
            said=$(awk -F': *' '/^Block count:/ { b = $2 } /^Free blocks:/ { f = $2 } END { if (b != "" && f != "") printf "%.0f", b - f }' <<< "$info")
            if [[ "$said" =~ ^[0-9]+$ ]] && [ $((said * block)) -gt "$est" ]; then est=$((said * block)); fi ;;
        ntfs)
            command -v ntfsresize >/dev/null 2>&1 || { echo "ntfsresize (package ntfs-3g) is not installed"; return 1; }
            # A volume Windows left open is not shrunk: what is on the disk is not all of it, the
            # rest is in the file Windows wakes up from. That is so after "hibernate", and after
            # every "shut down" when fast startup is on, which it is unless somebody turned it off.
            # What cannot be read is not taken for a Windows that was shut down.
            command -v ntfsls >/dev/null 2>&1 && command -v ntfscat >/dev/null 2>&1 \
                || { echo "ntfsls and ntfscat (package ntfs-3g) are not installed, to see whether Windows was shut down"; return 1; }
            if ! said=$(LC_ALL=C ntfsls -a "$part" 2>&1); then
                # it says why it does not open the volume: that is the reason, not that it cannot be read
                if grep -Eqi 'scheduled for check|unclean|safely closed|dirty|chkdsk' <<< "$said"; then
                    echo "it was not closed well, or waits for a check: start Windows, let it check the disk (chkdsk /f), shut it down for real (shutdown /s /t 0), then try again"
                elif grep -qi 'hibernat' <<< "$said"; then
                    echo "Windows did not shut it down: it is hibernated, or was shut down with fast startup on. Start Windows and shut it down for real (shutdown /s /t 0, or Restart then power off), or turn fast startup off, then try again"
                else echo "its files cannot be read, to see whether Windows was shut down"; fi
                return 1
            fi
            if grep -qix 'hiberfil\.sys' <<< "$said"; then
                # hibernated: the file begins with "hibr", or is shorter than a page (so does Linux read it)
                # its first page only: the file is as large as the memory, and ntfscat is cut short
                # (that is no failure of it; one that reads nothing is)
                info=$({ ntfscat "$part" hiberfil.sys 2>/dev/null || true; } | head -c 4096 | od -An -v -tx1 | tr -d ' \n') || info=""
                [ -n "$info" ] || { echo "the file Windows wakes up from cannot be read"; return 1; }
                if [ ${#info} -lt 8192 ] || [[ "${info:0:8}" =~ ^(68|48)(69|49)(62|42)(72|52)$ ]]; then said=hibr; fi
            fi
            if [ "$said" = hibr ]; then
                echo "Windows did not shut it down: it is hibernated, or was shut down with fast startup on. Start Windows and shut it down for real (shutdown /s /t 0, or Restart then power off), or turn fast startup off, then try again"
                return 1
            fi
            # without --force: so is one that was not closed well, or waits for a check
            said=$(LC_ALL=C ntfsresize --info --no-progress-bar "$part" 2>&1) || true
            est=$(sed -n 's/^You might resize at \([0-9]*\) bytes.*/\1/p' <<< "$said")
            if ! [[ "$est" =~ ^[0-9]+$ ]]; then
                if grep -Eqi 'hibernat|unclean|safely closed|scheduled for|dirty|chkdsk' <<< "$said"; then
                    echo "it was not closed well, or waits for a check: start Windows, let it check the disk (chkdsk /f), shut it down for real (shutdown /s /t 0), then try again"
                elif grep -qi 'full' <<< "$said"; then echo "it is full"
                else echo "ntfsresize cannot say how small it can be made"; fi
                return 1
            fi ;;
        *) return 1 ;;
    esac
    margin=$((est / 10)); [ "$margin" -ge 268435456 ] || margin=268435456
    echo $(( (est + margin + 1048575) / 1048576 * 1048576 ))
}

# fit_entry NUMBER: "START SECTORS SECTORS-ON-THE-SOURCE KIND TYPE" of that partition in the plan
fit_entry() {
    local e
    for e in "${FIT_PLAN[@]}"; do
        if [ "${e%% *}" = "$1" ]; then echo "${e#* }"; return 0; fi
    done
    return 1
}

# fit_plan SOURCE TARGET: fills FIT_PLAN with the partitions of SOURCE as they can stand on TARGET,
# or says in FIT_WHY why they cannot. Nothing is written, nothing is logged.
fit_plan() {
    local source="$1" target="$2" sector table dump line part number start size type min align end
    local entries=128 first room fixed=0 required=0 slack=0 extra n new cursor at why
    local -a numbers=() starts=() sizes=() mins=() types=() notes=()
    FIT_PLAN=() FIT_WHY=""
    sector=$(blockdev --getss "$source" 2>/dev/null) || sector=512
    table=$(get_partition_table_type "$source")
    dump=$(sfdisk -d "$source" 2>/dev/null) || { FIT_WHY="The partition table of $source cannot be read."; return 1; }
    if [ "$table" != gpt ] && grep -Eiq '^/dev/.*type= *(5|f|85)( *,| *$)' <<< "$dump"; then
        FIT_WHY="$source has an extended partition with logical ones: this tool does not move those. Shrink the last partition first (GParted), or use a disk at least as large."
        return 1
    fi
    align=$((1048576 / sector))
    end=$(( $(blockdev --getsize64 "$target") / sector ))
    if [ "$table" = gpt ]; then
        n=$(sed -n 's/^table-length: *//p' <<< "$dump"); [[ "$n" =~ ^[0-9]+$ ]] && entries=$n
        end=$(( end - (entries * 128 + sector - 1) / sector - 1 ))
    fi
    end=$(( end / align * align ))

    # 6: partitions that only the MBR of a hybrid disk knows would not be in the plan, nor copied
    if [ "$table" = gpt ]; then
        why=""; for n in 450 466 482 498; do why+=$(od -An -tx1 -j "$n" -N 1 "$source" 2>/dev/null | tr -d ' 0'); done
        if [ "$why" != ee ]; then
            FIT_WHY="$source has a GPT and an MBR with partitions of its own (hybrid): this tool does not lay those out again. Use a disk at least as large."
            return 1
        fi
    fi
    # what it works with must be here before anything is written
    if ! command -v dmsetup >/dev/null 2>&1; then FIT_WHY="dmsetup (package dmsetup) is not installed: it is needed to make a filesystem smaller on the copy."; return 1; fi
    # the name of a partition can hold anything, "size=1" too: it is not looked at
    dump=$(sed 's/, *name="[^"]*"//' <<< "$dump")
    while IFS= read -r line; do
        part=${line%% :*}; part=${part%% *}
        start=$(sed -n 's/.*start= *\([0-9]*\).*/\1/p' <<< "$line"); size=$(sed -n 's/.*size= *\([0-9]*\).*/\1/p' <<< "$line")
        [[ "$start" =~ ^[0-9]+$ && "$size" =~ ^[0-9]+$ ]] || { FIT_WHY="The partition table of $source cannot be read."; return 1; }
        type=$(get_filesystem_type "$part")
        min=""
        # what holds the data of somebody, and is large enough to be worth it: not a recovery
        # partition (it is an NTFS), not a /boot
        if [ $((size * sector)) -ge 2147483648 ] && ! grep -Eiq 'type= *(DE94BBA4-06D1-4D40-A16A-BFD50179D6AC|27)( *,| *$)' <<< "$line"; then
            if ! min=$(fit_minimum "$part" "$type"); then
                # a filesystem that is made smaller here, and this one cannot be: the reason is told
                if [ -n "$min" ]; then notes+=("$part (${type}, $(p2v_as_shown $((size * sector)))) cannot be made smaller: $min."); fi
                min=""
            fi
        fi
        if [ -n "$min" ] && [ $((min / sector)) -lt "$size" ]; then
            min=$((min / sector)); required=$((required + min)); slack=$((slack + size - min))
        else
            min=""; fixed=$(( fixed + (size + align - 1) / align * align ))
        fi
        numbers+=("$(partition_number "$part")"); starts+=("$start"); sizes+=("$size"); mins+=("$min"); types+=("${type:--}")
    done < <(grep '^/dev/' <<< "$dump" | sed 's/.*start= *\([0-9]*\).*/\1 &/' | sort -n | cut -d' ' -f2-)
    [ ${#numbers[@]} -gt 0 ] || { FIT_WHY="$source has no partitions."; return 1; }

    first=${starts[0]}
    # every partition begins on a megabyte: one is left to each for that
    room=$(( end - (first + align - 1) / align * align - fixed - ${#numbers[@]} * align ))
    if [ "$room" -lt "$required" ]; then
        FIT_WHY="$target is too small: with every partition as small as it can be made here, $source needs $(p2v_as_shown $(( (end - room + required) * sector ))), and the disk has $(p2v_as_shown "$(blockdev --getsize64 "$target")")."
        if [ ${#notes[@]} -gt 0 ]; then
            # what stands in the way is said first: it is what can be done about it
            why=$(printf '%s\n\n' "${notes[@]}")
            FIT_WHY="$why"$'\n\n'"Without that, $FIT_WHY"
        elif [ "$required" -eq 0 ]; then
            FIT_WHY+=" None of its partitions can be made smaller here (only ext2/3/4 and NTFS, closed well, are)."
        fi
        return 1
    fi
    extra=$((room - required)); cursor=$first
    for n in "${!numbers[@]}"; do
        new=${sizes[n]}
        if [ -n "${mins[n]}" ]; then
            # in megabytes: in sectors the product does not fit in 64 bits on disks of terabytes
            new=$(( (mins[n] + (extra / align) * ((sizes[n] - mins[n]) / align) / (slack / align > 0 ? slack / align : 1) * align) / align * align ))
            [ "$new" -lt "${sizes[n]}" ] || new=${sizes[n]}
            [ "$new" -ge "${mins[n]}" ] || new=$(( (mins[n] + align - 1) / align * align ))
        fi
        if [ "$new" -le 0 ]; then FIT_PLAN=(); FIT_WHY="The partitions of $source cannot be laid out on $target."; return 1; fi
        at=$cursor; [ "$n" -eq 0 ] || at=$(( (cursor + align - 1) / align * align ))
        if [ "$new" -lt "${sizes[n]}" ]; then
            FIT_PLAN+=("${numbers[n]} $at $new ${sizes[n]} shrunk ${types[n]}")
        else
            FIT_PLAN+=("${numbers[n]} $at $new ${sizes[n]} kept ${types[n]}")
        fi
        if [ "$at" != "${starts[n]}" ] && grep -Eiq "^${source}p?${numbers[n]} .*type= *21686148-6449-6E6F-744E-656564454649" <<< "$dump"; then
            FIT_PLAN=(); FIT_WHY="$source starts from a BIOS boot partition (number ${numbers[n]}) that would have to move, and the code that starts the disk looks for it where it is. Use a disk at least as large, or install the boot loader again after a copy made another way."
            return 1
        fi
        cursor=$((at + new))
    done
    if [ "$cursor" -gt "$end" ]; then
        FIT_PLAN=(); FIT_WHY="The partitions of $source cannot be laid out on $target."; return 1
    fi
    return 0
}

# plan_disks: for a program that draws it. What a copy of --source on --target, partition by
# partition, would do, in lines with fields divided by a tab:
#   plan as-it-is          the partitions go where they are
#   plan fit               they are laid out again; then one line for each
#   part NUMBER START-BYTE BYTES BYTES-ON-THE-SOURCE kept|shrunk
#   plan no REASON         it cannot be done
plan_disks() {
    local source="$BATCH_SOURCE" target="$BATCH_TARGET" sector e number start size was kind
    if [ ! -b "$source" ] || [ ! -b "$target" ] || [ "$source" = "$target" ]; then
        printf 'plan\tno\t%s\n' "Two disks are needed: --source and --target."; return 1
    fi
    sector=$(blockdev --getss "$source" 2>/dev/null) || sector=512
    if [ "$sector" != "$(blockdev --getss "$target" 2>/dev/null)" ]; then
        printf 'plan\tno\t%s\n' "$source and $target have sectors of different size."; return 0
    fi
    if sectors_needed_on_target "$source" "$(blockdev --getsize64 "$target")" >/dev/null; then
        printf 'plan\tas-it-is\n'; return 0
    fi
    # one line for an answer: the reason has paragraphs when it is shown in a box
    if ! fit_plan "$source" "$target"; then printf 'plan\tno\t%s\n' "$(tr -s '\n' ' ' <<< "$FIT_WHY" | sed 's/ *$//')"; return 0; fi
    printf 'plan\tfit\n'
    for e in "${FIT_PLAN[@]}"; do
        read -r number start size was kind _ <<< "$e"
        printf 'part\t%s\t%s\t%s\t%s\t%s\n' "$number" $((start * sector)) $((size * sector)) $((was * sector)) "$kind"
    done
}

# fit_write_table SOURCE TARGET: the table of SOURCE on TARGET with the starts and the sizes of
# FIT_PLAN. Kinds, names, flags, the identifier of the disk and those of the partitions are the
# ones of the source.
fit_write_table() {
    local source="$1" target="$2" table dump line number entry start size head="" parts="" sector part count
    table=$(get_partition_table_type "$source")
    sector=$(blockdev --getss "$source" 2>/dev/null) || sector=512
    dump=$(sfdisk -d "$source") || return 1
    while IFS= read -r line; do
        case "$line" in
            label:*|label-id:*|unit:*|first-lba:*|table-length:*) head+="$line"$'\n' ;;
            /dev/*)
                number=$(partition_number "${line%% :*}")
                entry=$(fit_entry "$number") || { log "Error: partition $number of $source is not in the plan"; return 1; }
                read -r start size _ <<< "$entry"
                line=$(sed -E "s/start= *[0-9]+/start=$start/; s/size= *[0-9]+/size=$size/" <<< "${line#* : }")
                parts+="$(partition_path "$target" "$number") : $line"$'\n' ;;
        esac
    done <<< "$dump"
    log "Writing on $target the $table table of $source, laid out for a smaller disk"
    printf '%s\n%s' "$head" "$parts" >> "$LOGFILE"
    if [ "$DRY_RUN" = true ]; then log "🧪 DRY RUN - Would write that table with sfdisk"; return 0; fi
    wipefs -af "$target" >> "$LOGFILE" 2>&1 || return 1
    if [ "$table" = gpt ] && command -v sgdisk >/dev/null 2>&1; then sgdisk --zap-all "$target" >> "$LOGFILE" 2>&1 || true; fi
    if ! printf '%s\n%s' "$head" "$parts" | sfdisk -q --wipe always --wipe-partitions always "$target" >> "$LOGFILE" 2>&1; then
        log "Error: sfdisk did not write the table on $target"; return 1
    fi
    # the boot code of a BIOS: in the first sector, before the table, of a GPT too (GRUB puts
    # there what starts the rest, which is in a partition); on an MBR also what is before the
    # first partition, and that is where the table of a GPT is
    if [ "$table" = gpt ]; then copy_range "$source" "$target" 0 440 || return 1
    else copy_mbr_boot_code "$source" "$target" || return 1; fi
    partprobe "$target" 2>/dev/null || true; udevadm settle 2>/dev/null || sleep 3

    for entry in "${FIT_PLAN[@]}"; do
        read -r number start size _ <<< "$entry"
        part=$(partition_path "$target" "$number"); count=0
        while [[ ! -b "$part" && $count -lt 10 ]]; do sleep 1; count=$((count + 1)); partprobe "$target" 2>/dev/null || true; done
        if [[ ! -b "$part" ]]; then log "Error: $part did not appear after the table was written"; return 1; fi
        if [ "$(blockdev --getsize64 "$part")" != $((size * sector)) ] || [ "$(cat "/sys/class/block/${part##*/}/start")" != $((start * sector / 512)) ]; then
            log "Error: $part is not where, or as large as, it was planned"; return 1
        fi
        log "Partition $part is there: $(p2v_as_shown $((size * sector)))"
    done
}

# fit_used_ranges SOURCE TYPE BYTES USED: "OFFSET LENGTH" of what is in use in the first BYTES of
# the filesystem, in pieces of 256 MiB at most, what is nearer than a megabyte together. Asked to
# partclone, which reads the map of the filesystem; if it does not answer, or tells less than the
# filesystem says it uses, all of it.
fit_used_ranges() {
    local source="$1" bytes="$3" used="$4" tool=partclone.extfs map="$FIT_DIR/map" ranges="" told slack=0
    [ "$2" = ntfs ] && tool=partclone.ntfs
    rm -f "$map"
    if command -v "$tool" >/dev/null 2>&1 && "$tool" -D -s "$source" -o "$map" -L "$FIT_DIR/map.log" >/dev/null 2>&1; then
        told=$(grep '+' "$map" | while read -r o l _; do echo "$((l))"; done | awk '{ s += $1 } END { printf "%.0f\n", s }') || told=0
        # ntfsresize tells what is in use in millions of bytes, rounded: that much less is the same
        [ "$2" != ntfs ] || slack=1000000
        if [[ "$used" =~ ^[0-9]+$ ]] && [ $(( ${told:-0} + slack )) -ge "$used" ]; then
            ranges=$(grep '+' "$map" | while read -r o l _; do echo "$((o)) $((l))"; done | awk -v T="$bytes" '
                function out(b, e) { while (e - b > 268435456) { printf "%.0f 268435456\n", b; b += 268435456 } printf "%.0f %.0f\n", b, e - b }
                $1 >= T { next }
                { e = $1 + $2; if (e > T) e = T
                  if (n && $1 - E < 1048576) { if (e > E) E = e } else { if (n) out(B, E); B = $1; E = e; n = 1 } }
                END { if (n) out(B, E) }') || ranges=""
        else
            log "    The map of partclone tells ${told:-0} bytes in use, the filesystem $used: not trusted"
        fi
    fi
    if [ -z "$ranges" ]; then
        log "    No map of what is in use: the whole first part is copied"
        ranges=$(awk -v T="$bytes" 'BEGIN { for (b = 0; b < T; b += 268435456) printf "%.0f %.0f\n", b, (T - b > 268435456 ? 268435456 : T - b) }')
    fi
    echo "$ranges"
}

# fit_copy_shrunk SOURCE TARGET TYPE: the filesystem of SOURCE into TARGET, a smaller partition
# that fit_plan found large enough. The identifier of the filesystem stays. SOURCE is not written.
fit_copy_shrunk() {
    local source="$1" target="$2" type="$3" source_bytes new_bytes head tail id origin big ranges total done_bytes=0 o l percent last=-1 status=0 used
    source_bytes=$(blockdev --getsize64 "$source"); new_bytes=$(blockdev --getsize64 "$target")
    log "  $source ($type, $(p2v_as_shown "$source_bytes")) is made to fit in $target ($(p2v_as_shown "$new_bytes"))"
    if [ "$DRY_RUN" = true ]; then
        log "  🧪 DRY RUN - Would copy what is in use in the first $new_bytes bytes, then shrink the filesystem on the copy"
        return 0
    fi
    command -v dmsetup >/dev/null 2>&1 || { log "Error: dmsetup (package dmsetup) is needed to make a filesystem smaller"; return 1; }
    used=$(list_used "$source" "$type")
    id="manzolo_fit_$$_$(partition_number "$target")"; origin="/dev/mapper/${id}_o"; big="/dev/mapper/${id}_b"
    head=$((new_bytes / 512)); tail=$((source_bytes / 512 - head))
    FIT_DIR=$(mktemp -d "${TMPDIR:-/tmp}/manzolo_clone_fit_XXXXXX") || return 1
    # what the tool of the filesystem writes after the new end: little (the test of this tool
    # measures it); if it were more than this, the snapshot breaks and the copy is refused
    if [ "$(df -B1 --output=avail "$FIT_DIR" 2>/dev/null | tail -n 1 | tr -d ' ')" -lt 67108864 ] 2>/dev/null; then
        log "    ❌ ${TMPDIR:-/tmp} has less than 64 MiB free: there is no room to work in"; return 1
    fi
    truncate -s 1G "$FIT_DIR/after" || return 1
    FIT_LOOP=$(losetup --find --show "$FIT_DIR/after") || { FIT_LOOP=""; return 1; }
    # the source as a device that cannot be written, whatever is put on top of it
    # Each name is written down BEFORE its device is made: a stop that comes while dmsetup is at
    # work leaves a device that nobody would know of, and those under it could not be let go.
    FIT_NAMES+=("${id}_o")
    dmsetup create --readonly "${id}_o" --table "0 $((source_bytes / 512)) linear $source 0" >> "$LOGFILE" 2>&1 || return 1
    FIT_NAMES+=("${id}_s")
    dmsetup create "${id}_s" --table "0 $((source_bytes / 512)) snapshot $origin $FIT_LOOP N 8" >> "$LOGFILE" 2>&1 || return 1
    FIT_NAMES+=("${id}_b")
    printf '0 %s linear %s 0\n%s %s linear /dev/mapper/%s_s %s\n' "$head" "$target" "$head" "$tail" "$id" "$head" \
        | dmsetup create "${id}_b" >> "$LOGFILE" 2>&1 || return 1

    ranges=$(fit_used_ranges "$origin" "$type" "$new_bytes" "$used")
    total=$(awk '{ s += $2 } END { printf "%.0f\n", s }' <<< "$ranges")
    log "    Copying $(p2v_as_shown "$total") of the first $(p2v_as_shown "$new_bytes")"
    while read -r o l; do
        [ -n "$l" ] || continue
        if ! dd if="$origin" of="$big" bs=4M skip="$o" seek="$o" count="$l" iflag=skip_bytes,count_bytes,fullblock \
                oflag=seek_bytes conv=notrunc,fsync status=none 2>> "$LOGFILE"; then
            log "    ❌ The copy of $source failed (from byte $o, $l bytes)"; return 1
        fi
        done_bytes=$((done_bytes + l)); percent=$((done_bytes * 100 / total))
        if [ "$percent" != "$last" ]; then echo "    $percent%"; last=$percent; fi
    done <<< "$ranges"
    sync; blockdev --flushbufs "$big" 2>/dev/null || true
    # read back from the disk, before anything is moved: the resizing would hide a bad copy
    log "    Reading back and comparing"
    blockdev --flushbufs "$target" 2>/dev/null || true
    while read -r o l; do
        [ -n "$l" ] || continue
        if ! cmp -s -i "$o:$o" -n "$l" "$origin" "$target" 2>> "$LOGFILE"; then
            log "    ❌ What was read back from $target is not what was written (from byte $o, $l bytes)"; return 1
        fi
    done <<< "$ranges"

    log "    Making the filesystem smaller: what is after the new end is moved before it"
    case "$type" in
        ext2|ext3|ext4)
            e2fsck -fp "$big" >> "$LOGFILE" 2>&1 || status=$?
            if [ "$status" -gt 1 ]; then log "    ❌ The filesystem to shrink is not sound (e2fsck, see the log)"; return 1; fi
            if ! resize2fs "$big" "$((new_bytes / 1024))K" >> "$LOGFILE" 2>&1; then
                log "    ❌ resize2fs could not make it smaller (see the log)"; return 1
            fi ;;
        ntfs)
            # first as a trial that writes nothing, as its manual asks
            if ! ntfsresize --no-action --force --size "$new_bytes" "$big" >> "$LOGFILE" 2>&1 <<< y \
                || ! ntfsresize --force --size "$new_bytes" "$big" >> "$LOGFILE" 2>&1 <<< y; then
                log "    ❌ ntfsresize could not make it smaller (see the log)"; return 1
            fi ;;
        *) log "    ❌ A $type filesystem is not made smaller here"; return 1 ;;
    esac
    sync; blockdev --flushbufs "$big" 2>/dev/null || true
    # "1234/2097152 16": anything else (no answer too) is a snapshot that cannot be trusted
    if ! dmsetup status "${id}_s" 2>/dev/null | grep -Eq 'snapshot [0-9]+/[0-9]+ [0-9]+ *$'; then
        log "    ❌ More was written after the new end of the filesystem than there was room for: the copy is not good"; return 1
    fi
    log "    Written after the new end, and thrown away: $(du -k "$FIT_DIR/after" | cut -f1) KiB"
    fit_release || return 1
    blockdev --flushbufs "$target" 2>/dev/null || true; udevadm settle 2>/dev/null || true

    case "$type" in
        ntfs)
            if ! LC_ALL=C ntfsresize --info --force --no-progress-bar "$target" >> "$LOGFILE" 2>&1; then
                log "    ❌ The copy on $target is not a sound NTFS (see the log)"; return 1
            fi ;;
        *)
            if ! e2fsck -fn "$target" >> "$LOGFILE" 2>&1; then
                log "    ❌ The copy on $target is not a sound filesystem (e2fsck, see the log)"; return 1
            fi ;;
    esac
    log "    ✓ $type copied and made smaller"
}

# ntfs_tell_start PARTITION: an NTFS has in its first sector the sector its partition begins at;
# Windows on a BIOS reads it to start. After a copy to another place it is the old one.
ntfs_tell_start() {
    local part="$1" bytes start at total field
    [ "$(dd if="$part" bs=1 skip=3 count=4 status=none 2>/dev/null)" = NTFS ] || return 0
    bytes=$(od -An -tu2 -j11 -N2 "$part" 2>/dev/null | tr -d ' ') || return 0
    [[ "$bytes" =~ ^[0-9]+$ ]] && [ "$bytes" -ge 512 ] || return 0
    start=$(( $(cat "/sys/class/block/${part##*/}/start") * 512 / bytes ))
    # the field has 32 bits: a start beyond them cannot be told, and what is there is left
    [ "$start" -lt 4294967296 ] || { log "    The NTFS on $part begins too far to be told where (sector $start)"; return 0; }
    # its spare copy is in the sector after the last one of the volume
    total=$(od -An -tu8 -j40 -N8 "$part" 2>/dev/null | tr -d ' ')
    for at in 0 "$total"; do
        [[ "$at" =~ ^[0-9]+$ ]] || continue
        at=$((at * bytes))
        [ $((at + bytes)) -le "$(blockdev --getsize64 "$part")" ] || continue
        if [ "$(dd if="$part" bs=1 skip=$((at + 3)) count=4 status=none 2>/dev/null | tr -d '\0')" != NTFS ]; then
            # ntfsresize leaves no spare copy after the new end: the first sector, already told, is put there
            if [ "$at" -gt 0 ] && [ "$DRY_RUN" != true ]; then
                log "    The NTFS on $part gets the spare copy of its first sector (at byte $at)"
                dd if="$part" of="$part" bs="$bytes" count=1 seek=$((at / bytes)) conv=notrunc,fsync status=none 2>> "$LOGFILE" \
                    || { log "    ❌ The spare copy of the first sector could not be written on $part"; return 1; }
            fi
            continue
        fi
        field=$(od -An -tu4 -j $((at + 28)) -N4 "$part" 2>/dev/null | tr -d ' ')
        [ "$field" != "$start" ] || continue
        log "    The NTFS on $part is told where its partition begins now (sector $start, at byte $at)"
        if [ "$DRY_RUN" = true ]; then continue; fi
        # shellcheck disable=SC2059  # the bytes are the format
        printf "$(printf '\\x%02x\\x%02x\\x%02x\\x%02x' $((start & 255)) $((start >> 8 & 255)) $((start >> 16 & 255)) $((start >> 24 & 255)))" \
            | dd of="$part" bs=1 seek=$((at + 28)) conv=notrunc,fsync status=none 2>> "$LOGFILE" \
            || { log "    ❌ The NTFS on $part could not be told where it begins (at byte $at)"; return 1; }
        # read back: a write that did not get there is not taken for done
        if [ "$(od -An -tu4 -j $((at + 28)) -N4 "$part" 2>/dev/null | tr -d ' ')" != "$start" ]; then
            log "    ❌ The NTFS on $part does not tell where it begins, after it was written (at byte $at)"; return 1
        fi
    done
}
