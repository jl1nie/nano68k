# Work plan for the Tang Console 138K

[日本語](ja/plan-138k.md)

2027-01-02. **Status: plan.** It orders the open work of M3 to M5 in the [roadmap](roadmap.md), whose gates stay in force. Nothing has run on a 138K; a board is expected soon (the user, 2027-01-02).
Every result below is from simulation or the tools' estimates after place and route.

## Where it starts

| | State |
|---|---|
| CPU | AP68040, not in this repository; our [acceptance tests](m0/ap68040-acceptance.md) pass on RTL, the routed netlist is not checked |
| System | L2, bus, devices, SD, boot ROM, display in both orientations, BitBLT, keyboard and mouse queue: each tested, and [routed together](video/portrait.md) |
| Clock | 32.2 MHz against 25 MHz needed, if the tool is asked for 33.75 MHz. Asked for 25 MHz it stopped at 24.74 MHz. The slow paths examined are inside the CPU |
| Size | 47% of the logic, **293 of 340 block RAMs** |
| Software | NetBSD 1.6.2 with login, swap and X in landscape; text console in portrait |
| Missing | DDR3 controller, HDMI output, clocks, pins, USB core, a run of the keyboard and mouse driver, everything on the board; the ku backend and the IDE |

## Decisions

1. **Run at 25 MHz, constrain at 33.75 MHz.** 33.75 MHz as an operating clock is work after M3, never a condition for it.
2. **Block RAMs before new circuits.** 47 are left, and the USB core and the DDR3 controller still have to fit.
3. **Gowin's DDR3 IP first, behind our own line port.** The installed Education 1.9.11.03 contains it and lists GW5AST-138C. Whether it generates, routes and calibrates is the first thing to find out.
   Specified in [ddr3.md](memory/ddr3.md). If it fails, or its licence does not go with a GPL CPU, we write or choose another controller; nothing above the line port changes.
4. **One new thing at a time on the board**, each with its own small bitstream. On the Nano the SD card and the HDMI output failed in ways no simulation had shown.
5. **Keyboard and mouse come from the [PC program](host/README.md) first**, decided 2027-01-02. The USB core follows before M5, which must work without a host.
6. The CPU is not changed for speed without a reviewed decision and the full acceptance run.

## Part A: without a board

| | Work | Needs | Done when |
|---|---|---|---|
| A1 | **Block RAMs.** See [below](#a1-block-rams) | – | at most 255 after placement, same checks pass, CPU clock no lower |
| A2 | **Repeatable timing.** At least three placement settings of the whole system | A1 | each reaches 27.8 MHz (10% slack at 25 MHz), no violations; script and reports recorded |
| A3 | **DDR3.** Specification `docs/memory/ddr3.md`; generate the IP; bridge from the 256-bit line port to it with the clock crossing | – | bench with random traffic, refresh and latency against a model, broken variants caught; routed with the system, no violations |
| A4 | **Board top** `boards/console138k`: PLLs for CPU, pixel, serialiser, USB and DDR3; reset; HDMI output; pins from the schematic or two agreeing sources | A3 for DDR3 | a complete bitstream with constrained pins and crossings meets A2's limits |
| A5 | **Keyboard and mouse from the PC:** steps H1, H2 and H5 of the [PC program](host/README.md#order), tried on the Nano first | – | its acceptance points 1 to 3 on the 138K system |
| A6 | **USB core, after B8:** [four points](system/input138.md#usb-side) before it is adopted | A1, permission to run its tests | a keyboard and a mouse model at the wires reach NetBSD; two copies routed |
| A7 | **Software left from the Nano:** X in portrait and the quick text on the N138 system; card image for the 138K | – | check-xserver.sh in both orientations; the image starts in the whole-system bench |
| A8 | **Netlist check of the CPU** | A2 | a chosen part of the acceptance tests passes on the routed netlist |
| A9 | **Test bitstreams** for part B: clocks and serial port, test picture, memory test | A3, A4 | each routed, and simulated as far as possible |

### A1: block RAMs

Placement uses more block RAMs than synthesis reports, and each wide buffer that was added cost exactly twice its number:

| Routed system | Synthesis | Placed | Added by this step: synthesis, placed |
|---|---:|---:|---|
| No display | 202 | 215 | – |
| + display | 211 | 233 | 9, 18 |
| + BitBLT | 219 | 249 | 8, 16 |
| + portrait, keyboard and mouse | 241 | 293 | 22, 44 |

The L2 cache routed alone did not grow (69 and 69); its data memories are 8 bits wide. The likely cause is the word width: a block used with 32 bits seems to take two places. This is an inference from the counts.
Whether 16 bits take one place is not known. A small test settles both first.

- The line buffers of `scan_fetch` and `blit` are at most 16 words deep: move them to distributed RAM. Expected: about 32 fewer.
- The strip buffers of `portrait` are 2560 words of 128 bits: use blocks of 1024 x 16. Expected: 24 instead of 40.
- Together that would give about 245. If the cause is another, this estimate falls.

#### A1 results

2027-01-02, Education 1.9.11.03, GW5AST-138C. **245 of 340 block RAMs after placement: the target of 255 is met.**

The test first: eight memories each, simple dual port. Synthesis counts 8 in every case. After placement 512 x 32, 256 x 32 and 512 x 36 count 16 (one or two clocks);
1024 x 16, 1024 x 18 and 2048 x 8 count 8; ROMs of 512 x 32, 1024 x 16 and 2048 x 8 count 8. So a simple dual port RAM used with 32 or 36 bits takes two places. Eight memories of 16 x 32 became distributed RAM without being asked.

Changes: the buffers of `scan_fetch` and `blit` are marked as distributed RAM; `portrait` has three banks of 1024 words for 128 bits and keeps its five banks of 512 for the Nano's 32.

Routed whole system, one run each, constraint 33.75 MHz, same source but for the three files (keyboard and mouse from the serial line included, so "before" differs from the table above):

| | Before | After |
|---|---:|---:|
| Block RAMs: synthesis, placed | 241, 293 | 229, 245 |
| Logic units / registers | 65,017 / 18,879 | 65,549 / 18,872 |
| RAM16 (distributed) | 706 | 834 |
| CPU clock limit | 31.7 MHz | 32.4 MHz |
| Pixel clock limit, 74.25 needed | 103.9 MHz | 125.4 MHz |
| Setup violations against 33.75 MHz, all CPU clock / hold | 66 / 0 | 103 / 0 |

Every path meets the 25 MHz that is needed; none of the runs meets the constraint of 33.75 MHz itself. One run does not separate 31.7 from 32.4 MHz from the spread of placement (A2).
The Nano's build (video81) is unchanged: 20 of 46 block RAMs, 15,137 logic units, 5,416 registers and the same clock limits, no violations.
check-video.sh (without the Gowin library), check-display.sh, check-blit20.sh, check-system.sh and check-boot040.sh pass. Not done: a simulation of the synthesised netlist, and the NetBSD benches.
Placement still counts 16 more than synthesis; those memories were not looked for, as the target is met.

#### A2 results

2027-01-02, Education 1.9.11.03, GW5AST-138C, the whole system of A1 without DDR3 and board pins, constraint 33.75 MHz, one run per placement setting:

| `place_option` | 1 | 2 | 3 |
|---|---:|---:|---:|
| CPU clock limit, MHz | 30.0 | 32.4 | 35.1 |
| Pixel clock limit, MHz (74.25 needed) | 135.2 | 125.4 | 152.4 |
| Setup violations against 33.75 MHz / hold | 1458 / 0 | 103 / 0 | 0 / 0 |
| Placed block RAMs | 245 | 245 | 245 |

All three are above the 27.8 MHz that A2 asks for. Each setting is still only one variation, as a seed would be, and DDR3 and the pins are not in these runs (A4).
Reports: `a2-p1`, `a1-new` (setting 2) and `a2-p3` in the Gowin work directory, each `run/impl/pnr/project_tr_content.html`.

#### A3 results

2027-01-02. Bridge and memory test pass in simulation (17 broken bridges caught) and are routed with Gowin's IP: no setup or hold violation with the clock groups the IP needs, CPU side 53.9 MHz, `clk_out` 103.9 MHz for 100 needed, 32 block RAMs.
With A1's 245 that would be about 277 of 340, not yet routed together (A4). Details and what the constraints do not cover: [ddr3.md](memory/ddr3.md#results). Calibration and everything else on a board is untested.

#### A9 results

2027-01-02. The test circuits T1 (clocks, serial port) and T2 (HDMI picture) pass in simulation, 13 broken variants caught, and are routed without violations; with the memory test of A3 all three circuits for B2 to B4 exist. Untested on a board; [details](system/console138k.md#results).

#### A4 results

2027-01-02. The board top T4 passes in simulation (11 broken variants caught) and is routed: no violation in the 50 MHz, DDR3 and pixel clocks and no hold violation; CPU clock 31.9 MHz, above the 25 needed but below the constraint of 33.75 (93 endpoints); 277 of 340 block RAMs. Untested on a board; [details](system/console138k.md#t4-the-computer).

#### A7 results

2027-01-02. Card images for the 138K are built by `os/netbsd/xnano/card138.sh`; [what is on them and the steps B5 to B8](system/console138k.md#software-for-the-board). Label, boot image and both file systems check on the host.
In the whole-system simulation with 128 MiB, 25 MHz and memory latency 16, `n138.img` starts the kernel (input and display attach), mounts its root and runs `/etc/rc` to "Building databases" at 13.8 s with no bus error;
the run ended at 20 s, before the login prompt. Its script reported FAIL: it expected two attach lines in the wrong order. X in portrait, quick text and BitBLT are in the kernel and `Xnano` of the image, but
**`check-xserver.sh` was not run on the N138 system**, so A7's first condition is not met; that is left to B8. Open for B5 and B6: the CPU's acceptance programs do not run from a card, and ROM and driver use four SD lines only.

#### A8 results

2027-01-02. The routed netlist of the CPU alone, with the constants the system ties to it, matches the RTL clock by clock on the acceptance programs. Not covered: timing, the rest of the system, FPU exceptions; [netlist check](m0/ap68040-acceptance.md#netlist-check).

With `RAM_MIB=16` the system routes as well: CPU 31.7 MHz, `clk_out` 100.2 MHz for 100 needed (109.4 in the run for 128 MiB), 277 block RAMs. The slowest path there was our own counter of 50 ms in `ddr3_bridge`, since split in two.

**The present circuit**, routed once with that change and with the [CPU's FPU fixes](m0/ap68040-acceptance.md#fpu-and-fpsp), 128 MiB: CPU 32.0 MHz (162 endpoints miss 33.75, none of the other clocks or hold), `clk_out` 119.1 MHz with the slowest path inside Gowin's IP, pixel 101.0 MHz, 277 block RAMs.
The netlist of the fixed CPU was compared again: 275,447,187 clocks, none differ. Work directories `b2-system.NMgZnN` and, for the memory test alone (no violation, `clk_out` 125.7 MHz), `b2-ddrtest`.

## Part B: on the board

Each step starts only when the one before has passed. Results go into `docs/system/console138k.md`.

| | Step | Passes when |
|---|---|---|
| B1 | Inspect and identify: chip, DDR3 parts, schematic, JTAG, serial bridge. Save the factory flash content before any write | part numbers agree with the constraints, or those are corrected |
| B2 | Clocks, reset, serial port | measured clock rates are right; 1 MB each way without an error |
| B3 | HDMI test picture, landscape and portrait | upright and steady for an hour on the user's monitor |
| B4 | DDR3 alone: calibration, all 128 MiB, address and byte lanes, refresh, with the display reading | 8 hours without an error, 20 cold starts; latency and bandwidth recorded |
| B5 | CPU with boot ROM and L2 on DDR3; our CPU tests from the card or ROM | all pass at 25 MHz |
| B6 | SD card: several real cards, 1 and 4 lines, errors, removal | reads and writes compared; recovery works |
| B7 | NetBSD: single user, `regress`, `swap`, file check, reboot, then a normal start with login; 16, 32, 64 and 128 MiB | all pass; times compared with the simulation |
| B8 | X in both orientations with the PC's keyboard and mouse, `xgray`, `xspeed`, `xtext` | the user finds the picture right; times recorded |
| B9 | Later, with A6: USB keyboard and mouse at both sockets, pulled out and put back | acceptance point 5 of [input138](system/input138.md) |
| B10 | Circuit in flash, start without a PC, mixed load for 24 hours | no crash, no wrong data, no black picture |

**B1 to B7 and the soak of B10 close M3.** B8 is the hardware part of M4, B9 belongs to M5.

## Part C: ku and the TurboKu IDE

Independent of the board until C4; the Nano can run the early tests, if the Nano's 8 MiB or the lack of a 138K gets in the way, the [emulator](host/emulator.md), now on hold, is decided again.

| | Work | Done when |
|---|---|---|
| C1 | Specification of the m68k ABI, ELF output and runtime for NetBSD 1.6.2 | calls to and from C agree with GCC in both directions |
| C2 | ku backend, cross-compiling on the host | common conformance tests pass on the simulated 138K and on the Nano |
| C3 | The compiler runs on NetBSD/m68k and compiles itself | second and third generation are identical |
| C4 | First IDE: file list, editor, F9 build, F4 run, jump to the line of an error, in four grays | a small project is written, corrected and run on the board without a host |
| C5 | Terminal, highlighting, debugging, the measured goals of M5 | gate of M5 |

## Part D: later, optional

- **33.75 MHz.** First placement settings after A1. Then one more register around the data cache's addresses, where the slow paths of the 25 MHz run were; that touches restart after faults and needs decision 6.
- Larger first-level caches: the [model](system/m138k.md#memory-latency-and-caches) predicts more from them than from anything else, but they need block RAMs and change the CPU. Decide after B4 has measured the memory.
- High-speed SD, Linux on the AE350 (S1).

## Order

```
A1 -> A2 -> A8
A3 -> A4 -> A9 -> B1..B7 -> B8 -> B10
A1, B8 -> A6 -> B9
A5, A7 ----------------> B7, B8
C1 -> C2 -> C3 ----------------> C4 -> C5
```

Start with **A1 and A3**: they decide whether everything fits. A5 and C1 can run beside them. Without a board the plan goes on to A9 and C3.

## Risks

| Risk | Seen first in | Answer |
|---|---|---|
| Too few block RAMs for DDR3 and USB | A1, A3 | buffers as above; then a smaller L2, 64 KiB, which frees about 32 |
| DDR3 IP does not generate, route or calibrate, or its licence does not fit | A3, B4 | another controller behind the same line port |
| 25 MHz lost when DDR3, pins and USB are in | A2, A4 | placement settings; then fewer features in one build; CPU changes last |
| Pins known only from other projects | B1 | no output is driven before the pin is confirmed |
| The CPU is young, with one main author | A8, B5 | our own tests on netlist and board; the version stays pinned |
| DDR3 latency above the simulated 16 clocks | B4 | the L2 was chosen for this; measure, then part D |

## Open decisions for the user

1. Answered 2027-01-02: a Console with the 138K module is about to arrive. Parts A and C do not wait for it.
2. Not urgent any more: may the tests of the USB core be run, which needs a Docker image with a RISC-V compiler?
3. The project licence. AP68040 is under GPL-2.0 or later, the USB core under Apache-2.0, the DDR3 IP under Gowin's terms. This must be settled before bitstreams are published.
