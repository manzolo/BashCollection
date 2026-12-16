#!/bin/bash
# pi-emulate: the kernel-dependent QEMU arguments (device tree, root device, disk), with wget
# replaced by a fake. Each kernel of the catalogue must get the arguments it boots with.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MODULE="${KERNELS_MODULE:-$ROOT/dev-tools/raspbian/pi-emulate/kernels.sh}"
TMP=$(mktemp -d) || exit 1
[ -d "$TMP" ] || exit 1
trap 'rm -rf "$TMP"' EXIT
fail=0
mkdir -p "$TMP/bin" "$TMP/dtbs"
cat > "$TMP/bin/wget" <<'F'
#!/bin/bash
# fake: writes the requested URL into the -O file; WGET_FAIL=1 leaves it empty and fails
while [ $# -gt 0 ]; do case "$1" in -O) out="$2"; shift ;; http*) url="$1" ;; esac; shift; done
: > "$out"; [ "${WGET_FAIL:-0}" = 1 ] && exit 8
echo "$url" > "$out"
F
chmod +x "$TMP/bin/wget"

args() {  # kernel [image] -> the arguments, one per line, or "FAILED"
    PATH="$TMP/bin:$PATH" DTBS_DIR="$TMP/dtbs" LOG_FILE=/dev/null bash -c '
        log() { :; }; source "$1" 2>/dev/null
        declare -F qemu_boot_args >/dev/null || { echo "NO-FUNCTION"; exit; }
        if qemu_boot_args "/k/$2" "$3"; then printf "%s\n" "${QEMU_BOOT_ARGS[@]}"; else echo FAILED; fi' _ "$MODULE" "$1" "${2:-/img/pi.img}"
}
check() {  # label, text, must contain (or "!text" = must not)
    local want="$3" ok
    if [ "${want:0:1}" = "!" ]; then [[ "$2" != *"${want:1}"* ]] && ok=1 || ok=0; else [[ "$2" == *"$want"* ]] && ok=1 || ok=0; fi
    if [ $ok = 1 ]; then echo "  ok   $1: $want"; else echo "  FAIL $1: wanted $want in: $2"; fail=1; fi
}

a=$(args kernel-qemu-5.4.51-buster)
check "5.4.51 buster" "$a" "versatile-pb-buster-5.4.51.dtb"; check "5.4.51 buster" "$a" "root=/dev/vda2"; check "5.4.51 buster" "$a" "virtio-blk-pci"
a=$(args kernel-qemu-5.10.63-bullseye)
check "5.10.63 bullseye" "$a" "versatile-pb-bullseye-5.10.63.dtb"; check "5.10.63 bullseye" "$a" "root=/dev/vda2"
a=$(args kernel-qemu-4.19.50-buster)
check "4.19.50 buster" "$a" "versatile-pb-buster.dtb"; check "4.19.50 buster" "$a" "root=/dev/sda2"; check "4.19.50 buster" "$a" "!virtio"
a=$(args kernel-qemu-4.14.79-stretch)
check "4.14.79 stretch" "$a" "dtbs/versatile-pb.dtb"; check "4.14.79 stretch" "$a" "root=/dev/sda2"
a=$(args kernel-qemu-4.4.34-jessie)
check "4.4.34 jessie" "$a" "!-dtb"; check "4.4.34 jessie" "$a" "root=/dev/sda2"; check "4.4.34 jessie" "$a" "panic=1"

# An image whose name has a blank and shell code in it: one argument, and nothing is run
cd "$TMP" || exit 1
evil='/img/my pi $(touch ran-as-code); touch ran-as-code.img'
for k in kernel-qemu-5.4.51-buster kernel-qemu-4.4.34-jessie; do
    a=$(args "$k" "$evil")
    if grep -qxF -- "format=raw,file=$evil" <<< "$a" || grep -qxF -- "if=none,index=0,media=disk,format=raw,id=disk0,file=$evil" <<< "$a"; then
        echo "  ok   $k: the image path is one argument"
    else
        echo "  FAIL $k: the image path was split: $a"; fail=1
    fi
done
[ ! -e "$TMP/ran-as-code" ] && echo "  ok   the name of the image is not run" || { echo "  FAIL the name of the image was run as a command"; fail=1; }

rm -f "$TMP/dtbs/"*
a=$(WGET_FAIL=1 args kernel-qemu-5.4.51-buster)
check "download fails" "$a" "FAILED"
[ -z "$(ls "$TMP/dtbs")" ] && echo "  ok   download fails: no empty DTB left behind" || { echo "  FAIL an empty DTB was left: $(ls "$TMP/dtbs")"; fail=1; }

[ $fail -eq 0 ] && echo "pi-emulate boot arguments: PASS" || echo "pi-emulate boot arguments: FAIL"
exit $fail
