#!/bin/bash
set -euo pipefail
rev=484b1b9042684a97decaa1f4caea3f916484e580
out=${2:?provide a new build directory}
mkdir "$out"
git -C "${1:?pass a Minimig clone}" archive "$rev" rtl/tg68k | tar -x -C "$out"
cd "$out/rtl/tg68k"
# Export the kernel's exception sequencing signal only in the build copy.
sed '/^architecture /,$d; /cfg_wr.*: in/i\        in_exception : in std_logic;
' TG68K_MMU030.vhd > entity.vhd
sed -i '/pmmu: entity work.TG68K_MMU030/{n;a\        in_exception => exc_seq,
}' TG68KdotC_Kernel.vhd
grep -q 'in_exception => exc_seq' TG68KdotC_Kernel.vhd
