# manzolo-app

One panel for what I install on a machine: the tools of the BashCollection and the
software of others, each with a recipe (Docker, libvirt, Multipass, the NVIDIA driver
and container toolkit, my APT repository).

```bash
manzolo-app                      # the panel (fzf)
manzolo-app list                 # the same things, printed
manzolo-app show docker          # its state and the commands install and uninstall would run
manzolo-app install docker       # asks, then asks sudo
manzolo-app install -n libvirt   # --dry-run: prints the commands, runs none
manzolo-app uninstall docker     # the images and volumes stay
manzolo-app uninstall --purge docker   # asks to type 'purge', then deletes them too
```

## The panel

```
manzolo-app >
  BashCollection     my tools — 30 of 43 installed
  Containers         1 of 1 installed
  Gpu                2 of 2 installed
  Repositories       1 of 1 installed
  Virtualization     2 of 2 installed
  Everything         tools and recipes together — 36 of 49 installed
  Refresh the lists  apt-get update: what the repositories offer now
```

- **Enter** opens an entry; **BashCollection** opens its domains (`vm`, `disk`, `system`,
  `network`, `containers`, `backup`, `dev-tools`) and *All the tools*. **Esc** goes back.
- Typing filters, at every level. *Everything* searches tools and recipes together.
- On the right, the preview: what `manzolo-app show NAME` prints, the commands included.
- **Enter** on an item installs it when it is missing (`○`), updates it when it is
  outdated (`↑`), uninstalls it when it is installed (`✓`). It shows what it is about to
  do and asks first. **Tab** selects more than one.
- When something to uninstall has data, the question offers `p`: uninstall and delete
  the data, after typing the word `purge`.

- **Refresh the lists** runs `apt-get update` (`manzolo-app refresh` from the command
  line). A live system, or one just written from an image, starts with no package list:
  the BashCollection would be empty, so the panel says it when it opens and offers to
  download the list at once.

Not on a terminal, `manzolo-app` prints the list. `manzolo-app list --tools` is the
list manzolo-app 1.x printed, unchanged; the 1.x options with no command
(`manzolo-app -m`, `manzolo-app SEARCH`) still work.

## The tools of the BashCollection

The list comes from the checkout (`catalog.tsv`) when there is one, and from the packages
of the APT repository (`ubuntu-repo.manzolo.it`) when there is none; on a new machine
`manzolo-app install manzolo-repo` adds the repository.

A tool that is installed keeps the way it was installed: `apt-get` for a package,
`manage_scripts.sh install NAME` for a link made from the checkout. A new one comes from
APT when the package is there, from the checkout otherwise (the tools that are not
published are only in the checkout).

## The recipes

A recipe is a file in `manzolo-app/recipes/`: a header and four functions.

```bash
# RECIPE_NAME: docker              the name of the file, without .sh
# RECIPE_VERSION: 1                an integer: add one when the recipe changes
# RECIPE_DESCRIPTION: Docker Engine with Compose and Buildx, from the Docker repository
# RECIPE_CATEGORY: containers      the entry of the panel it goes under
# RECIPE_DISTROS: ubuntu debian    where it may run (also the distributions built on them)
# RECIPE_REQUIRES: -               other recipes, installed first; - for none
# RECIPE_PURGES: /var/lib/docker   what --purge deletes; - for nothing

recipe_check()     { … }   # exit 0 when the software is installed; may print its version
recipe_install()   { … }   # installs it
recipe_verify()    { … }   # proves that it works; runs after the installation
recipe_uninstall() { … }   # removes it; deletes the data only when $PURGE is 1
```

Every command goes through one of four helpers, which print it and then run it; with
`--dry-run` they only print it. That output is the preview of the panel.

| helper | for |
| --- | --- |
| `run CMD ARG…` | one command |
| `run_wait SECONDS CMD ARG…` | a command that answers only once a service has started: tried again until it succeeds or the time is over |
| `run_sh 'A \| B > file'` | a pipeline or a redirection; fails when any part fails |
| `write_file PATH <<EOF` | a file with the text on stdin, mode 644 |

Also available: `os_base` (ubuntu or debian), `os_codename`, `target_user` (who called
sudo), `deb_version PKG`, `have CMD`, `require_tool NAME WORD` (installs a BashCollection
tool when it is missing and wants `WORD` in its `--help`).

The functions run with `set -e`: the first command that fails stops the recipe, and the
recipes after it in the same run are not started. After `recipe_install` the tool calls
`recipe_check` (it must find the software), writes the version of the recipe in
`/var/lib/manzolo-app/recipes/NAME`, then runs `recipe_verify`. When the file of a recipe
changes later and its `RECIPE_VERSION` grows, the item shows as `↑`: `install` runs the
recipe again. The same `↑` marks an installation that stopped half way or whose
verification failed: the package may be there, the work is not finished.

Uninstall removes the packages and keeps configuration and data (`apt-get remove`);
`--purge` also deletes what `RECIPE_PURGES` lists. A recipe that an installed one
requires is removed only together with it. Before anything runs, every recipe of the
chain is checked against the system (`RECIPE_DISTROS`); every `apt-get` waits up to two
minutes for the lock of another apt instead of failing.

`manzolo-app check` validates the recipes: header, name, version, the four functions,
requirements that exist and do not go round in a circle, no name shared with a tool.

### The ones that are here

| recipe | what it does |
| --- | --- |
| `docker` | removes the Docker of the distribution when it is there (`docker.io`, `podman-docker`…), then Docker repository (deb822, key in `/etc/apt/keyrings`), Engine, Compose and Buildx plugins, the user in the `docker` group |
| `libvirt` | `qemu-system-x86`, `qemu-utils`, `ovmf`, libvirt, `virt-manager`; `libvirtd` started; the user in `libvirt` and `kvm`. Uninstall leaves QEMU |
| `multipass` | the snap (installs `snapd` when it is missing). Uninstall refuses, without `--purge`, when snap is set to keep no snapshot of the instances |
| `manzolo-repo` | my APT repository; refuses an Ubuntu release it has no suite for. Debian takes the newest suite (`resolute`): the packages are scripts |
| `nvidia-driver` | Calls `nvidia-manager install-driver`: on Ubuntu the driver `ubuntu-drivers` recommends; on Debian `nvidia-driver` with the kernel headers and `firmware-misc-nonfree`, once `contrib non-free` are enabled. Uninstall removes the packages of the driver, not the container toolkit |
| `nvidia-container-toolkit` | Calls `nvidia-manager install-toolkit` (the repository of NVIDIA serves Ubuntu and Debian alike); requires `docker` |

The two NVIDIA recipes hold no installation logic: it is in `nvidia-manager`
(`system/nvidia/`), which they install when it is missing.

## Tests

`tests/manzolo-app/test.sh` runs on a system made of files (`MANZOLO_APP_ROOT`), with
stand-ins for `dpkg-query`, `apt-cache`, `snap` and `fzf`: nothing is installed and
nothing needs root. It compares the dry-run of every real recipe with
`tests/manzolo-app/expected/`, installs and removes for real with recipes that touch
files in a sandbox, and puts defects into copies of the recipes to see that `check`
finds each one. After changing a recipe: `UPDATE_EXPECTED=1 bash tests/manzolo-app/test.sh`,
then read the diff of `expected/`.

What the test cannot say is whether the commands of a recipe work on a real system:
that is proved by installing in a virtual machine.
