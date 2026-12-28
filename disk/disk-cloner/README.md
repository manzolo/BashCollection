# Disk Cloner

Advanced disk cloning tool supporting physical and virtual disk formats with intelligent space usage.

> **A personal tool, as is.** I wrote it for myself and my own computers. It writes on disks: a wrong answer, or a
> fault of mine in the code, can destroy what is on them. It is tried on the machines and the cases I have (see
> `tests/lab`), not on yours, and it may well have problems. Have a backup first. MIT license: no warranty of any
> kind, and no liability for what is lost.

## Available Scripts

### manzolo-disk-clone

Professional disk cloning solution with support for multiple source/destination combinations and advanced features.

**Features:**
- Smart cloning (copies only used space using partclone)
- Multiple cloning modes:
  - Virtual to Physical
  - Physical to Virtual
  - Virtual to Virtual (with compression)
  - Physical to Physical (simple)
  - Physical to Physical (with UUID preservation)
- LUKS encryption support
- UUID preservation for filesystems and partitions
- GPT and MBR partition table support
- Proportional partition resizing
- Dry-run mode for testing
- NBD (Network Block Device) support for virtual images
- Interactive dialog-based TUI

**Usage:**
```bash
sudo manzolo-disk-clone
```

**Cloning Modes:**

1. **Virtual to Physical (📦 → 📼)**
   - Clone qcow2/vdi/vmdk images to physical disks
   - Supports NBD mounting of virtual images
   - Automatic partition detection

2. **Physical to Virtual (📼 → 📦)**
   - Create virtual disk images from physical disks
   - Output formats: qcow2, vdi, vmdk, raw
   - Optional compression

3. **Virtual to Virtual (💿 → 📦)**
   - Convert between virtual disk formats
   - Compression and optimization
   - Format conversion

4. **Physical to Physical - Simple (📼 → 📼)**
   - Direct block-level copy
   - Fast cloning
   - No UUID preservation

5. **Physical to Physical - UUID Preservation (📼 → 📼)**
   - Maintains partition and filesystem UUIDs
   - LUKS support
   - Proportional resizing
   - Ideal for bootable system clones

**Supported Formats:**
- **Virtual Images**: qcow2, vdi, vmdk, raw/img
- **Physical**: Any block device (/dev/sdX, /dev/nvmeXnY)
- **Filesystems**: ext2, ext3, ext4, btrfs, xfs, NTFS, FAT32
- **Encryption**: LUKS/dm-crypt

**Requirements:**
- Root privileges
- dialog (TUI interface)
- partclone (smart cloning)
- qemu-utils (virtual disk support)
- parted (partition management)
- cryptsetup (LUKS support, optional)
- lvm2 (LVM support, optional)
- pv (progress monitoring, optional)

**Installation of Dependencies:**
```bash
sudo apt install dialog partclone qemu-utils parted cryptsetup lvm2 pv
```

**Dry-Run Mode:**
Enable dry-run mode to test operations without making changes:
```bash
# Edit the script and set DRY_RUN=true
# Or launch and select dry-run mode from settings
```

**Without menus (for scripts and for a window in front of it):**
```bash
sudo manzolo-disk-clone --list                      # the disks and their partitions, one per line
sudo manzolo-disk-clone --plan --source /dev/sda --target /dev/sdb    # what disk-to-disk --keep-ids would do
sudo manzolo-disk-clone --batch disk-to-disk   --source /dev/sda --target /dev/sdb [--keep-ids]
sudo manzolo-disk-clone --batch disk-to-image  --source /dev/sda --dir /mnt/usb --name pc.vhd --format vpc [--full]
sudo manzolo-disk-clone --batch image-to-disk  --image /mnt/usb/pc.vhd --target /dev/sdb
sudo manzolo-disk-clone --batch image-to-image --image pc.vhd --dir . --name pc.qcow2 --format qcow2
sudo manzolo-disk-clone --batch partition      --source /dev/sda2 --target /dev/sdb [--at BYTE] [--size BYTES|max] [--keep-ids]
sudo manzolo-disk-clone --batch new-partition    --target /dev/sdb [--at BYTE] [--size BYTES|max] [--fs ext4] [--label data]
sudo manzolo-disk-clone --batch delete-partition --source /dev/sdb3
sudo manzolo-disk-clone --batch edit-partition   --source /dev/sdb2 [--label archive] [--part-name "my data"]
sudo manzolo-disk-clone --stop PID                  # ends a run started without menus
```
`disk-to-disk --keep-ids` copies partition by partition, and the target may be smaller. When the partitions end
before its end they go where they are. When they do not, they are laid out again: those that hold data and can be
made smaller (ext2/3/4 and NTFS of 2 GiB or more, closed well) give up free space, each in proportion to the free
space it has and never below what it holds plus a margin; EFI, MSR, recovery, swap, a small `/boot` and every other
filesystem keep their size. Numbers, kinds, names and identifiers stay, and so does the boot code. The source is
only read: a filesystem is shrunk on the copy, never where it is, and no space is needed anywhere else. An NTFS of
a Windows that was hibernated, or shut down with fast startup on, is not made smaller, and the tool says so:
shut Windows down for real first (`shutdown /s /t 0`). Windows checks a volume that was made smaller at its first
start. Not laid out again, and said so with the reason: a disk with an extended partition and logical ones, a
hybrid GPT/MBR, a BIOS boot partition that would have to move, an ext4 with its journal on another partition.

`partition` pastes one partition into the free space of a disk, and that space may be smaller than the partition:
`--size` takes a size below the original, or `max` for all the space there is. An ext2/3/4 or an NTFS is then made
smaller on the copy in the same way, never below what it holds plus a margin, and a swap area is made again.
A FAT, an exFAT or an XFS cannot be made smaller: a new filesystem of the same kind is made in the new partition,
with the label of the original (its identifier too with `--keep-ids`, and for an XFS the same features), its files
are copied into it and each is then compared with its original. That is a copy of the files, not of the
filesystem, so it is done for partitions of data only: not for an EFI or a recovery partition, nor for one marked
active, and not for one that was not closed well. On a FAT and an exFAT the marks "hidden", "system" and "read
only" are given to the copy when python3 is there (the tool tells if it could not), the short 8.3 names are made
again; on an XFS blocks shared between files are copied apart (and counted so when the space is measured), quotas
and `chattr` flags are not kept, and an XFS of a kind the tool cannot ask `mkfs.xfs` for (one that takes A for a,
the old V4, a log or a realtime part on another device) is refused. In all three the dates of the last change are
kept, those of creation and of last reading are of the day of the copy. To measure and to copy, the tool mounts
the source read only: do that with disks you trust, as with anything that is mounted. The other
kinds (Btrfs, LUKS, LVM) are refused with the reason. `--plan --source PARTITION --target DISK [--at BYTE]` tells
beforehand: `plan as-it-is START ROOM`, `plan shrink START BYTES LEAST USED`, `plan remake START BYTES LEAST USED`
(its files into a new filesystem), or `plan no REASON` (with `LEAST USED` after the reason when it is only that
the space is too small).

What is copied into a smaller partition is read back and compared before the filesystem is made smaller. `--plan` tells beforehand, writing
nothing: `plan as-it-is`, or `plan fit` and a line `part NUMBER START BYTES BYTES-ON-THE-SOURCE kept|shrunk` for
each partition, or `plan no REASON`.
`partition-to-image` makes the image of one partition, which must not be mounted: a small disk with a partition table
and that partition alone, its kind, name and identifiers kept (in an MBR its PARTUUID is the same only if it was the
first partition of its disk), in any of the formats. It opens as the image of a disk
does, and `image-to-disk` writes it on a disk; it is not written back into the free space of a disk that has others.
`partition` copies one partition into the free space of a disk (the one `BYTE` is in, or the first with room):
a new partition of the same kind and name, of the same size or larger (`max`: all that free space; an ext4 or an
NTFS grows with it). Nothing else on the disk is touched, and a disk with no table gets one. The copy gets
identifiers of its own (UUID), so that the two can stay on the same computer; `--keep-ids` keeps those of the
original, for a copy that takes its place. From a GPT to an MBR and back, the kind is the one that matches. A
run that is stopped, or fails, takes the new partition away again.
`new-partition` makes a partition in a free space the same way, all of it unless a size is told, with a filesystem
(`ext4`, the default, `ntfs`, `vfat`, `exfat`, `btrfs`, `xfs`, `swap`) or with `none`. `delete-partition` takes one
partition away and touches no other. `edit-partition` changes the label of the filesystem (`--label ""` takes it
away) and, in a GPT, the name of the partition; what is in it stays. None of the three works on a disk with a
partition in use, or on the disk of the running system.
Before it writes, the tool prints the question a menu would ask (`@@<TAB>confirm<TAB>TOKEN<TAB>title<TAB>text`)
and stops with status 3, having written nothing. Run the same command again with `--approve TOKEN` to answer yes
to that question (the token is of that question, on those disks: it is no yes to another), or with `--yes` to
answer yes to every question. Status 0: done; 1: refused or failed. What a box would say comes as
`@@<TAB>message<TAB>title<TAB>text`, and `@@<TAB>pid<TAB>N` is the number for `--stop`.
Manzolo Disks, a window in GTK, works this way.

**Safety Features:**
- Dry-run mode for testing
- Confirmation prompts
- Automatic cleanup on errors
- Logging to /tmp

**Example Scenarios:**

**Clone VM disk to physical disk:**
```bash
sudo manzolo-disk-clone
# Select option 1: Virtual to Physical
# Choose source: /path/to/vm.qcow2
# Choose destination: /dev/sdb
```

**Create virtual image from physical disk:**
```bash
sudo manzolo-disk-clone
# Select option 2: Physical to Virtual
# Choose source: /dev/sda
# Choose destination: /path/to/backup.qcow2
```

**Clone physical disk with UUID preservation:**
```bash
sudo manzolo-disk-clone
# Select option 5: Physical to Physical (UUID Preservation)
# Choose source: /dev/sda
# Choose destination: /dev/sdb
```

**Technical Details:**

**Modular Architecture:**
The script uses a modular design, sourcing helper modules from the `manzolo-disk-clone/` subdirectory:
- `common.sh`: Common functions and utilities
- `nbd.sh`: NBD device management
- `partition.sh`: Partition operations
- `clone.sh`: Cloning operations
- `ui.sh`: Dialog interface helpers

**NBD Usage:**
Virtual disk images are mounted as block devices using qemu-nbd:
```bash
qemu-nbd --connect=/dev/nbd0 image.qcow2
# Perform operations on /dev/nbd0
qemu-nbd --disconnect /dev/nbd0
```

**UUID Preservation:**
When cloning with UUID preservation, the tool:
1. Reads original partition and filesystem UUIDs
2. Clones partitions with partclone
3. Restores UUIDs on destination
4. Handles LUKS headers and keys

**Logs:**
Operation logs are stored in `/tmp/manzolo_clone_*`
