# Original MMU prototype

M0 record. Later additions (own supervisor root, PTEST, page flush, bus errors, TAS) are in
the [Nano hardware specification](../system/nano.md#mmu-and-exceptions).

New synthesizable logic uses conservative SystemVerilog. Keep TG68K in
VHDL and preserve the pinned upstream simulation as a separate baseline.
The future mixed-language boundary uses flat signals. Verify mixed
elaboration and memory inference in Gowin before selecting this design.

## ATC contract

This experiment supports 4 KiB pages only. Use 64 direct-mapped slots
indexed by VA[17:12]. Match VA[31:18] and all three function code bits.
Fill only validated translations after resolving access rights and U.
Flush before changing context. The controller must bypass CPU space.

Sample one command per rising edge, priority synchronous reset or
global flush over fill over lookup. Fill and lookup share VA and FC.
Only accepted lookups assert response in the cycle following the edge.
Consecutive requests are legal. No response buffering.
A miss requires a walk. For a matched write, WP takes precedence over
clean-page handling. A clean write requires a descriptor M update and
refill before retry. Only allow authorizes a physical transaction.
Masked address output is zero otherwise.

Run scripts/check-atc.sh with Icarus Verilog. Check cold misses, offset
boundaries, function code isolation, collisions, write protection,
modified state, flush priority and reset. No claim of 68030 compatibility.
Selective invalidation, variable pages, fault frames,
restart, the walker and CPU integration are separate work.
