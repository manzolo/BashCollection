#!/bin/bash
# vm-disk-manager against the real GParted site (needs the network; not part of the offline tests).
# Looks for: the checksum file still names an amd64 ISO with a SHA256, and the URL the tool
# builds for it still answers with an ISO-sized download. Run weekly by .github/workflows/upstream.yml.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=/dev/null
source "${GPARTED_MODULE:-$ROOT/vm/vm-disk-manager/qemu/gparted.sh}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
die() { echo "FAIL: $*"; exit 1; }

curl -fsSL --retry 3 -o "$TMP/CHECKSUMS.TXT" "$GPARTED_CHECKSUM_URL" || die "checksum file not reachable: $GPARTED_CHECKSUM_URL"
read -r sha name < <(gparted_stable_from_checksums "$TMP/CHECKSUMS.TXT")
[ -n "${name:-}" ] || { cat "$TMP/CHECKSUMS.TXT"; die "no amd64 ISO in the checksum file: its format has changed"; }
[[ "$sha" =~ ^[0-9a-f]{64}$ ]] || die "not a SHA256 for $name: '$sha'"
echo "  ok   stable release: $name"

url=$(gparted_iso_url "$name")
# the first bytes only: enough to follow the redirects to a mirror and read the total size
size=$(curl -sSL --retry 3 -r 0-0 -o /dev/null -D - "$url" | tr -d '\r' | awk -F/ 'tolower($0) ~ /^content-range:/ { s = $2 } END { print s + 0 }')
[ "$size" -gt 300000000 ] || die "$url does not answer with an ISO (size: $size bytes)"
echo "  ok   download answers, $((size / 1048576)) MB: $url"
echo "vm-disk-manager GParted upstream: PASS"
