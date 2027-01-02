# Roadmap and acceptance criteria

## Where things stand, 2027-01-01

**First board results, Nano 20K:** the M0 test and the boot ROM's tests of RAM, MMU and interrupts pass, at 16.2 and 20.25 MHz; at both clocks NetBSD starts from a card to a single-user shell, and X with twm, xterm, xclock and xcalc shows on HDMI; see [board results](system/nano.md#board-results). Nothing has run on a 138K. All other results are from simulation and from the tools' estimates after place and route.

| | Done | Open |
|---|---|---|
| Nano 20K, TG68K (M1, M2) | NetBSD 1.6.2 to a multi-user start, swap, text display, X server with xterm and twm, in simulation; circuits routed at 16.2 MHz; boot ROM tests, NetBSD to a shell, X and a [drawing benchmark](os/xdemo.md) on the board at both clocks | [portrait display](video/portrait.md) (720x1280, both directions; the circuit works on the board): console and X for it, then BitBLT; multi-user start, regression and swap tests and long runs on the board |
| 138K hardware (M3, M4) | AP68040, 128 KiB L2 cache, bus, interrupts, timer, serial port, SD controller, boot ROM, 720p display in four grays, [BitBLT](video/display138.md); routed together, with the [portrait display](video/portrait.md) and the keyboard and mouse circuit: 32.2 MHz against 25 MHz needed, 47% of the logic, 293 of 340 block RAMs | memory controller for the board's RAM, HDMI pins, [keyboard and mouse](system/input138.md) (circuit done in simulation and routed; USB core open) |
| 138K software (M3, M4) | NetBSD 1.6.2: start, restart, swap, card errors, full installation with login; X with twm, xterm, xclock and xcalc; scrolling a large window by one line takes 10 ms | keyboard and mouse driver not yet run with input |
| ku and TurboKu IDE (M4, M5) | first version of the IDE chosen: NeXT-like, four grays | everything: m68k backend, ABI, IDE |

The open work on the 138K, step by step with its tests: [138K work plan](plan-138k.md).

**Next, in this order.** The first three need no board.

1. [PC program](host/README.md): keyboard and mouse from the PC for both boards, kernel driver and X server. An [emulator](host/emulator.md) is on hold. The USB host core comes later.
2. m68k backend of the ku compiler for NetBSD 1.6.2 (ELF).
3. First version of the TurboKu IDE on the simulated machine.
4. With the board: pins, memory controller, HDMI, SD card and serial port, then the board tests of M1 to M4.

The project licence is still to be decided. AP68040 is under GPL-2.0 or later; a candidate for the USB core is under Apache-2.0, which goes together with version 3 of the GPL only.

## Milestones

Frequencies are operating CPU clock targets; RAM values are accessible physical RAM for the test profile, not a guarantee of a working OS.

| Milestone | Platform | CPU target | RAM profile | Result |
|---|---|---:|---:|---|
| M0 | Nano 20K | 16 MHz | on-chip test memory | CPU/MMU feasibility |
| M1 | Nano 20K, TG68K | 20 MHz | 8 MiB | CPU/MMU, new SDRAM subsystem and grayscale HDMI |
| M2 | Nano 20K, TG68K | 20 MHz | 8 MiB | Minimal NetBSD and remote X11 |
| M3 | Tang 138K, AP68040 | 25 MHz (33.75 MHz stretch) | 16/32 MiB | external RAM, stable NetBSD |
| M4 | Tang 138K | 25 MHz (33.75 MHz stretch) | 32/64 MiB | Native TinyX, on-target ku |
| M5 | Tang 138K | 25 MHz (33.75 MHz stretch) | 128 MiB | Standalone TurboKu IDE and self-hosting |
| M6 | Tang 138K | 40 MHz | 128 MiB | Optional tuning/stretch |
| S1 | Tang 138K, AE350 hard core | set by the chip | 1 GB | Side goal: Linux, with a GPU in the fabric |

RAM profiles are test targets. Verify installed capacity and memory interface on the 138K module before M3. If an 8 MiB kernel cannot boot after reasonable footprint tuning, move M2 to Tang Console without weakening the MMU or delaying the project. Do not treat M6 or S1 as a release blocker.

## Timing policy

On the Nano the CPU runs at a nominal 20 MHz. SDRAM bring-up starts at 16.2 MHz with 64.8 MHz memory; the latest [design](system/nano.md#results) has 14% margin at 20.25 MHz, but this varies between builds. Function comes before clock speed. The reference frequency is 20.25 MHz (27 MHz x 3/4). The CPU and MMU probe alone has about 11 ns of slack there on both devices; see [fit and timing](m0/fit.md). SDRAM and video use separate clock domains sized for their own bandwidth.

From M1 every timing gate requires, post-route:

- all clocks, generated clocks, resets, I/O and clock-domain crossings constrained or covered by a documented exception;
- no setup or hold violations;
- worst CPU-domain setup slack of at least 10% of the period.

The 138K targets follow the AP68040 fits in the [CPU selection](m0/cpu-selection.md): about 42 MHz is the measured ceiling. With its bus, L2 cache, devices, display and BitBLT it reaches 31.5 MHz (one run); without BitBLT it was 33.6 MHz. The slowest paths are inside the CPU. Pipelining or microstate changes need an explicit reviewed decision and a full fault-restart regression.

## M0 — CPU/MMU feasibility

- [x] Pin the exact upstream MiSTer core commit and licensing/provenance.
- [x] Identify VHDL files, dependencies, generics, memory and interface contracts.
- [x] Build a minimal 68030-mode wrapper with observable CPU and fault paths; avoid optimized-away logic.
- [x] Run Gowin Education synthesis and place/route for GW2AR-LV18QN88C8/I7.
- [x] Record tool version, configuration, warning list, LUT/FF/BSRAM/DSP/PLL/I/O, timing and critical paths.
- [x] Produce a repeatable script, simulation smoke test and go/no-go report. Measure clock sweep; do not claim timing based on synthesis only.
- [x] Decide whether enough capacity remains for memory, I/O and video. If not, evaluate compatibility-preserving optimization or revised hardware scope.

Gate: minimal configuration runs a CPU/MMU smoke test and meets 16 MHz post-route timing with a credible resource path to the complete system.

Result: conditional go. See the [M0 report](m0/report.md). Board tests remain open.

## CPU selection gate

Passed 2026-12-30: AP68040 on the 138K, TG68K with the original MMU on the Nano. Do not restructure the TG68K kernel. Our own restart, fault and privilege tests [passed](m0/ap68040-acceptance.md#results) on RTL 2026-12-31.

- [x] Compare TG68K as is, TG68K with timing changes, other open cores and an original core on MMU, fault restart, clock ceiling, licence and effort. See the [comparison and proposal](m0/cpu-selection.md).
- [x] Measure how far local TG68K patches move Fmax (about 30 MHz; equivalence not verified, not pursued).
- [x] Record the CPU decision.
- [ ] Decide the project licence.

Gate: a reviewed decision before CPU-dependent M1 work.

## NetBSD platform gate

This follows CPU selection and precedes the M1 memory map and peripheral specs, because an existing platform contract would fix the interrupt controller, timer, console and storage interfaces.

- [x] Nano: NetBSD 1.6.2 with a new port `nano68k` based on luna68k, decided 2026-12-30.
- [x] Nano: list the devices and interfaces in the [hardware specification](system/nano.md).
- [x] 138K: order of candidates, decided 2026-12-31. First NetBSD 11.1 following the virt68k platform; if it is too slow at 25 MHz or fails on the AP68040, 1.6.2 with nano68k moved to the 68040. A 1995 release (1.1) only if period fidelity matters more than the existing work.
- [x] 138K: **NetBSD 1.6.2 too, decided 2026-12-31**, with the Nano's port [extended to the 68040](os/nano68k-port.md#the-same-port-on-the-138k). In the whole-system simulation at 25 MHz
  it finds its devices 0.86 s after reset and gives a single-user shell at 5.3 s; a second `ls /` takes about 0.1 s. 11.1 needs 7.0 s to its devices, 24 s to a shell with login, and 0.6 s for `ls /`. 1.6.2 also has our X server. 11.1 stays
  as a record and a second check of the hardware; its work ends here.
- [x] 138K: [AP68040 acceptance tests](m0/ap68040-acceptance.md#results), on RTL.
- [x] 138K: [devices virt68k needs](system/m138k.md), with a proposal for the board.
- [x] 138K: [device specification](system/m138k-devices.md): interrupts, time, serial port, SD card, boot ROM.
- [x] 138K: device circuits, each tested in simulation ([results](system/m138k-devices.md#results)), kernel drivers, and [NetBSD 1.6.2 on the whole system](os/nano68k-port.md#the-same-port-on-the-138k).
- [x] 138K: NetBSD 11.1 on the AP68040 in simulation, with a speed estimate. [Result](system/m138k.md): it runs, but too slowly for daily use.
- [x] Nano: measure a reduced NetBSD 11.1 in 8 MiB on an emulator. [Result](os/netbsd-8mib.md): it runs with swap but at the limit, and a full boot is estimated at 8 to 16 minutes.
- [x] Nano: measure older releases the same way. [Result](os/netbsd-old.md): the stock NetBSD 1.6.2 kernel completes the workload in 7.75 MiB without swap.
- [x] Nano: build the NetBSD 1.6.2 tools and a luna68k kernel on a current host. [Result](os/netbsd-1.6.2-build.md): it builds and a kernel boots; the FPU emulator must be replaced by the newer one.
- [x] 138K: the candidate's CPU, MMU and FPU support, devices and boot protocol, shown by running it in the whole-system simulation.

Gate: a recorded port decision with the list of devices and interfaces M1 must implement. Passed for the Nano and, on 2026-12-31, for the 138K.

## M1 — Verified CPU/MMU and SDRAM on Nano

- [x] Define memory map, timer, IRQ, boot ROM, UART and SD card before coding: [Nano hardware specification](system/nano.md).
- [x] Step 1: [MMU additions and bus errors](system/nano.md#results), in simulation and routed.
- [x] Step 2: interrupts, timer and UART, in simulation and routed.
- [x] Step 3: SD card and boot ROM, in simulation and routed.
- [x] Step 4: [nano68k kernel](os/nano68k-port.md), to a working shell in simulation.
- [x] Step 5: [text display](os/nano68k-port.md#display), in simulation.
- [x] Step 6: [X server](os/xserver.md) with the official xterm and twm, in simulation; keys come over the serial port.
- [x] Specify, simulate and route the [SDRAM controller and arbiter](memory/sdram.md).
- [ ] Check its assumed device timing against the GW2AR data sheet.
- [x] Connect the TG68K bus and run a [boot program](memory/cpu-bus.md) with translation in simulation.
- [x] Reduce the cycles spent per CPU transfer with a [cache](memory/cache.md): long copy from 1.5 to 4.0 MB/s in simulation.
- [ ] On hardware, verify address/byte lanes, refresh, reset, CDC, random/burst transfers and all 8 MiB with hardware stress tests.
- [ ] Differential test CPU and MMU, including fault frames, exception return, and multi-access instruction replay. 
- [ ] Execute fault/restart, supervisor/user isolation and ATC invalidation hardware tests.
- [ ] Close timing at 20 MHz under the timing policy and measure latency/throughput.

Gate: reproducible, fault-correct, deterministic system with full 8 MiB and stable serial test access.

## M2 — NetBSD and remote X11

- [x] Implement the machine-dependent interfaces, boot and storage chosen at the NetBSD platform gate, in simulation.
- [ ] Boot kernel, mount root, run shell, fork/exec/wait, mmap, memory protection and swap stress. Done [in simulation](os/nano68k-port.md#results), with a normal multi-user start; hardware is open.
- [ ] Verify m68k ABI with known programs, including integer and floating-point behavior.
- [ ] Run xterm and simple X11 applications on a host X server, verifying big-endian protocol and transport.
- [ ] Target 20 MHz; record working set and timing. If RAM is insufficient, move to M3 and revisit the 8 MiB profile later.

Gate: successful userland execution and remote X11; no requirement to force a modern full NetBSD distribution into 8 MiB.

## M3 — Tang 138K, AP68040 and external RAM

- [ ] Implement a board-specific memory PHY/controller and interconnect adapter.
- [ ] Qualify initialization, read/write calibration, refresh, clock crossing, temperature/time stability and 128 MiB addressability.
- [ ] Boot/test with 16, 32, 64 and 128 MiB accessible RAM profiles.
- [ ] Measure bandwidth/latency; close timing at 25 MHz under the timing policy. Treat 33.75 MHz as a stretch target, not a gate.
- [ ] Qualify AP68040 with our own restart, fault, bus error and privilege tests before import. RTL [passed](m0/ap68040-acceptance.md#results); the routed netlist waits for the 138K top level.

Gate: stable NetBSD, with measured memory scaling and documented performance.

## M4 — Native graphics and compiler

Decided 2026-12-31: 1280x720 with **2 bits a pixel, four grays**, as on the Nano; 8 bpp is no longer the first target. A [BitBLT circuit](video/display138.md) (copy, fill, glyphs) is needed: one line of scrolling in a large window takes 79 ms without it and 10 ms with it (simulation, 25 MHz).

- [x] Implement 720p video DMA, palette, line buffers and framebuffer mapping, in simulation and routed. HDMI output on the board is open.
- [x] Fill and copy with a [BitBLT circuit](video/display138.md), used by the X server, in simulation and routed.
- [x] Validate the Nano's X server with a 2 bpp framebuffer and existing X11 applications (xterm, twm, xclock, xcalc), in simulation.
- [ ] Add input, keyboard and mouse ([138K plan](system/input138.md)); the final desktop must not require a host.
- [ ] Port ku backend and NetBSD ABI/ELF target; run common language conformance and differential tests against the host compiler.
- [ ] Bootstrap and run ku on the target; validate deterministic self-hosting (compare normalized build artifacts if timestamps or paths differ).
- [ ] Close timing at 25 MHz on the complete board design (33.75 MHz is a stretch target); measure desktop and compiler workloads in the 16/32/64 MiB profiles.

Gate: local X desktop and native compiler successfully build and execute a nontrivial ku project.

## M5 — Personal development workstation

First version, decided 2026-12-31: a NeXT-like look in four grays with file list, editor, F9 build, F4 run and a jump to the line of an error. The rest below comes later.

- [ ] Native TurboKu IDE with file tree, editor, tabs, syntax highlighting, source-linked diagnostics, F9 build, F4 run and terminal.
- [ ] Add semantic navigation and a usable debug workflow; no host is required to edit, compile, test, run or diagnose a program.
- [ ] 128 MiB available; prove memory integrity, protected process behavior and stable display at 25 MHz, or 33.75 MHz if reached.
- [ ] Demonstrate compiler self-hosting and an end-to-end edit/build/run session on real hardware.
- [ ] Target 100 ms p95 key-to-display latency under normal interactive load and a 120 s compiler self-rebuild as provisional goals; record controls and revise explicitly if the first baseline disproves them.
- [ ] Record peak RSS, real time, page faults and swap activity; normal full-RAM development should not depend on continuous swap.
- [ ] Publish reproducible build scripts, boot image instructions, pin/clock specs, test results and any open limitations.

Gate: standalone development workstation, not merely a screenshot or successful boot.

## M6 — Optional performance tuning

- [ ] Characterize the post-route clock sweep toward 40 MHz; tune measured critical paths and cache/memory stalls.
- [ ] Re-run complete regressions and mixed video/CPU stress after each optimization.
- [ ] Only claim achieved operating frequency after stable hardware tests with timing closure.

## S1 — Side goal: Linux on the AE350

A separate bitstream for the same board, started after the M3 memory and display blocks work. See the [plan](ae350-linux.md).

- [ ] Linux from SD to a shell, with timing closed.
- [ ] 720p console.
- [ ] 2D engine, shared with the 68040 workstation.
- [ ] 3D engine, optional.

## Historical memory profiles

| Profile | Objective |
|---|---|
| 8 MiB | Minimal UNIX or recovery/headless configuration |
| 16 MiB | Aim to open and operate a local X11 desktop and TurboKu editor; measure, do not force compiler phase partitioning |
| 32 MiB | Aim for normal compiler/IDE operation |
| 64 MiB | Comfortable compilation + other applications |
| 128 MiB | Full workstation, no artificial ku compiler limits |

The 16 and 32 MiB profiles reflect the era, not a compatibility promise. Preserve correctness first. If the contemporary kernel and X server require more RAM, report the actual minimum and keep the full configuration available.
