# xschem-tools: code that runs after xschem's startup (contract/environment.md, rule 5).
# Added to tcl_files by xschemrc.snippet. xschem also sources it in batch (-x), where has_x is not set:
# return there. The schematic named on the command line is not loaded yet when this runs.

# plain procs, usable in batch too
namespace eval xschem_tools {}
set ::xschem_tools::dir [file dirname [file normalize [info script]]]
source [file join $::xschem_tools::dir simcfg.tcl]
source [file join $::xschem_tools::dir simdlg.tcl]
if {![namespace exists xschem_tools::keys]} { source [file join $::xschem_tools::dir keys.tcl] }

if {![info exists ::has_x]} {return}

# Simulation menu: the simulation-command dialog, in the main window now and in windows opened later (tcl/keys.tcl
# calls this as xschem sets them up).
proc xschem_tools::add_menus {{top .}} {
    set m [expr {$top eq "." ? "" : $top}].menubar.simulation
    if {![winfo exists $m] || ![catch {$m index "Simulation command…"}]} { return }
    set acc [dict get {free Ctrl+Shift+D ltspice A none {}} [xschem_tools::keys::mode]]
    $m insert 0 command -label "Simulation command…" -command xschem_tools::simdlg::open -accelerator $acc
    $m insert 1 separator
}
xschem_tools::add_menus

# hotkeys that run add-on code (tcl/keys.tcl); the remaps were set in replace_key by xschemrc.snippet
xschem_tools::keys::bind_windows
