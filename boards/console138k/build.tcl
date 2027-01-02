# gw_sh build.tcl EXAMPLE, from an empty directory: synthesis and place and route of the DDR3 memory test.
# EXAMPLE is ddr_memory/ddr_memory_test_uart/src of Sipeed's TangMega-138K-example; see README.md.
if {[llength $argv] != 1} {error "usage: gw_sh build.tcl EXAMPLE"}
set ex [lindex $argv 0]
set here [file dirname [file normalize [info script]]]
set root [file dirname [file dirname $here]]
set_device -name GW5AST-138C GW5AST-LV138PG484AC1/I0
foreach f {ddr3_memory_interface/ddr3_memory_interface.v gowin_pll/gowin_pll.v gowin_pll/gowin_pll_mod.v pll_init.v} {
    if {![file isfile $ex/$f]} {error "Missing $ex/$f"}
    add_file $ex/$f
}
add_file $root/rtl/memory/ddr3_bridge.sv
add_file $root/rtl/memory/ddr3_tester.sv
foreach f {cpu_pll.sv ddrtest.sv ddrtest.cst ddrtest.sdc} {add_file $here/$f}
set_option -top_module ddrtest
set_option -verilog_std sysv2017
foreach o {sspi cpu ready done i2c mspi} {set_option -use_${o}_as_gpio 1}
set_option -place_option 2
set_option -route_option 2
run syn
run pnr
