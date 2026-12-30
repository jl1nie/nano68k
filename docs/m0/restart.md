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
and stall until f_ack for invalid/protected data accesses. The trace
requires a single acknowledgement at 1000. All 46 frame words must be
written once. Checked SR 2700, PC 0108, format/vector B008, SSW 0125,
fault address 1000 and pending word 3344. After handler repair and
PFLUSHA, require stack read at DA4 and exactly one resumed write before
CAFE at 0600. Suppressing repair in a temporary copy failed the frame
write guard. The initial reference trace had X words at DE4 through DFE.
Preserve unknown write data in the FIFO. Arithmetic warnings remain.
This fixture checks selected fields against TG68K behavior. Motorola
conformance, deferred fetch faults, nested faults, external bus errors
and actual hardware remain open. Only the invalid data case was exercised.
