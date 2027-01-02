# M0 register and transparent translation contract

M0 record. Later additions (own supervisor root, PTEST, page flush, bus errors, TAS) are in
the [Nano hardware specification](../system/nano.md#mmu-and-exceptions).

Internal privileged port, one complete write per rising edge, asynchronous
zero-extended read. Hex selectors 02/03 TT0/TT1, 10 TC, 12 SRP, 13 CRP,
18 MMUSR. Widths 32/32/32/64/64/16. Unknown selectors read zero and
ignore writes. Synchronous reset clears all storage. Hardware status wins
a simultaneous MMUSR write. Assert combinational ATC flush during a
configuration write unless FD is set. Serialize writes with all walks.
The caller must check privilege, FD legality and supported TC/root
profiles. This is raw storage, not PMOVE decoding or TC validation.

Compare VA high byte and FC for each enabled TT, ignoring masked bits.
Bit 15 enables, 10 inhibits caching, 9 selects reads, 8 ignores direction.
RMW requires bit 8. CPU space bypasses this matcher separately.
Return both hits and OR cache inhibit across matching entries. On a hit
the controller uses VA unchanged. Matching is independent of TC.E.
Compare with pinned Minimig rtl/tg68k/TG68K_MMU030.vhd lines 154–164
and 238–242. Full Motorola conformance remains open.

Run scripts/check-config.sh for register isolation, reset, FD, status
priority, masks, direction, RMW, overlapping ranges and CPU space.
