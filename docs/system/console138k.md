# Tang Console 138K: board facts and bring-up

[日本語の計画](../ja/plan-138k.md)

2027-01-02. **Status: facts from others; the first test circuits are simulated and routed** (A4 and A9 of the [plan](../plan-138k.md)). Our board has not arrived; nothing here was measured by us.

## The board

- FPGA GW5AST-LV138PG484AC1/I0, device version C, on a module; 1 GB DDR3, two 16-bit chips ([ddr3.md](../memory/ddr3.md)). To be compared with the parts in B1.
- **Two USB-C sockets. `MCU` is the one to use:** JTAG and a serial port. `FPGA` is bare pins.
- Others report that after some loads of the FPGA the serial channel stays silent while JTAG works, until the cable is pulled and put back. Try that before looking for a fault in a circuit.
- Loading into SRAM is volatile. **The flash is not written before its factory content is saved** (B1).

## Pins

Each from at least two designs by different authors that run on this board, except where noted: Sipeed's examples (commit 77e5003), nand2mario's 486tang and snestang, NextTang, falconfpga, psxtang, TangConsoleDCJ11MEM, tang-console-138k-notes.
3.3 V, LVCMOS33, unless noted.

| Signal | Pin | Remark |
|---|---|---|
| Clock, 50 MHz | V22 | |
| Serial out to the PC / in | U15 / V14 | V14 is said to be shared with JTAG and the helper chip BL616 |
| LED | V13, U12, G11 | V13 lights when high; the two others are low-active in one design |
| HDMI clock + / - | G15 / G16 | LVCMOS33D |
| HDMI data 0, 1, 2, + / - | J14 / H14, J15 / H15, K17 / J17 | LVCMOS33D |
| HDMI 5 V present | K14 | **one source (NextTang):** must be driven high or the monitor sees nothing |
| SD clock, command | V15, Y16 | |
| SD data 0 to 3 | AA15, AB15, W14, W15 | |
| SD card present | Y13 | one source |
| Key | AA13 | reset in three designs; low when pressed, to be confirmed. F4 (1.5 V) in Sipeed's example |
| USB socket 1, 2: D+ / D- | H13 / G13, M15 / M16 | for the USB core, later |
| DDR3 | | `boards/console138k`, from Sipeed's example |

No pin is driven that is not in this table and confirmed for its circuit; all others stay inputs.

## Clocks

| Clock | For |
|---|---|
| 50 MHz, input | DDR3 IP's slow clock, reset counters, source of all PLLs |
| 25 MHz | CPU system |
| 74.25 and 371.25 MHz | pixels and HDMI serialiser (10:1, two bits a clock); 60 Hz within 0.5% is enough |
| 400 MHz, and 100 MHz from the IP | DDR3 |
| 48 or 60 MHz | USB core, later; until then `usb_clk` is the CPU clock |

Every clock has its own reset, released in its own clock after the PLL's lock. Crossings only through the circuits that exist for them; asynchronous groups in the constraints.

## Test circuits

Each is one small bitstream, loaded into SRAM.

**T1, clocks and serial port** (`hello`, step B2). At start, and when a key `?` arrives, it prints name, build number and the measured frequency of each clock that is present, counted over a second against 50 MHz. Other bytes come back as they are, through a queue,
so that 1 MB can be sent both ways and compared. LED V13 blinks once a second. The same checks say whether the input pin V14 works.

**T2, test picture** (`picture`, step B3). 1280 x 720 at 60 Hz: one pixel wide frame at the very edge, the four gray levels as broad bars, a field of single-pixel lines, and the words TOP and a number, so that direction and mirror images show. It uses `scanout`'s timing and `tmds_encoder`, no memory.
A byte 0, 1 or 2 on the serial port changes the direction of the picture; it prints lock state and frame count each second. K14 is high.

**T3, memory test:** [ddr3.md](../memory/ddr3.md#memory-test), step B4.

**T4, the computer** (`system`): `m138k_system` with everything above, step B5 on. It starts only after DDR3 is calibrated, and prints the reason on the serial port if it is not within 2 s.

Acceptance before the board: T1 and T2 pass a bench that reads the serial text, sends 64 KB through the echo, and decodes the TMDS output back into a picture that is compared pixel by pixel; each circuit is routed without a violated endpoint and with every pin located as in the table.

## Results

2027-01-02. T1 (`boards/console138k/hello`) and T2 (`picture`) are written, pass in simulation and are routed. **Nothing was loaded into a board.**

**Choices beyond the text above.**
Serial port and counters of both circuits run on the 50 MHz input, so a dead PLL shows as a 0 or as `lock=0`. The first report comes after the first window, about 1 s after loading.
`?` is not echoed; the 1 MB comparison must leave it out. T1 measures each clock divided by 32, with a step of 32 Hz. The video PLL gives 371.875 and 74.375 MHz (0.17% high, 60.1 frames a second).
T2 takes only the serial clock from it: the clock is stopped (`DHCE`) while the serialisers leave reset, and the pixel clock is divided from it (`CLKDIV`), as on the Nano. With the reset released in the running clock, 4 recovery paths were violated.
T2's direction byte may be the character `0`, `1`, `2` or the value 0, 1, 2.

**Simulation** (`scripts/check-console138k.sh`, Verilator 5.032, models of PLL, DHCE, CLKDIV, OSER10 and the output buffer in `sim/console138k_prims.sv`; exit 0):

* T1: reports at start and for `?`, the three frequencies within 70 edges in a 2 ms window, the serial line at 115,200 baud by the bench's own time, LED. With a faster divisor, 64 KB back in order,
  then 6,000 bytes with 9 reports in between, nothing lost.
* T2: the decoded TMDS lanes give 1280 x 720 in 1650 x 750, the syncs equal to `scanout`'s clock by clock; 7 whole frames equal pixel by pixel in the three directions; frame count in the report; K14 high.
* 13 broken variants are caught: baud divisor, PLL divider, counter scale, `?` echoed, echo queue losing a byte during a report, queue too small, a bit of the queue stuck, two TMDS lanes swapped, mirrored picture,
  wrong direction, frame one pixel in, hsync one clock early, K14 low.

**After routing** (GOWIN EDA Education 1.9.11.03, GW5AST-LV138PG484AC1/I0 version C; estimates of the tool):

| | T1 | T2 |
|---|---|---|
| Violated endpoints, setup / hold | 0 / 0 | 0 / 0 |
| LUT and ALU / registers / block RAMs | 995 / 602 / 2 | 755 / 399 / 0 |
| Highest clock, 50 MHz domain | 94 MHz | 90 MHz |
| Highest clock, pixel domain (74.375) | 627 MHz (a counter) | 130 MHz |
| PLLs | 2 | 1, with DHCE and CLKDIV |

The pins are located as in the table. No `use_..._as_gpio` option is needed or set; JTAG keeps its pins. Warnings that remain:
`PR1014`, the 50 MHz input reaches the global clock net over general routing (V22 is not a clock pin, CFG function `EMCCLK`), and `TA1123`, the analysis leaves the PLL's fraction out (see `tc_pll.sv`).

**Untested, only the board can tell:** that the PLLs lock and give these frequencies with the tool's loop-filter settings; that V14 receives; the differential output, K14 and the monitor; the start of the serialisers through `DHCE` on this
family (the Nano's way; Sipeed's example for this board releases the reset in the running clock instead).
