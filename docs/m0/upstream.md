# M0 standalone translation gate (issue #1)

Within 2000 clocks after reset, require the first two bus writes to
be full words 80C0 and AA00 at physical 4300 and 4302 (hex) in order.
Fail on timeout, wrong strobes, data or address. Stop after the second write.

## Reproduce from nano68k

    git clone https://github.com/MiSTer-devel/Minimig-AGA_MiSTer.git ../mini
    scripts/check-m0.sh ../mini >m0.log 2>&1

The script extracts revision 484b1b9042684a97decaa1f4caea3f916484e580
from Git into temporary storage. Use GHDL with VHDL 2008 and Synopsys
packages. Set GHDL to override the executable. No random stimulus.

## Source and interface

See rtl/cpu_wrapper.v lines 114, 262–295 and 376. cpucfg[2:0]=010
gives CPU=11, CPU030=1, EC030=0. Use TG68KdotC_Kernel directly with
default generics, without TG68K.vhd or the Amiga timing logic.
TG68K_Pack, TG68K_ALU and TG68KdotC_Kernel carry Tobias Gubener
LGPL-3.0-or-later grants. TG68K_MMU030 has no explicit file grant.
The project README states GPL-3.0-or-later. Resolve MMU redistribution
terms before vendoring. No upstream RTL is included here.

The kernel connects logical address, state, FC and strobes to pmmu
(lines 571–582). External addresses are physical byte addresses.
Bus states 00/01/10/11 mean fetch/idle/read/write. Active-low UDS
selects the high byte and LDS the low byte. Data is 16 bits.
The fixture disables paired transfers (s21_en and long_ack low),
holds clkena_in high (p_ack), supplies combinational reads and samples
writes on rising edges. IPL is inactive, autovector enabled and berr low.
The board adapter must handle wait states and acknowledge each beat once.

## Fixture and evidence

Reset vectors supply SSP 1000 and PC F8. PMOVE loads CRP
7FFF0002:00001000 and TC 80C0AA00 (4 KiB pages, two 10-bit indices).
The root points to 2000. Page zero maps identically and page one maps
to 4000. Used and modified bits are preset. PMOVE stores TC to virtual
1300. The fixture observes writes without storing them.

GHDL 5.0.1 Debian mcode passed at simulation times 8156.25 ns and
8218.75 ns respectively. Changing descriptor 4019 to 5019 produced
5300 and failed as expected. The normal run emitted 15,882 unresolved
arithmetic metavalue warnings with time-zero IEEE assertions disabled.
Trace unknown sources before relying on broader simulation results.

Next test invalid data translation through mmu_fault and mmu_abort,
capture the exception frame, fix the descriptor and check RTE replay
for duplicate writes. Test deferred fetch faults (pf_defer) separately.
Wait states, interrupt acknowledgement, bus errors and privilege checks
remain unverified. The 62.5 ns simulation clock gives no timing evidence.
Gowin Education synthesis, fit, post-route slack and board tests are pending.
