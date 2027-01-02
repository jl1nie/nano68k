// 50 MHz input; the serial clock of tc_pll.sv through the gate, and the pixel clock divided from it. Crossings are single
// bits or a sampled value into synchronisers; the serialisers' reset is released while their clock is stopped.
create_clock -name clk50 -period 20 [get_ports {clk}]
create_clock -name pix -period 13.445378 [get_pins {video_clock/pix_div/CLKOUT}]
create_clock -name ser -period 2.689076 [get_pins {pll_video/pll/CLKOUT0}]
set_clock_groups -asynchronous -group [get_clocks {clk50}] -group [get_clocks {pix ser}]
report_timing -setup -max_paths 20 -max_common_paths 1
report_timing -hold -max_paths 20 -max_common_paths 1
