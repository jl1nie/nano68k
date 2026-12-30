# CPU selection: comparison and proposal

2026-12-30. **Status: accepted.** Fit figures are Gowin
V1.9.11.03 Education post-route estimates and test results are RTL
simulation. No board has been available. "Author" marks a claim from the
upstream project that we have not reproduced.

## Decision

1. **Tang Mega 138K, the final target: adopt [AP68040](https://github.com/apolkosnik/AP68040)**,
   pinned to commit b16aa6a, with 25 MHz required and 33.75 MHz as a stretch.
2. **Nano 20K: keep TG68K** with the original MMU bridge at 20.25 MHz, as a
   small grayscale workstation. Nothing else we measured fits. The CPU and HDMI
   prototype [routes](../video/scanout.md#fit) with SDRAM, and in simulation the CPU [draws through it](../memory/cpu-bus.md).
3. Reject AP68030, WF68K30L and an original core for now.

Import of AP68040 waits for the checks at the end of this page. If maintaining
two CPUs proves too costly, drop item 2, not item 1.

## Comparison

| | TG68K + our MMU | TG68K, modified | AP68040 | AP68030 | WF68K30L | Original core |
|---|---|---|---|---|---|---|
| Class | 68030 subset | same | 68040, pipelined | 68030 | 68030 without MMU | open |
| MMU | 4 KiB pages, global flush only | same | built in | built in | none | to write |
| FPU | none | none | built in | coprocessor port | none | to write |
| Caches | none in our configuration | same | 4 + 4 KiB | 256 + 256 bytes | none | to write |
| Fault restart | six cases pass, RTL and netlist | must be re-verified | author's tests pass here | not tested here | RTE ignores the SSW | to write |
| Fmax, 138K | about 28 MHz | not measured | 42.0 MHz | no result: 3,338 nets unrouted at a 40 MHz target | not measured | unknown |
| Logic, 138K | 10,136 (7%) | similar | 49,501 (36%) | 44,368 (32%) | not measured | unknown |
| Nano 20K | 10,231 (49%), 27.4 MHz | about 29 MHz | does not fit | needs 44,119 of 20,736 | not measured | unknown |
| Licence | LGPL/GPL 3 or later | same | GPL 2 or later | GPL 2 or later | CERN OHL 1.2 | ours |
| OS evidence | none for our MMU | none | NetBSD/amiga boots (author) | none found | none found | none |
| Remaining work | missing MMU functions, FPU | plus kernel restructuring | bus adapter, own verification | not pursued | MMU and restart | largest |

WF68K30L was judged from source only.

## AP68040 evidence

Fits on GW5AST-138C, placement and routing option 2:

| Target | Fmax | Worst setup slack | Violations |
|---:|---:|---:|---:|
| 33.75 MHz | 36.353 MHz | +2.122 ns | 0 |
| 40 MHz | 40.002 MHz | +0.002 ns | 0 |
| 60 MHz | 42.008 MHz | -7.138 ns | 10,173 |

The CPU uses 138 of 340 block RAMs and 21 of 298 DSP blocks. At 49,501
logic units it would take 83% of a 60K device, so 60K is not a practical
target. The 40 MHz result has no margin, and the 33.75 MHz
run has 7.2%, below the 10% [timing policy](../roadmap.md#timing-policy). The
tool stops once a target is met: the netlist routed for 40 MHz would have about
4.6 ns (15%) at 33.75 MHz. Constrain above the operating clock.

Upstream RTL does not map well to Gowin as is. The fits use a local
adaptation: declarations moved before use, byte-wide write-through block
RAMs, and distributed RAM for the register file.

Tests: the author's 83 regression programs, each under five bus
configurations, passed 415 of 415 runs on both the original and the adapted
RTL, with identical cycle counts. The 65,536-word decoder check passed on
both. Limits of this evidence:

- The tests are the author's, not independent. They ran on RTL, not a netlist.
- vasm was unavailable, so the sources were translated for GNU as.
- Verilator 5.020 and 5.032 at -O3 made the bench miss its completion write.
  Results are from a build with optimization off.
- The larger cputest comparison was not run. Author: 3,778 of 3,801 sampled
  slices pass.
- The project is young, public since August 2026, with one main author.

## Why AP68030 does not fit the Nano

It needs 44,119 logic units against 20,736. Replacing its MMU with ours does
not help: in the 138K synthesis the MMU is 3,464 LUTs, while the instruction
core alone is 28,778.

## TG68K timing changes

Single Nano runs at a 32 MHz target gave 29.1 MHz with a separate CHK
compare. A non-functional carry cut reached 31.6 MHz. Equivalence was not
verified. Local patches therefore stop near 30 MHz, and 40 MHz or more would
need a restructured kernel.

## Consequences

- **Milestones.** M1 and M2 on the Nano no longer prove the final CPU, so
  M3 repeats CPU qualification on the 138K.
- **MMU.** The 68030 and 68040 differ in tables, fault frames and MMU
  instructions, so each board needs its own NetBSD pmap and trap
  verification. SDRAM, video, UART and storage blocks can be shared.
- **Licence.** AP68040 is compatible with GPL 3 through "or later", as is
  TG68K. Decide the project licence after this choice. This is an engineering
  reading, not legal advice.

## Before import

1. Run fault restart, nested fault, bus error and privilege cases of our own,
   on RTL and on the routed netlist. RTL: [passed](ap68040-acceptance.md#results) 2026-12-31; netlist open.
2. Specify and test the bus adapter to the SDRAM/DDR3 arbiter.
3. Offer the Gowin adaptation upstream or carry it as a recorded patch.
