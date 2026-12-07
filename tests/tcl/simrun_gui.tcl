# Run inside xschem (GUI, under Xvfb) by tests/test_simrun.sh, with tb_inv.sch open and the add-on loaded through
# the project's xschemrc. MODE: extracted (the config binds inv to rc) or schematic (no extracted view).
# Writes "ok|FAIL name" lines to $::env(OUT), then exits.
set out [open $::env(OUT) w]
proc say {name ok} { puts $::out "[expr {$ok ? "ok  " : "FAIL"}] $name"; flush $::out }
proc tk_messageBox {args} { lappend ::boxes [dict get $args -message]; return ok }
set ::boxes {}
set m .menubar.simulation
say "$::env(MODE): the Simulation menu has Simulate extracted views" \
    [expr {[$m entrycget 1 -label] eq "Simulate extracted views"}]
$m invoke 1

if {$::env(MODE) eq "schematic"} {
    say "schematic only: refused, pointing at Simulate" \
        [expr {[llength $::boxes] == 1 && [string match "*use Simulate*" [lindex $::boxes 0]]}]
    say "schematic only: nothing runs" [expr {!$xschem_tools::simrun::busy}]
} else {
    say "extracted: asks to regenerate the stale blocks first" [string match "*Regenerate*" [lindex $::boxes 0]]
    say "extracted: the event loop runs during the run" $xschem_tools::simrun::busy
    set t0 [clock seconds]
    while {$xschem_tools::simrun::busy && [clock seconds] - $t0 < 60} { after 100; update }
    say "extracted: the run ends, no error box" [expr {!$xschem_tools::simrun::busy && [llength $::boxes] == 1}]
    if {[llength $::boxes] > 1} { puts $::out "     box: [lindex $::boxes end]" }
    if {[info exists xschem_tools::simrun::last]} {
        set l $xschem_tools::simrun::last
        set deck [dict get $l deck]
        say "extracted: the deck is in <netlist>.kt/" [string match *.spice.kt [file dirname $deck]]
        set f [open $deck]; set text [read $f]; close $f
        say "extracted: the deck uses the rc netlist" [regexp {x1 in out vdd 0 inv__rc} $text]
        say "extracted: the measurement is reported" [string match "tpd_hl *" [lindex [dict get $l meas] 0]]
        say "extracted: ngspice's output is kept next to the deck" [file exists [dict get $l log]]
        say "extracted: the raw file is loaded, its tran plot" \
            [expr {[xschem raw rawfile] eq [dict get $l raw] && [xschem raw sim_type] eq "tran"}]
        say "extracted: v(out) is in it" [expr {"v(out)" in [string tolower [xschem raw list]]}]
    } else {
        say "extracted: a result" 0
    }
}
close $out
exit
