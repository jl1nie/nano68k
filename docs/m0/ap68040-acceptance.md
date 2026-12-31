# AP68040 acceptance tests

Checks of our own before the CPU is imported for the 138K; see
[CPU selection](cpu-selection.md#before-import). CPU: AP68040 commit
b16aa6a43d8e92190f1669859884485b3b4ea14b, not vendored. The author's own programs already pass here.
These tests must not reuse them: programs, bus model and expected results are ours, written from the
MC68040 User's Manual and from what NetBSD 11.1 relies on.

## Method

- **Fault sweep.** A program of many instruction forms runs once with all pages mapped and leaves a memory
  and register image. Then it runs again and again, each time with one of its pages, code, stack or data,
  invalid or write-protected at first. A handler that follows the user's manual maps the page, completes the
  writebacks named in the frame, and returns. Every run must end with the same image. A device register
  that counts reads shows any access done twice that must not be.
- **Reference.** The image without faults must equal that of QEMU's 68040 for the same program.
- **Bus.** Our model answers after 0 to 15 random wait states, gives TEA for chosen addresses, and
  checks the protocol: signals held until TA, burst order, LOCK around TAS and CAS.

## Required behavior

1. Format 7 frames: fault address, SSW (direction, size, TM, ATC, MA) and writebacks are right for reads, writes,
   and accesses across a page boundary, first and second half.
2. Fault sweep passes for MOVE memory to memory, MOVEM both ways, predecrement and postincrement, read-modify-write
   instructions, TAS, CAS, bit fields, MOVE16, LINK/UNLK, JSR/RTS, MOVES, FMOVE and FMOVEM.
3. TEA gives an access error with ATC clear, also inside a line fill and on a table walk. A second fault while a
   handler starts halts the CPU only where the manual says so.
4. User code cannot read or write supervisor pages, or run privileged instructions; TTRs, PFLUSH variants and
   PTEST act as the manual says; used and modified bits are set, and never for a refused access.
5. Interrupts at random times, together with faults, change nothing in the image.
6. Copyback cache: device writes arrive in program order, and CPUSH makes memory equal to the cache.
7. A device changes memory below cached lines: reads give the old data until CINV or CPUSH (line, page, all), and the
   new data after it, for each of the 256 lines, and for code too.

Pass: every check, at 1:1 and 2:1 bus clock, on RTL. The routed netlist check follows with the 138K top level.
Each failure is recorded here with its cause, ours or the CPU's.

## Results

**2026-12-31: passed in RTL simulation**, for the original RTL and for the version adapted to Gowin. Command:

    scripts/check-ap68040.sh AP68040 [RTL]

| | |
|---|---|
| Frames, bus errors, protection, privilege, PTEST, PFLUSH, caches, device order | 245 checks, at 1:1 and 2:1 bus clock |
| Double faults: frame, vector or handler not readable | the CPU halts in all three |
| Fault sweep: 48 snippets, each at every position across a page boundary, 19 choices of missing or protected pages | 6,920 runs and 7,866 faults in each of five configurations, 0 failures |
| The configurations | write-through; copyback and uncached; 2:1 bus; up to 15 wait states; random interrupts; trace |
| 346 results without faults | the same as QEMU 10.0.13, with the exceptions below |
| Bus protocol violations | 0 |
| Requirement 7 on two CPUs broken on purpose (one way of four is not invalidated by CINV line and page, or by CINVA) | both fail |

QEMU damages unrelated registers in the ABCD, PACK, UNPK snippet, lacks CMP2 for the 68040 and does not report INEX2 of a storing
FMOVE. There the expected values were worked out by hand. QEMU's own fault sweep fails in five snippets, so only its
results without faults serve as a reference.

Four faults put into the CPU on purpose were all found: no MA bit, modified bit set by a refused write, wrong
condition codes in the frame, and bit field loads reported as reads. The second was missed at first. The injected
change had no effect; the checks were also made stricter.

**A write to a page that was only read before must still set the modified bit**, although the ATC already holds the page. Eight checks
cover this in supervisor and user mode and with TAS. They were added after QEMU was found to get it wrong
([details](../system/m138k.md#qemu-loses-the-modified-bit)). The CPU passes; a CPU changed to behave like QEMU fails three of them.

### Differences from a real 68040

- **The CPU repeats the whole instruction after any access error**, and leaves no writebacks except for MOVE16 and cache
  pushes. A MOVE from a device register to a missing page therefore reads the register twice, where a real 68040
  reads it once. Drivers must not copy straight from such a register to pageable memory. NetBSD's writeback code runs unchanged.
- MOVEM sets the CM bit and continues only with indexed and PC-relative operands. Others start again, with the same result.

### Not covered

The routed netlist; FPU exceptions and the software for missing FPU instructions; snooping and bus arbitration; 8 KiB pages,
which virt68k does not use; long random programs. Booting NetBSD 11.1 covers part of this.
