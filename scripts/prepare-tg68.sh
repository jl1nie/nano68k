#!/bin/bash
# prepare-tg68.sh MINIMIG NEW_DIRECTORY: extract the pinned TG68K and connect our MMU.
set -euo pipefail
rev=484b1b9042684a97decaa1f4caea3f916484e580
out=${2:?provide a new build directory}
mkdir "$out"
git -C "${1:?pass a Minimig clone}" archive "$rev" rtl/tg68k | tar -x -C "$out"
cd "$out/rtl/tg68k"
k=TG68KdotC_Kernel.vhd
edit() { # FILE SED: every edit must change something
  cp "$1" before; sed -i "$2" "$1"
  if cmp -s "$1" before; then echo "TG68K edit did not apply: $2" >&2; exit 1; fi
  rm before
}
# Only the build copy changes. The MMU also gets: exception sequencing, bus errors,
# whether PTEST names an address register, and it reports a halt.
sed '/^architecture /,$d' TG68K_MMU030.vhd >entity.vhd
edit entity.vhd '/cfg_wr.*: in/i\        in_exception, p_berr, cmd_areg : in std_logic;\n        halted : out std_logic;'
edit $k '/pmmu: entity work.TG68K_MMU030/{n;a\        in_exception => exc_seq, p_berr => berr, cmd_areg => pmmu_ext(8), halted => halted,
}'
edit $k '/^[[:space:]]*clr_berr[[:space:]]*: out/i\        halted : out std_logic;'
# The kernel's own bus error path makes a 68000 frame. The MMU fault path replaces it.
edit $k 's/make_berr <= (berr OR make_berr);/make_berr <= make_berr;/'
edit $k "s/ AND berr='0'//"
# Tell the MMU which reads belong to TAS, CAS and CAS2, but not the read of a pointer
# to the operand, and report them in SSW bit 7 as a 68030 does.
edit $k "s/l_rmw => '0'/l_rmw => rmw_read/"
edit $k '/signal mmu_cmd_go/i\	signal rmw_read			: std_logic;'
edit $k "/^[[:space:]]*mmu_busy <= clk_hold;/i\\
	rmw_read <= '1' WHEN state=\"10\" AND exc_seq='0' AND micro_state/=ld_229_3 AND\\
	                     (opcode(15 downto 6)=\"0100101011\" OR (opcode(15 downto 11)=\"00001\" AND opcode(10 downto 9)/=\"00\" AND\\
	                      opcode(8 downto 6)=\"011\")) ELSE '0';"
edit $k "s/^\([[:space:]]*\)f_ssw(6) <= NOT state(0);/&\n\1f_ssw(7) <= rmw_read;/"
# Interrupts are autovectored, so their acknowledge needs no bus cycle. The MMU would translate it.
edit $k "/interrupt='1' AND trap_interrupt='1'THEN/,/END IF/s/setstate <= \"10\"/setstate <= \"01\"/"
