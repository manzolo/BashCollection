# The lab

The tools that touch disks, mounts and servers, tried for real: each suite runs as root in a
virtual machine (Ubuntu 26.04, QEMU with nested KVM) that starts from the same image and is thrown
away at the end. Nothing on the computer is written outside `~/.cache/bashcollection-lab`, and no
root is needed on it.

```bash
tests/lab/lab.sh prepare              # once: downloads Ubuntu and Debian, builds the machine
tests/lab/lab.sh run                  # every suite, three machines at a time (LAB_JOBS)
tests/lab/lab.sh run disk-clone       # one suite
ONLY="mbr image" tests/lab/lab.sh run disk-clone     # some sections of it
tests/lab/lab.sh shell disk-clone     # the machine of a suite with its disks, and a shell in it
LAB_SOURCE=/path/to/another/checkout tests/lab/lab.sh run ssh-manager   # the tools as they were
```

A full run is about twenty minutes with `LAB_JOBS=6` (16 threads, 12 GB free). The log of a suite
is `~/.cache/bashcollection-lab/run/SUITE/log`, the screens of the menus are in `screens/` next to it.
It is run by hand before a release of one of these tools: it is not in the CI (nested KVM, 4 GB of
images).

## The suites (`guest/`)

| Suite | What it proves |
|---|---|
| `disk-clone` | every byte of the clone (simple copy); partitions, identifiers and files with identifiers kept, on GPT, NVMe, MBR with logical partitions, sizes that are not round; the clones of a Debian start in BIOS and UEFI; what is refused; a copy that fails is never called a success, and leaves no image behind; disk → image → disk |
| `vm-disk-manager` | growing an image and its filesystem (ext, NTFS, btrfs, XFS; qcow2, raw, vdi, vmdk), the resized Debian starts; mounts through NBD and guestmount; LVM inside LUKS; **NBD devices, volume groups and LUKS mappings of others are still there at the end** |
| `manzolo-chroot` | entering a system on a disk, from a configuration file, in an image, on LVM inside LUKS, on btrfs; nothing stays mounted; **someone else's NBD device in use and volume group are left alone** |
| `share-manager` | Samba, NFS and SSHFS servers in the machine: add, edit, rename, delete, mount, status; the password is not in the process list; names that are not valid are refused |
| `ssh-manager` | two sshd, a jump host: servers, keys, shell, SFTP, the four kinds of tunnel; **tunnels not started by the tool survive "stop all"** |
| `usb-boot-test` | starting from disks and images in UEFI and BIOS, snapshot or not; what is refused; the menu |

## Writing a check

A suite is a bash file that sources `lib.sh`. Its disks are declared in the header
(`# disks:` then `#   NAME scsi|nvme|usb SIZE|debian`): the name is the serial number, `by NAME` gives
the device. A tool with menus runs in a tmux terminal: `ui NAME COMMAND` starts it, `see TEXT`
waits for a text on its screen, `pick TEXT` takes a menu row, `line TEXT` types, `yes`/`no` answer,
`ended` gives the exit status. `is LABEL GOT EXPECTED` and `result LABEL STATUS` are the checks;
`boots LABEL DISK bios|uefi` starts a machine from a disk without writing on it.

Three rules, each paid for:

- **A check compares with something known**: the hash of the source, the files put there by `fill`,
  the table as `sfdisk -d` prints it. "It said Success" alone is not a check: it is what the tools
  said when they were wrong.
- **A suite that checked nothing has not passed** (`finish` fails with zero checks).
- **A new check is seen failing first**: run it with `LAB_SOURCE` on a checkout where the defect is
  still there. The checks in bold above fail on the releases of 2026-12-26.
