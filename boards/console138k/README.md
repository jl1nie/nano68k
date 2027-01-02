# Tang Console 138K

Test circuits, in the order of use. Nothing has run on a board of ours. Pins and bring-up: [docs/system/console138k.md](../../docs/system/console138k.md).

| | | Build |
|---|---|---|
| T1 | [hello](hello/README.md): clocks and serial port | `scripts/console138k.sh hello` |
| T2 | [picture](picture/README.md): HDMI test picture | `scripts/console138k.sh picture` |
| T3 | DDR3 memory test: `ddrtest.sv` with `rtl/memory/ddr3_bridge.sv` and `ddr3_tester.sv`, [contract and results](../../docs/memory/ddr3.md) | below |

The rest of this page is about T3.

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
