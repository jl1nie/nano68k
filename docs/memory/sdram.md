# Nano SDRAM controller

One controller and arbiter for the 8 MiB SDRAM inside the GW2AR-18, serving a
single-word CPU port, the [scanout](../video/scanout.md) burst port and the burst port of [BitBLT](../video/blit20.md). The
TG68K bus adapter, clock generation and pins are separate.

## Clocks

The memory clock is four times the CPU clock, from one PLL, so the CPU port
needs no asynchronous crossing. Bring-up uses 64.8 MHz with a 16.2 MHz CPU.
81 MHz with 20.25 MHz is the M1 gate. Only CLK_KHZ and the PLL differ; every
test runs at both.

## Device assumptions

Organisation: 4 banks x 2048 rows x 256 columns x 32 bits, 4096 refreshes per
64 ms. This matches the public
[Nano 20K controller](https://github.com/nand2mario/sdram-tang-nano-20k),
which was read for device facts only; no code is reused.

The Gowin timing table was not available. These limits are assumed, chosen to
be conservative for this class of part. **Check them against the GW2AR data
sheet before board use.**

| tRCD | tRP | tRAS | tRC | tRFC | tWR | tRRD | tMRD | CAS | Power-up | tAC / tOH |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 20 ns | 20 ns | 45 ns | 65 ns | 75 ns | 15 ns, 2 clocks | 15 ns | 2 clocks | 2 | 200 us | 6 / 2 ns |

The SDRAM clock comes from the PLL's phase-shifted output, 247.5 degrees after the
controller clock at 64.8 MHz and 225 degrees at 81 MHz. Its routed delay to the
pin is 4.1 ns (fast) to 5.7 ns (slow), too large to ignore. Read data is captured
three controller clocks after the READ command leaves its register. The phase is
the board tuning knob.

## Contract

- Addresses are 32-bit word addresses, 21 bits. be[3] is bits 31:24, the byte
  at the lowest address.
- A request transfers when req and gnt are high at a rising edge. Until then
  the master holds its fields stable.
- CPU port: one word, read or write. A read returns one c_rvalid pulse. A write
  is complete for ordering purposes when granted.
- Video port: reads of 1 to 8 words, returned in order, at any alignment,
  including across rows, banks and the end of memory (wraps to 0). v_step, below 64, is the
  distance in words from one to the next: 1, or 24 and 48 for the [portrait picture](../video/portrait.md).
- BitBLT port: reads and writes of 1 to 9 words, one after the other, with byte enables for the first and the last word written. It wraps inside the framebuffer and reaches nothing else.
- Requests take effect in grant order across all ports.
- Refresh goes first when due. Otherwise the ports take turns, so
  a port waits for at most one refresh and one transfer of each other.
- No grant before ready. Reset at any time restarts the power-up sequence;
  memory contents are then undefined.

Targets: refresh gap never above 15.625 us; uncontended CPU read at most 200 ns
from grant to data; CPU request to grant at most 600 ns with video busy, 800 ns with BitBLT too.

## Acceptance

scripts/check-sdram.sh runs a device model that checks every limit above, the
power-up order, bank state and data bus ownership, and drives unknown data
outside the valid window. Tests cover each byte lane, each address bit, bursts
over row and memory ends, the slowest and fastest routed pin delays, random mixed traffic against a reference memory,
fairness, latency, refresh under load and reset during traffic. Controls with a
deliberately broken controller must fail. The display path is also run from the
SDRAM model with the CPU port saturated: every pixel must match with no underrun.

## Results

2026-12-30, simulation, both speeds and pin delay corners: all checks pass.

| | 64.8 MHz | 81 MHz |
|---|---:|---:|
| Uncontended CPU read | 93 ns | 74 ns |
| Worst CPU wait for grant, both ports busy | 386 ns | 346 ns |
| Longest refresh gap | 15.15 us | 15.16 us |

Routed results for the board prototype are in [cpu-bus.md](cpu-bus.md#results). Pin
slacks there depend on the assumed device limits above. The Gowin summary tables
omit pin paths: an early build reported zero violations while its outputs missed
by 4.7 ns. Read the sdram_clk sections of the timing report.

    scripts/check-sdram.sh
