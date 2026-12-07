# xschem-tools: code that runs after xschem's startup (contract/environment.md, rule 5).
# Added to tcl_files by xschemrc.snippet. xschem also sources it in batch (-x), where has_x is not set:
# return there. The schematic named on the command line is not loaded yet when this runs.
# plain procs, usable in batch too
source [file join [file dirname [file normalize [info script]]] simcfg.tcl]

if {![info exists ::has_x]} {return}
# Stub: menus, key bindings and cross-probing are still to be written.
