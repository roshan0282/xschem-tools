# Run inside xschem (GUI, under Xvfb) by tests/test_sweep.sh, with tb_inv.sch open, its tb_inv.sweep.json written
# and the add-on loaded through the project's xschemrc. Writes "ok|FAIL name" lines to $::env(OUT), then exits.
set out [open $::env(OUT) w]
proc say {name ok} { puts $::out "[expr {$ok ? "ok  " : "FAIL"}] $name"; flush $::out }
proc tk_messageBox {args} { lappend ::boxes [dict get $args -message]; return ok }
set ::boxes {}
set m .menubar.simulation
say "the Simulation menu has Sweep (.step)…" [expr {[$m entrycget 2 -label] eq "Sweep (.step)…"}]
$m invoke 2
update
namespace upvar xschem_tools::sweeprun v v
say "the dialog opens with the file's rows" \
    [expr {[winfo exists .xt_sweep] && $v(0,type) eq "corner" && $v(1,type) eq "temperature" && $v(2,name) eq "VDD"}]
say "the dialog counts the runs" [expr {$v(count) eq "8 runs"}]
set v(1,text) "-40 27 125"
xschem_tools::sweeprun::refresh
say "the count follows the rows" [expr {$v(count) eq "12 runs"}]
set v(1,text) "-40 125"
xschem_tools::sweeprun::refresh
if {[info exists ::env(SHOTS)]} { update; after 300; update; exec xwd -silent -id [wm frame .xt_sweep] -out $::env(SHOTS)/sweep-dialog.xwd }
.xt_sweep.f.b.run invoke
say "Run closes the dialog and starts" [expr {![winfo exists .xt_sweep] && $xschem_tools::sweeprun::busy}]
set t0 [clock seconds]
while {$xschem_tools::sweeprun::busy && [clock seconds] - $t0 < 120} { after 100; update }
set errors [lmap b $::boxes {if {[string match *Regenerate* $b]} continue; set b}]
say "the sweep ends, no error box" [expr {!$xschem_tools::sweeprun::busy && ![llength $errors]}]
if {[llength $errors]} { puts $::out "     box: [lindex $errors end]" }
set l $xschem_tools::sweeprun::last
set dir [dict get $l dir]
say "one deck and raw file per corner" [expr {[file exists $dir/tb_inv.tt.raw] && [file exists $dir/tb_inv.ss.raw]}]
set res [dict get $l results]
say "8 runs, each with tpd_hl" [expr {[llength $res] == 8 && [llength [lmap r $res {
    if {[dict exists $r measures tpd_hl]} {set r} else continue}]] == 8}]
set tpd [lmap r $res {dict get $r measures tpd_hl}]
say "ss is slower than tt in every run" [expr {[lindex $tpd 4] > [lindex $tpd 0] && [lindex $tpd 7] > [lindex $tpd 3]}]
say "125°C is slower than -40°C" [expr {[lindex $tpd 2] > [lindex $tpd 0]}]
set csv [split [string trim [exec cat [dict get $l csv]]] \n]
say "measures.csv: corner, the stepped values, tpd_hl (no xt_ ranges), 8 rows" \
    [expr {[lindex $csv 0] eq "corner,temperature,VDD,tpd_hl" && [llength $csv] == 9}]
set g -1
for {set i 0} {$i < [xschem get rects 2]} {incr i} { if {[xschem getprop rect 2 $i xt_sweep] eq "1"} { set g $i } }
say "a graph was placed" [expr {$g >= 0}]
set node [xschem getprop rect 2 $g node]
say "the graph has one wave line per run" [expr {[llength [split [string trim $node] \n]] == 8}]
say "each wave line names its run, dataset and raw file" \
    [string match "ss 125°C VDD=1.98; out % 3 $dir/tb_inv.ss.raw tran" [lindex [split [string trim $node] \n] end]]
set ax [lmap k {autoload vlegend x1 x2 y1 y2} {xschem getprop rect 2 $g $k}]
lassign $ax al vl x1 x2 y1 y2
say "the graph loads its own raw files, legend stacked" [expr {$al == 1 && $vl == 1}]
say "x axis: the transient, 0 to 20n" [expr {$x1 == 0 && abs($x2 - 2e-8) < 1e-15}]
say "y axis: every run's range of out, with a margin" [expr {$y1 < -0.15 && $y1 > -0.5 && $y2 > 2.05 && $y2 < 2.4}]
if {!($y1 < -0.15 && $y1 > -0.5 && $y2 > 2.05 && $y2 < 2.4)} { puts $::out "     axes: $ax" }
say "the measure table is shown" [expr {[winfo exists .xt_sweep_meas] && [llength [.xt_sweep_meas.f.t children {}]] == 8}]
xschem raw_read $dir/tb_inv.ss.raw tran
say "xschem reads 4 datasets from a corner's raw file" [expr {[xschem raw datasets] == 4}]
if {[info exists ::env(SHOTS)]} {
    update; after 500; update
    xschem zoom_full
    xschem print png $::env(SHOTS)/sweep-graph.png 1200 900
    exec xwd -silent -id [wm frame .xt_sweep_meas] -out $::env(SHOTS)/sweep-table.xwd
}
# run again: the same graph is updated, not a second one placed
set ::boxes {}
xschem_tools::sweeprun::run
set t0 [clock seconds]
while {$xschem_tools::sweeprun::busy && [clock seconds] - $t0 < 120} { after 100; update }
set n 0
for {set i 0} {$i < [xschem get rects 2]} {incr i} { if {[xschem getprop rect 2 $i xt_sweep] eq "1"} { incr n } }
say "running again reuses the graph" [expr {$n == 1 && ![llength $::boxes]}]

# post-layout corners: bind inv to its RC view (a stand-in kpex netlist with 50 fF more on out); klayout-tools
# assembles the deck once and every corner's deck is made from it
if {[info exists ::env(KT)]} {
    set sch_tpd $tpd
    set f [open tb_inv.sim.json]; set cfg [read $f]; close $f
    set f [open tb_inv.sim.json w]; puts -nonewline $f [string map {{"inv": "schematic"} {"inv": "rc"}} $cfg]; close $f
    set ::boxes {}
    xschem_tools::sweeprun::run
    set t0 [clock seconds]
    while {$xschem_tools::sweeprun::busy && [clock seconds] - $t0 < 180} { after 100; update }
    set errors [lmap b $::boxes {if {[string match *Regenerate* $b]} continue; set b}]
    say "extracted: the sweep ends, no error box" [expr {!$xschem_tools::sweeprun::busy && ![llength $errors]}]
    if {[llength $errors]} { puts $::out "     box: [lindex $errors end]" }
    set l $xschem_tools::sweeprun::last
    set dir [dict get $l dir]
    set f [open $dir/tb_inv.ss.spice]; set deck [read $f]; close $f
    say "extracted: each corner's deck is the assembled one (cells file, inv__rc)" \
        [expr {[regexp {\.include \S+tb_inv\.schematic\.cells\.spice} $deck] && [string match "*inv__rc*" $deck]
               && [string match "*sky130.lib.spice ss*" $deck] && ![string match "*sky130.lib.spice tt*" $deck]}]
    set res [dict get $l results]
    set ex_tpd [lmap r $res {expr {[dict exists $r measures tpd_hl] ? [dict get $r measures tpd_hl] : 0}}]
    set slower 1
    foreach s $sch_tpd e $ex_tpd { if {!($e > $s * 1.2)} { set slower 0 } }
    say "extracted: 8 runs, each slower than the schematic's (50 fF more)" [expr {[llength $res] == 8 && $slower}]
    if {!$slower} { puts $::out "     schematic $sch_tpd\n     extracted $ex_tpd" }
}
close $out
exit
