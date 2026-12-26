# What is on the disks of this PC, for the menus that ask to choose one: each
# partition with its disk, and what is inside it. A file system that is not
# mounted is looked at read-only, without replaying its journal, in a mount
# namespace of its own: nobody else sees the mount, and it goes away by itself.

# One line per file system of the disks, fields separated by \x1f:
#   disk path size fstype label mountpoint disk-text spec-names
list_filesystems() {
    lsblk -P -o NAME,PATH,PKNAME,TYPE,SIZE,FSTYPE,LABEL,PARTLABEL,PARTTYPENAME,MOUNTPOINT,TRAN,VENDOR,MODEL,UUID,PARTUUID 2>/dev/null | awk '
        BEGIN { FS = "\""; S = "\037" }
        {
            delete v
            for (i = 1; i < NF; i += 2) { k = $i; gsub(/[ =]/, "", k); v[k] = $(i + 1) }
            path = v["PATH"]
            if (path in at) { next }        # a RAID is listed under each of its disks
            n++; at[path] = n; child[v["PKNAME"]] = 1
            for (k in v) { row[n, k] = v[k] }
            top[v["NAME"]] = (v["PKNAME"] in top) ? top[v["PKNAME"]] : v["NAME"]
            if (!(v["PKNAME"] in top)) {
                t = v["VENDOR"] " " v["MODEL"]; sub(/^ATA /, "", t); gsub(/  +/, " ", t); gsub(/^ | $/, "", t)
                if (t == "") { t = v["TYPE"] == "loop" ? "disk image" : "disk" }
                text[v["NAME"]] = t ", " v["SIZE"] (v["TRAN"] == "" ? "" : ", " toupper(v["TRAN"]))
            }
        }
        END {
            for (i = 1; i <= n; i++) {
                fs = row[i, "FSTYPE"]; type = row[i, "TYPE"]; name = row[i, "NAME"]; kind = row[i, "PARTTYPENAME"]
                if (type == "rom" || name ~ /^(zram|ram)/ || fs == "swap" || fs == "squashfs") continue
                if (fs == "" && (type == "disk" || type == "loop" || kind ~ /reserved|BIOS boot|Extended/)) continue
                # what is open is listed by what is inside it
                if ((name in child) && fs ~ /crypto_LUKS|LVM2_member|_raid_member/) continue
                if (type == "disk" && (name in child)) continue
                label = row[i, "LABEL"]
                names = "UUID=" row[i, "UUID"] " PARTUUID=" row[i, "PARTUUID"] " LABEL=" label " PARTLABEL=" row[i, "PARTLABEL"] " " row[i, "PATH"]
                print top[name] S row[i, "PATH"] S row[i, "SIZE"] S fs S label S row[i, "MOUNTPOINT"] S text[top[name]] S names
            }
        }'
}

# describe_tree DIR: what a mounted file system holds, in five fields with a tab
# between them, "-" for nothing: the kind (linux, windows, efi, boot, data), what
# it is, the details, and for linux what its fstab has at /boot and for the EFI
# partition.
describe_tree() {
    local dir=$1 root="" sub names name text detail used last boot efi
    used=$(df -h --output=used "$dir" 2>/dev/null | tail -n 1 | tr -d ' ') || used=""
    detail=${used:+$used used}
    for sub in "" /@ /root /@rootfs; do    # btrfs: the system can be in a subvolume
        if [ -e "$dir$sub/etc/os-release" ] || [ -L "$dir$sub/etc/os-release" ] || [ -e "$dir$sub/etc/fstab" ]; then root=$dir$sub; break; fi
    done
    if [ -n "$root" ]; then
        # /etc/os-release can be an absolute link: it is the one in there that counts
        text=$(sed -n 's/^PRETTY_NAME=//p' "$root/usr/lib/os-release" 2>/dev/null | tr -d "\"'" | head -n 1)
        [ -n "$text" ] || [ -L "$root/etc/os-release" ] || text=$(sed -n 's/^PRETTY_NAME=//p' "$root/etc/os-release" 2>/dev/null | tr -d "\"'" | head -n 1)
        [ -n "$text" ] || text="Linux"
        [ -L "$root/etc/hostname" ] || name=$(grep -m 1 -v '^#' "$root/etc/hostname" 2>/dev/null | tr -cd '[:alnum:]._-')
        [ -z "${name:-}" ] || text="$text \"$name\""
        # written at every start and stop of systemd
        last=$(find "$root/var/lib/systemd/random-seed" "$root/var/log/wtmp" "$root/var/log/journal" -maxdepth 0 -printf '%TY-%Tm-%Td\n' 2>/dev/null | sort | tail -n 1)
        [ -z "$last" ] || detail="last used $last${detail:+, $detail}"
        boot=$(awk '$1 !~ /^#/ && $2 == "/boot" { print $1; exit }' "$root/etc/fstab" 2>/dev/null)
        efi=$(awk '$1 !~ /^#/ && ($2 == "/boot/efi" || $2 == "/efi" || ($2 == "/boot" && $3 == "vfat")) { print $1; exit }' "$root/etc/fstab" 2>/dev/null)
        printf 'linux\t%s\t%s\t%s\t%s\n' "$text" "${detail:--}" "${boot:--}" "${efi:--}"
        return 0
    fi
    if [ -d "$dir/Windows/System32" ]; then
        printf 'windows\tWindows\t%s\t-\t-\n' "${detail:--}"
        return 0
    fi
    if [ -d "$dir/EFI" ] || [ -d "$dir/efi" ]; then
        names=$(find "$dir/EFI" "$dir/efi" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | sort -fu | grep -vix boot | head -n 4 | paste -sd ' ')
        printf 'efi\tEFI boot files%s\t%s\t-\t-\n' "${names:+: $names}" "${detail:--}"
        return 0
    fi
    name=$(find "$dir" -maxdepth 1 -name 'vmlinuz-*' -printf '%f\n' 2>/dev/null | sort -V | tail -n 1)
    if [ -n "$name" ]; then
        printf 'boot\t/boot, kernel %s\t%s\t-\t-\n' "${name#vmlinuz-}" "${detail:--}"
        return 0
    fi
    # folders say more than files, which at the top are often the system's (pagefile.sys)
    names=$(find "$dir" -mindepth 1 -maxdepth 1 -type d ! -name '.*' ! -name '$*' ! -name 'lost+found' ! -name 'System Volume Information' -printf '%f\n' 2>/dev/null)
    [ -n "$names" ] || names=$(find "$dir" -mindepth 1 -maxdepth 1 ! -type d ! -name '.*' ! -name '*.sys' ! -name '*.tmp' -printf '%f\n' 2>/dev/null)
    names=$(printf '%s\n' "$names" | tr -cd '[:print:]\n' | sort -f | head -n 3 | paste -sd '/' | sed 's#/#, #g')
    printf 'data\t%s\t%s\t-\t-\n' "${names:-empty}" "${detail:--}"
}

# look_inside PATH FSTYPE MOUNTPOINT: the line of describe_tree, also for what cannot be opened.
# In a subshell, without "set -e": a file that is not there is an answer too.
look_inside() (
    set +e
    local path=$1 fstype=$2 mountpoint=$3 options="" answer="" dir
    case $fstype in
        crypto_LUKS|LUKS) printf 'locked\tEncrypted (LUKS)\tit asks for the password\t-\t-\n'; return 0 ;;
        BitLocker) printf 'other\tencrypted by Windows (BitLocker)\t-\t-\t-\n'; return 0 ;;
        LVM2_member) printf 'lvm\tLVM volumes, to be opened\tchoose it to see what is in them\t-\t-\n'; return 0 ;;
        *_raid_member) printf 'other\tpart of a RAID, not assembled\t-\t-\t-\n'; return 0 ;;
        '') printf 'other\tempty, or not recognised\t-\t-\t-\n'; return 0 ;;
        ext4|ext3) options=,noload ;;
        xfs) options=,norecovery,nouuid ;;
        btrfs) options=,rescue=nologreplay ;;
        ntfs) fstype=ntfs3 ;;
    esac
    if [ -n "$mountpoint" ] && [ -d "$mountpoint" ]; then
        describe_tree "$mountpoint"
        return 0
    fi
    dir=$(mktemp -d) || return 0
    # a disk that is dying answers slowly, or never
    answer=$(timeout -k 2 10 unshare -m --propagation private bash -c "$(declare -f describe_tree)"'
        mount -t "$1" -o "ro$2" "$3" "$4" 2>/dev/null && describe_tree "$4"' _ "$fstype" "$options" "$path" "$dir" 2>/dev/null) || answer=""
    rmdir "$dir" 2>/dev/null || true
    [ -n "$answer" ] || answer=$'other\tit cannot be read\t-\t-\t-'
    printf '%s\n' "$answer"
)

# The partition that the fstab of the system on PATH has at a place: "boot" or "efi".
# shellcheck disable=SC2034  # the fields that are not used have a name too
fstab_partition() {
    local wanted=$1 place=$2 disk path size fstype label mountpoint text names kind what detail boot efi spec="" all
    all=$(list_filesystems)
    while IFS=$'\x1f' read -r disk path size fstype label mountpoint text names; do
        [ "$path" = "$wanted" ] || continue
        IFS=$'\t' read -r kind what detail boot efi < <(look_inside "$path" "$fstype" "$mountpoint")
        [ "$kind" = linux ] || return 1
        if [ "$place" = boot ]; then spec=$boot; else spec=$efi; fi
    done <<< "$all"
    spec=${spec//\"/}
    { [ -n "$spec" ] && [ "$spec" != - ]; } || return 1
    while IFS=$'\x1f' read -r disk path size fstype label mountpoint text names; do
        case " $names " in *" $spec "*) printf '%s\n' "$path"; return 0 ;; esac
    done <<< "$all"
    return 1
}
