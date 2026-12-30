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
