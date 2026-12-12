#!/bin/bash
# pi-emulate against the real download sites (needs the network; not part of the offline tests).
# Looks for: every kernel, device tree and OS image of the catalogue still answers, with a
# plausible size. Only the first byte of each is asked. Run weekly by .github/workflows/upstream.yml.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DIR="${PI_EMULATE_DIR:-$ROOT/dev-tools/raspbian}"
fail=0

# total size of what a URL serves, 0 when it does not answer with a file
size_of() {
    curl -sSL --retry 3 --max-time 60 -r 0-0 -o /dev/null -D - "$1" 2>/dev/null | tr -d '\r' |
        awk -F/ 'tolower($0) ~ /^content-range:/ { s = $2 } END { print s + 0 }'
}
check() {  # what, url, minimum bytes
    local size; size=$(size_of "$2")
    if [ "$size" -ge "$3" ]; then echo "  ok   $1 ($((size / 1024)) KB)"
    else echo "  FAIL $1: $2 answers with $size bytes, expected at least $3"; fail=1; fi
}

# the catalogue as the tool declares it: every URL between quotes or after a "|"
mapfile -t urls < <(grep -ohE 'https?://[^"| ]+' "$DIR/pi-emulate.sh" "$DIR"/pi-emulate/*.sh | grep -v '\$' | grep -v 'github.com/manzolo' | sort -u)
[ "${#urls[@]}" -ge 15 ] || { echo "FAIL: only ${#urls[@]} URLs found in the sources, the catalogue is not being read"; exit 1; }
kernels=()
for u in "${urls[@]}"; do
    case "$u" in
        */kernel-qemu-*) check "kernel ${u##*/}" "$u" 1000000; kernels+=("${u##*/}") ;;
        *.zip|*.img.xz)  check "image ${u##*/}" "$u" 200000000 ;;
        *)               echo "  FAIL unknown kind of download: $u"; fail=1 ;;
    esac
done

# the device trees are named by the code, next to the kernels
dtbs=$(LOG_FILE=/dev/null bash -c 'log() { :; }; source "$1" 2>/dev/null; shift; for k; do dtb_name_for_kernel "$k"; done' _ "$DIR/pi-emulate/kernels.sh" "${kernels[@]}" | sort -u | sed '/^$/d')
[ "$(wc -l <<<"$dtbs")" -ge 4 ] || { echo "  FAIL fewer than 4 device trees named by kernels.sh"; fail=1; }
for d in $dtbs; do check "device tree $d" "https://github.com/dhruvvyas90/qemu-rpi-kernel/raw/master/$d" 3000; done

[ "$fail" = 0 ] && echo "pi-emulate upstream: PASS" || echo "pi-emulate upstream: FAIL"
exit "$fail"
