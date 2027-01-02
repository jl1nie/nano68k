# Board mode and unconstrained timing probe share the CPU source list.
set root $::env(NANO_ROOT)
set ip $::env(NANO_IP)
set mhz $::env(NANO_MHZ)
set fd [open probe.sdc w]
puts $fd [format {create_clock -name cpu_clk -period %.6f [get_ports {clk}]} [expr {1000.0/$mhz}]]
close $fd
set_device -name $::env(GW_DEVICE) GW2AR-LV18QN88C8/I7
foreach src [list $ip/TG68K_Pack.vhd $ip/TG68K_ALU.vhd $ip/entity.vhd \
    $root/rtl/mmu/tg68_native.vhd $ip/TG68KdotC_Kernel.vhd \
    {*}[lsort [glob $root/rtl/mmu/*.sv]] $root/rtl/m0/m0_probe.sv] {
    if {![file isfile $src]} {error "Missing $src"}
    add_file $src
}
add_file probe.sdc
if {$::env(NANO_MODE) eq "board"} {
    if {$mhz != 27} {error "Board requires 27 MHz"}
    add_file $root/boards/nano20k/nano_m0.sv
    add_file $root/boards/nano20k/nano.cst
    set_option -top_module nano_m0
} elseif {$::env(NANO_MODE) eq "audit"} {
    # Post-route netlist for scripts/check-audit.sh. Needs most package pins.
    add_file $root/rtl/m0/m0_audit.sv
    add_file $root/boards/nano20k/audit.cst
    set_option -top_module m0_audit
    set_option -use_sspi_as_gpio 1
    set_option -use_mspi_as_gpio 1
    set_option -gen_verilog_sim_netlist 1
} elseif {$::env(NANO_MODE) in {video video81}} {
    # CPU, SDRAM and display prototype. See docs/video/scanout.md.
    if {$mhz != 27} {error "Video requires the 27 MHz board clock"}
    set fast [expr {$::env(NANO_MODE) eq "video81"}]
    set fd [open nano_speed.sv w]
    puts $fd "package nano_speed; localparam bit FAST = 1'b$fast; endpackage"
    close $fd
    add_file nano_speed.sv
    lassign [expr {$fast ? {3 1 225} : {12 5 247.5}}] mul div phase
    set fd [open probe.sdc w]
    puts $fd {create_clock -name clk27 -period 37.037 [get_ports {clk}]}
    puts $fd {create_generated_clock -name ser_clk -source [get_ports {clk}] -master_clock clk27 -multiply_by 55 -divide_by 4 [get_pins {vid_pll/CLKOUT}]}
    puts $fd {create_generated_clock -name pix_clk -source [get_pins {vid_pll/CLKOUT}] -master_clock ser_clk -divide_by 5 [get_pins {video_clock/pix_div/CLKOUT}]}
    puts $fd "create_generated_clock -name mem_clk -source \[get_ports {clk}\] -master_clock clk27 -multiply_by $mul -divide_by $div \[get_pins {cpu_pll/CLKOUT}\]"
    puts $fd {create_generated_clock -name cpu_clk -source [get_pins {cpu_pll/CLKOUT}] -master_clock mem_clk -divide_by 4 [get_pins {cpu_pll/CLKOUTD}]}
    puts $fd "create_generated_clock -name sdram_clk -source \[get_ports {clk}\] -master_clock clk27 -multiply_by $mul -divide_by $div -phase $phase \[get_pins {cpu_pll/CLKOUTP}\]"
    # Assumed device limits (setup 2, hold 1, access 6, output hold 2 ns) combined
    # with the routed delay of O_sdram_clk to its pin, 5.7 ns slow and 4.1 ns fast.
    puts $fd {set_output_delay -clock sdram_clk -max -3.7 [get_ports {O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n O_sdram_dqm[*] O_sdram_ba[*] O_sdram_addr[*] IO_sdram_dq[*]}]}
    puts $fd {set_output_delay -clock sdram_clk -min -5.1 [get_ports {O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n O_sdram_dqm[*] O_sdram_ba[*] O_sdram_addr[*] IO_sdram_dq[*]}]}
    # CAS 2: data is captured on the second controller edge after its launch edge.
    # set_multicycle_path had no effect here, so one period is taken off the delays.
    set period [expr {37.037 * $div / $mul}]
    foreach {edge delay} {max 11.7 min 6.1} {
        puts $fd "set_input_delay -clock sdram_clk -$edge [expr {$delay - $period}] \[get_ports {IO_sdram_dq\[*\]}\]"
    }
    # The summary tables leave pin paths out. Read these sections explicitly.
    foreach check {setup hold} {
        puts $fd "report_timing -$check -from_clock \[get_clocks {sdram_clk}\] -to_clock \[get_clocks {mem_clk}\] -max_paths 5 -max_common_paths 1"
        puts $fd "report_timing -$check -from_clock \[get_clocks {mem_clk}\] -to_clock \[get_clocks {sdram_clk}\] -max_paths 5 -max_common_paths 1"
    }
    # Explicit reports replace the default ones, so ask for the slowest CPU paths too.
    puts $fd {report_timing -setup -from_clock [get_clocks {cpu_clk}] -to_clock [get_clocks {cpu_clk}] -max_paths 10 -max_common_paths 1}
    # CPU bridge: ordinary synchronous paths of one memory clock.
    puts $fd {report_timing -setup -from_clock [get_clocks {cpu_clk}] -to_clock [get_clocks {mem_clk}] -max_paths 5 -max_common_paths 1}
    puts $fd {report_timing -setup -from_clock [get_clocks {mem_clk}] -to_clock [get_clocks {cpu_clk}] -max_paths 5 -max_common_paths 1}
    puts $fd {report_timing -hold -from_clock [get_clocks {cpu_clk}] -to_clock [get_clocks {mem_clk}] -max_paths 5 -max_common_paths 1}
    puts $fd {report_timing -hold -from_clock [get_clocks {mem_clk}] -to_clock [get_clocks {cpu_clk}] -max_paths 5 -max_common_paths 1}
    puts $fd {set_clock_groups -asynchronous -group [get_clocks {clk27}] -group [get_clocks {ser_clk pix_clk}] -group [get_clocks {mem_clk cpu_clk sdram_clk}]}
    close $fd
    foreach src {rtl/video/tmds_encoder.sv rtl/video/scanout.sv rtl/video/portrait.sv rtl/video/blit20.sv
                 rtl/memory/sdram_ctl.sv
                 rtl/memory/cpu_cache.sv rtl/memory/cpu_sdram.sv rtl/system/boot_rom.sv
                 rtl/system/timer.sv rtl/system/uart.sv rtl/system/sd_spi.sv rtl/system/nano_reset.sv
                 rtl/system/host_link.sv rtl/system/input138.sv
                 rtl/system/nano_system.sv boards/nano20k/hdmi_clock.sv boards/nano20k/hdmi_out.sv
                 boards/nano20k/nano_video.sv boards/nano20k/video.cst} {
        add_file $root/$src
    }
    set_option -top_module nano_video
} else {
    # I/O standard only. Automatic LVCMOS18 runs out of compatible pins.
    add_file $root/boards/nano20k/sweep.cst
    set_option -top_module m0_probe
}
set_option -verilog_std sysv2017
set_option -vhdl_std vhd2008
# Timing-driven effort. Default effort misses 27 MHz. See docs/m0/fit.md.
set_option -place_option 2
set_option -route_option 2
run syn
run pnr
