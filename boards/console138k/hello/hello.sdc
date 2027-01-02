// 50 MHz input; the PLL outputs of tc_pll.sv. Crossings are single bits into two-register synchronisers.
create_clock -name clk50 -period 20 [get_ports {clk}]
create_clock -name clk25 -period 40 [get_pins {pll_cpu/pll/CLKOUT0}]
create_clock -name pix -period 13.445378 [get_pins {pll_video/pll/CLKOUT1}]
create_clock -name ser -period 2.689076 [get_pins {pll_video/pll/CLKOUT0}]
set_clock_groups -asynchronous -group [get_clocks {clk50}] -group [get_clocks {clk25}] -group [get_clocks {pix ser}]
report_timing -setup -max_paths 20 -max_common_paths 1
report_timing -hold -max_paths 20 -max_common_paths 1
