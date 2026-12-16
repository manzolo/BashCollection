#!/bin/bash
# vm-disk-manager: which GParted Live to download is read from upstream's checksum file.
# Known files in, expected "<sha256> <iso>" out; a file without an ISO must give nothing.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MODULE="${GPARTED_MODULE:-$ROOT/vm/vm-disk-manager/qemu/gparted.sh}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
got() { bash -c 'source "$1"; declare -F gparted_stable_from_checksums >/dev/null && gparted_stable_from_checksums "$2"' _ "$MODULE" "$1"; }
expect() { if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  FAIL $1: got '$2', expected '$3'"; fail=1; fi; }

cat > "$TMP/current" <<'F'
### MD5SUMS:
8458737ba6b816e793a8061ed18b1e85  gparted-live-1.8.1-6-amd64.iso
1ee55196d845961999e69410c6f6eeeb  gparted-live-1.8.1-6-amd64.zip

### SHA256SUMS:
d789c38779f0d6f7026c12f44c2c52a04f66e28a1aea7d51f3045ad1bbf28411  gparted-live-1.8.1-6-amd64.iso
cf910dff760d2bbd6d51160529952fa9f3fd80126bab6cd1842f2677508ae1ca  gparted-live-1.8.1-6-amd64.zip

### SHA512SUMS:
6931ad0f886e8155  gparted-live-1.8.1-6-amd64.iso
F
expect "the stable release and its SHA256, not the MD5 nor the zip" "$(got "$TMP/current")" \
    "d789c38779f0d6f7026c12f44c2c52a04f66e28a1aea7d51f3045ad1bbf28411 gparted-live-1.8.1-6-amd64.iso"

# zip listed first, another release number: still the ISO line of the SHA256 section
printf '### SHA256SUMS:\naaaa  gparted-live-2.0.0-1-amd64.zip\nbbbb  gparted-live-2.0.0-1-amd64.iso\n### B3SUMS:\ncccc  gparted-live-2.0.0-1-amd64.iso\n' > "$TMP/next"
expect "a later release, zip before iso" "$(got "$TMP/next")" "bbbb gparted-live-2.0.0-1-amd64.iso"

printf '### SHA256SUMS:\naaaa  gparted-live-2.0.0-1-amd64.zip\n' > "$TMP/noiso"
expect "no ISO in the file: nothing" "$(got "$TMP/noiso")" ""
: > "$TMP/empty"
expect "empty file: nothing" "$(got "$TMP/empty")" ""

[ $fail -eq 0 ] && echo "vm-disk-manager GParted release: PASS" || echo "vm-disk-manager GParted release: FAIL"
exit $fail
