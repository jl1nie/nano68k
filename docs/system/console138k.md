# Tang Console 138K: board facts and bring-up

[日本語の計画](../ja/plan-138k.md)

2027-01-02. **Status: facts from others and specification of the first test circuits** (A4 and A9 of the [plan](../plan-138k.md)). Our board has not arrived; nothing here was measured by us.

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
