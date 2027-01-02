# T4. Run by scripts/console138k.sh system, which puts the sources side by side: src (ours), rtl (AP68040) and ip
# (Sipeed's example), all outside the directory gw_sh runs in.
set_device -name GW5AST-138C GW5AST-LV138PG484AC1/I0
set ip ../ip
foreach f {ddr3_memory_interface/ddr3_memory_interface.v gowin_pll/gowin_pll.v gowin_pll/gowin_pll_mod.v pll_init.v} {add_file $ip/$f}
set r ../rtl
add_file $r/ap68040_pkg.sv
add_file $r/gen/ap68040_upkg.sv
add_file $r/ap68040.sv
foreach f {alu alu_slow atc backend biu decode dmu fetch fpif muldiv predec ram snoop useq} {add_file $r/ap68040_$f.sv}
add_file $r/fpu/ap040_fpu.v
foreach f [glob -directory ../src *.sv] {add_file $f}
add_file ../src/system.cst
add_file ../src/system.sdc
set_option -top_module system
set_option -verilog_std sysv2017
set_option -include_path "[file normalize $r];[file normalize $r/fpu]"
foreach o {sspi cpu ready done i2c mspi} {set_option -use_${o}_as_gpio 1}
set_option -place_option 3
set_option -route_option 2
set_option -looplimit 20000
run syn
run pnr
