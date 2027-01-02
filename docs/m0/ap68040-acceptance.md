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

### FPU and FPSP

2027-01-02. Motorola's FPSP computes what the 68040's FPU leaves out, from the CPU's `FSAVE` frames. `os/netbsd/nano68k/fptest.c` tests this on NetBSD and found three faults of b16aa6a, the newest version then.
`tools/ap68040/fpu.patch` corrects them, `scripts/fetch-ap68040.sh` applies it, and `sim/ap040/fpu.S` (61 checks, part of `check-ap68040.sh`) fails without it.

| Fault | Cause | What the FPSP expects |
|---|---|---|
| Wrong results from single and double denormals in memory | the frame held the raw memory image, or an operand the hardware had normalized | the fraction in place, not normalized (`get_op.sa`) |
| No trap for an enabled exception of an emulated instruction | `FRESTORE` re-armed the exception only for instructions the hardware has | taken at the next FPU instruction (`gen_except.sa`) |
| **The machine stops** after an FPU store that takes an access error while its own write is suppressed (denormal, packed, signalling NaN) | the suppression stayed on, and all later stores were lost, those of the kernel's fault handler first | the handler's stores are made, and the instruction restarts |

The exponent the patch puts into the frame of a denormal is our choice: the FPSP overwrites it, and what a real 68040 writes there was not checked.

### Not covered

The routed netlist (see [netlist check](#netlist-check)); FPU exceptions beyond [the FPSP's use of them](#fpu-and-fpsp); snooping and bus arbitration; 8 KiB pages,
which virt68k does not use; long random programs. Booting NetBSD 11.1 covers part of this.

## Netlist check

Step A8 of the [138K plan](../plan-138k.md): does GOWIN EDA's netlist of the CPU behave as the RTL does?
Specification of `scripts/check-netlist040.sh`.

- **Netlist.** The routed one (`gen_verilog_sim_netlist`, `project.vo`) of `sim/ap040/netlist_top.sv`: `ap68040` with the
  constants the system ties to its inputs, built with the files and options of the real build. GowinSynthesis' own
  netlist (`.vg`) is encrypted by this edition and cannot be used. The surroundings of the real build are missing, so the
  memory and multiplier cells are compared by name with those under the CPU in the routed netlist of the whole system.
- **Programs.** `checks.S` at 1:1 and 2:1 bus clock and its three double faults (frames, MMU, privilege, caches, bus
  errors); the fault sweep, all 48 snippets at every fault position and page choice, which restarts instructions after
  MMU faults, with unsigned multiply and divide and FPU loads, stores, FMUL, FDIV, FSQRT and FMOVEM among them;
  `arith.S`, which adds signed multiply and divide, FADD, FSUB, FCMP, FABS and FNEG on 200 sets of operands. Sweep
  configurations: write-through; copyback with wait states and interrupts; 2:1 bus with up to 15 wait states and
  interrupts.
- **Equal.** The netlist drives the bus of the test bench and the RTL runs beside it with the same inputs. On every clock
  after reset the two must agree in TS, LOCK, LOCKE, RSTO, the data drive enable and halted; in a transfer also in
  address, R/W, size, type and modifier; for write data when driven. The netlist's memory images must also pass the
  judgement of `check-ap68040.sh`.
- **The check must be able to fail.** One changed bit in a truth table of the ALU's adder, and one in the predecoder's
  ROM, must be reported.
- **Cell models.** The vendor's simulation library uses statements Verilator does not support. Models of the cells the
  netlist uses are ours (`sim/ap040/gowin_cells.v`) and are compared with the vendor's in Icarus Verilog, in the
  configurations the netlist has and some others.

A pass is about logic only: no delays are simulated, so it says nothing about timing.

Command (about 20 minutes to build the netlist if none is given, then about 20 minutes on 24 threads; `CONFIGS=` leaves out the sweep: 2 minutes):

    scripts/check-netlist040.sh RTL [project.vo]

### Results

**2027-01-02: no difference found between the routed netlist and the RTL.** GOWIN EDA 1.9.11.03 Education, GW5AST-138C,
options of the system build, AP68040 as `scripts/fetch-ap68040.sh` makes it. The netlist has 58,606 cells.

| | |
|---|---|
| Cell models against the vendor's | 107,000 comparisons, 0 differ |
| `checks.S` at 1:1 and 2:1; the three double faults at both | 245 checks, 0 failed; the CPU halts |
| Fault sweep, write-through, copyback and 2:1 configurations | 6,920 runs and 7,866 faults each, 0 failed |
| `arith.S` | ends without an exception |
| Clock by clock, all 153 runs | 275,447,187 clocks, 0 differing |
| Two mutants, one bit each | both reported |

- The final script passed as a whole, sweep and `arith.S` included: 153 runs, 275,447,187 clocks, 0 differing, both mutants
  reported. An earlier full run had ended as failed for two faults of the script itself, since corrected. Several other single-bit mutants also survive `checks.S` and six snippets of the
  sweep: one run of these programs does not use every bit of the logic.
- **Against the whole system's routed netlist:** all 178 block RAM, ROM, distributed RAM and multiplier cells under the CPU
  have the same names, types, widths, modes and constant address bits, except one: one of the FPU's multipliers
  (`fpu/n2150_s3`) uses the output register of the DSP block there and not in `netlist_top`. That wiring was not
  simulated. The system's netlist has 474 flip-flops of the CPU as `DFFCE` with CLEAR tied low, where `netlist_top` has
  `DFFRE` with RESET tied low.
- A synthesis of `ap68040` with its inputs left open makes the translation caches' RAMs one bit wider than in the system;
  this is why the netlist is built with the system's constants.

### Warnings of the system build

| Warning | Where | Judgement |
|---|---|---|
| Latch inferred, 7 | CPU: locals of `always_comb` blocks | none in either routed netlist |
| Unmatched `translate_off`, 2 | CPU: `dmu` 330, `fetch` 302 | pairs nested in pairs, around simulation-only code |
| Expression truncated, 2 | CPU: `alu_slow` 141, `dmu` 964 | same width rules in simulation |
| Memory swept, 8 | CPU: `ram_d` of the translation caches | copies nothing reads |
| Net without driver, 1 | CPU: `sk_u.pc[31]` | the skid register, not built (`SKID` = 0) |
| Initial value of an output ignored, 5 | ours: `host_link.sv` | flip-flops start at 0 anyway; best removed |
| Two writes to a memory in a clock | our RTL, read by eye | none found: each array mapped to RAM has one writer per memory |

Truncated literals (EX3792), implicit declarations (EX3638), multiple drivers and black boxes: none.

### Not covered by the netlist check

Timing; the system's own netlist in simulation, and any logic outside the CPU; the sweep's `uncached` and `trace`
configurations and the one through `bus040` and the L2; FADD, FSUB and signed multiply and divide under page faults; FPU exceptions.
