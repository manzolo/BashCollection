# shellcheck shell=bash disable=SC2034,SC2329
# Without menus: the same operations, the same checks, the answers given on the command line.
# For a program that shows windows of its own, and for scripts.
#
# What a menu would show goes out as lines that begin with "@@", fields divided by a tab, a new
# line inside a text written "\n":
#   @@ message TITLE TEXT          what a box with only "OK" says: an error, a refusal, the end
#   @@ pid NUMBER                  the process to name to "--stop"
#   @@ confirm TOKEN TITLE TEXT    a question that waits for a yes. The tool stops here with status 3
#                                  and nothing written; run again with "--approve TOKEN" to say yes.
# The token is made of the question, of the disks and of the image it is about: a yes given to one
# question is not a yes to another, nor to the same about a disk that took the name of the first.

BATCH=false
BATCH_OPERATION="" BATCH_SOURCE="" BATCH_TARGET="" BATCH_IMAGE="" BATCH_DIR="" BATCH_NAME=""
BATCH_AT="" BATCH_SIZE="" BATCH_FS="" BATCH_FORMAT="" BATCH_MODE=optimized BATCH_KEEP_IDS=false BATCH_YES=false BATCH_APPROVED=" " BATCH_STATE=""

batch_event() {    # KIND FIELD...
    local field out="@@"
    for field; do field=${field//$'\n'/\\n}; out+=$'\t'${field//$'\t'/ }; done
    printf '%s\n' "$out" >&9
}

# What the question is about, so that a yes cannot pass to another disk or another image
batch_subject() {
    local d
    for d in "$BATCH_SOURCE" "$BATCH_TARGET"; do
        if [ -b "$d" ]; then echo "$d $(device_identity "$d")"; fi
    done
    if [ -f "$BATCH_IMAGE" ]; then stat -c '%n %d %i %s %y' "$BATCH_IMAGE"; fi
    echo "$BATCH_OPERATION $BATCH_DIR $BATCH_NAME $BATCH_FORMAT $BATCH_MODE $BATCH_KEEP_IDS $DRY_RUN $BATCH_AT $BATCH_SIZE $BATCH_FS ${BATCH_LABEL-} ${BATCH_PART_NAME-}"
}
batch_token() { { printf '%s\n%s\n' "$1" "$2"; batch_subject; } | sha256sum | cut -c1-20; }

# batch_dialog: takes the place of "dialog". The answer of a menu or of a box goes to the standard
# error, as the one of dialog does.
batch_dialog() {
    local title="" kind="" text="" token tag n
    local -a rest=()
    while [ $# -gt 0 ]; do
        case "$1" in
            --title) title=$2; shift 2 ;;
            --menu|--yesno|--inputbox|--msgbox) kind=${1#--}; text=$2; shift 2; rest=("$@"); break ;;
            *) shift ;;
        esac
    done
    case "$kind" in
        msgbox) batch_event message "$title" "$text"; return 0 ;;
        yesno)
            token=$(batch_token "$title" "$text")
            if [ "$BATCH_YES" = true ] || [[ "$BATCH_APPROVED" == *" $token "* ]]; then return 0; fi
            batch_event confirm "$token" "$title" "$text"; : > "$BATCH_STATE/asked"; return 1 ;;
        inputbox)
            case "$title" in
                "File Name") echo "${BATCH_NAME:-${rest[2]:-}}" >&2; return 0 ;;
                # asked only after the yes to the question before: the word is typed for who said it
                "Final Confirmation") echo DESTROY >&2; return 0 ;;
                "Final Safety Check") echo CLONE >&2; return 0 ;;
                "Final Confirmation (Dry Run)"|"Final Safety Check (Dry Run)") echo SIMULATE >&2; return 0 ;;
            esac ;;
        menu)
            case "$title" in
                "Cloning Mode") tag=$BATCH_MODE ;;
                "Disk Format") tag=$BATCH_FORMAT ;;
                "Destination Virtual Disk") tag=new ;;
                *) tag="" ;;
            esac
            # only an answer the menu has: rest is HEIGHT WIDTH ROWS TAG ITEM TAG ITEM...
            for ((n = 3; n < ${#rest[@]}; n += 2)); do
                if [ -n "$tag" ] && [ "${rest[n]}" = "$tag" ]; then echo "$tag" >&2; return 0; fi
            done
            if [ -n "$tag" ]; then batch_event message "Error" "'$tag' is not one of the choices of \"$title\"."; return 1; fi ;;
    esac
    batch_event message "Error" "A question with no answer on the command line: \"$title\"."
    return 1
}

# The whole disks the menus offer, and no other name
batch_disk() {
    if [ -b "$1" ] && lsblk -dn -o NAME 2>/dev/null | grep -E '^(sd|nvme|vd)' | grep -qxF "${1#/dev/}"; then echo "$1"; return 0; fi
    batch_event message "Error" "${1:-(nothing)} is not a whole disk this tool works on."; return 1
}

# One partition, for the operation that makes an image of it
batch_partition() {
    if [ ! -b "$1" ] || [ ! -e "/sys/class/block/${1##*/}/partition" ]; then
        batch_event message "Error" "${1:-(nothing)} is not a partition."; return 1
    fi
    if is_extended_partition "$1"; then
        batch_event message "Error" "$1 is an extended partition: a box for the logical ones, with nothing of its own to copy."; return 1
    fi
    echo "$1"
}

# batch_enable: from here the questions are answered by the command line
batch_enable() {
    exec 9>&1
    BATCH_STATE=$(mktemp -d "${TMPDIR:-/tmp}/manzolo_clone_batch_XXXXXX") || exit 1
    dialog() { batch_dialog "$@"; }
    clear() { :; }
    select_physical_device() { if [ "$BATCH_OPERATION" = partition-to-image ]; then batch_partition "$BATCH_SOURCE"; elif [ "${1:-}" = SOURCE ]; then batch_disk "$BATCH_SOURCE"; else batch_disk "$BATCH_TARGET"; fi; }
    select_file() { echo "$BATCH_IMAGE"; }
    select_directory() { echo "$BATCH_DIR"; }
}

batch_usage() {
    cat <<'USAGE'
Without menus:
  manzolo-disk-clone --batch disk-to-disk   --source DISK --target DISK [--keep-ids]
  manzolo-disk-clone --batch disk-to-image  --source DISK --dir FOLDER --name NAME --format FORMAT [--full]
  manzolo-disk-clone --batch partition-to-image --source PARTITION --dir FOLDER --name NAME --format FORMAT
  manzolo-disk-clone --batch image-to-disk  --image FILE --target DISK
  manzolo-disk-clone --batch image-to-image --image FILE --dir FOLDER --name NAME --format FORMAT
  manzolo-disk-clone --batch partition      --source PARTITION --target DISK [--at BYTE] [--size BYTES|max] [--keep-ids]
  manzolo-disk-clone --batch new-partition    --target DISK [--at BYTE] [--size BYTES|max] [--fs FILESYSTEM] [--label LABEL]
  manzolo-disk-clone --batch delete-partition --source PARTITION
  manzolo-disk-clone --batch edit-partition   --source PARTITION [--label LABEL] [--part-name NAME]
  manzolo-disk-clone --list                 the disks and their partitions, one per line
  manzolo-disk-clone --plan --source DISK --target DISK    what disk-to-disk --keep-ids would do
  manzolo-disk-clone --plan --source PARTITION --target DISK [--at BYTE]    whether it fits there, and how small it can be
  manzolo-disk-clone --stop PID             ends a run started without menus ("@@ pid" tells its number)

  disk-to-disk --keep-ids copies partition by partition, also on a smaller disk: when the
  partitions do not end before its end they are laid out again, and those with data (ext2/3/4,
  NTFS) are made smaller, never below what they hold. The source is not touched.
  partition: one partition into the free space of a disk (the one BYTE is in, or the first with
  room), as a new partition of the same kind, of the same size or larger ("max": all that space).
  A smaller size can be told, or be all the space there is: an ext2/3/4 or an NTFS is then made
  smaller on the copy, never below what it holds, and a swap area is made again. A FAT, an exFAT
  or an XFS with data only is made NEW in the smaller partition, and its files are copied into it
  and compared. Other kinds are not.
  The copy gets identifiers of its own, unless --keep-ids. Nothing else on the disk is touched.
  partition-to-image: the image of a small disk with a table and that partition alone, with its
  kind, name and identifiers; only what is in use is read. The partition must not be mounted.
  new-partition: a partition in the free space of a disk, all of it unless a size is told, with a
  new filesystem: ext4 (if none is told), ntfs, vfat, exfat, btrfs, xfs, swap, or "none".
  delete-partition takes one partition away, edit-partition changes the label of its filesystem and
  its name in a GPT. The other partitions of the disk are not touched by any of the three.
  FORMAT: qcow2, vmdk, vdi, raw, vpc (VHD); for image-to-image also qcow2-compress.
  Before it writes, the tool prints the question a menu would ask ("@@ confirm TOKEN ...") and
  stops with status 3. Run it again with "--approve TOKEN" to answer yes to that question, or
  with "--yes" to answer yes to every question. Status 0: done. Status 1: refused or failed.
USAGE
}

# batch_main: one operation, then out. 0 done, 1 refused or failed, 3 a question waits.
batch_main() {
    local operation status
    case "$BATCH_OPERATION" in
        disk-to-disk)
            operation=clone_physical_to_physical_simple
            if [ "$BATCH_KEEP_IDS" = true ]; then operation=clone_physical_to_physical_with_uuid; fi ;;
        disk-to-image) operation=clone_physical_to_virtual ;;
        partition-to-image)
            if [ "$BATCH_MODE" = full ]; then echo "partition-to-image has no --full: it copies what is in use." >&2; return 2; fi
            operation=clone_physical_to_virtual ;;
        image-to-disk) operation=clone_virtual_to_physical ;;
        image-to-image) operation=clone_virtual_to_virtual ;;
        partition) operation=paste_partition ;;
        new-partition) operation=new_partition ;;
        delete-partition) operation=delete_partition ;;
        edit-partition) operation=edit_partition ;;
        *) batch_usage >&2; return 2 ;;
    esac
    batch_enable
    # A stop that comes between two commands, or in the checks before the copy, ends the run too: the
    # trap of the menus cleans up and goes on. The rest is let go by the trap on EXIT.
    trap 'batch_event message "Stopped" "The work was stopped before its end: what it was writing is not whole."; exit 1' TERM INT
    batch_event pid "$$"
    run_operation "$operation"
    status=$OPERATION_STATUS
    if [ "$status" -ne 0 ] && [ -e "$BATCH_STATE/asked" ]; then status=3; fi
    rm -rf "$BATCH_STATE"
    if [ "$status" -ne 0 ] && [ "$status" -ne 3 ]; then status=1; fi
    return "$status"
}

# stop_run PID: ends a run without menus. For the program that started it and cannot signal it,
# because the run is of root. The programs that copy are ended first, then the shells that wait
# for them: the run sees a copy that failed, and lets go of what it had as after any failure.
stop_run() {
    local pid="$1" one
    if ! [[ "$pid" =~ ^[0-9]+$ ]] || ! tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q 'manzolo-disk-clone.*--batch'; then
        echo "$pid is not a manzolo-disk-clone running without menus" >&2; return 1
    fi
    # The tool first: it ends by its trap when what it waits for has ended. Then all that is under it,
    # each held still before its children are looked for: a copy that was about to begin would not be
    # in the list, and would go on to its end. The tool itself is not held: sudo would hold itself too.
    freeze_under() {
        local child
        for child in $(pgrep -P "$1" 2>/dev/null); do
            kill -STOP "$child" 2>/dev/null || continue
            echo "$child"; freeze_under "$child"
        done
    }
    local under
    kill -TERM "$pid" 2>/dev/null || true
    under=$(freeze_under "$pid")
    for one in $under; do kill -TERM "$one" 2>/dev/null || true; done
    for one in $under; do kill -CONT "$one" 2>/dev/null || true; done
}

# ── the disks, for a program that draws them ─────────────────────────────────────────────────
# list_used PARTITION TYPE: the bytes in use in a filesystem, or "-" when nothing tells
list_used() {
    local info a b c mp
    mp=$(findmnt -rn -o TARGET --source "$1" 2>/dev/null | head -n 1) || true
    if [ -n "$mp" ]; then df -B1 --output=used "$mp" 2>/dev/null | tail -n 1 | tr -d ' '; return 0; fi
    case "$2" in
        ext2|ext3|ext4)
            info=$(LC_ALL=C timeout 20 dumpe2fs -h "$1" 2>/dev/null) || true
            a=$(sed -n 's/^Block size: *//p' <<< "$info"); b=$(sed -n 's/^Block count: *//p' <<< "$info"); c=$(sed -n 's/^Free blocks: *//p' <<< "$info")
            if [[ "$a" =~ ^[0-9]+$ ]] && [[ "$b" =~ ^[0-9]+$ ]] && [[ "$c" =~ ^[0-9]+$ ]]; then echo $(( (b - c) * a )); return 0; fi ;;
        ntfs)
            a=$(LC_ALL=C timeout 30 ntfsresize --info --force --no-progress-bar "$1" 2>/dev/null | sed -n 's/^Space in use *: *\([0-9]*\) MB.*/\1/p') || true
            if [[ "$a" =~ ^[0-9]+$ ]]; then echo $(( a * 1000000 )); return 0; fi ;;
        vfat)
            info=$(LC_ALL=C timeout 20 fsck.fat -vn "$1" 2>/dev/null) || true
            a=$(sed -n 's/^ *\([0-9]*\) bytes per cluster.*/\1/p' <<< "$info" | head -n 1); b=$(sed -n 's#.* \([0-9]*\)/[0-9]* clusters.*#\1#p' <<< "$info" | tail -n 1)
            if [[ "$a" =~ ^[0-9]+$ ]] && [[ "$b" =~ ^[0-9]+$ ]]; then echo $(( a * b )); return 0; fi ;;
        btrfs)
            a=$(LC_ALL=C timeout 20 btrfs inspect-internal dump-super "$1" 2>/dev/null | awk '$1 == "bytes_used" { print $2 }') || true
            if [[ "$a" =~ ^[0-9]+$ ]]; then echo "$a"; return 0; fi ;;
        xfs)
            info=$(LC_ALL=C timeout 20 xfs_db -r -c 'sb 0' -c 'p dblocks fdblocks blocksize' "$1" 2>/dev/null) || true
            a=$(sed -n 's/^dblocks = //p' <<< "$info"); b=$(sed -n 's/^fdblocks = //p' <<< "$info"); c=$(sed -n 's/^blocksize = //p' <<< "$info")
            if [[ "$a" =~ ^[0-9]+$ ]] && [[ "$b" =~ ^[0-9]+$ ]] && [[ "$c" =~ ^[0-9]+$ ]]; then echo $(( (a - b) * c )); return 0; fi ;;
        swap) echo 0; return 0 ;;
    esac
    echo -
}

# list_disks: "disk" and "part" lines, fields divided by a tab, "-" for what is not known
#   disk NAME BYTES SECTOR TABLE SYSTEM REMOVABLE ROTATES BUS SERIAL MODEL
#   part NAME DISK NUMBER START-BYTE BYTES TYPE USED-BYTES MOUNTED-ON KIND-OF-PARTITION LABEL NAME-IN-THE-GPT
list_disks() {
    local name disk size sector table system rm rota tran serial model part number start psize type used mp kind label pname
    while IFS= read -r name; do
        disk=/dev/$name
        size=$(blockdev --getsize64 "$disk" 2>/dev/null) || continue
        sector=$(blockdev --getss "$disk" 2>/dev/null || echo 512)
        table=$(blkid -p -o value -s PTTYPE "$disk" 2>/dev/null || true)
        system=no; if is_system_device "$disk"; then system=yes; fi
        rm=$(lsblk -dnro RM "$disk" 2>/dev/null || true); rota=$(lsblk -dnro ROTA "$disk" 2>/dev/null || true)
        tran=$(lsblk -dnro TRAN "$disk" 2>/dev/null || true); serial=$(lsblk -dno SERIAL "$disk" 2>/dev/null | sed 's/^ *//;s/ *$//' || true)
        model=$(lsblk -dno MODEL "$disk" 2>/dev/null | sed 's/^ *//;s/ *$//' || true)
        printf 'disk\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$disk" "$size" "$sector" "${table:--}" "$system" "${rm:--}" "${rota:--}" "${tran:--}" "${serial:--}" "${model:--}"
        while IFS= read -r part; do
            [ -n "$part" ] || continue
            number=$(cat "/sys/class/block/${part#/dev/}/partition" 2>/dev/null || echo 0)
            start=$(( $(cat "/sys/class/block/${part#/dev/}/start" 2>/dev/null || echo 0) * 512 ))
            psize=$(blockdev --getsize64 "$part" 2>/dev/null || echo 0)
            type=$(blkid -p -o value -s TYPE "$part" 2>/dev/null || true)
            label=$(blkid -p -o value -s LABEL "$part" 2>/dev/null || true)
            kind=$(lsblk -dno PARTTYPENAME "$part" 2>/dev/null | sed 's/^ *//;s/ *$//' || true)
            mp=$(findmnt -rn -o TARGET --source "$part" 2>/dev/null | head -n 1 || true)
            used=$(list_used "$part" "$type")
            pname=$(lsblk -dno PARTLABEL "$part" 2>/dev/null | sed 's/^ *//;s/ *$//' || true)
            printf 'part\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$part" "$disk" "$number" "$start" "$psize" "${type:--}" "$used" "${mp:--}" "${kind:--}" "${label:--}" "${pname:--}"
        done < <(lsblk -lnpo NAME,TYPE "$disk" 2>/dev/null | awk '$2 == "part" { print $1 }')
    done < <(lsblk -dn -o NAME 2>/dev/null | grep -E '^(sd|nvme|vd)')
}
