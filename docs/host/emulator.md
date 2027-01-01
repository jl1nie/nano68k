# Emulator of both machines

**Status 2027-01-02: on hold, nothing built.** Part of the [PC program](README.md). The Nano board does the same checks faster and with more certainty, so keyboard and mouse for the board come first.
To be decided again when work on ku or the IDE starts: then perhaps the 68030 only, or none if a 138K board is there.

Purpose: run our NetBSD card images on a PC, with picture, keyboard and mouse, so that ku, the TurboKu IDE and X programs can be developed without a board and without simulations that take hours.
It is **not** proof that the hardware is right; [RTL tests](../m0/ap68040-acceptance.md) and boards stay responsible for that.

## What it models

| | `nano` | `n138` |
|---|---|---|
| CPU | 68030 without FPU, as built: TG68K with our MMU | 68040 with MMU and FPU, as AP68040 |
| RAM | 8 MiB | 16 to 128 MiB |
| Devices | [Nano specification](../system/nano.md): system, timer, serial, SD in SPI mode, video, input; boot ROM | [138K specification](../system/m138k-devices.md): interrupt controllers, timer, clock, control, serial, SD host, display, input; boot ROM |
| BitBLT | [blit20](../video/blit20.md) | [display138](../video/display138.md#bitblt-rtlvideoblitsv-ff022040) |

- **The same files run:** boot ROM, kernel, card image, X server. No build for the emulator.
- **Instruction level, not clock level.** Caches have no effect on results and are left out, so an error in cache handling shows only on RTL. Time passes at a set number of clocks per instruction; it says nothing about the
  speed of a board.
- Two kinds of time: **repeatable**, from the instruction count, for tests; and **real**, which follows the PC's clock and sleeps while the CPU waits in STOP.
- Where our circuits differ from Motorola's, the emulator does as ours: the frames and restart rules of the [Nano](../m0/restart.md), and AP68040's repetition of a whole instruction after an access error. Each such place names the
  document. Anything the documents leave out stops the emulator with a message instead of being guessed.
- The card image is opened with changes kept apart by default; they are written into it only on request.

## Structure

In `host/`: `cpu` (both CPUs, no dependencies), `machine` (devices), `app` (window, line to the board, command line). The window is the same for board and emulator.

The 68000 core of rs6809 is the source for decoding, arithmetic and its tests. New: 32-bit addressing and the 68020 instructions; a bus that can fail; restart after a fault, by restoring the registers saved at the start of the
instruction; both MMUs with an ATC; the FPU. What AP68040 leaves to Motorola's FPSP traps here too, so the FPU needs moves, add, subtract, multiply, divide, square root, compare and conversions in extended precision, no
functions like sine.

## Acceptance

1. **Instructions:** rs6809's tests pass. The 346 snippets of the AP68040 acceptance give the results recorded there; where QEMU is known to be wrong, those worked out by hand.
2. **Faults:** the fault sweep of the same acceptance passes on `n138`, including the modified bit. Our restart, fault and privilege programs for the Nano pass on `nano`.
3. **Comparison with RTL:** random instruction sequences with faults run on the emulator and on the RTL of each CPU, and registers and memory agree. At least 100,000 instructions for each.
4. **System:** boot ROM and unchanged NetBSD pass session, card errors, `regress`, `swap` and display on both machines, with the serial text the simulation gives apart from times.
5. **Picture:** xpicture and xgray give the same final framebuffer as on the board or in simulation, both orientations, with and without BitBLT.
6. **Use:** X with xterm and twm works with the PC's keyboard and mouse. Aim: NetBSD to a shell in 5 s on the user's PC, and at least ten times the Nano's instruction rate.

## Order

| | Work | Done when |
|---|---|---|
| E1 | 68020 instructions, failing bus, restart; 68030 MMU | points 1 to 3 for the Nano |
| E2 | Nano devices, no window | point 4 for the Nano |
| E3 | Window, BitBLT, input | points 5 and 6 for the Nano |
| E4 | 68040 MMU and FPU | points 1 to 3 for the 138K |
| E5 | 138K devices | points 4 to 6 for the 138K |

Later: a debugger as in rs6809's ICE.

## Open

The project licence: rs6809 is under MIT, `tn20k` under GPL-3.0-or-later. Both are the user's own projects.
