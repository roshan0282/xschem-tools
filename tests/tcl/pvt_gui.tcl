# Run inside xschem (GUI, under Xvfb) by tests/test_pvt.sh, with tb_inv.sch open, its tb_inv.sweep.json written
# (tt/ss x -40/125 °C x VDD 1.62/1.98) and the add-on loaded through the project's xschemrc. Writes "ok|FAIL name"
# lines to $::env(OUT), then exits.
set out [open $::env(OUT) w]
proc say {name ok} { puts $::out "[expr {$ok ? "ok  " : "FAIL"}] $name"; flush $::out }
proc tk_messageBox {args} { lappend ::boxes [dict get $args -message]; return ok }
set ::boxes {}
proc wait {var secs} {
    set t0 [clock seconds]
    while {[set $var] && [clock seconds] - $t0 < $secs} { after 100; update }
}
proc errors {} { lmap b $::boxes {if {[string match *Regenerate* $b]} continue; set b} }

set m .menubar.simulation
say "the Simulation menu has Open PVT results…" [expr {[$m entrycget 4 -label] eq "Open PVT results…"}]

# the interactive sweep of the same conditions, for comparison
xschem_tools::sweeprun::run
wait xschem_tools::sweeprun::busy 180
set sweep {}
foreach r [dict get $xschem_tools::sweeprun::last results] {
    dict set sweep [list [dict get $r corner] [dict get $r values temperature] [dict get $r values VDD]] \
        [dict get $r measures tpd_hl]
}
say "the interactive sweep ran (8 runs)" [expr {[dict size $sweep] == 8}]

# the dialog: PVT batch is offered for corners, temperatures and one supply, not with a param row
xschem_tools::sweeprun::dialog
update
namespace upvar xschem_tools::sweeprun v v
say "the dialog offers PVT batch" [.xt_sweep.f.b.pvt instate !disabled]
set v(3,type) param; set v(3,name) rl; set v(3,text) "1k 2k"
xschem_tools::sweeprun::refresh
say "not with a param row" [.xt_sweep.f.b.pvt instate disabled]
set v(3,type) {}; set v(3,name) {}; set v(3,text) {}
xschem_tools::sweeprun::refresh
if {[info exists ::env(SHOTS)]} { update; after 300; update; exec xwd -silent -id [wm frame .xt_sweep] -out $::env(SHOTS)/pvt-dialog.xwd }
set ::boxes {}
.xt_sweep.f.b.pvt invoke
say "PVT batch closes the dialog and starts" [expr {![winfo exists .xt_sweep] && $xschem_tools::pvt::busy}]
wait xschem_tools::pvt::busy 400
say "the batch ends, no error box" [expr {!$xschem_tools::pvt::busy && ![llength [errors]]}]
if {[llength [errors]]} { puts $::out "     box: [lindex [errors] end]" }
if {![info exists xschem_tools::pvt::last]} {
    puts $::out "     output: [string range $xschem_tools::pvt::last_output end-800 end]"
    close $out; exit
}
set l $xschem_tools::pvt::last
set f [open $::env(RESULTS) w]; puts $f [dict get $l file]; close $f
set res [dict get $l results]
set conds [dict get $res conditions]
say "8 conditions, all ok" [expr {[llength $conds] == 8 && [llength [lmap c $conds {
    if {[dict get $c status] eq "ok"} {set c} else continue}]] == 8}]
set worst 0
foreach c $conds {
    set k [list [dict get $c corner] [format %.12g [dict get $c temperature]] [format %.12g [dict get $c supply]]]
    set k [list [lindex $k 0] [expr {[lindex $k 1] == -40 ? -40 : 125}] [expr {[lindex $k 2] < 1.8 ? 1.62 : 1.98}]]
    if {![dict exists $sweep $k] || ![dict exists $c results tpd_hl]} { set worst 1; break }
    set s [dict get $sweep $k]
    set worst [expr {max($worst, abs([dict get $c results tpd_hl] - $s) / abs($s))}]
}
say "every condition's tpd_hl is the interactive sweep's (within 0.5%, worst [format %.2g $worst])" \
    [expr {$worst < 0.005}]
say "each condition has its own raw file" [expr {[llength [lsort -unique [lmap c $conds {dict get $c raw}]]] == 8 &&
    [llength [lmap c $conds {if {[file exists [file join [dict get $l dir] [dict get $c raw]]]} {set c} else continue}]] == 8}]
set t .xt_pvt.f.t
say "the table lists the conditions with tpd_hl" [expr {[winfo exists $t] && [llength [$t children {}]] == 8 &&
    "tpd_hl" in [$t cget -columns]}]
say "no stale-config warning" [expr {![llength [dict get $l notes]]}]
set g -1
for {set i 0} {$i < [xschem get rects 2]} {incr i} { if {[xschem getprop rect 2 $i xt_sweep] eq "1"} { set g $i } }
set node [split [string trim [xschem getprop rect 2 $g node]] \n]
say "the sweep graph now has one wave per condition" [expr {[llength $node] == 8 &&
    [string match "*; out % 0 [dict get $l dir]/tb_inv.*.raw tran" [lindex $node 0]]}]
set y1 [xschem getprop rect 2 $g y1]; set y2 [xschem getprop rect 2 $g y2]
say "y axis from the raw files ($y1 to $y2)" [expr {$y1 < -0.05 && $y1 > -0.5 && $y2 > 2.0 && $y2 < 2.4}]
if {[info exists ::env(SHOTS)]} {
    update; after 500; update
    xschem zoom_full
    xschem print png $::env(SHOTS)/pvt-graph.png 1200 900
    exec xwd -silent -id [wm frame .xt_pvt] -out $::env(SHOTS)/pvt-table.xwd
}
# select and double-click: the condition's raw file is loaded
$t selection set [lindex [$t children {}] 0]
xschem_tools::pvt::selected $t
xschem_tools::pvt::load_selected $t
say "a condition's raw file loads into xschem" [string match "*[lindex [$t children {}] 0].raw" [xschem raw rawfile]]
# results older than the config
set f [open tb_inv.sim.json a]; puts $f " "; close $f
xschem_tools::pvt::show [dict get $l file] 0 {}
say "a changed config is flagged" [string match "*changed since this batch ran*" [lindex [dict get $xschem_tools::pvt::last notes] 0]]
close $out
exit
