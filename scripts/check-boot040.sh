#!/bin/bash
# check-boot040.sh RTL: the 138K's boot ROM on the whole system with a card model, every failure it must report, and broken ROMs.
# RTL is the rtl directory of the pinned AP68040, or its version for Gowin. Needs Verilator 5 and m68k binutils.
# About a minute on 20 cores. Contract: docs/system/m138k-devices.md, Boot ROM
set -euo pipefail
r=$(cd "${1:?pass the AP68040 rtl directory}" && pwd); cd "$(dirname "$0")/.."; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; x=${CROSS:-m68k-linux-gnu-}
scripts/build-rom040.sh check
"${x}as" -m68040 -o "$tmp/i.o" sim/ap040/boot_image.S; "${x}ld" -e start -Ttext=0x10000 -o "$tmp/i.elf" "$tmp/i.o"; "${x}objcopy" -O binary -j .text "$tmp/i.elf" "$tmp/i.bin"
python3 scripts/make-boot-image.py --m138k "$tmp/i.bin" "$tmp/card.img" 0x10000 $(( $(stat -c %s "$tmp/i.bin") + 2048 )) 0x10000
od -An -v -tx1 -w1 "$tmp/card.img" >"$tmp/card.hex"
"${x}as" -m68040 -o "$tmp/v.o" sim/ap040/display_image.S; "${x}ld" -e start -Ttext=0x10000 -o "$tmp/v.elf" "$tmp/v.o"; "${x}objcopy" -O binary -j .text "$tmp/v.elf" "$tmp/v.bin"
python3 scripts/make-boot-image.py --m138k "$tmp/v.bin" "$tmp/video.img" 0x10000 $(( $(stat -c %s "$tmp/v.bin") + 2048 )) 0x10000
od -An -v -tx1 -w1 "$tmp/video.img" >"$tmp/video.hex"
"${x}as" -m68040 -o "$tmp/h.o" sim/ap040/input_image.S; "${x}ld" -e start -Ttext=0x10000 -o "$tmp/h.elf" "$tmp/h.o"; "${x}objcopy" -O binary -j .text "$tmp/h.elf" "$tmp/h.bin"
python3 scripts/make-boot-image.py --m138k "$tmp/h.bin" "$tmp/input.img" 0x10000 $(( $(stat -c %s "$tmp/h.bin") + 2048 )) 0x10000
od -An -v -tx1 -w1 "$tmp/input.img" >"$tmp/input.hex"
verilator --binary --timing -j 0 --build-jobs 0 -O3 -Wno-fatal -Wno-lint -Wno-style -Werror-PINMISSING --top-module tb_m138k --Mdir "$tmp/obj" -o tb -I"$r" -I"$r/fpu" \
  "$r/ap68040_pkg.sv" "$r/gen/ap68040_upkg.sv" $(ls "$r"/ap68040*.sv | grep -v _pkg) "$r/fpu/ap040_fpu.v" \
  rtl/system/{m138k_system,boot_rom040,bus040,virt_devices,intc,clock_ns,serial,host_link,sd_host,display,input138}.sv rtl/video/{scanout,portrait,scan_fetch,blit}.sv rtl/memory/{l2_cache,mem_share}.sv sim/sd_native.sv sim/ap040/tb_m138k.sv \
  >"$tmp/build.log" 2>&1 || { grep -m8 -A3 Error "$tmp/build.log" >&2; exit 1; }
cat >"$tmp/list" <<'L'
all +keys=8001 +limit=40000000
good +times=1
retry +crc=2 +crctimes=2
retry_header +crc=0 +crctimes=1
old +old
restart +keys=8002 +times=2 +limit=12000000
nocard +dead +says=no_card +code=49 +again
notready +notready +says=card_does_not_start +code=49
noimage +poke=4096 +says=no_boot_image +code=4a
version +poke=4103 +says=bad_image_header +code=4a
align +poke=4107 +says=bad_image_header +code=4a
entry +poke=4116 +says=bad_image_header +code=4a
huge +poke=4112 +says=bad_image_header +code=4a
bytes +poke=4108 +says=bad_image_header +code=4a
sum +poke=70000 +says=bad_image_checksum +code=4b
read +crc=2 +says=stopped +code=4b
header +crc=0 +says=stopped +code=4a
stuck +stuck=18 +says=memory_error +code=41
stuck5 +stuck=5 +says=memory_error +code=41
data +dq=9 +says=memory_error +code=41
noirq +noirq +says=no_timer_interrupt +code=43
nmi +nmi +says=stopped +code=49
L
broken=( # NAME|SED|OPTIONS of the case that must then fail
  'evict|s/^1:      tst.l   (%a1)$/1:      nop/|+stuck=18 +says=memory_error +code=41'
  'tries|s/^        moveq   #2,%d3$/        moveq   #1,%d3/|+crc=2 +crctimes=2'
  'nosum|s/cmp.l   BUF+24(%a5),%d5/cmp.l   %d5,%d5/|+poke=70000 +says=bad_image_checksum +code=4b'
  'noclear|s/^1:      clr.l   (%a2)+/1:      addq.l  #4,%a2/|+times=1'
  'vbr|s/^        movec   %d0,%vbr$/        nop/|+times=1'
  'cache|s/movec   %d0,%cacr\n        movea.l/nop/;/movec   %d0,%vbr/{n;s/movec.*/nop/}|+times=1'
  'record|s/^        .word   0x8002,12/        .word   0x8003,12/|+times=1'
  'bytes|s/seq     %d0/sf      %d0/|+old'
)
for b in "${broken[@]}"; do IFS='|' read -r n s o <<<"$b"
  sed "$s" rtl/system/boot040.S >"$tmp/$n.S"; cmp -s "$tmp/$n.S" rtl/system/boot040.S && { echo "Control $n did not apply" >&2; exit 1; }
  "${x}as" -m68040 -o "$tmp/$n.o" "$tmp/$n.S"; "${x}ld" -e 0xFFFF0000 -Ttext=0xFFFF0000 -o "$tmp/$n.elf" "$tmp/$n.o"; "${x}objcopy" -O binary -j .text "$tmp/$n.elf" "$tmp/$n.bin"
  od -An -v -tx1 -w4 "$tmp/$n.bin" | tr -d ' ' >"$tmp/$n.hex"; echo "bad_$n +rom=$tmp/$n.hex $o" >>"$tmp/list"
done
# Keyboard and mouse: the CPU takes the interrupt and reads the records. Beside the others, as its card differs.
timeout 300 "$tmp/obj/tb" "+card=$tmp/input.hex" +input +says=input_done >"$tmp/input.log" 2>&1 & hid=$!
# The display on the whole system: the one long case, beside the others.
timeout 600 "$tmp/obj/tb" "+card=$tmp/video.hex" +picture +says=picture_done +limit=60000000 >"$tmp/picture.log" 2>&1 & picture=$!
xargs -a "$tmp/list" -P "${JOBS:-$(nproc)}" -L1 sh -c 'n=$1; shift; timeout 300 "$0/obj/tb" "+card=$0/card.hex" "$@" >"$0/$n.log" 2>&1 || true' "$tmp" 2>/dev/null
bad=0
while read -r n _; do ok=0; grep -q '^PASS' "$tmp/$n.log" && ok=1; said=$(grep ' ms: ' "$tmp/$n.log" | tail -n +3 | sed 's/.* ms: //' | tr '\n' ';' | cut -c1-100) || true
  if [[ $n == bad_* ]]; then if (( ok )); then echo "Control ${n#bad_} was not caught" >&2; bad=1; else echo "Caught ${n#bad_}: $said"; fi
  elif (( ok )); then echo "PASS $n: $said"; else echo "FAILED $n: $said $(grep -m1 'atal' "$tmp/$n.log" | cut -c1-160)" >&2; bad=1; fi; done <"$tmp/list"
wait $picture || true
if grep -q '^PASS' "$tmp/picture.log"; then echo "PASS picture: $(grep -c ': .* pixels compared' "$tmp/picture.log") pictures, $(grep '^PASS' "$tmp/picture.log" | cut -c6-)"
else echo "FAILED picture: $(grep ' ms: ' "$tmp/picture.log" | tail -n 3 | sed 's/.* ms: //' | tr '\n' ';') $(grep -m1 'atal' "$tmp/picture.log" | cut -c1-200)" >&2; bad=1; fi
wait $hid || true
if grep -q '^PASS' "$tmp/input.log"; then echo "PASS input: $(grep ' ms: ' "$tmp/input.log" | tail -n 2 | sed 's/.* ms: //' | tr '\n' ';')"
else echo "FAILED input: $(grep ' ms: ' "$tmp/input.log" | tail -n 3 | sed 's/.* ms: //' | tr '\n' ';') $(grep -m1 'atal' "$tmp/input.log" | cut -c1-200)" >&2; bad=1; fi
exit $bad
