# xschem-tools: code that runs after xschem's startup (contract/environment.md, rule 5).
# Added to tcl_files by xschemrc.snippet. xschem also sources it in batch (-x), where has_x is not set:
# return there. The schematic named on the command line is not loaded yet when this runs.

# plain procs, usable in batch too
namespace eval xschem_tools {}
set ::xschem_tools::dir [file dirname [file normalize [info script]]]
source [file join $::xschem_tools::dir simcfg.tcl]
source [file join $::xschem_tools::dir simdlg.tcl]

if {![info exists ::has_x]} {return}

# Simulation menu: the simulation-command dialog. xschem has built the main window's menus by now; windows
# opened later (File > Open in new window) don't get the entry.
proc xschem_tools::add_menus {} {
    set m [expr {[catch {xschem get top_path} top] ? "" : $top}].menubar.simulation
    if {![winfo exists $m]} { set m .menubar.simulation }
    if {![winfo exists $m] || ![catch {$m index "Simulation command…"}]} { return }
    $m insert 0 command -label "Simulation command…" -command xschem_tools::simdlg::open
    $m insert 1 separator
}
xschem_tools::add_menus
