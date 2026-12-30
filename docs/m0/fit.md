# Gowin fit and timing measurements

Post-route tool estimates, not board measurements. Taken 2026-12-30 with
Gowin V1.9.11.03 Education, GW2AR-LV18QN88C8/I7 (GW2AR-18C), Minimig
revision 484b1b9. Setup model: slow 0.95 V 85 C. One placement run per row;
no seed variation was explored. The tool reported no hold violations.

## Results

| Build | Target MHz | Fmax MHz | Worst setup slack ns | Setup violations |
|---|---|---|---|---|
| board, default effort | 27 | 25.068 | -2.853 | 56 |
| board, place 2 / route 2 | 27 | 27.398 | +0.538 | 0 |
| sweep, place 2 / route 2 | 16 | 26.243 | see note | 0 |
| sweep, default effort | 20.25 | 22.399 | +4.739 | 0 |
| sweep, place 2 / route 2 | 20.25 | 26.243 | +11.278 | 0 |
| sweep, place 2 / route 2 | 25 | 26.837 | +2.739 | 0 |
| sweep, place 2 / route 2 | 32 | 28.161 | -4.260 | 82 |
| sweep, place 2 / route 2 | 40 | 28.515 | -10.069 | 1887 |
| sweep, place 2 / route 2 | 50 | 28.633 | -14.925 | 3378 |
| sweep, place 2 / route 2 | 64 | 28.563 | -19.385 | 3793 |

Note: at 16 MHz the margin is 62.5 - 1000/26.243 = 24.395 ns.
The current design therefore tops out near 28 MHz. The 27 MHz margin is
thin: recheck it after every RTL change.

| Resource | Board | Sweep | Available |
|---|---|---|---|
| Logic (LUT, ALU, SSRAM) | 10231 (50%) | 10452 (51%) | 20736 |
| Registers | 2793 | 2782 | 15750 |
| CLS (27 / 16 MHz) | 6556 | 6649 | 10368 |
| BSRAM | 2 | 2 | 46 |
| DSP | 2 | 2 | 24 |

Synthesis hierarchy of the board build: kernel 6657 LUT, its ALU 1964 LUT,
and the bridge, ATC, walker, registers and TT together about 500 LUT.
The ATC maps to BSRAM. The walker, ATC and TT were retained. Retention of
every restart path was not audited in the netlist.

## Build changes behind these numbers

- probe.tcl selects place_option 2 and route_option 2. RTL is unchanged.
  Effort 1 gave the same placement result as 2; retiming gave no gain.
- The sweep previously failed placement (PR0003) because automatic
  LVCMOS18 ports ran out of compatible pins. sweep.cst sets LVCMOS33 on
  every port and assigns no locations. It is still not loadable on a board.

## Tang Console 138K estimate

Same m0_probe sweep, sources and tool, retargeted to
GW5AST-LV138PG484AC1/I0 (GW5AST-138C) with place 2 / route 2. Setup model:
slow 0.855 V 0 C C1/I0. No external RAM, video or board pins are included.

| Target MHz | Fmax MHz | Worst setup slack ns | Setup violations |
|---|---|---|---|
| 20.25 | 26.163 | +11.162 | 0 |
| 32 | 27.696 | -4.856 | 284 |
| 40 | 28.144 | -10.531 | 3108 |
| 50 | 27.297 | -16.633 | 3660 |
| 64 | 27.767 | -20.388 | 3896 |

At the 50 MHz target: Logic 10136/138240 (8%), registers 2782/139095,
CLS 6373/69120, BSRAM 2/340, DSP 4/298. No hold violations were reported.

The larger device adds capacity, not CPU clock speed. The critical path
follows essentially the same TG68K route as on Nano, about 36 ns. The
CPU targets above 20 MHz therefore need kernel timing work; see the
[timing policy](../roadmap.md#timing-policy). Caches and
a wider bus could use the spare capacity; neither has been evaluated.

To reproduce, in a scratch copy change the set_device part in probe.tcl
to the one above, set GW_DEVICE=GW5AST-138C and run the sweep. There is
no Console build target in the repository yet.

## Limits and next steps

The critical path is in the TG68K kernel: register file, address adder,
clkena_lw, ALU carry, trap decision, setexecOPC, then register file
write-back. MMU changes will not raise Fmax or save meaningful area.
Local, logically equivalent patches applied by prepare-tg68.sh are a
reasonable next step. Pipelining or microstate changes alter restart and
RTE timing and need an explicit reviewed decision first.

I/O paths have no delay constraints. The clock uses generic routing from
pin 4 (PR1014). No board was available, so LEDs and all other hardware
behavior remain untested.
