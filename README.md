# Manzolo Scripts Collection

A curated collection of Bash scripts for system administration, backups, cleaning, Docker management, and utilities. These scripts are designed for Linux environments (primarily Ubuntu/Debian) and include tools for tasks like VM backups, system monitoring, Docker maintenance, and more. The main management script (`manage_scripts.sh`) handles installation/uninstallation by creating symlinks in `/usr/local/bin` for easy access.

## Table of Contents

- [See it in action](#see-it-in-action)
- [Installation](#installation)
- [Script Categories](#script-categories)
  - [vm/](vm/) - Virtual machines, emulation, chroot, Ventoy
  - [disk/](disk/) - Disk cloning, LUKS, USB, disk usage
  - [system/](system/) - Host administration (cleaner, systemd, firewall, NVIDIA, monitoring)
  - [network/](network/) - Networking, SSH, shares, DNS
  - [containers/](containers/) - Docker and Compose tools
  - [backup/](backup/) - VM and system backups
  - [dev-tools/](dev-tools/) - Developer/user tooling (email, Firefox, git, ollama)
- [Requirements](#requirements)
- [Contributing](#contributing)
- [License](#license)

## See it in action

Short clips, about a minute each, recorded in a virtual machine: every command you see is typed and
run for real. Voice and subtitles in English or Italian; the long waits are fast-forwarded.

<table>
<tr>
<td align="center" width="33%"><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/09-install.en.mp4"><img src="docs/video/posters/09-install.jpg" alt="Installing the collection"></a><br><b>Installing the collection</b><br>35 s<br><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/09-install.en.mp4">English</a> · <a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/09-install.it.mp4">Italiano</a></td>
<td align="center" width="33%"><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/01-vm-create-disk.en.mp4"><img src="docs/video/posters/01-vm-create-disk.jpg" alt="vm-create-disk"></a><br><b>vm-create-disk</b><br>a partitioned virtual disk from a config file<br><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/01-vm-create-disk.en.mp4">English</a> · <a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/01-vm-create-disk.it.mp4">Italiano</a></td>
<td align="center" width="33%"><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/02-vm-disk-manager.en.mp4"><img src="docs/video/posters/02-vm-disk-manager.jpg" alt="vm-disk-manager"></a><br><b>vm-disk-manager</b><br>resize, mount and boot a disk image<br><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/02-vm-disk-manager.en.mp4">English</a> · <a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/02-vm-disk-manager.it.mp4">Italiano</a></td>
</tr>
<tr>
<td align="center" width="33%"><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/08-vm-disk-manager-tour.en.mp4"><img src="docs/video/posters/08-vm-disk-manager-tour.jpg" alt="vm-disk-manager, the full tour"></a><br><b>vm-disk-manager, the full tour</b><br>NBD chroot, GParted Live, UEFI boot (2 min)<br><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/08-vm-disk-manager-tour.en.mp4">English</a> · <a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/08-vm-disk-manager-tour.it.mp4">Italiano</a></td>
<td align="center" width="33%"><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/03-manzolo-chroot.en.mp4"><img src="docs/video/posters/03-manzolo-chroot.jpg" alt="manzolo-chroot"></a><br><b>manzolo-chroot</b><br>a root shell inside a disk or an image<br><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/03-manzolo-chroot.en.mp4">English</a> · <a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/03-manzolo-chroot.it.mp4">Italiano</a></td>
<td align="center" width="33%"><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/04-ssh-manager.en.mp4"><img src="docs/video/posters/04-ssh-manager.jpg" alt="ssh-manager"></a><br><b>ssh-manager</b><br>saved SSH connections, SSHFS mounts<br><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/04-ssh-manager.en.mp4">English</a> · <a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/04-ssh-manager.it.mp4">Italiano</a></td>
</tr>
<tr>
<td align="center" width="33%"><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/05-luks-manager.en.mp4"><img src="docs/video/posters/05-luks-manager.jpg" alt="luks-manager"></a><br><b>luks-manager</b><br>encrypted containers<br><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/05-luks-manager.en.mp4">English</a> · <a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/05-luks-manager.it.mp4">Italiano</a></td>
<td align="center" width="33%"><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/06-manzolo-disk-clone.en.mp4"><img src="docs/video/posters/06-manzolo-disk-clone.jpg" alt="manzolo-disk-clone"></a><br><b>manzolo-disk-clone</b><br>clone a disk keeping its UUIDs<br><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/06-manzolo-disk-clone.en.mp4">English</a> · <a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/06-manzolo-disk-clone.it.mp4">Italiano</a></td>
<td align="center" width="33%"><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/07-pi-emulate.en.mp4"><img src="docs/video/posters/07-pi-emulate.jpg" alt="pi-emulate"></a><br><b>pi-emulate</b><br>Raspberry Pi OS in QEMU<br><a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/07-pi-emulate.en.mp4">English</a> · <a href="https://github.com/manzolo/BashCollection/releases/download/videos-1/07-pi-emulate.it.mp4">Italiano</a></td>
</tr>
</table>

*The clips are scripted and can be recorded again: see [docs/video/](docs/video/). Their voice is
synthetic (XTTS-v2), under the [Coqui Public Model License](https://huggingface.co/coqui/XTTS-v2/blob/main/LICENSE.txt):
non-commercial use only. The music is Erik Satie's Gymnopédie No. 1, a public-domain recording
([credits](docs/video/MUSIC-CREDITS.md)).*

## Features
- **Modular Structure**: Scripts organized by problem domain — `vm/`, `disk/`, `system/`, `network/`, `containers/`, `backup/`, `dev-tools/` (no catch-all `utils/` bucket).
- **Easy Installation**: Symlinks make scripts executable as global commands (without `.sh` extension).
- **Dependencies**: Most scripts require common tools like `bash`, `whiptail` (for TUI), `docker` (for Docker-related scripts), and `sudo`. Install missing deps via `apt` (e.g., `sudo apt install whiptail`).
- **Logging and Safety**: Many scripts include logging, confirmations, and safety checks.

## Installation

### Method 1: Install from PPA Repository (Recommended)

You can now install these utilities directly from the Manzolo PPA repository for easier installation and automatic updates.

**📦 [Install from Manzolo PPA](https://www.manzolo.it/2025/11/manzolo-ppa-my-own-ubuntu-repository/)**

This method provides:
- Easy installation via `apt install`
- Automatic dependency resolution
- Automatic updates with system updates
- No manual symlink management

### Method 2: Manual Installation from Source

1. **Clone the Repository**:
   ```bash
   git clone https://github.com/manzolo/BashCollection.git
   cd BashCollection
   ```

2. **Install Scripts**:
   Run the management script: it copies the tools to `/usr/local/share/scripts` (only the tools: no tests, docs or git history) and creates the commands in `/usr/local/bin`:
   ```bash
   sudo ./manage_scripts.sh install
   ```
   - This makes all scripts available as commands (e.g., `docker-manager` instead of `./containers/docker-manager.sh`).
   - You may need to restart your shell or run `source ~/.bashrc` for PATH changes to take effect.

3. **Verify Installation**:
   ```bash
   ./manage_scripts.sh list
   ```
   This lists every command of the collection and tells which are installed, and which differ from your checkout.

## Uninstallation

Remove all symlinks:
```bash
sudo ./manage_scripts.sh uninstall
```

## Usage

After installation, run scripts directly from the terminal (e.g., `docker-manager`). Most scripts include help messages or TUIs (text-based UIs via `whiptail`).

## Script Categories

Scripts are grouped by problem domain. There is no catch-all `utils/` bucket —
each tool lives under one of seven domain directories.

### [vm/](vm/) — Virtual machines & emulation
- **vm-disk-manager**: Interactive VM disk operations (resize, partition, NBD mounting, QEMU testing)
- **vm-create-disk**, **vm-clone**, **vm-iso-manager**, **compress-qemu-hd**
- **vm-try**: QEMU VM launcher with a dialog interface; **vm-helper**: TUI helper for VM and disk image operations
- **manzolo-chroot (mchroot)** [`vm/chroot/`]: Chroot into physical/virtual disks with NBD, LUKS, LVM
- **usb-boot-test (ventoy-usb-test)** [`vm/ventoy/`]: Test USB/disks in QEMU with Windows/Generic profiles, integrated mouse, display controls and a guided test in three questions (UEFI/BIOS)

### [disk/](disk/) — Disk & storage operations
- **manzolo-disk-clone**: clone disks with UUID preservation, LUKS, dry-run. It has grown a window and a repository of its own, with the same package and the same command: [manzolo-disks](https://github.com/manzolo/manzolo-disks)
- **disk-usage**: Disk usage analysis
- **luks-manager** [`disk/crypt/`]: LUKS encryption management
- **check-disks**, **usb-inspector**, **ubuntu-usb-installer**

### [system/](system/) — Host administration
- **manzolo-cleaner (mcleaner)**: System cleaning tool with TUI
- **systemd-manager**, **server-monitor**, **manzolo-process-monitor (mprocmon)**
- **manzolo-firewall (mfirewall)** (UFW), **nvidia-manager**, **gnome-backup**
- **manzolo-app**: Panel (fzf) to install and remove the tools of this collection and my favourite software through versioned recipes — Docker, libvirt, Multipass, NVIDIA driver and container toolkit ([README](system/manzolo-app/README.md))
- **manzolo-dialog**: The menus of these tools: takes the command lines of `dialog` and `whiptail` and draws them in one modern style, on a screen of their own ([README](system/manzolo-dialog/README.md))

### [network/](network/) — Networking & services
- **network-viewer**, **dns-info**, **ssh-manager**
- **share-manager**: CIFS/NFS/SSHFS share management (dialog TUI, per-share descriptions)
- **wp-management**: WordPress management

### [containers/](containers/) — Docker & Compose
- **docker-manager**: TUI for container/image/volume/network management
- **compose-stack-manager**, **update-docker-compose**

### [backup/](backup/) — Backups
- **manzolo-backup-home (mbackup)**: rsync-based incremental backup solution

### [dev-tools/](dev-tools/) — Developer/user tooling
- **dmarc-report**, **email-domain-check** [`dev-tools/email/`]
- **firefox-session-recover**: Restore Firefox sessions from sessionstore-backups
- **git-info**, **pi-emulate** and **pi-boot** (Raspberry Pi images in QEMU)

## Requirements
- Bash 4+
- Ubuntu/Debian-based system (for APT-related features)
- Optional: Docker, QEMU, whiptail, dialog
- Root access for installation and some operations

## Contributing
Feel free to fork, add scripts, or submit PRs. Ensure scripts are well-commented and safe.

The tools are listed in [`catalog.tsv`](catalog.tsv), one row each: command, script, aliases, modules and how far the CI checks it. For the rows marked `pkg`, a GitHub Actions matrix builds, installs and smoke-tests each command independently (`pkg (<name>)` checks). New scripts are expected to:
- carry a complete `PKG_*` header (see existing scripts as a template),
- have a row in `catalog.tsv` (and, when it is `pkg`, an entry in `.github/smoke-tests.yaml`),
- support `-h` / `--help` and exit `0` — the CI smoke step invokes it.

How a tool becomes a `.deb` and reaches the APT repository is in [docs/PACKAGING.md](docs/PACKAGING.md). Developer-facing notes (CI layout, functional test fixtures under `tests/<pkg>/`, ShellCheck baseline, the `build` sub-command, etc.) live in [CLAUDE.md](CLAUDE.md).

## License
MIT, see [LICENSE](LICENSE): free to use, modify and distribute, with no warranty. It covers the
files of this repository, and each `.deb` carries its text in `/usr/share/doc/<package>/copyright`.

### Third-party software
These scripts run other programs, they do not contain them: a package holds only the script and its
modules. Each program is installed from your distribution, or downloaded from its own project when
you ask for it, and keeps its own licence. Among them:

| Used by | Program | Where it comes from |
|---|---|---|
| `vm-*`, `mchroot`, `usb-boot-test`, `pi-*` | QEMU, OVMF (EDK II) | distribution packages; EDK II can also be built from its source |
| `vm-disk-manager` | GParted Live | gparted.org, downloaded on request |
| `pi-emulate` | Raspberry Pi OS, [qemu-rpi-kernel](https://github.com/dhruvvyas90/qemu-rpi-kernel) | their sites, downloaded on request |
| `ubuntu-usb-installer` | Ubuntu, Debian | their archives, through debootstrap |
| `nvidia-manager` | NVIDIA driver (proprietary) and Container Toolkit | distribution packages, NVIDIA's repository |
| `manzolo-app`, container tools | Docker | Docker's repository, or the distribution |

On a Debian or Ubuntu system the licence of an installed package is in
`/usr/share/doc/<package>/copyright`. The names of these products belong to their owners; this
project is not affiliated with them.

### Demo clips

The demo clips are not under MIT: their narration is non-commercial only (see [See it in action](#see-it-in-action)).
