# Packaging and publishing

How a tool of this collection becomes a `.deb`, and how the `.deb` reaches the
APT repository. The tools themselves are listed in [`catalog.tsv`](../catalog.tsv);
the rules of the catalogue are in [`CLAUDE.md`](../CLAUDE.md).

## The header of a tool

Package metadata is a block of comments at the top of the script, before the
first line of code:

```bash
#!/bin/bash
# PKG_NAME: my-tool
# PKG_VERSION: 1.0.0
# PKG_SECTION: utils
# PKG_PRIORITY: optional
# PKG_ARCHITECTURE: all
# PKG_DEPENDS: bash (>= 4.0), curl, jq
# PKG_RECOMMENDS: whiptail | dialog
# PKG_MAINTAINER: Manzolo <manzolo@libero.it>
# PKG_DESCRIPTION: One line, under 80 characters
# PKG_LONG_DESCRIPTION: The first line of the long description.
#  Continuation lines are comments too.
#  .
#  A single dot is a paragraph break.
# PKG_HOMEPAGE: https://github.com/manzolo/BashCollection
```

| Field | Needed | Default |
|-------|--------|---------|
| `PKG_NAME` | yes | — |
| `PKG_VERSION` | yes | — |
| `PKG_DESCRIPTION` | yes | — |
| `PKG_SECTION` | no | `utils` |
| `PKG_PRIORITY` | no | `optional` |
| `PKG_ARCHITECTURE` | no | `all` |
| `PKG_DEPENDS` | no | `bash (>= 4.0)` |
| `PKG_RECOMMENDS`, `PKG_SUGGESTS` | no | empty |
| `PKG_MAINTAINER` | no | `BashCollection <manzolo@libero.it>` |
| `PKG_LONG_DESCRIPTION` | no | empty |
| `PKG_HOMEPAGE` | no | the repository |

The three needed fields are checked by `.github/scripts/check-catalog.sh`, which
also wants `PKG_NAME` to be the command of the tool or one of its aliases in the
catalogue. Aliases are not a header: they are the third column of `catalog.tsv`.

The header stops at the first line that is not a comment, so nothing may come
between the shebang and the block.

When a script repeats its version in a variable or a banner, change it there as
well: nothing keeps the two in step.

## What a package holds

- the script, in `/usr/share/<PKG_NAME>/`
- its modules directory, when the catalogue names one, next to it
- one wrapper in `/usr/local/bin` for the command and one for each alias
- `changelog.gz` and `copyright` in `/usr/share/doc/<PKG_NAME>/`, written by the build; the text
  of `copyright` is that of `LICENSE`, without which nothing is built

Nothing else: no README, no neighbour of the same directory, no test.
`tests/packaging/test.sh` builds and unpacks every package to hold this.

## Building

```bash
./manage_scripts.sh build my-tool
```

`my-tool` is a command or an alias of the catalogue, matched exactly. The
package is written to `packages/` (ignored by git; `BASHCOLLECTION_PACKAGES_DIR`
moves it) and its path is the only line on standard output, so that a caller
can take it:

```bash
deb=$(./manage_scripts.sh build my-tool) && dpkg-deb -I "$deb"
sudo dpkg -i "$deb"
```

The log goes to standard error, and the exit status is not zero when no package
was produced. `build` needs `dpkg-deb` (package `dpkg-dev`) and no root.

## Publishing

`publish` builds the package and uploads that file, and only that file, to the
APT repository:

```bash
./manage_scripts.sh publish my-tool     # build, upload, import
./manage_scripts.sh publish             # interactive menu
./manage_scripts.sh unpublish my-tool   # remove it from the repository
```

The repository is on another machine, reached by ssh with key authentication.
Where it is comes from `.deploy-config` (ignored by git): copy
[`.deploy-config.example`](../.deploy-config.example) and set `REMOTE_SERVER`
and `REMOTE_REPO_PATH`. The upload is an `scp` into the packages directory of
the repository, followed by `./repo.sh import` there.

`publish` returns an error when the connection, the upload or the import fails,
and shows what the import printed. `tests/publish/test.sh` runs the whole path
against mocked `ssh`, `scp` and `dpkg-deb`: it never reaches a real server.

The software of the repository is not in this collection: it has its own
repository, `ubuntu-repo-standalone`.

## Releasing a change

1. change the script and raise `PKG_VERSION`
2. run the checks: `bash .github/scripts/check-catalog.sh`, ShellCheck, the tests of the tool
3. commit and push, and wait for the CI
4. `./manage_scripts.sh publish my-tool`

APT ignores a package whose version did not change, so a published tool that
changes needs a new version, even for a change that only touches what the
package holds.
