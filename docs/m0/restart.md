# M0 split write restart gate

With SSP 0E00, issue MOVE.L #11223344,(0FFE). Page zero maps
identically and page one starts invalid. Require exactly one 1122 write
before vector 2, check format B, stacked PC and fault VA, repair the
leaf from the handler via identity page two, flush and RTE. Require one
3344 write at physical 4000 followed by a separate completion marker.
Fail on extra writes outside the frame or timeout. Run the same program
with the pinned reference and the SV bridge.

    TB=tb_restart scripts/check-m0.sh ../mini
    TB=tb_restart scripts/check-cpu.sh ../mini

GHDL 5.0.1 and Icarus 12 passed both paths. The SV bridge holds fault
and stall until f_ack for invalid or protected data and fetch accesses. The trace
requires a single acknowledgement at 1000. All 46 frame words must be
written once. Checked SR 2700, PC 0108, format/vector B008, SSW 0125,
fault address 1000 and pending word 3344. After handler repair and
PFLUSHA, require stack read at DA4 and exactly one resumed write before
CAFE at 0600. Suppressing repair in a temporary copy failed the frame
write guard. The initial reference trace had X words at DE4 through DFE.
Preserve unknown write data in the FIFO. Arithmetic warnings remain.
This fixture checks selected fields against TG68K behavior. Motorola
conformance, deferred fetch faults, nested faults, external bus errors
and actual hardware remain open. The original baseline exercised invalid data only.

Additional gates: repeat the split store with a valid read-only leaf,
then jump to unmapped 1000 and require a fetch fault, repair and
execution of a marker instruction from physical 4000. Check that
unknown frame words stay confined to the internal replay log.

Run scripts/check-restart.sh ../mini for all twelve combinations. Both
paths passed with Icarus 12 and GHDL 5.0.1. The protected descriptor
401D maps the same destination as the repaired leaf. Fetch uses JMP
to 1000, stacked PC 1000 and SSW 5066. Require a physical instruction
fetch at 4000 after reading the frame and before the marker.

The pinned kernel declares rp_log without initialization (lines 501–502)
and serializes all 18 entries via fb_long (5235–5243). DE4–DFE hold
entries 4–17. In a temporary reference build, initializing rp_log to
A55A made every one of these 14 words A55A on the split store and the
test still passed. Keep the upstream sources untouched. Reject unknown
bits in all other frame words. This does not establish that stale log
contents are harmless across contexts. Review replay bounds and frame
exposure before OS testing. See the branch case below for speculative fetch cancellation.

Edge cases: MOVEM.W D0-D1 must commit one word on each side of the
boundary. A short branch at 0FFE must discard a speculative 1000 fault
without taking vector 2. With SSP 3E00, a second invalid page during
stacking must prevent all further writes. Observe bus inactivity separately
from architectural HALT.

Both paths passed all six cases. MOVEM.W stores 0011 at 0FFE and 0022
at 4000 with stacked PC 010C. BRA.S at 0FFE targets 0FE0 and must
reach CAFE after the invalid leaf read without any frame writes.
Nested stacking reads the invalid page-three descriptor and leaves
the bus idle for 256 cycles. The original SV trace required at least 250
unacknowledged fault samples on page three. This is a stalled fault
handshake. The original test did not exercise reset recovery.

Reset recovery gate: pass TG68K exc_seq explicitly to the independent
bridge. A translation fault while stacking must latch a distinct halt
state without a watchdog. Require 250 halted samples, no transactions,
then eight reset clocks, fetch a fresh PC at 0500 and write BEEF at
0602. The upstream comparison checks bus silence and reboot only.

Both CPU paths passed the reboot marker test. The independent bridge
also passed the latched-stop check. This is a bridge state, not a
measurement of a CPU HALT pin.
