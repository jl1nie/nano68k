# Tang Console 138K

Test circuits, in the order of use. Nothing has run on a board of ours. Pins and bring-up: [docs/system/console138k.md](../../docs/system/console138k.md).

| | | Build |
|---|---|---|
| T1 | [hello](hello/README.md): clocks and serial port | `scripts/console138k.sh hello` |
| T2 | [picture](picture/README.md): HDMI test picture | `scripts/console138k.sh picture` |
| T3 | DDR3 memory test: `ddrtest.sv` with `rtl/memory/ddr3_bridge.sv` and `ddr3_tester.sv`, [contract and results](../../docs/memory/ddr3.md) | below |
| T4 | `system/`: the computer, [rules](../../docs/system/console138k.md#test-circuits) | [below](#t4-the-computer) |

`tc_pll.sv`, `tc_video.sv` (pixel clock and DVI output) and `tc_console.sv` are shared between circuits.
The sections up to T4 are about T3; the controller's files are needed by T4 too.

## The controller

Gowin's DDR3 Memory Interface IP and its PLL files are under Gowin's terms and are **not** in this repository. Get them from
Sipeed's examples, commit 77e5003:

    git clone https://github.com/sipeed/TangMega-138K-example
    git -C TangMega-138K-example checkout 77e5003

`build.tcl` takes `ddr_memory/ddr_memory_test_uart/src` of it as its argument and adds `ddr3_memory_interface.v`
(the encrypted netlist, written by Gowin 1.9.12.02), `gowin_pll.v`, `gowin_pll_mod.v` and `pll_init.v`.
These are for device version C; for version B the IPs must be generated again. Do not publish bitstreams built with them
before the licence question of the [plan](../../docs/plan-138k.md) is settled.

## Build

With GOWIN EDA (tried: Education 1.9.11.03), from an empty directory:

    gw_sh <repository>/boards/console138k/build.tcl <example>/ddr_memory/ddr_memory_test_uart/src

The bitstream is `impl/pnr/project.fs`.

## On the board

Serial port at 115,200 baud, 8N1 (the bridge of the onboard debugger). LED: off until calibrated (50 ms without a break),
blinking while no error was found, on after an error, a lost calibration or when an answer never came. The key resets the test and keeps the controller running.
Errors are lines `E <byte address> want <line> got <line>`, in hexadecimal, the first ten.

## T4: the computer

Two things come from outside the repository, named by variables. Both are copied into the work directory on the Windows side.

* `DDR3_EXAMPLE`: `ddr_memory/ddr_memory_test_uart/src` of Sipeed's example, as above.
* `AP68040_RTL`: `DIR/rtl` after `scripts/fetch-ap68040.sh DIR`. It takes the CPU at the pinned commit and applies
  [our patch for Gowin](../../tools/ap68040/gowin.patch): order of declarations, form of the memories, and [our fixes of its FPU](../../tools/ap68040/fpu.patch) ([acceptance](../../docs/m0/ap68040-acceptance.md)).

From WSL:

    AP68040_RTL=... DDR3_EXAMPLE=... scripts/console138k.sh system

`PLACE_OPTION` (0 to 4, default 3) selects the placement. Synthesis and place and route take about half an hour or less.
Do not publish the bitstream before the licence question is settled.

Simulation of the whole top, without the Gowin files: `scripts/check-system138k.sh <AP68040 rtl>` (Verilator 5).

On the board (not yet tried): load into SRAM as for [T1](hello/README.md), serial port at 115,200 baud, 8N1. The boot ROM's
`nano68k 138K boot 1` appears once the memory is calibrated. While the computer is held in reset and has been for 2 s, a
line a second names what is missing, for example `waiting: memory-pll calibration` (`cpu-pll`, `memory-pll`,
`calibration`, `key`). LED V13: off until calibrated, blinking, steady on once the calibration was lost. The key AA13
restarts the computer and leaves the memory controller running. Keyboard and mouse come from the
[PC program](../../docs/host/README.md) over the serial line. Without an HDMI clock the serial console still works.
