# M0 go/no-go report

2026-12-30. **Decision proposed: conditional go to M1.** This
shows that a TG68K-based system is feasible. It does not adopt TG68K, which
stays the provisional baseline until the CPU selection gate in the
[roadmap](../roadmap.md#cpu-selection-gate). All figures are
simulation or post-route estimates. No board has been available.

## Gate

| Requirement | Result |
|---|---|
| CPU/MMU smoke test | Pass on RTL and on the Gowin post-route netlist |
| 16 MHz post-route | Pass, +24.4 ns; 20.25 MHz passes with about +11 ns |
| Restart logic retained | Pass, see audit |
| Credible resource path | Yes for a headless Nano system; budget below |

Measurements, tool versions and critical paths are in [fit.md](fit.md).

## Retention audit

m0_audit configures the CPU like m0_probe but exposes memory, interrupt, bus
error and wait inputs, so constants cannot trim that logic. Its routed
netlist uses 10195 logic units (49%), 2752 registers, 2 BSRAM and 2 DSP;
Fmax is 26.114 MHz.

- Function: the vendor's post-route simulation netlist passed all six
  restart cases of [restart.md](restart.md): invalid data, protected data,
  fetch, MOVEM, discarded fetch, nested fault with reset. A control run that
  drops the handler's repair was rejected.
- Structure: the 288-bit replay log, undo state, fault frame registers and
  fault state flags are present. Narrower registers have constant or
  duplicated bits only (f_ssw 8/16, f_info 9/16, CCR 5/8, SR 7/8).
- No latches were inferred. This was a zero-delay simulation; timing relies
  on static analysis. Bus error, interrupt and wait-state logic is present
  but these tests do not exercise it.

To repeat, with the pinned clone and gw_sh as in [native.md](native.md):

    scripts/check-audit.sh ../mini
    scripts/nano-probe.sh ../mini ../audit audit
    scripts/check-audit.sh ../audit/20.25/impl/pnr/project.vo IDE/simlib/gw2a/prim_sim.v

## Nano headroom

The 85% ceiling is 17625 logic units, leaving about 7400. The following are
planning allocations, not measurements. Replace each with a routed increment.

| Block | Logic allocation |
|---|---:|
| SDRAM controller and arbiter | 1500 |
| Boot ROM, UART, timer, interrupt controller | 800 |
| Block storage and host link | 700 |
| Missing MMU functions listed below | 1000 |
| Debug and instrumentation | 700 |
| Reserve | 2700 |

44 of 46 BSRAM and both PLLs remain. CLS use is already 62%, so routing may
tighten before logic runs out. Local video is not budgeted on Nano; it is a
Console feature. The 138K has ample capacity.

## Licensing

TG68K_Pack, TG68K_ALU and TG68KdotC_Kernel carry LGPL-3.0-or-later notices.
TG68K_MMU030.vhd has no notice of its own; the repository README places the
program under GPL-3.0-or-later. Only its entity declaration enters our build;
the implementation is original. Working assumption: treat a combined build
as GPL-3.0-or-later and provide corresponding source with any bitstream.
Before vendoring files, ask upstream to add a file notice, or replace the
entity with an original declaration. nano68k itself still has no licence;
that decision is deferred until the CPU is selected. This is an engineering
reading, not legal advice.

## Conditions and open risks

1. The MMU bridge supports one page profile (4 KiB, 10/10/12) and global
   flush only. PTEST, selective PFLUSH, FD, RMW, SRP and external bus errors
   are missing. Specify what NetBSD needs before M2 and implement it.
2. Replay-log contents can reach a stacked frame. Review exposure across
   contexts before running an OS.
3. Hold the [timing policy](../roadmap.md#timing-policy) from M1 on. The
   kernel limits Fmax to about 28 MHz on both devices.
4. Conformance to Motorola behavior is unproven beyond the tested cases.
5. Gowin warns about two incomplete VHDL sensitivity lists (EX4749, EX4387)
   and generic clock routing from pin 4 (PR1014). Use a PLL clock in M1.
6. LEDs, configuration and electrical behavior need a board.

## Next

Compare CPU options and pass the selection gate. In parallel, M1 may specify
a CPU-neutral physical bus, memory map, timer, IRQ, boot ROM and UART and
simulate the SDRAM controller. Neither needs a board.
