# Run inside xschem (GUI, under Xvfb) by tests/test_opt.sh, with tb_inv.sch open (M1 W={wn}, .param wn=1 in the
# code block PARAMS, wq=2 in the param.sym s1) and the add-on loaded. Writes "ok|FAIL name" lines to $::env(OUT).
set out [open $::env(OUT) w]
proc say {name ok} { puts $::out "[expr {$ok ? "ok  " : "FAIL"}] $name"; flush $::out }
proc tk_messageBox {args} { lappend ::boxes [dict get $args -message]; return ok }
set ::boxes {}
proc wait {var secs} {
    set t0 [clock seconds]
    while {[set $var] && [clock seconds] - $t0 < $secs} { after 100; update }
}
proc errors {} { lmap b $::boxes {if {[string match *Regenerate* $b]} continue; set b} }
proc shot {w name} {
    if {![info exists ::env(SHOTS)]} return
    update; after 800; update; raise $w; update
    exec xwd -silent -id [wm frame $w] -out $::env(SHOTS)/$name.xwd
}

set m .menubar.simulation
say "the Simulation menu has Optimize…" [expr {[$m entrycget 5 -label] eq "Optimize…"}]
set defs [xschem_tools::opt::schematic_params]
say "the testbench's .params: wn in the code block, wq in the param.sym" \
    [expr {[dict get $defs wn] eq {PARAMS 1 0} && [dict get $defs wq] eq {s1 2 1}}]

# the target: tpd_hl at wn=2, from a sweep
set f [open tb_inv.sweep.json w]
puts $f {{"version": "0.1.0", "axes": [{"type": "param", "name": "wn", "values": [2]}]}}
close $f
xschem_tools::sweeprun::run
wait xschem_tools::sweeprun::busy 120
set target [dict get [lindex [dict get $xschem_tools::sweeprun::last results] 0] measures tpd_hl]
say "the sweep at wn=2 gives tpd_hl ([format %.4g $target])" [string is double -strict $target]

# the dialog starts from the testbench's .params
xschem_tools::opt::dialog
update
namespace upvar xschem_tools::opt v v
say "a first dialog offers wn, a quarter to four times its value, log" \
    [expr {$v(v0,name) eq "wn" && $v(v0,min) eq "0.25" && $v(v0,max) eq "4" && $v(v0,scale) eq "log"}]
say "and shows where wn is defined" [string match "1 (PARAMS)" [.xt_opt.f.vnow0 cget -text]]
set v(v0,min) 0.42; set v(v0,max) 5
set v(v1,name) {}; set v(v1,min) {}; set v(v1,max) {}    ;# only wn is optimized
set v(g0,measure) tpd_hl; set v(g0,kind) target; set v(g0,value) [format %.6g $target]
set v(max_evals) 60
shot .xt_opt opt-dialog
set ::boxes {}
.xt_opt.f.b.run invoke
say "Run saves tb_inv.opt.json and starts" [expr {[file exists tb_inv.opt.json] && $xschem_tools::opt::busy}]
after 1500; update
shot .xt_opt_progress opt-progress
wait xschem_tools::opt::busy 600
say "it ends, no error box" [expr {!$xschem_tools::opt::busy && ![llength [errors]]}]
if {[llength [errors]]} { puts $::out "     box: [lindex [errors] end]" }
set r [dict get $xschem_tools::opt::last result_doc]
set wn [dict get $r best x wn]
say "wn found: [format %.4g $wn] (2 within 3%), [dict get $r evals] candidates" [expr {abs($wn / 2.0 - 1) < 0.03}]
say "tpd_hl reaches the target (within 1%)" \
    [expr {abs([dict get $r best worst {tpd_hl target}] / $target - 1) < 0.01}]
say "the result window shows the start and the best" [expr {[winfo exists .xt_opt_result] &&
    [.xt_opt_result.f.v01 cget -text] eq "1" && [.xt_opt_result.f.v02 cget -text] eq [format %.4g $wn]}]
shot .xt_opt_result opt-result
.xt_opt_result.f.b.apply invoke
set p [xschem getprop instance PARAMS value]
say "Apply writes the .param line ($p)" [expr {$p eq ".param wn=[format %.4g $wn]"}]
xschem undo
say "one undo restores it" [expr {[xschem getprop instance PARAMS value] eq ".param wn=1"}]

# Stop keeps the best so far: a long psade run stopped after a few candidates
set f [open tb_inv.opt.json w]
puts $f {{"version": "0.1.0", "variables": [{"name": "wn", "min": "0.42", "max": "5"}],
  "goals": [{"measure": "tpd_hl", "kind": "min"}], "method": "psade", "max_evals": 2000}}
close $f
unset -nocomplain xschem_tools::opt::state      ;# the first run's: its last candidate would end the wait at once
xschem_tools::opt::run
set t0 [clock seconds]
while {$xschem_tools::opt::busy && [clock seconds] - $t0 < 120} {
    if {[info exists xschem_tools::opt::state] && [dict exists $xschem_tools::opt::state last eval] &&
        [dict get $xschem_tools::opt::state last eval] >= 4} { break }
    after 100; update
}
if {[winfo exists .xt_opt_progress]} { .xt_opt_progress.f.stop invoke }
wait xschem_tools::opt::busy 60
set r [dict get $xschem_tools::opt::last result_doc]
say "Stop: the result is the best so far ([dict get $r evals] candidates, status [dict get $r status])" \
    [expr {[dict get $r status] eq "stopped" && [dict get $r evals] >= 4 && [dict get $r evals] < 2000}]
close $out
exit
