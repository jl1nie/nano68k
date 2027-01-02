// T4: the constraints of the memory test (../ddrtest.sdc) and of the test picture (../picture/picture.sdc) together.
// clk_out of the controller is 100 MHz, its memory clock 400 MHz. The CPU side runs at 25 MHz and is held to 33.75.
create_clock -name clk50 -period 20 [get_ports {clk}]
create_clock -name cpu_clk -period 29.63 [get_pins {pll_cpu/pll/CLKOUT0}]
create_clock -name mem_clk -period 2.5 [get_nets {memory_clk}]
create_clock -name ddr_clk -period 10 [get_pins {u_ddr3/gw3_top/u_ddr_phy_top/fclkdiv/CLKOUT}]
create_clock -name pix -period 13.445378 [get_pins {video_clock/pix_div/CLKOUT}]
create_clock -name ser -period 2.689076 [get_pins {pll_video/pll/CLKOUT0}]

// Cut: the 50 MHz clock (start and sequencing; what takes its signals elsewhere synchronises them), mem_clk (the
// controller's own PHY controls, which the vendor's constraint file cuts too), and the video clocks (scanout's
// crossings are single bits or stable values into synchronisers).
set_clock_groups -asynchronous -group [get_clocks {clk50}] -group [get_clocks {mem_clk}] -group [get_clocks {cpu_clk ddr_clk}] -group [get_clocks {pix ser}]

// ddr3_bridge: Gray pointers and queue data between the CPU clock and clk_out; at most one period of clk_out.
set_max_delay -from [get_clocks {cpu_clk}] -to [get_clocks {ddr_clk}] 10
set_max_delay -from [get_clocks {ddr_clk}] -to [get_clocks {cpu_clk}] 10

report_timing -setup -max_paths 100 -max_common_paths 1
report_timing -hold -max_paths 20 -max_common_paths 1
report_timing -setup -from_clock [get_clocks {cpu_clk}] -to_clock [get_clocks {ddr_clk}] -max_paths 2000 -max_common_paths 1
report_timing -setup -from_clock [get_clocks {ddr_clk}] -to_clock [get_clocks {cpu_clk}] -max_paths 2000 -max_common_paths 1
report_timing -recovery -from_clock [get_clocks {ddr_clk}] -to_clock [get_clocks {cpu_clk}] -max_paths 2000 -max_common_paths 1
report_timing -recovery -from_clock [get_clocks {cpu_clk}] -to_clock [get_clocks {ddr_clk}] -max_paths 2000 -max_common_paths 1
// the slowest inside clk_out, which the CPU's paths push out of the first report: 100.2 and 109.4 MHz in two runs
report_timing -setup -from_clock [get_clocks {ddr_clk}] -to_clock [get_clocks {ddr_clk}] -max_paths 25 -max_common_paths 1
