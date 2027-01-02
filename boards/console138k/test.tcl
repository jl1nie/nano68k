# gw_sh test.tcl NAME BUILD SRC, from an empty directory: synthesis and place and route of hello or picture.
# SRC is a directory with the sources side by side, as scripts/console138k.sh prepares it. BUILD goes into the text.
if {[llength $argv] != 3} {error "usage: gw_sh test.tcl NAME BUILD SRC"}
lassign $argv name build src
set_device -name GW5AST-138C GW5AST-LV138PG484AC1/I0
foreach f [concat [glob -directory $src *.sv] $src/$name.cst $src/$name.sdc] {add_file $f}
set_option -top_module $name
set_option -verilog_std sysv2017
set_option -place_option 2
set_option -route_option 2
