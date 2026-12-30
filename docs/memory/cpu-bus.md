# TG68K to SDRAM

rtl/memory/cpu_sdram.sv joins the 16-bit physical bus of the TG68K and MMU to the
32-bit CPU port of the [SDRAM controller](sdram.md). rtl/system/nano_system.sv
adds a boot ROM and a few registers so programs can run and draw.

## Bus contract

- mem_clk is exactly four times cpu_clk with coincident rising edges and a 50% duty cycle. All paths
  between them are ordinary synchronous paths; no timing exceptions are needed.
- A cycle with state other than 01 (idle) and sel high is an access. The CPU holds
  state, address, strobes and write data until the clock edge where done is high.
- State, address and strobes settle within the first mem_clk period of a CPU cycle.
  The MMU bridge drives them from registers for this reason. Write data may take
  until the falling edge of cpu_clk, half a CPU cycle, and is captured there.
- done lasts one CPU cycle. rdata is valid throughout that cycle.
- Idle cycles must not be stalled: the enable is state==01 or done.
- An access following directly after done is a new access.
- Bytes are big-endian. uds_n selects the even address, bits 15:8.
- A write is acknowledged once the controller grants it. Later reads by either port
  see it.
- The last 32-bit word read is kept, and a read of its other half, or a repeat, is
  answered from it. Any CPU write to that word discards it. No other master writes
  memory; a DMA master would have to invalidate it.

Best case, in CPU cycles including the acknowledging one: 3 for a read from SDRAM,
2 for a buffered read, 2 for a write.

## Prototype system map

This map is **provisional**; the NetBSD platform decision will replace it.

| Physical address | Use |
|---|---|
| 000000-7FFFFF | SDRAM. After reset, reads come from ROM until the first access at F00000 or above |
| F00000-F00FFF | Boot ROM, 2 KiB, repeated |
| F80000 | Video control, write: bit 0 enable, 1 mode, 2 two bits per pixel |
| F80002 | Framebuffer base, write: byte address / 128 |
| F80004 | Status, read: bit 0 underrun, 1 mode key, 2 two-bit key, 15 short run (simulation) |
| F80006 | Progress code, write; shown on the LEDs |
| F80008, F8000A | CPU cycle counter, high then low; reading high latches low |
| elsewhere | Reads zero, writes ignored. Bus errors are not implemented |

Interrupts are not connected.

## Acceptance

scripts/check-system.sh checks the first and third, scripts/check-audit.sh the second:

- the bridge with a bus model that follows the contract, random traffic, byte
  lanes and competing video bursts, at both speeds and both pin delay corners;
- the restart cases of the [audit](../m0/report.md) with random wait states;
- the ROM program on the real CPU, MMU, bridge, controller, SDRAM model and
  scanout. It tests memory by byte, word and unaligned long, enables translation
  with tables in SDRAM, takes and repairs a page fault, draws a picture and
  measures loops. The bench compares the displayed picture with SDRAM contents.

## Results

2026-12-30. Simulation at 64.8/16.2 and 81/20.25 MHz: all checks pass, five broken
bridges are caught, and 24 restart runs with random wait states pass. The boot
program draws through translation tables in SDRAM and takes one split-store and
one fetch fault. Every pixel of a full frame matches memory with no underrun, and
an injected stuck bit is reported. The system test shortens the memory sweep and
the drawing, and uses a clock-level SDRAM model.

CPU cycles per iteration of the measured loops, including the closing DBRA, with
video on:

| Code in | DBRA only | Long store | Long copy |
|---|---:|---:|---:|
| ROM, translated | 15.2 | 30.2 | 41.2 |
| SDRAM, translated | 17.1 | 33.1 | 43.1 |
| SDRAM, untranslated | 14.1 | 27.0 | 35.1 |

A translated long copy at 16.2 MHz is therefore 1.5 MB/s. An 8 MHz 68000 needs 30
clocks for the same loop by its instruction timing tables, so this system is only
about 1.4 times as fast. SDRAM accounts for little of it: running from SDRAM
instead of ROM costs 5 to 13%. Each 16-bit transfer spends several cycles in
translation and hand-over, and there is no instruction cache.

Post-route estimate of nano_video, Gowin V1.9.11.03 Education, GW2AR-18C C8/I7:

| | 64.8 / 16.2 MHz | 81 / 20.25 MHz |
|---|---:|---:|
| CPU Fmax, setup margin | 23.7 MHz, 46% | 23.3 MHz, 15% |
| Memory clock Fmax | 114.1 MHz | 134.2 MHz |
| Pixel clock Fmax (74.25 needed) | 131.1 MHz | 115.9 MHz |
| CPU to memory clock setup slack | 3.6 of 15.4 ns | 2.5 of 12.3 ns |
| Memory to CPU clock setup slack | 9.4 ns | 7.9 ns |
| Read data pins, setup / hold slack | 8.4 / 1.1 ns | 5.2 / 1.3 ns |
| Command and write data pins, setup / hold slack | 8.1 / 2.1 ns | 5.2 / 1.9 ns |
| Logic of 20,736 | 10,951 (53%) | 11,187 (54%) |
| BSRAM of 46 | 4 | 4 |

Both meet the 10% policy, but CPU Fmax moves by 1 to 3 MHz between similar builds,
so 20.25 MHz must be checked again after every change. The Gowin summary tables
also leave out paths between clocks: two earlier builds reported zero violations
while the CPU missed the bridge by 1.3 to 3.0 ns. The build script now reports
those paths explicitly. The board top itself is not simulated, and nothing has run
on hardware.

    scripts/check-system.sh ../mini
    scripts/check-audit.sh ../mini
    scripts/nano-probe.sh ../mini ../video video      # 64.8 / 16.2 MHz
    scripts/nano-probe.sh ../mini ../video81 video81  # 81 / 20.25 MHz
