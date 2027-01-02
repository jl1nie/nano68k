# CPU and MMU synthesis probe

Keep the single-beat 68030 configuration. Capture physical bus activity
in a registered signature. Exercise a ROM with dynamic fallback data
to preserve CPU and exception paths. Require descriptor access at 2004
and ordered full writes 4300=80C0 then 4302=AA00. Fail on any other
write before completion. This probe has no board pin assignments.

## Reproduction on Linux

Use the upstream clone described in upstream.md. Run from the repository
root. Supply a fresh directory outside the source tree for each sweep.

    scripts/check-native.sh ../mini
    GW_SH=tclsh scripts/nano-probe.sh ../mini ../nano-dry
    GW_SH=/absolute/path/to/IDE/bin/gw_sh scripts/nano-probe.sh ../mini ../nano-run

The first command uses GHDL 5.0.1 to lower the kernel with the VHDL
component boundary to Verilog. Icarus 12 resolves tg68_bridge against
the actual SV RTL and runs tb_probe. PMOVE passed. The GHDL unbound
component warning is expected before linking. GHDL requires --latches
for exe_condition, rot_rot, rot_lsb, rot_msb and msb. Review these,
ignored ramstyle and undriven mulu_reg bits before relying on timing.

The second command uses stubs for vendor commands and checks paths and
SDC generation only. The third targets GW2AR-LV18QN88C8/I7 directly
with the VHDL and SV sources. Confirm GW_DEVICE against the installed
device database. Start at 16 MHz and inspect synthesis, inferred RAM,
MMU and restart retention, utilization, uncovered paths and routed slack.
20.25 MHz is the reference clock through M3 (see the roadmap timing
policy). 25/32/40/50/64 MHz are exploratory. Logs and implementation reports
stay under each frequency directory. A successful tool exit does not
prove timing closure. Measured results are in [fit.md](fit.md).

This is an unconstrained-pin resource experiment with a virtual CPU
clock. Do not program it onto hardware. A physical test requires board
pins, clock generation, reset synchronization and real I/O constraints.
