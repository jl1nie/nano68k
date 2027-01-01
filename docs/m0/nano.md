# Nano 20K board smoke test

Use the default 27 MHz oscillator on pin 4. This is a separate hardware
experiment from the 16 MHz M0 timing gate. Use active-low LEDs on
pins 15 through 20. Pin reference: [LiteX Nano 20K platform](https://github.com/litex-hub/litex-boards/blob/master/litex_boards/platforms/sipeed_tang_nano_20k.py).
No PLL or external bus. Hold reset low for 32 clocks after configuration.
Start automatically. Reload to retry.

| Pin | Lit when |
|---|---|
| 15 | Heartbeat (counter bit 24) |
| 16 | Reset released |
| 17 | Running |
| 18 | PMOVE passed |
| 19 | Unexpected write |
| 20 | No result after 2048 clocks |

Require exclusive sticky terminal indications until reconfiguration.
Test reset, heartbeat, both error indications and the actual CPU path.

## Run

Use Bash and the pinned clone described in [upstream.md](upstream.md).
From the repository root use a different, new output directory per build.

    scripts/check-native.sh ../mini
    GW_SH=tclsh scripts/nano-probe.sh ../mini ../board-check board
    GW_SH=/absolute/path/to/IDE/bin/gw_sh scripts/nano-probe.sh ../mini ../board-run board

The last command requests synthesis and routing in board-run/27.
No programmer is invoked. Omitting board selects the [timing sweep](native.md)
with unconstrained pins. Never load sweep output onto a board.

Before programming, check the board revision, 27 MHz oscillator setting,
power-up zero initialization of startup and ticks, the pin report, no
unresolved components, and nonnegative post-route slack at 27 MHz.
A failure at 27 MHz does not settle the separate 16 MHz feasibility gate.
Only use the board build with matching pins and verified timing.
For a successful run expect a blinking pin 15 and steady pins 16 and 18.
Check bitstream generation separately in the IDE if needed.

GHDL 5.0.1 and Icarus 12 passed the CPU ROM test with a shortened
heartbeat divider. Standalone status tests checked failure priority over
later success and timeout persistence. Tcl input checks passed for both
modes. See [fit.md](fit.md) for vendor results. On a board, 2027-01-01, commit 35ae367 (Fmax 31.8 MHz):
pin 15 blinks, 16 and 18 are lit, as expected for a pass.
The fixed ROM and unused trace may enable more optimization than the
timing probe. Do not infer full MMU retention from the LEDs.

## Windows IDE

Install Git for Windows with git.exe on PATH. From PowerShell at the
repository root run `./scripts/nano-project.ps1`. Alternatively run
`bash scripts/nano-project.sh` from Git Bash. The first run fetches the
pinned Minimig commit. For an existing local clone containing the commit,
use `./scripts/nano-project.ps1 -Minimig C:\fpga\mini`.

Open build/nano20k/nano68k.gprj. Set nano_m0 as top, VHDL 2008 and
SystemVerilog 2017 for .sv sources. Confirm GW2AR-LV18QN88C8/I7.
Run synthesis and place and route. Check the reports as described above.
The project contains local source copies. Move build/nano20k aside
before regenerating after source updates. Do not distribute generated
third-party sources. Linux verification covered the manifest and LED
test using GHDL and Icarus. The IDE project itself remains untested. In the
IDE set Place option 2 and Route option 2 to match the scripted build;
default effort missed 27 MHz.

## Windows command line

With Git for Windows installed, run the following from PowerShell at
the repository root. The default IDE project command remains unchanged.

    .\scripts\nano-project.ps1 -Build board
    .\scripts\nano-project.ps1 -Build sweep -GwSh 'C:\GOWIN\IDE\bin\gw_sh.exe'

Use your actual executable path or put gw_sh.exe on PATH. An existing
Minimig clone can be supplied via -Minimig. Board mode runs the 27 MHz
pin-constrained design. Sweep uses the pin-free probe starting at 16 MHz.
Each run uses a new build/run-* directory and current RTL, independently
of the GUI snapshot. Preserve per-frequency gowin.log and reports on
failure, abort on tool errors, and never invoke a programmer. Check
timing reports even after successful command completion. Board mode was
run this way with Gowin V1.9.11.03 Education; see [fit.md](fit.md).
