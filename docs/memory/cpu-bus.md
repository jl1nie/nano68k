# TG68K to SDRAM

rtl/memory/cpu_sdram.sv joins the 16-bit physical bus of the TG68K and MMU to the
32-bit CPU port of the [SDRAM controller](sdram.md). Its master is the
[cache](cache.md), which drives the bus from registers. rtl/system/nano_system.sv
adds a boot ROM and a few registers so programs can run and draw.

## Bus contract

- mem_clk is exactly four times cpu_clk with coincident rising edges and a 50% duty cycle. All paths
  between them are ordinary synchronous paths; no timing exceptions are needed.
- A cycle with state other than 01 (idle) and sel high is an access. The CPU holds
  state, address, strobes and write data until the clock edge where done is high.
- State, address and strobes settle within the first mem_clk period of a CPU cycle.
  The cache drives everything from registers. The bridge would allow write data to take
  until the falling edge of cpu_clk, half a CPU cycle, and is captured there.
- done lasts one CPU cycle. rword is valid throughout that cycle.
- Idle cycles must not be stalled: the enable is state==01 or done.
- An access following directly after done is a new access.
- Bytes are big-endian. uds_n selects the even address, bits 15:8.
- A write is acknowledged once the controller grants it. Later reads by either port
  see it.
- A read returns the whole 32-bit word in rword.

Best case, in CPU cycles including the acknowledging one: 3 for a read, 2 for a write.

## Prototype system map

This is what the current RTL implements. It is **provisional**: the
[Nano hardware specification](../system/nano.md) will replace it.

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

2026-12-30. Simulation at 64.8/16.2 and 81/20.25 MHz: all checks pass, three broken
bridges are caught, and 24 restart runs with random wait states pass. The boot
program draws through translation tables in SDRAM and takes one split-store and
one fetch fault. Every pixel of a full frame matches memory with no underrun, and
an injected stuck bit is reported. The system test shortens the memory sweep and
the drawing, and uses a clock-level SDRAM model.

Measured loop times and the effect of the cache are in [cache.md](cache.md#results).

Post-route estimate of nano_video, Gowin V1.9.11.03 Education, GW2AR-18C C8/I7:

| | 64.8 / 16.2 MHz | 81 / 20.25 MHz |
|---|---:|---:|
| CPU Fmax, setup margin | 22.6 MHz, 40% | 22.2 MHz, **9.6%** |
| Memory clock Fmax | 119.0 MHz | 121.4 MHz |
| Pixel clock Fmax (74.25 needed) | 116.4 MHz | 104.0 MHz |
| CPU to memory clock setup slack | 9.7 of 15.4 ns | 7.3 of 12.3 ns |
| Memory to CPU clock setup slack | 10.3 ns | 8.1 ns |
| Read data pins, setup / hold slack | 8.4 / 1.1 ns | 5.2 / 1.3 ns |
| Command and write data pins, setup / hold slack | 8.1 / 2.1 ns | 5.2 / 1.9 ns |
| Logic of 20,736 | 11,234 (54%) | 11,238 (54%) |
| BSRAM of 46 | 9 | 9 |

There are no violations. 16.2 MHz meets the 10% policy; 20.25 MHz narrowly misses
it. The slowest path is inside the CPU, from a register read through the ALU back
to the register file, not in the cache. CPU Fmax moves by 1 to 3 MHz between similar builds,
so 20.25 MHz must be checked again after every change. The Gowin summary tables
also leave out paths between clocks: two earlier builds reported zero violations
while the CPU missed the bridge by 1.3 to 3.0 ns. The build script now reports
those paths explicitly. The board top itself is not simulated, and nothing has run
on hardware.

    scripts/check-system.sh ../mini
    scripts/check-audit.sh ../mini
    scripts/nano-probe.sh ../mini ../video video      # 64.8 / 16.2 MHz
    scripts/nano-probe.sh ../mini ../video81 video81  # 81 / 20.25 MHz
