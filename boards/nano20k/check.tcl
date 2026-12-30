# Syntax and manifest check only. This does not evaluate vendor options.
proc set_device args {}
proc run args {}
proc add_file {path} {
    if {![file isfile $path]} {error "Missing $path"}
    lappend ::files [file tail $path]
}
proc set_option {option value} {
    if {$option eq "-top_module"} {set ::top $value}
}
source [file join [file dirname [info script]] probe.tcl]
if {$::env(NANO_MODE) eq "board"} {
    if {$top ne "nano_m0" || "nano.cst" ni $files || "nano_m0.sv" ni $files} {
        error "Incomplete board inputs"
    }
} elseif {$top ne "m0_probe" || "nano.cst" in $files} {
    error "Bad timing probe inputs"
}
puts "Tcl only: $top $mhz MHz"
