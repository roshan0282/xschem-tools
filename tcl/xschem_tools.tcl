# xschem-tools: code that runs after xschem's startup (contract/environment.md, rule 5).
# Added to tcl_files by xschemrc.snippet. xschem also sources it in batch (-x), where has_x is not set:
# return there. The schematic named on the command line is not loaded yet when this runs.

# plain procs, usable in batch too
namespace eval xschem_tools {}
set ::xschem_tools::dir [file dirname [file normalize [info script]]]
source [file join $::xschem_tools::dir simcfg.tcl]
source [file join $::xschem_tools::dir simdlg.tcl]
if {![namespace exists xschem_tools::keys]} { source [file join $::xschem_tools::dir keys.tcl] }
source [file join $::xschem_tools::dir layout.tcl]
source [file join $::xschem_tools::dir simrun.tcl]
source [file join $::xschem_tools::dir sweep.tcl]
source [file join $::xschem_tools::dir sweeprun.tcl]
source [file join $::xschem_tools::dir gmid.tcl]
source [file join $::xschem_tools::dir pvt.tcl]
source [file join $::xschem_tools::dir opt.tcl]

if {![info exists ::has_x]} {return}

# Simulation menu: the simulation-command dialog, Simulate extracted views (tcl/simrun.tcl), Sweep
# (tcl/sweeprun.tcl), gm/ID (tcl/gmid.tcl), PVT results (tcl/pvt.tcl) and Optimize (tcl/opt.tcl), in the main
# window now and in windows opened later (tcl/keys.tcl calls this as xschem sets them up).
proc xschem_tools::add_menus {{top .}} {
    set m [expr {$top eq "." ? "" : $top}].menubar.simulation
    if {![winfo exists $m] || ![catch {$m index "Simulation command…"}]} { return }
    set acc [dict get {free Ctrl+Shift+D ltspice A none {}} [xschem_tools::keys::mode]]
    $m insert 0 command -label "Simulation command…" -command xschem_tools::simdlg::open -accelerator $acc
    $m insert 1 command -label "Simulate extracted views" -command xschem_tools::simrun::extracted
    $m insert 2 command -label "Sweep (.step)…" -command xschem_tools::sweeprun::dialog
    set acc [expr {[xschem_tools::keys::mode] eq "none" ? "" : "Ctrl+Shift+G"}]
    $m insert 3 command -label "gm/ID of selected transistor" -command xschem_tools::gmid::show -accelerator $acc
    $m insert 4 command -label "Open PVT results…" -command xschem_tools::pvt::open_results
    $m insert 5 command -label "Optimize…" -command xschem_tools::opt::dialog
    $m insert 6 separator
    # Layout menu, before Help: cross-probing with KLayout (tcl/layout.tcl)
    set bar [expr {$top eq "." ? "" : $top}].menubar
    if {![winfo exists $bar.xt_layout]} {
        menu $bar.xt_layout -tearoff 0
        $bar insert Help cascade -label Layout -menu $bar.xt_layout
        set acc [expr {[xschem_tools::keys::mode] eq "none" ? "" : "Ctrl+Shift+L"}]
        $bar.xt_layout add command -label "Show selection in layout" -accelerator $acc \
            -command xschem_tools::layout::show_selection
        $bar.xt_layout add command -label "Push to layout (saves first)" -command xschem_tools::layout::push
        $bar.xt_layout add separator
        $bar.xt_layout add command -label "Check KLayout connection" -command xschem_tools::layout::ping
    }
}
xschem_tools::add_menus

# hotkeys that run add-on code (tcl/keys.tcl); the remaps were set in replace_key by xschemrc.snippet
xschem_tools::keys::bind_windows
