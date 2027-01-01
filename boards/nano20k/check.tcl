# Syntax and manifest check only. This does not evaluate vendor options.
proc set_device args {}
proc run args {}
proc add_file {path} {
    if {![file isfile $path]} {error "Missing $path"}
    lappend ::files [file tail $path]
}
proc set_option {option value} {
    if {$option eq "-top_module"} {set ::top $value}
    set ::options($option) $value
}
source [file join [file dirname [info script]] probe.tcl]
if {$::env(NANO_MODE) eq "board"} {
    if {$top ne "nano_m0" || "nano.cst" ni $files || "nano_m0.sv" ni $files} {
        error "Incomplete board inputs"
    }
} elseif {$::env(NANO_MODE) eq "audit"} {
    if {$top ne "m0_audit" || "audit.cst" ni $files} {error "Bad audit inputs"}
} elseif {$::env(NANO_MODE) in {video video81}} {
    if {$top ne "nano_video" || "video.cst" ni $files || "scanout.sv" ni $files || "portrait.sv" ni $files || "blit20.sv" ni $files || "sdram_ctl.sv" ni $files || "boot_rom.sv" ni $files} {error "Bad video inputs"}
} elseif {$top ne "m0_probe" || "nano.cst" in $files || "sweep.cst" ni $files} {
    error "Bad timing probe inputs"
}
foreach option {-place_option -route_option} {
    if {![info exists options($option)] || $options($option) != 2} {
        error "Missing timing-driven $option"
    }
}
if {"sweep.cst" in $files} {
    # The sweep fixes I/O standards only. Pin locations would imply a board.
    set fd [open $root/boards/nano20k/sweep.cst]
    set cst [read $fd]
    close $fd
    if {[string match *IO_LOC* $cst]} {error "Sweep must not assign pins"}
}
puts "Tcl only: $top $mhz MHz"
