# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Overview

BashCollection is a collection of system administration and VM management Bash scripts for Linux (Ubuntu/Debian). Scripts are organized in a modular structure with a central installer (`manage_scripts.sh`) that creates symlinks in `/usr/local/bin` for easy access.

## Installation and Management

### Installing Scripts

```bash
# Install all scripts as system commands
sudo ./manage_scripts.sh install

# Install with debug output
sudo ./manage_scripts.sh install --debug

# Interactive menu
sudo ./manage_scripts.sh
```

### The catalogue

`catalog.tsv`, in the repository root, is the only definition of what a tool is. One row per tool:

```
# command   script                        aliases          modules                    ci
mchroot     vm/chroot/manzolo-chroot.sh   manzolo-chroot   vm/chroot/manzolo-chroot   pkg
```

- **command**: the name it is installed under; **aliases**: its other names (comma separated, `-` for none)
- **script**: the entry point; **modules**: the directory of the files it sources (`-` for none)
- **ci**: `pkg` (ShellCheck, then .deb built, installed and smoke-tested), `lint` (ShellCheck only),
  `-` (syntax and `PKG_*` header only). Every tool is `pkg` or `lint` today: do not add one at `-`

The installer (`install`, `list`, `run`, `build`, `publish`), `manzolo-app` and the CI all read this
file. A script that is not in it is not installed, listed, built or linted, whatever its
permissions. Names are matched exactly: `publish dmarc` finds nothing, it does not guess.

**What gets installed and packaged** is the row and nothing more: the script and, next to it,
its directory of modules (`copy_tool_files` in `manage_scripts.sh`). A README, a neighbour tool
or an untracked file in the same directory is not part of a tool, so a tool must not read files
outside its script and its modules. The modules must be next to the script, and a script finds
them through `readlink -f` (the installer links it into `/usr/local/bin`). A .deb has one wrapper
in `/usr/local/bin` for the command and one for each alias; `PKG_NAME` must be one of those names,
and there is no `PKG_ALIASES` header. `tests/packaging/test.sh` builds and unpacks every package
and compares its file list with the catalogue.

`.github/scripts/check-catalog.sh` checks the catalogue against the checkout (scripts, headers,
modules, duplicated names, a script with a `PKG_NAME` header and no row, smoke entries);
`tests/catalog/test.sh` proves that it sees each of those defects.

### Other Management Commands

```bash
# List all available scripts
./manage_scripts.sh list

# Uninstall all scripts
sudo ./manage_scripts.sh uninstall

# Update from git and reinstall
sudo ./manage_scripts.sh update

# Build .deb for one package without publishing/deploying (used by CI)
# (written to packages/, or to $BASHCOLLECTION_PACKAGES_DIR)
./manage_scripts.sh build <pkg-name>          # stdout: the .deb path, one line; log on stderr

# Build + upload to remote APT repo
./manage_scripts.sh publish <pkg-name>
```

`build` and `publish` are two steps. `build` knows nothing of the repository: its stdout is the
path of the package and its exit status says whether that file exists, so a script can do
`deb=$(./manage_scripts.sh build NAME)`. `publish NAME` calls that same build, then uploads exactly
the file it printed and runs the import on the server (`.deploy-config`, see
`.deploy-config.example`); it exits non-zero if the build, the connection, the upload or the import
fails. `tests/publish/test.sh` covers both with stand-ins for ssh, scp and dpkg-deb.

The `PKG_*` header, field by field, and the release steps are in `docs/PACKAGING.md`.

## Code Architecture

### Modular Structure Pattern

Most major scripts follow a modular architecture where the main script sources helper modules from a subdirectory:

```bash
# Main script: vm/vm-disk-manager.sh
# Helper modules: vm/vm-disk-manager/*.sh

for script in "$SCRIPT_DIR/vm-disk-manager/"**/*.sh; do
    source "$script"
done
```

This pattern is used by:
- `vm/chroot/manzolo-chroot.sh` → sources from `vm/chroot/manzolo-chroot/`
- `disk/disk-cloner/manzolo-disk-clone.sh` → sources from `disk/disk-cloner/manzolo-disk-clone/`
- `vm/vm-disk-manager.sh` → sources from `vm/vm-disk-manager/`
- `vm/ventoy/ventoy-usb-test.sh` → sources from `vm/ventoy/usb-boot-test/`
- `system/manzolo-app/manzolo-app.sh` → sources from `system/manzolo-app/manzolo-app/` (and runs the recipes in `recipes/`)

When modifying these scripts, always check the subdirectory for the actual implementation logic.

### Top-Level Domain Categories

Scripts are grouped by problem domain. There is no catch-all `utils/` bucket —
every tool lives under one of these seven domains:

**`vm/`** — Virtual machines, emulation, and disk-image/chroot tooling:
- `vm-disk-manager.sh`: Interactive VM disk operations (resize, partition, NBD mounting, QEMU testing)
- `vm-create-disk.sh`, `vm-clone.sh`, `vm-iso-manager.sh`, `compress-qemu-hd.sh`
- `chroot/manzolo-chroot.sh`: Advanced chroot into physical/virtual disks (NBD, LUKS, LVM)
- `ventoy/ventoy-usb-test.sh` (installed as `usb-boot-test`): Test bootable USB/ISO in QEMU (UEFI/BIOS), TUI or CLI

**`disk/`** — Physical/virtual disk and storage operations:
- `disk-cloner/manzolo-disk-clone.sh`: Clone disks with UUID preservation, LUKS, dry-run (uses `partclone`)
- `disk-usage/`, `check-disk/`, `crypt/` (LUKS), `usb/`, `ubuntu-usb-installer/`

**`system/`** — Host/OS administration:
- `cleaner/manzolo-cleaner.sh`, `systemd/systemd-manager.sh`, `server-monitor/`, `system-tools/mprocmon.sh`
- `ufw/mfirewall.sh`, `nvidia/nvidia-manager.sh` (menu, plus sub-commands without dialogs: `install-driver`, `install-toolkit`…), `gnome/`
- `manzolo-app/`: the panel (fzf) that installs and removes the tools of this collection and third-party software through recipes (`manzolo-app/recipes/*.sh`: a `RECIPE_*` header and `recipe_check`/`install`/`verify`/`uninstall`; every command through `run`, so `--dry-run` is the preview). The NVIDIA recipes call `nvidia-manager`. Recipe format and tests: `system/manzolo-app/README.md`; after changing a recipe run `tests/manzolo-app/test.sh` (`UPDATE_EXPECTED=1` rewrites `expected/`)
- `manzolo-dialog/`: the look of the menus. A tool gets it with one line after `SCRIPT_DIR` (`eval "$(manzolo-dialog --functions 2>/dev/null || true)"`) and `manzolo-dialog` in `PKG_RECOMMENDS`: without the package it keeps `dialog`/`whiptail`. After a change run `tests/manzolo-dialog/test.sh`, which compares status and answers with the real programs

**`network/`** — Networking and network services:
- `network-viewer.sh`, `dns/`, `ssh-manager/`, `share-manager/` (Samba), `wordpress/`

**`containers/`** — Docker / Compose:
- `docker-manager.sh`, `compose-stack-manager.sh`, `update-docker-compose.sh`

**`backup/`** — Backups:
- `manzolo-backup-home.sh` (incremental rsync)

**`dev-tools/`** — Developer/user tooling not tied to system administration:
- `email/` (dmarc-report, email-domain-check), `firefox/firefox-session-recover.sh`
- `ollama-tools/`, `git-info/`, `code2one/` (merge/extract files), `raspbian/pi-emulate.sh`

### Common Patterns

**NBD (Network Block Device) Usage**: Scripts that work with virtual disk images (qcow2, vdi, vmdk) use NBD to map them as block devices:

```bash
qemu-nbd --connect=/dev/nbd0 image.qcow2
# Work with /dev/nbd0 as a block device
qemu-nbd --disconnect /dev/nbd0
```

**Whiptail/Dialog TUIs**: Interactive scripts use `whiptail` or `dialog` for text-based UIs. Check dependencies at script start.

**Cleanup Traps**: Most scripts use `trap cleanup EXIT INT TERM` to ensure proper cleanup of mounted filesystems, NBD devices, and temporary files.

**Logging**: Many scripts write to `/tmp/<scriptname>_log_$$.txt` for debugging.

**Root Privileges**: Most scripts require root and check with `[ "$EUID" -ne 0 ]` or `[ "$(id -u)" -ne 0 ]`.

## Common Development Tasks

### Adding a New Script

1. Create the script under the matching domain directory — `vm/`, `disk/`, `system/`, `network/`, `containers/`, `backup/`, or `dev-tools/` (e.g., `system/mynewscript/mynewscript.sh`). There is no `utils/` bucket; pick the domain the tool belongs to.
2. Add the standard `PKG_NAME` / `PKG_VERSION` / `PKG_DESCRIPTION` / `PKG_DEPENDS` header (required — CI's `catalog` job rejects a tool without them)
3. Make it executable: `chmod +x system/mynewscript/mynewscript.sh`
4. If it has helper modules, create a subdirectory: `system/mynewscript/mynewscript/`
5. Ensure the script supports `-h` / `--help` and exits 0 (CI smoke matrix invokes `--help` on every installed wrapper — see "Continuous Integration" below)
6. Add its row to `catalog.tsv` (command, script, aliases, modules, ci). Aim for `ci` = `pkg`; use `lint` when a `--help` smoke run is not possible yet
7. For `ci` = `pkg`, add the entry to `.github/smoke-tests.yaml` (default `cmd: ["--help"]` is fine for most scripts; use `skip: "<reason>"` only for things that genuinely can't be smoke-tested)
8. Run `bash .github/scripts/check-catalog.sh`, then test with `sudo ./manage_scripts.sh install --debug`

### Testing Scripts Without Installation

```bash
# Run directly
sudo ./path/to/script.sh

# Or use the manager's run command
./manage_scripts.sh run scriptname
```

## Continuous Integration

CI lives in `.github/workflows/ci.yml`. These job classes run on every push to `main` and every PR:

- **`bash-syntax`** — `bash -n` on every `*.sh`
- **`catalog`** — `check-catalog.sh` on the repository (which includes the required `PKG_*` fields of every tool), then `tests/catalog/test.sh`
- **`shellcheck`** — `-S warning` on every tool whose `ci` is `pkg` or `lint`, which today is all of them. Only the entry points: the modules are followed where they are sourced by a fixed path, and most are not. A `# shellcheck disable=` needs its reason on the same line
- **`discover`** — emits the `ci` = `pkg` commands of the catalogue as JSON
- **`pkg` (matrix, `fail-fast: false`)** — one job per `ci` = `pkg` command. Each runs: build .deb → `sudo apt install ./<deb>` (resolves deps) → smoke test (cmd from `.github/smoke-tests.yaml`) → optional functional test
- **`unit-tests`** — safety tests for tools that are not `ci` = `pkg`, run on the sources with every side effect mocked (`tests/vm-disk-manager/test.sh`: cleanup detaches only the NBD device and temp NVRAM this run owns; `resize-test.sh`: growing a partition keeps start, type, GUID and name, on real GPT/MBR tables in image files, and a failed step reaches the caller). These tests run **without** `pipefail`, like the tool: with it a `( work ) | whiptail --gauge; $?` bug is invisible
- **`ollama-backend-tests`** — Docker-based mock backend for the ollama-tools trio

Failures surface as discrete GitHub checks (`pkg (git-info)`, `pkg (mfirewall)`, ...) so you can see at a glance which package broke.

### Smoke-test configuration

`.github/smoke-tests.yaml` is the source of truth for per-package smoke behaviour:

```yaml
git-info:
  cmd: ["--help"]                  # default if omitted

share-manager:
  cmd: ["info"]                    # non-default invocation

dmarc-report:
  cmd: ["--help"]
  apt_deps: [libxml2-utils]        # extras not declared in PKG_DEPENDS
  script: tests/dmarc-report/test.sh   # functional test (see below)

some-pkg:
  skip: "reason — shows as ⊘ in the job summary"
```

### Functional tests

Live under `tests/<pkg>/`:

```
tests/
  <pkg>/
    test.sh              # executable; receives PKG_BIN = path to installed wrapper
    fixtures/            # synthetic inputs (XML samples, fake dirs, etc.)
```

The test script is invoked by `.github/scripts/smoke-test-pkg.sh` after the basic `cmd` succeeds. It receives `$PKG_BIN` pointing at the installed wrapper (usually `/usr/local/bin/<pkg>`) and must exit 0 on success. Nothing under `tests/` is in the catalogue — these are CI fixtures, not tools. `tests/vm-create-disk/matrix-test.sh` is the exception to "run by CI": it creates real images through NBD with sudo, so it is run by hand.

`tests/lab/` is the other thing run by hand: real virtual machines, thrown away at the end, in which `manzolo-disk-clone`, `vm-disk-manager`, `manzolo-chroot`, `share-manager`, `ssh-manager` and `usb-boot-test` work on real disks and servers through their menus (`tests/lab/lab.sh run [SUITE]`, about twenty minutes, no root). Run the suite of a tool before releasing it, and read `tests/lab/README.md` before adding a check. Two rules these suites guard: a tool detaches, deactivates or stops only what it attached, activated or started itself (NBD, LVM, LUKS, tunnels), and a copy on a disk is called done only after the disk was read back and compared with the source.

### CI helper scripts

Under `.github/scripts/`:

- `check-catalog.sh` — checks `catalog.tsv` against the checkout; `--list pkg|lint|all` prints the rows a job works on
- `discover-packages.sh` — emits the JSON matrix list; runnable locally for debug
- `build-pkg.sh` — wraps `./manage_scripts.sh build <name>` and checks that its stdout is one existing .deb (the workflow captures it into `$GITHUB_OUTPUT`)
- `smoke-test-pkg.sh` — runs the YAML-configured smoke for a single package

### Common Dependencies

Most scripts require:
- `bash` 4+
- `sudo` for privilege escalation
- `whiptail` or `dialog` for TUI scripts
- `qemu-utils` for NBD and disk image tools
- `parted`, `fdisk`, `lsblk` for disk operations
- `rsync` for backups
- `docker` for Docker-related scripts

Check script headers for specific dependencies. Installation scripts often call `check_dependencies()` functions.

## Key Technical Details

### Virtual Disk Format Support

Scripts support multiple formats via `qemu-img`:
- qcow2 (QEMU Copy-On-Write)
- vdi (VirtualBox)
- vmdk (VMware)
- raw/img

### LUKS/LVM Support

Several scripts handle encrypted partitions (LUKS) and logical volumes:
- `cryptsetup` for LUKS operations
- LVM volume group activation/deactivation
- Proper cleanup in reverse order: unmount → vgchange -an → cryptsetup close → NBD disconnect

### Global Variables Tracking

Scripts maintain global arrays for cleanup:
```bash
MOUNTED_PATHS=()    # Mounted filesystems
LUKS_MAPPED=()      # Opened LUKS mappings
LVM_ACTIVE=()       # Activated volume groups
NBD_DEVICE=""       # Connected NBD device
```

Cleanup functions iterate in reverse order to properly tear down the stack.
