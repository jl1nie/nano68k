# M0 short descriptor walker

M0 record. Later additions (own supervisor root, PTEST, page flush, bus errors, TAS) are in
the [Nano hardware specification](../system/nano.md#mmu-and-exceptions).

Prototype subset for TC 80C0AA00 with a validated, unlimited short-table
root. Use physical byte addresses, 16-byte aligned table bases, 10+10
index bits and 12 offset bits. Only DT=2 then DT=1 is supported.
The controller selects the root and enforces limits before start.
Never route other configurations here.

Sample start, root, VA and write intent on an idle rising edge.
Hold each 32-bit descriptor request until ack, with error sampled on ack.
Require exclusive descriptor access through read-modify-write.
Synchronous reset aborts the transaction and requires bus reset.
Done pulses once. Status 0 permits ATC fill using PPN, accumulated WP,
M and cache inhibit. Other codes forbid fill (1 invalid, 2 protection,
3 bus error, 4 unsupported). No architectural fault frame is implied.

Set U on accepted descriptors and M on permitted leaf writes.
Skip unchanged stores. Reject a protected leaf write before leaf updates.
Earlier root updates persist on later failure. Check wait states, indices,
writeback data, WP inheritance, fault termination and reset with
scripts/check-walker.sh. Fault side effects need Motorola conformance
review before integration. The ATC retains CI on fill.
