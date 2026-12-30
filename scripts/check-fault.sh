#!/bin/bash
# check-fault.sh MINIMIG [LOCORE]: MMU functions, bus errors, restart and interrupts on the real CPU.
# LOCORE is sys/arch/luna68k/luna68k/locore.s of NetBSD 1.6.2; with it, the kernel's own
# fault handler has to classify every fault as well.
# Needs GHDL, Icarus, Verilator and m68k binutils.
set -euo pipefail
mini=$(cd "${1:?pass a Minimig clone}" && pwd)
locore=${2:+$(realpath "$2")}
cd "$(dirname "$0")/.."; root=$PWD
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
x=${CROSS:-m68k-linux-gnu-}
assemble() { # NAME SOURCE OPTIONS
  "${x}as" -m68030 "${@:3}" -o "$tmp/$1.o" "sim/$2.S"
  "${x}ld" -e 0 -Ttext=0 -o "$tmp/$1.elf" "$tmp/$1.o"
  "${x}objcopy" -O binary -j .text "$tmp/$1.elf" "$tmp/$1.bin"
  od -An -v -tx1 -w2 "$tmp/$1.bin" | tr -d ' ' >"$tmp/$1.hex"
}
assemble fault fault_test; assemble irq irq_test
if [[ -n $locore ]]; then
  sed -n '/^ENTRY_NOPROFILE(busaddrerr2030)/,/^ \* FP exceptions/p' "$locore" | sed '$d' | sed '$d' |
    cpp -P -traditional-cpp '-DENTRY_NOPROFILE(x)=x:' '-D_C_LABEL(x)=x' '-D_ASM_LABEL(x)=x' \
      -DT_MMUFLT=1 -DT_BUSERR=2 -DT_ADDRERR=3 >"$tmp/kernel.inc"
  grep -q ptestr "$tmp/kernel.inc" || { echo "No busaddrerr2030 in $locore" >&2; exit 1; }
  assemble kernel fault_test --defsym KERNEL=1 -I "$tmp"
fi
scripts/prepare-tg68.sh "$mini" "$tmp/build"
lower() { # KERNEL_DIRECTORY OUTPUT
  ( cd "$1"
    ghdl -a --std=08 -fsynopsys TG68K_Pack.vhd TG68K_ALU.vhd entity.vhd "$root/rtl/mmu/tg68_native.vhd" TG68KdotC_Kernel.vhd
    ghdl synth --std=08 -fsynopsys --latches --out=verilog TG68KdotC_Kernel >"$2" ) 2>"$tmp/ghdl.log" || { cat "$tmp/ghdl.log" >&2; exit 1; }
}
lower "$tmp/build/rtl/tg68k" "$tmp/kernel.v"
pids=(); names=()
start() { local n=$1; shift; { timeout 110 "$@" "+hex=${hex:-$tmp/fault.hex}" >"$tmp/$n.log" 2>&1; } 2>/dev/null & pids+=($!); names+=("$n"); }
build() { # NAME SOURCES
  verilator --binary --timing -j 2 -Wno-fatal -Wno-lint -Wno-style --top-module tb_fault --Mdir "$tmp/$1.v.d" "${@:2}" sim/tb_fault.sv \
    >"$tmp/$1.build" 2>&1 && ln -s "$tmp/$1.v.d/Vtb_fault" "$tmp/$1" || { grep -A4 Error "$tmp/$1.build" >&2; return 1; }; }
# Each control breaks one property; the program or a halt variant must notice.
job() { ( build "$1" "${@:3}" && { timeout 110 "$tmp/$1" "+hex=${hex:-$tmp/fault.hex}" "+variant=$2" >"$tmp/$1.log" 2>&1; exit; } 2>/dev/null ) & pids+=($!); names+=("$1"); }
changed() { if cmp -s "$1" "$2"; then echo "Control $3 did not apply" >&2; exit 1; fi; }
broken() { # NAME FILE SED [VARIANT]
  mkdir "$tmp/$1.d"; cp rtl/mmu/*.sv "$tmp/kernel.v" "$tmp/$1.d"
  sed -i "$3" "$tmp/$1.d/$2"; changed "rtl/mmu/$2" "$tmp/$1.d/$2" "$1"
  job "$1" "${4:-0}" "$tmp/$1.d"/*
}
broken_cpu() { # NAME SED: the same for the connections made by prepare-tg68.sh
  local k=TG68KdotC_Kernel.vhd
  cp -r "$tmp/build/rtl/tg68k" "$tmp/$1.d"; sed -i "$2" "$tmp/$1.d/$k"; changed "$tmp/build/rtl/tg68k/$k" "$tmp/$1.d/$k" "$1"
  lower "$tmp/$1.d" "$tmp/$1.v"; job "$1" 0 "$tmp/$1.v" rtl/mmu/*.sv
}
build good "$tmp/kernel.v" rtl/mmu/*.sv & good=$!
broken bad_one_root mmu030.sv 's/wire use_srp = .*/wire use_srp = 0;/'
broken bad_limit mmu030.sv 's/return (r\[63:48\].*/return 1;/' 5
broken bad_layout mmu030.sv "s/wire supported = (tc .* && (/wire supported = (/" 6
broken bad_ptest_marks table_walker.sv 's/keep <= probe;/keep <= 0;/'
broken bad_flush_page atc.sv 's/else if (flush_slot)/else if (0)/'
broken bad_flush_fc tg68_bridge.sv 's/pending || (fresh \&\& flush_all)/pending || (fresh \&\& cmd_op==1)/'
broken bad_accept tg68_bridge.sv 's/wire refused = .*/wire refused = 0;/'
broken bad_half tg68_bridge.sv 's/half_error<=!low \&\& berr/half_error<=0/'
broken bad_table_error tg68_bridge.sv "s/.err(berr || half_error)/.err(1'b0)/"
broken bad_rmw tg68_bridge.sv "s/.rmw(rmw \&\& !probe)/.rmw(1'b0)/"
broken bad_level tg68_bridge.sv 's/ \&\& cmd_level==7//' 3
broken bad_nested tg68_bridge.sv 's/in_exception \&\& status/0 \&\& status/' 7
broken bad_nested_bus tg68_bridge.sv 's/in_exception ? DOUBLE_FAULT :/0 ? DOUBLE_FAULT :/' 1
broken_cpu bad_pointer 's/ AND micro_state\/=ld_229_3//'
broken_cpu bad_ssw 's/f_ssw(7) <= rmw_read;//'
broken_cpu bad_berr 's/p_berr => berr/p_berr => '"'0'"'/'
# Interrupts: taken between RTE and the restarted instruction; registers not restored.
hex=$tmp/irq.hex broken_cpu bad_replay "s/ae_pend='1') AND rp_arm='0' THEN/ae_pend='1') THEN/"
hex=$tmp/irq.hex broken_cpu bad_undo "s/undo_v <= \"00\";/undo_v <= \"00\"; undo_d0 <= (others=>'0');/"
hex=$tmp/irq.hex broken bad_rmw_irq tg68_bridge.sv "s/.rmw(rmw \&\& !probe)/.rmw(1'b0)/"
iverilog -g2012 -s tb_fault -o "$tmp/icarus" "$tmp/kernel.v" rtl/mmu/*.sv sim/tb_fault.sv 2>/dev/null
start good_icarus vvp "$tmp/icarus"      # four-state: also rejects unknown bus values
wait "$good"
start good "$tmp/good"
for w in 1 2 3 4 5 6 7 8; do start "good_w$w" "$tmp/good" "+waits=$w" "+verilator+seed+$w" "+verilator+rand+reset+2"; done
for w in 1 2 3 4 5 6; do hex=$tmp/irq.hex start "good_irq$w" "$tmp/good" "+waits=$((w > 3 ? w : 0))" "+verilator+seed+$w"; done
for v in 1 2 3 4 5 6 7; do start "good_v$v" "$tmp/good" "+variant=$v"; done
if [[ -n $locore ]]; then
  hex=$tmp/kernel.hex start good_kernel "$tmp/good"
  hex=$tmp/kernel.hex start good_kernel_w "$tmp/good" +waits=9 +verilator+seed+9
else echo "SKIP the NetBSD fault handler: no locore.s given"; fi
bad=0
for i in "${!pids[@]}"; do
  n=${names[$i]}; ok=0; wait "${pids[$i]}" && ok=1
  [[ -s $tmp/$n.log ]] || { echo "$n did not run" >&2; bad=1; continue; }
  grep -q '^PASS' "$tmp/$n.log" || ok=0
  if [[ $n == good* ]]; then
    grep -hE '^(PASS|FATAL)|%Fatal' "$tmp/$n.log" | sed "s/^/${n#good_}: /; s/ *$//" || true; (( ok )) || { echo "FAILED $n" >&2; bad=1; }
  elif (( ok )); then echo "Control $n was not caught" >&2; bad=1
  else echo "Caught $n: $(grep -m1 'Fatal' "$tmp/$n.log" | sed 's/.*: //; s/; count.*//')"; fi
done
exit $bad
