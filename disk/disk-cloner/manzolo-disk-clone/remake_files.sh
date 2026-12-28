# shellcheck shell=bash disable=SC2034
# A partition pasted into a space smaller than it is, when its filesystem is one that nothing
# makes smaller (FAT, exFAT, XFS): a new filesystem of the same kind is made in the new partition,
# with the label of the original (and its identifier, when asked), the files are copied into it
# one by one, and then compared with the originals. It is not the same filesystem any more: it is
# its files in a new one. So it is done for partitions of data only, never for one a computer
# starts from (EFI, recovery, a partition marked active).
#
# The source is only read: it is reached through a device that cannot be written.

REMAKE_MIN="" REMAKE_USED="" REMAKE_WHY="" REMAKE_NOTE=""

remake_kind() { case "$1" in vfat|exfat|xfs) return 0 ;; esac; return 1; }

# remake_origin SOURCE: a device for SOURCE that cannot be written, let go by fit_release
REMAKE_ORIGIN=""
remake_origin() {
    local source="$1" id
    id="manzolo_fit_$$_r${source##*/}"
    [ -n "$FIT_DIR" ] || FIT_DIR=$(mktemp -d "${TMPDIR:-/tmp}/manzolo_clone_fit_XXXXXX") || return 1
    FIT_NAMES+=("${id}_o")
    dmsetup create --readonly "${id}_o" --table "0 $(( $(blockdev --getsize64 "$source") / 512 )) linear $source 0" >> "${LOGFILE:-/dev/null}" 2>&1 || return 1
    REMAKE_ORIGIN="/dev/mapper/${id}_o"
}

# remake_mount DEVICE NAME TYPE OPTIONS: mounted in the folder of the work, let go by fit_release
remake_mount() {
    local dir="$FIT_DIR/$2"
    mkdir -p "$dir" || return 1
    FIT_MOUNTS+=("$dir")
    mount -t "$3" -o "$4" "$1" "$dir" >> "${LOGFILE:-/dev/null}" 2>&1 || return 1
    # there for real, and of that device: files are never written into the folder itself
    [ "$(findmnt -rn -o MAJ:MIN --mountpoint "$dir" 2>/dev/null | tail -n 1)" = "$(lsblk -dno MAJ:MIN "$1" 2>/dev/null | tr -d ' ')" ]
}

# xfs_features DEVICE: what kind of XFS it is, one word a line, without what comes with its use
# (attributes, quotas) or with the disk under it (the stripe)
xfs_features() {
    LC_ALL=C xfs_db -r -c version "$1" 2>/dev/null | sed -n 's/^versionnum.*= *//p' | tr ',' '\n' \
        | grep -Evx 'ATTR|ATTR2|DALIGN|QUOTA|[UGP]QUOTA|[A-Z]*QUOTA[A-Z_]*|NEEDSREPAIR|' | LC_ALL=C sort
}
# those this tool knows how to ask mkfs.xfs for
XFS_KNOWN="V5 NLINK DIRV2 ALIGN LOGV2 EXTFLG MOREBITS LAZYSBCOUNT PROJID32BIT CRC FTYPE FINOBT SPARSE_INODES RMAPBT REFLINK INOBTCNT BIGTIME NREXT64"

remake_umount() {
    local dir="$FIT_DIR/$1" n
    mountpoint -q "$dir" || return 0
    for ((n = 0; n < 50; n++)); do umount "$dir" 2>/dev/null && return 0; sleep 0.2; done
    return 1
}

# fat_sound DEVICE: fsck.fat finds nothing wrong in it. It does find, where there is nothing, a file
# as large as a FAT allows (4 GiB less one byte): the length of its chain does not fit in the number
# it counts with, comes out as 0, and it would cut the file to nothing. That alone is no fault.
# FAT_SAID keeps what it said.
FAT_SAID=""
fat_sound() {
    FAT_SAID=$(LC_ALL=C timeout 600 fsck.fat -n "$1" 2>&1) && return 0
    ! grep -Evq '^(fsck\.fat [0-9]|/|  File size is 4294967295 bytes, cluster chain length is 0 bytes\.$|  Truncating file to 0 bytes\.$|Leaving filesystem unchanged\.$|Checking |[^ ]+: [0-9]+ files, [0-9]+/[0-9]+ clusters$|$)' <<< "$FAT_SAID" \
        && grep -q 'File size is 4294967295 bytes, cluster chain length is 0 bytes' <<< "$FAT_SAID" \
        && [ "$(grep '^/' <<< "$FAT_SAID" | grep -Evc ': [0-9]+ files, [0-9]+/[0-9]+ clusters$')" = "$(grep -c 'File size is 4294967295 bytes' <<< "$FAT_SAID")" ]
}

# remake_minimum PARTITION TYPE: REMAKE_MIN, the bytes a new filesystem needs to hold its files
# with room to spare, and REMAKE_USED; or REMAKE_WHY. Nothing is written on the partition.
remake_minimum() {
    local part="$1" type="$2" kind said a b c floor margin tool disk
    REMAKE_MIN="" REMAKE_USED="" REMAKE_WHY=""
    kind=$(lsblk -dno PARTTYPE "$part" 2>/dev/null | tr -d ' ' | tr 'A-F' 'a-f')
    case "$kind" in
        c12a7328-f81f-11d2-ba4b-00a0c93ec93b|0xef|bc13c2ff-59e6-4262-a352-b275fd6f7172|de94bba4-06d1-4d40-a16a-bfd50179d6ac|0x27|e3c9e316-0b5c-4db8-817d-f92df00215ae)
            REMAKE_WHY="$part is a partition a computer starts from, or repairs itself from: a $type is put into a smaller space by copying its files to a new filesystem, and that is done for partitions of data only. It can be copied as it is, into a space at least as large"; return 1 ;;
    esac
    disk=/dev/$(lsblk -dno PKNAME "$part" 2>/dev/null)
    if [[ "$kind" == 0x* ]] && LC_ALL=C sfdisk -d "$disk" 2>/dev/null | grep -Eq "^$part .*bootable"; then
        REMAKE_WHY="$part is marked as the partition its disk starts from: a $type is put into a smaller space by copying its files to a new filesystem, which would not start. It can be copied as it is, into a space at least as large"; return 1
    fi
    for tool in dmsetup rsync; do
        command -v "$tool" >/dev/null 2>&1 || { REMAKE_WHY="$tool is not installed: it is needed to copy the files of a $type into a smaller partition"; return 1; }
    done
    if [ -n "$(findmnt -rn -o TARGET --source "$part" 2>/dev/null | head -n 1)" ]; then
        REMAKE_WHY="$part is mounted: unmount it first, its files are copied from a filesystem that stands still"; return 1
    fi
    case "$type" in
        vfat)
            for tool in mkfs.fat fsck.fat; do
                command -v "$tool" >/dev/null 2>&1 || { REMAKE_WHY="$tool (package dosfstools) is not installed"; return 1; }
            done
            # the mark Windows and Linux leave on a FAT that is open, and take away when they close it
            c=37; [ "$(blkid -p -o value -s VERSION "$part" 2>/dev/null)" != FAT32 ] || c=65
            if [ $(( $(od -An -tu1 -j "$c" -N1 "$part" 2>/dev/null | tr -d ' ') & 1 )) != 0 ]; then
                REMAKE_WHY="the FAT on $part was not closed well: check it first from Windows (chkdsk), or attach it to a system and remove it safely"; return 1
            fi
            if ! fat_sound "$part"; then
                REMAKE_WHY="the FAT on $part has errors: check it first from Windows (chkdsk), which knows it best"; return 1
            fi
            said=$FAT_SAID
            a=$(( $(od -An -tu2 -j11 -N2 "$part" 2>/dev/null | tr -d ' ') * $(od -An -tu1 -j13 -N1 "$part" 2>/dev/null | tr -d ' ') )) || a=""
            b=$(sed -n 's#.* \([0-9]*\)/[0-9]* clusters.*#\1#p' <<< "$said" | tail -n 1)
            [[ "$a" =~ ^[0-9]+$ && "$b" =~ ^[0-9]+$ ]] || { REMAKE_WHY="fsck.fat does not say how much of $part is in use"; return 1; }
            REMAKE_USED=$((a * b))
            case "$(blkid -p -o value -s VERSION "$part" 2>/dev/null)" in
                FAT32) floor=67108864; c=70000 ;; FAT16) floor=16777216; c=5000 ;; *) floor=2097152; c=64 ;;
            esac
            # a FAT has a least number of clusters, and a cluster is a sector at least
            c=$(( c * $(blockdev --getss "$part" 2>/dev/null || echo 512) )); [ "$c" -le "$floor" ] || floor=$(( (c + 1048575) / 1048576 * 1048576 ))
            margin=33554432 ;;
        exfat)
            for tool in mkfs.exfat fsck.exfat dump.exfat exfatlabel; do
                command -v "$tool" >/dev/null 2>&1 || { REMAKE_WHY="$tool (package exfatprogs) is not installed"; return 1; }
            done
            if ! LC_ALL=C timeout 300 fsck.exfat -n "$part" >/dev/null 2>&1; then
                REMAKE_WHY="the exFAT on $part has errors, or was not closed well: check it first from Windows (chkdsk), which knows it best"; return 1
            fi
            said=$(LC_ALL=C dump.exfat "$part" 2>/dev/null) || said=""
            a=$(sed -n 's/^Cluster size: *//p' <<< "$said"); b=$(sed -n 's/^Total Clusters: *//p' <<< "$said"); c=$(sed -n 's/^Free Clusters: *//p' <<< "$said")
            [[ "$a" =~ ^[0-9]+$ && "$b" =~ ^[0-9]+$ && "$c" =~ ^[0-9]+$ ]] || { REMAKE_WHY="dump.exfat does not say how much of $part is in use"; return 1; }
            REMAKE_USED=$(( (b - c) * a )); floor=67108864; margin=67108864 ;;
        xfs)
            for tool in mkfs.xfs xfs_db xfs_repair; do
                command -v "$tool" >/dev/null 2>&1 || { REMAKE_WHY="$tool (package xfsprogs) is not installed"; return 1; }
            done
            said=$(LC_ALL=C timeout 30 xfs_db -r -c version -c 'sb 0' -c 'p dblocks fdblocks blocksize logstart rblocks' "$part" 2>/dev/null) || said=""
            a=$(sed -n 's/^dblocks = //p' <<< "$said"); b=$(sed -n 's/^fdblocks = //p' <<< "$said"); c=$(sed -n 's/^blocksize = //p' <<< "$said")
            [[ "$a" =~ ^[0-9]+$ && "$b" =~ ^[0-9]+$ && "$c" =~ ^[0-9]+$ ]] || { REMAKE_WHY="xfs_db does not say how much of $part is in use"; return 1; }
            for tool in $(xfs_features "$part"); do
                [[ " $XFS_KNOWN " == *" $tool "* ]] && continue
                REMAKE_WHY="the XFS on $part is of a kind this tool does not make again ($tool): it can be copied as it is, into a space at least as large"; return 1
            done
            grep -q '^versionnum.*[ ,]V5\(,\|$\)' <<< "$said" || { REMAKE_WHY="the XFS on $part is of the old format (V4), that a new mkfs.xfs does not make: it can be copied as it is, into a space at least as large"; return 1; }
            [ "$(sed -n 's/^logstart = //p' <<< "$said")" != 0 ] || { REMAKE_WHY="the XFS on $part has its log on another device: it can be copied as it is, into a space at least as large"; return 1; }
            [ "$(sed -n 's/^rblocks = //p' <<< "$said")" = 0 ] || { REMAKE_WHY="the XFS on $part has a realtime part on another device: it can be copied as it is, into a space at least as large"; return 1; }
            # its log must be empty: a mount that cannot write tells, and changes nothing
            if ! remake_origin "$part" || ! remake_mount "$REMAKE_ORIGIN" probe xfs ro,nouuid,nodev,nosuid,noexec; then
                fit_release || true
                REMAKE_WHY="the XFS on $part was not closed well (its log is to be replayed), or cannot be mounted here: mount it once on the system that uses it and unmount it, then try again"; return 1
            fi
            # what its files take one by one: blocks that two files share are written twice in the copy
            said=$(du -sx -B1 "$FIT_DIR/probe" 2>/dev/null | cut -f1) || said=""
            fit_release || { REMAKE_WHY="$part could not be let go after it was looked at"; return 1; }
            REMAKE_USED=$(( (a - b) * c )); floor=314572800; margin=268435456
            if [[ "$said" =~ ^[0-9]+$ ]] && [ "$said" -gt "$REMAKE_USED" ]; then REMAKE_USED=$said; fi ;;
        *) REMAKE_WHY="a $type is not copied file by file here"; return 1 ;;
    esac
    [ $((REMAKE_USED / 10)) -le "$margin" ] || margin=$((REMAKE_USED / 10))
    REMAKE_MIN=$(( (REMAKE_USED + margin + 1048575) / 1048576 * 1048576 ))
    [ "$REMAKE_MIN" -ge "$floor" ] || REMAKE_MIN=$floor
}

# remake_marks FROM TO set|check: the marks of the files of a FAT or of an exFAT ("hidden", "system",
# "read only", "to archive"), that a copy of the files does not carry: asked to the filesystem that
# is mounted, and given to the copy. "check" lists the files where they differ, and fails if any.
remake_marks() {
    python3 - "$1" "$2" "$3" <<'PY'
import fcntl, os, struct, sys
GET, SET, MARKS = 0x80047210, 0x40047211, 0x27
a, b, mode = sys.argv[1:4]
def get(path):
    fd = os.open(path, os.O_RDONLY)
    try: return struct.unpack('I', fcntl.ioctl(fd, GET, b'\0\0\0\0'))[0]
    finally: os.close(fd)
differ = 0
for root, dirs, files in os.walk(a):
    for name in dirs + files:
        one = os.path.join(root, name); two = os.path.join(b, os.path.relpath(one, a))
        want, has = get(one) & MARKS, get(two)
        if want == has & MARKS: continue
        if mode == 'check':
            differ += 1
            if differ <= 10: print(two)
            continue
        fd = os.open(two, os.O_RDONLY)
        try: fcntl.ioctl(fd, SET, struct.pack('I', (has & ~MARKS) | want))
        finally: os.close(fd)
sys.exit(1 if differ else 0)
PY
}

# remake_lost TYPE: what a copy file by file does not carry, for the question before the work
remake_lost() {
    case "$1" in
        vfat|exfat)
            if command -v python3 >/dev/null 2>&1; then
                echo "The marks \"hidden\", \"system\" and \"read only\" of the files are kept where this system can give them (the end tells if it could not)$([ "$1" != vfat ] || echo "; the short (8.3) names are made again"). The dates of the last change are kept; those of creation and of last reading are of the day of the copy."
            else
                echo "The marks \"hidden\", \"system\" and \"read only\" of the files are NOT kept (python3 is not installed)$([ "$1" != vfat ] || echo ", and the short (8.3) names are made again"). The dates of the last change are kept; those of creation and of last reading are of the day of the copy."
            fi ;;
        xfs) echo "Owners, permissions, links, attributes and the dates of the last change are kept. Blocks shared between files (reflink) are copied apart; quotas, the flags set with chattr and the dates of creation are not kept." ;;
    esac
}

# remake_copy SOURCE TARGET TYPE KEEP-IDS: a new TYPE in TARGET, with the files of SOURCE
remake_copy() {
    local source="$1" target="$2" type="$3" keep="$4" label id said opts=() a b copy check n out status=0 marks=""
    REMAKE_NOTE=""
    log "  $source ($type, $(p2v_as_shown "$(blockdev --getsize64 "$source")")) does not fit in $target ($(p2v_as_shown "$(blockdev --getsize64 "$target")")) as it is: a new $type is made there, and its files are copied into it"
    if [ "$DRY_RUN" = true ]; then log "  🧪 DRY RUN - Would make a new $type on $target and copy the files of $source into it"; return 0; fi
    label=$(blkid -p -o value -s LABEL "$source" 2>/dev/null || true); id=$(blkid -p -o value -s UUID "$source" 2>/dev/null || true)
    remake_origin "$source" || { log "    ❌ $source could not be opened for reading only (is it in use?)"; return 1; }

    log "    Making the new $type${label:+, with the label \"$label\"}"
    case "$type" in
        vfat)
            said=$(blkid -p -o value -s VERSION "$source" 2>/dev/null || true)
            case "$said" in FAT32) opts=(-F 32) ;; FAT16) opts=(-F 16) ;; FAT12) opts=(-F 12) ;; esac
            if [ "$keep" = true ] && [[ "$id" =~ ^[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}$ ]]; then opts+=(-i "${id//-/}"); fi
            # a FAT12 or a FAT16 has a top folder of a size that is fixed when it is made: as many entries as the original
            a=$(od -An -tu2 -j17 -N2 "$REMAKE_ORIGIN" 2>/dev/null | tr -d ' ') || a=""
            if [ "$said" != FAT32 ] && [[ "$a" =~ ^[0-9]+$ ]] && [ "$a" -gt 0 ]; then opts+=(-r "$a"); fi
            if [ -z "$label" ] || ! mkfs.fat "${opts[@]}" -n "$label" "$target" >> "$LOGFILE" 2>&1; then
                [ -z "$label" ] || log "    ⚠ The label \"$label\" could not be given to the new FAT: it has none"
                mkfs.fat "${opts[@]}" "$target" >> "$LOGFILE" 2>&1 || { log "    ❌ mkfs.fat could not make the new filesystem (see the log)"; return 1; }
            fi ;;
        exfat)
            [ -z "$label" ] || opts=(-L "$label")
            mkfs.exfat -q "${opts[@]}" "$target" >> "$LOGFILE" 2>&1 || { log "    ❌ mkfs.exfat could not make the new filesystem (see the log)"; return 1; }
            if [ "$keep" = true ] && [[ "$id" =~ ^[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}$ ]]; then
                exfatlabel -i "$target" "0x${id//-/}" >> "$LOGFILE" 2>&1 || { log "    ❌ The new exFAT could not be given the identifier of the original"; return 1; }
            fi ;;
        xfs)
            said=$(LC_ALL=C xfs_db -r -c version -c 'sb 0' -c 'p blocksize' "$REMAKE_ORIGIN" 2>/dev/null) || said=""
            has() { if grep -q "^versionnum.*[ ,]$1\(,\|\$\)" <<< "$said"; then echo 1; else echo 0; fi; }
            a="crc=1,finobt=$(has FINOBT),rmapbt=$(has RMAPBT),reflink=$(has REFLINK),inobtcount=$(has INOBTCNT),bigtime=$(has BIGTIME)"
            if [ "$keep" = true ] && [ -n "$id" ]; then a+=",uuid=$id"; fi
            opts=(-f -q -m "$a" -i "sparse=$(has SPARSE_INODES),nrext64=$(has NREXT64)" -b "size=$(sed -n 's/^blocksize = //p' <<< "$said")")
            [ -z "$label" ] || opts+=(-L "$label")
            unset -f has
            mkfs.xfs "${opts[@]}" "$target" >> "$LOGFILE" 2>&1 || { log "    ❌ mkfs.xfs could not make a filesystem with the features of the original (see the log)"; return 1; }
            # a newer mkfs.xfs adds what the system that uses the original may not read: asked again without
            said=$(comm -13 <(xfs_features "$REMAKE_ORIGIN") <(xfs_features "$target") | tr '\n' ' ')
            if [ -n "${said// /}" ]; then
                log "    The mkfs.xfs of this system added: $said- asked again without"
                a=()
                [[ " $said" != *" METADIR "* ]] || a+=(-m metadir=0)
                [[ " $said" != *" EXCHANGE "* && " $said" != *" EXCHRANGE "* ]] || a+=(-i exchange=0)
                [[ " $said" != *" PARENT "* ]] || a+=(-n parent=0)
                mkfs.xfs "${opts[@]}" "${a[@]}" "$target" >> "$LOGFILE" 2>&1 || true
            fi
            if [ "$(xfs_features "$REMAKE_ORIGIN")" != "$(xfs_features "$target")" ]; then
                log "    ❌ The mkfs.xfs of this system does not make an XFS of the kind of the original: $(comm -3 <(xfs_features "$REMAKE_ORIGIN") <(xfs_features "$target") | tr -s '\t\n' ' ')"
                return 1
            fi ;;
        *) log "    ❌ A $type is not copied file by file here"; return 1 ;;
    esac
    udevadm settle 2>/dev/null || true

    log "    Copying the files ($(p2v_as_shown "${REMAKE_USED:-0}") in use)"
    case "$type" in
        # mounted, not with mtools: those change the letters with an accent in the names
        # --inplace: no file under another name first, that in a top folder that is full would find no room
        vfat) copy=(-rt --inplace); check=(-rtc --modify-window=2); a=ro,utf8,nodev,nosuid,noexec; b=utf8,nodev,nosuid,noexec ;;
        exfat) copy=(-rt --inplace); check=(-rtc --modify-window=2); a=ro,iocharset=utf8,nodev,nosuid,noexec; b=iocharset=utf8,nodev,nosuid,noexec ;;
        *) copy=(-aHAXS --numeric-ids); check=(-aHAXc --numeric-ids --modify-window=-1); a=ro,nouuid,nodev,nosuid,noexec; b=nouuid,nodev,nosuid,noexec ;;
    esac
    remake_mount "$REMAKE_ORIGIN" a "$type" "$a" || { log "    ❌ $source could not be mounted to read its files (see the log)"; return 1; }
    remake_mount "$target" b "$type" "$b" || { log "    ❌ The new filesystem on $target could not be mounted (see the log)"; return 1; }
    rsync "${copy[@]}" "$FIT_DIR/a/" "$FIT_DIR/b/" >> "$LOGFILE" 2>&1 || status=$?
    if [ "$status" != 0 ]; then log "    ❌ The files could not all be copied (no room left, or one that cannot be read: rsync ended with $status, see the log)"; return 1; fi
    if [ "$type" != xfs ]; then
        if command -v python3 >/dev/null 2>&1 && remake_marks "$FIT_DIR/a" "$FIT_DIR/b" set >> "$LOGFILE" 2>&1; then marks=kept
        else
            log "    ⚠ The marks \"hidden\", \"system\" and \"read only\" of the files could not be given to the copy: it has every file, without them"
            REMAKE_NOTE="The marks \"hidden\", \"system\" and \"read only\" of the files could not be kept on this system."
        fi
    fi
    sync -f "$FIT_DIR/b" 2>/dev/null || sync
    remake_umount b || { log "    ❌ The new filesystem could not be unmounted"; return 1; }
    b="ro,$b"
    sync; blockdev --flushbufs "$target" 2>/dev/null || true

    # read back from the disk, each file against its original
    log "    Reading back and comparing every file with its original"
    mountpoint -q "$FIT_DIR/a" || remake_mount "$REMAKE_ORIGIN" a "$type" "$a" || { log "    ❌ $source could not be mounted to compare its files"; return 1; }
    remake_mount "$target" b "$type" "$b" || { log "    ❌ The new filesystem on $target could not be mounted to compare its files"; return 1; }
    out=$(rsync "${check[@]}" -n -i --delete "$FIT_DIR/a/" "$FIT_DIR/b/" 2>> "$LOGFILE") || status=$?
    # the folder at the top of an XFS has the time of its making, until something is put in it
    out=$(grep -v '^\.d\.\.t\.\.\.\.\.\. \./$' <<< "$out" || true)
    if [ "$status" != 0 ] || [ -n "$out" ]; then
        n=$(grep -c . <<< "$out" || true)
        log "    ❌ The copy is not as the original: $n files or folders differ (the first are in the log)"
        head -n 20 <<< "$out" >> "$LOGFILE"
        return 1
    fi
    if [ "$marks" = kept ] && ! out=$(remake_marks "$FIT_DIR/a" "$FIT_DIR/b" check 2>> "$LOGFILE"); then
        log "    ❌ The marks of the files (hidden, system, read only) are not those of the originals; the first:"
        log "$out"; return 1
    fi
    n=$(find "$FIT_DIR/b" -xdev -mindepth 1 2>/dev/null | wc -l)
    fit_release || return 1
    udevadm settle 2>/dev/null || true
    case "$type" in
        vfat) fat_sound "$target" || status=$?; echo "$FAT_SAID" >> "$LOGFILE" ;;
        exfat) fsck.exfat -n "$target" >> "$LOGFILE" 2>&1 || status=$? ;;
        xfs) xfs_repair -n "$target" >> "$LOGFILE" 2>&1 || status=$? ;;
    esac
    if [ "$status" != 0 ]; then log "    ❌ The new filesystem on $target is not sound (see the log)"; return 1; fi
    log "    ✓ $type made new, $n files and folders copied and compared"
}
