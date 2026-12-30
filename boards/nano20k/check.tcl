foreach cmd {set_device add_file set_option run} {
    proc $cmd args {}
}
source [file join [file dirname [info script]] probe.tcl]
puts "Tcl only: $mhz MHz"
