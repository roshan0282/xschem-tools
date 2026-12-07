# Run inside xschem (GUI, under Xvfb) by tests/test_simdlg.sh, with tb_inv.sch open and the add-on loaded
# through the project's xschemrc. Writes "name result" lines to $::env(OUT), then exits.
set out [open $::env(OUT) w]
proc say {name ok} { puts $::out "[expr {$ok ? "ok  " : "FAIL"}] $name"; flush $::out }
proc shot {name} {
    if {![info exists ::env(SHOTS)]} return
    update; after 300; update
    exec xwd -silent -id [wm frame .xt_simcmd] -out $::env(SHOTS)/$name.xwd
}
# no modal boxes in a test: remember them, answer ok
proc tk_messageBox {args} { lappend ::boxes [dict get $args -message]; return ok }
set ::boxes {}
set m .menubar.simulation
say "the Simulation menu has the entry" [expr {[$m entrycget 0 -label] eq "Simulation command…"}]
xschem_tools::add_menus
set n 0
for {set i 0} {$i <= [$m index end]} {incr i} {
    if {[$m type $i] eq "command" && [$m entrycget $i -label] eq "Simulation command…"} { incr n }
}
say "adding the menu twice adds it once" [expr {$n == 1}]

set mode $::env(MODE)
$m invoke 0
update
say "the dialog opens" [winfo exists .xt_simcmd]
set nb .xt_simcmd.f.nb
namespace upvar xschem_tools::simdlg v v
if {$mode eq "new"} {
    say "new config: transient on with defaults" [expr {$v(tran,on) && $v(tran,stop) eq "1u"}]
    say "new config: the PDK from \$PDK" [expr {$v(models,pdk) eq "sky130A"}]
    # type into the dialog the way a user would
    $nb select $nb.tran
    foreach {f val} {stop 20n step 10p} { $nb.tran.e_$f delete 0 end; $nb.tran.e_$f insert 0 $val }
    event generate $nb.tran.e_step <KeyRelease>
    $nb.op.on invoke
    $nb.ac.on invoke
    $nb.ac.sw.oct invoke
    $nb.models.corner set ss
    set v(models,corner) ss
    $nb.models.temp delete 0 end; $nb.models.temp insert 0 85
    $nb.models.ctl insert end "meas tran tpd_hl trig v(in) val=0.9 rise=1 targ v(out) val=0.9 fall=1"
    xschem_tools::simdlg::refresh
    say "the preview follows the fields" [expr {$v(tran,preview) eq "tran 10p 20n" && $v(ac,preview) eq "ac oct 20 1 1G"}]
    say "tabs of analyses that run are ticked" [string match "✓*" [$nb tab $nb.ac -text]]
    shot transient
    $nb select $nb.models; shot models
    # an invalid value keeps the dialog open and writes nothing
    $nb.tran.e_stop delete 0 end; $nb.tran.e_stop insert 0 "20 ns"
    .xt_simcmd.f.ok invoke
    say "an invalid value is refused" [expr {[winfo exists .xt_simcmd] && [string match "*'20 ns' is not a number*" [lindex $::boxes end]]}]
    say "nothing is written while invalid" [expr {![file exists tb_inv.sim.json]}]
    $nb.tran.e_stop delete 0 end; $nb.tran.e_stop insert 0 20n
    .xt_simcmd.f.ok invoke
    say "OK closes the dialog" [expr {![winfo exists .xt_simcmd]}]
    say "OK writes tb_inv.sim.json" [file exists tb_inv.sim.json]
    say "the blocks are placed" [expr {[xschem_tools::simcfg::status tb_inv.sim.json [xschem getprop instance_notcl SIMCMD value]] eq "current"}]
    say "the schematic is modified, not saved" [expr {[xschem get modified] == 1}]
    xschem save
} elseif {$mode eq "edit"} {
    say "existing config: its values" [expr {$v(tran,step) eq "10p" && $v(models,corner) eq "ss" && $v(ac,sweep) eq "oct"}]
    say "existing config: the blocks match it" [string match "*SIMCMD matches*" [.xt_simcmd.f.note cget -text]]
    $nb.ac.on invoke
    .xt_simcmd.f.ok invoke
    say "turning AC off regenerates SIMCMD" [expr {![string match "*\nac *" [xschem getprop instance_notcl SIMCMD value]]}]
    xschem save
} elseif {$mode eq "handwritten"} {
    say "a hand-written SIMCMD is reported" [string match "*written by hand*" [.xt_simcmd.f.note cget -text]]
    say "a PDK models block is reported" [string match "*TT_MODELS also has .lib lines*" [.xt_simcmd.f.note cget -text]]
    .xt_simcmd.f.ok invoke
    say "OK asks before replacing it" [string match "*written by hand. Replace it*" [lindex $::boxes end]]
}
close $out
exit
