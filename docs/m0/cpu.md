# M0 CPU boundary smoke test

M0 record. Later additions (own supervisor root, PTEST, page flush, bus errors, TAS) are in
the [Nano hardware specification](../system/nano.md#mmu-and-exceptions).

Run scripts/check-cpu.sh ../mini with the upstream.md clone, Bash, GHDL,
Icarus and GNU timeout on Linux. Replace only the architecture of the
pinned MMU in temporary simulation files. Exchange settled logical signals
before each rising edge and return physical read data after address decode.
Use the same PMOVE program and physical write assertions as check-m0.sh.
Require a descriptor read at 2004 before 4300/4302 receive 80C0/AA00.

The synthesizable SV bridge mirrors stable CRP, TT0/1 and TC changes
while holding the kernel. Disable paired transfers. Transfer descriptor
high word first, advancing only on p_ack. Hold the translated beat until
ack. Assume no bus errors and exclusive memory. Halt on unsupported
commands or unsupported translation errors. Reset both sides together.
The FIFO shim is simulation-only. Global flush only. No PTEST or selective PFLUSH, FD, RMW, general exception
delivery or restart support. Do not use this path for OS execution.

GHDL 5.0.1 and Icarus 12.0 passed with descriptor read 2004 and writes
4300=80C0 and 4302=AA00. Changing 4019 to 5019 in a temporary fixture
produced 5300=80C0 and failed the address assertion. The CPU run emitted
15,030 unresolved arithmetic warnings. The link forces reset on the
first exchange, converts metavalue inputs with to_01 and samples once
per cycle. It assumes stable logical signals during stall and a 62.5 ns
test clock. This establishes functional evidence for the fixture only.
Native mixed-language elaboration, physical timing and CPU wait states
remain unverified. The bridge treats a held global flush as one request.
See [restart](restart.md) for the additional data fault fixture.
