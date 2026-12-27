# Disk Cloner

Advanced disk cloning tool supporting physical and virtual disk formats with intelligent space usage.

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
