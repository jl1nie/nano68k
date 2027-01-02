// clk_out of the controller is 100 MHz, its memory clock 400 MHz. The CPU side runs at 25 MHz and is held to 33.75.
create_clock -name clk50 -period 20 [get_ports {clk}]
create_clock -name cpu_clk -period 29.63 [get_pins {cpu_pll/pll/CLKOUT0}]
create_clock -name mem_clk -period 2.5 [get_nets {memory_clk}]
create_clock -name ddr_clk -period 10 [get_pins {u_ddr3/gw3_top/u_ddr_phy_top/fclkdiv/CLKOUT}]

// The controller needs its three clocks (system 50 MHz, memory, clk_out) in separate groups. Cut: the 50 MHz clock, which only starts and sequences (what takes its signals elsewhere synchronises them), and
// mem_clk against clk_out. The latter are the controller's own PHY controls (DQS HOLD, IDES CALIB), which the vendor's
// constraint file cuts too; the tool sees no phase relation between the two declarations and reports them violated.
set_clock_groups -asynchronous -group [get_clocks {clk50}] -group [get_clocks {mem_clk}] -group [get_clocks {cpu_clk ddr_clk}]

// ddr3_bridge: Gray pointers and queue data between the CPU clock and clk_out. No relation between the clocks is
// assumed; every path has one period of clk_out at most, which is less than one of either clock's.
set_max_delay -from [get_clocks {cpu_clk}] -to [get_clocks {ddr_clk}] 10
set_max_delay -from [get_clocks {ddr_clk}] -to [get_clocks {cpu_clk}] 10

// the worst paths of all, then the crossings
report_timing -setup -max_paths 100 -max_common_paths 1
report_timing -setup -from_clock [get_clocks {cpu_clk}] -to_clock [get_clocks {ddr_clk}] -max_paths 2000 -max_common_paths 1
report_timing -setup -from_clock [get_clocks {ddr_clk}] -to_clock [get_clocks {cpu_clk}] -max_paths 2000 -max_common_paths 1
report_timing -recovery -from_clock [get_clocks {ddr_clk}] -to_clock [get_clocks {cpu_clk}] -max_paths 2000 -max_common_paths 1
report_timing -recovery -from_clock [get_clocks {cpu_clk}] -to_clock [get_clocks {ddr_clk}] -max_paths 2000 -max_common_paths 1
report_max_frequency -mod_ins {bridge test}
