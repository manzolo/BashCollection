#!/usr/bin/env bash
# Build the .deb for one command of catalog.tsv and print its path.
#
# Usage: bash .github/scripts/build-pkg.sh <pkg-name>
#
# Wraps `./manage_scripts.sh build <pkg>`, whose stdout is one line, the path of
# the .deb (its file name uses PKG_NAME, which may differ from the command:
# `mcleaner` builds `manzolo-cleaner_*.deb`), and whose log goes to stderr.
set -euo pipefail

PKG="${1:-}"
if [[ -z "$PKG" ]]; then
  echo "Usage: $0 <pkg-name>" >&2
  exit 2
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

# The build log goes on to stderr (so it shows up in the CI log); stdout is
# the .deb path the caller wants to capture.
if ! deb=$(./manage_scripts.sh build "$PKG"); then
  echo "::error title=Build failed::manage_scripts.sh build $PKG exited non-zero" >&2
  exit 1
fi

if [[ "$deb" == *$'\n'* || ! -f "$deb" ]]; then
  echo "::error title=Build output::expected one line with the path of a .deb, got: $deb" >&2
  exit 1
fi

echo "$deb"
