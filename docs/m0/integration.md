# M0 translation integration

M0 record. Later additions (own supervisor root, PTEST, page flush, bus errors, TAS) are in
the [Nano hardware specification](../system/nano.md#mmu-and-exceptions).

Run scripts/check-mmu.sh. Sample valid and ready together on a rising
edge. Capture VA, FC and write intent. One outstanding request, one
cycle of done, no response stalls. Use PA and CI only on successful
completion. Codes follow walker.md. Synchronous reset aborts both buses.
Only ordinary reads and writes are supported. The caller handles RMW,
privilege, instruction decoding, status updates and final data traffic.

cfg_ready accepts a privileged write or global flush while idle. Either
wins over a concurrent request. All configuration writes use FD=0.
Readback is combinational. CPU space, transparent matches and disabled
translation bypass the cache. Otherwise require TC 80C0AA00 and
CRP 7FFF0002 plus a 16-byte aligned base. Reject other profiles before
lookup. Miss or clean write walks memory via the walker.md interface.
Only a successful walk fills the ATC. Replay the lookup before returning
the result. Retain CI with each translation. Never retry a fault internally.

Check the baseline 1300 to 4300 translation, exact descriptor traffic,
CI on repeat hits, clean writes, protection, flush, bus errors, retries,
transparent bypass and unsupported configurations. This is independent
of the TG68K baseline and has no exception frame generator.

Icarus Verilog 12.0 passed the deterministic integration test, including
a failed M writeback followed by a fresh walk, and a root switch forcing
a new descriptor read. No synthesis, timing or hardware measurements.
