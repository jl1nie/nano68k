#!/bin/bash
# check-ap68040.sh AP68040 [RTL]: our acceptance programs on the 138K's CPU, about 2 minutes on 12 cores.
# AP68040 is a clone at the pinned commit; RTL replaces its rtl directory, for the Gowin version.
# Contract: docs/m0/ap68040-acceptance.md. Needs Verilator 5 and m68k binutils. With QEMU (10.0 was used)
# in the path, or its memory image in QEMU_IMAGE, the results are compared with it too.
set -euo pipefail
ap=$(cd "${1:?pass an AP68040 clone}" && pwd); r=$(cd "${2:-$ap/rtl}" && pwd)
cd "$(dirname "$0")/.."; pin=b16aa6a43d8e92190f1669859884485b3b4ea14b
[[ $(git -C "$ap" rev-parse HEAD) == "$pin" ]] || { echo "AP68040 must be at $pin" >&2; exit 1; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; x=${CROSS:-m68k-linux-gnu-}
for n in sweep checks fpu; do
  "${x}as" -g -m68040 -I sim/ap040 -o "$tmp/$n.o" "sim/ap040/$n.S"
  "${x}ld" -e start -Ttext=0 --section-start=.rodata=0x4000 --section-start=.param=0x7F00 -o "$tmp/$n.elf" "$tmp/$n.o"
  "${x}objcopy" -O binary "$tmp/$n.elf" "$tmp/$n.bin"
  od -An -v -tx1 -w4 "$tmp/$n.bin" | tr -d ' ' >"$tmp/$n.hex"
done
[[ ${PREPARE_ONLY:-} ]] && { cp "$tmp/sweep.elf" "$PREPARE_ONLY"; exit; }
if [[ -n ${QEMU_IMAGE:-} ]]; then cp "$QEMU_IMAGE" "$tmp/qemu"
elif command -v qemu-system-m68k >/dev/null; then
  (sleep 10; echo "pmemsave 0 0x200000 \"$tmp/qemu\""; sleep 2; echo quit) |
    qemu-system-m68k -M virt -cpu m68040 -m 32 -kernel "$tmp/sweep.elf" -display none -serial none -monitor stdio >/dev/null
fi
build() { # TOP DIRECTORY FILES
  local top=$1 dir=$2; shift 2
  verilator --binary --timing -j 8 --build-jobs 8 -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING -Isim/ap040 \
  --top-module "$top" --Mdir "$tmp/$dir" -o tb -I"$r" -I"$r/fpu" "$r/ap68040_pkg.sv" "$r/gen/ap68040_upkg.sv" \
  $(ls "$r"/ap68040*.sv | grep -v _pkg) "$r/fpu/ap040_fpu.v" "$@" >"$tmp/$dir.log" 2>&1 ||
  { grep Error "$tmp/$dir.log" >&2; return 1; }; }
build tb_sys040 system rtl/system/bus040.sv rtl/memory/l2_cache.sv sim/ap040/tb_sys040.sv & other=$!
build tb_ap040 obj sim/ap040/tb_ap040.sv; wait $other
n=$(grep -c "^ snip" sim/ap040/snippets.inc)
{ # TAG PROGRAM OPTIONS
  for m in 0 1 2 3; do
    echo "check-$m checks +first=$m +half=0"; echo "check-$m-slow checks +first=$m +half=1 +wait=7"
  done
  # (a run that hangs ends here: the program itself takes some 60000 clocks)
  echo "fpu fpu +limit=1000000"; echo "fpu-slow fpu +limit=1000000 +half=1 +wait=7"
  for ((i = n - 1; i >= 0; i--)); do
    s=$(printf '+first=%x +last=%x' "$i" "$i")
    echo "through.$i sweep $s +mode=0"
    echo "copyback.$i sweep $s +mode=20 +wait=7 +irq=1"
    echo "uncached.$i sweep $s +mode=40 +half=1"
    echo "trace.$i sweep $s +mode=20 +sr=8000"
    echo "system.$i sweep $s +mode=20 +wait=9 +irq=1"
    echo "half.$i sweep $s +mode=0 +half=1 +wait=15 +irq=1"
  done
} | xargs -P "${JOBS:-$(( ($(nproc) + 1) / 2 ))}" -L1 sh -c \
  't=$1; p=$2; shift 2; o=obj; case $t in system*) o=system; esac; "$0/$o/tb" "+prog=$0/$p.hex" "+dump=$0/$t.mem" "$@" >"$0/$t.log" 2>&1' "$tmp"
python3 -I scripts/check-ap68040.py "$tmp" "$n" "${x}addr2line"
