# Run inside xschem (GUI, under Xvfb) by tests/test_gmid.sh, with tests/gmid/tb_gmid.sch (IHP) open and the
# add-on loaded through the project's xschemrc. Writes "ok|FAIL name" lines to $::env(OUT), then exits.
set out [open $::env(OUT) w]
proc say {name ok} { puts $::out "[expr {$ok ? "ok  " : "FAIL"}] $name"; flush $::out }
proc tk_messageBox {args} { lappend ::boxes [dict get $args -message]; return ok }
set ::boxes {}
proc near {a b tol} { expr {abs($a - $b) <= $tol * abs($b)} }

set m .menubar.simulation
say "the Simulation menu has gm/ID of selected transistor" [expr {[$m entrycget 3 -label] eq "gm/ID of selected transistor"}]
xschem unselect_all
xschem_tools::gmid::show
say "nothing selected: says to select a transistor" [string match "*Select a transistor*" [lindex $::boxes end]]
set ::boxes {}
xschem select instance M3
xschem_tools::gmid::show
say "no op run yet: says so" [string match "*No operating point*" [lindex $::boxes end]]

# the op run, as the user's Simulate would: blocks from the config, saved, netlisted, ngspice in the netlist folder
xschem_tools::simcfg::apply [pwd]/tb_gmid.sim.json
xschem save
set net [xschem_tools::simrun::netlist [xschem get schname]]
catch {exec sh -c "cd [file dirname $net] && ngspice -b [file tail $net]" 2>@1} ng
foreach {dev key} {M3 xm3.nsg13_lv_nmos M1 x1.xm1.nsg13_lv_nmos M2 x1.xm2.nsg13_lv_pmos} {
    regexp "@n\\.[string map {. \\.} $key]\\\[ids\\\] = (\\S+)" $ng -> sim($dev)
}
say "ngspice ran the op" [info exists sim(M2)]

set ::boxes {}
xschem select instance M3
xschem_tools::gmid::show
set l $xschem_tools::gmid::last
set a [dict get $l answer]
say "M3: the window opens, no error" [expr {[winfo exists .xt_gmid] && ![llength $::boxes]}]
say "M3: bias read from the op (VGS 0.6, VDS 0.8, VSB 0)" [expr {[near [dict get $l bias VGS] 0.6 1e-6] &&
    [near [dict get $l bias VDS] 0.8 1e-6] && [dict get $l bias VSB] == 0}]
say "M3: the table's ID is ngspice's within 1% ([format %.4g [dict get $a id]] vs [format %.4g $sim(M3)])" \
    [near [dict get $a id] [expr {abs($sim(M3))}] 0.01]
say "M3: strong inversion at gm/ID [format %.3g [dict get $a gm_id]]" [expr {[dict get $a region] eq "strong"}]
say "M3: the table's corner and temperature are shown" [string match "*NOM, 27 °C*" [.xt_gmid.f.src cget -text]]
say "M3: finger width is the table's: no warning" [expr {![winfo exists .xt_gmid.f.note]}]
proc shot {w name} {
    if {![info exists ::env(SHOTS)]} return
    update; after 1000; update; raise $w; update
    exec xwd -silent -id [wm frame $w] -out $::env(SHOTS)/$name.xwd
}
shot .xt_gmid gmid-readout

# run again with VIN at 0.7 V: the readout reads the new op, not the one it loaded before
xschem setprop instance VIN value 0.7
xschem save
set net [xschem_tools::simrun::netlist [xschem get schname]]
catch {exec sh -c "cd [file dirname $net] && ngspice -b [file tail $net]" 2>@1}
xschem unselect_all
xschem select instance M3
xschem_tools::gmid::show
say "after a new run the readout has its bias (VGS 0.7)" [near [dict get $xschem_tools::gmid::last bias VGS] 0.7 1e-6]
xschem setprop instance VIN value 0.6
xschem save
set net [xschem_tools::simrun::netlist [xschem get schname]]
catch {exec sh -c "cd [file dirname $net] && ngspice -b [file tail $net]" 2>@1}

# inside x1: ports map to the testbench's nets
xschem select instance x1
xschem descend
foreach dev {M1 M2} {
    set ::boxes {}
    xschem unselect_all
    xschem select instance $dev
    xschem_tools::gmid::show
    set l $xschem_tools::gmid::last
    set ok [expr {![llength $::boxes] && [near [dict get $l answer id] [expr {abs($sim($dev))}] 0.01]}]
    say "$dev in x1: ID within 1% of ngspice ([format %.4g [dict get $l answer id]] vs [format %.4g [expr {abs($sim($dev))}]])" $ok
    if {[llength $::boxes]} { puts $::out "     box: [lindex $::boxes end]" }
}
say "M2 (pmos): VSG 0.6 V from vdd 1.2 and in 0.6" [near [dict get $l bias VGS] 0.6 1e-6]
xschem go_back

# sizing M3: gm/ID 12, 20 uA
xschem unselect_all
xschem select instance M3
xschem_tools::gmid::show
.xt_gmid.f.b.size invoke
namespace upvar xschem_tools::gmid s s
set s(gm_id) 12
set s(id) 20u
.xt_gmid_size.f.b.calc invoke
say "size: a W, fingers and VGS are shown" [string match "W *finger*VGS*" $s(result)]
shot .xt_gmid_size gmid-size
set s(l) 0.6
say "size: editing an entry after Compute disables Apply" [.xt_gmid_size.f.b.apply instate disabled]
set s(l) 0.5
.xt_gmid_size.f.b.calc invoke
set w [dict get $s(answer) w]
set ng [dict get $s(answer) ng]
.xt_gmid_size.f.b.apply invoke
say "size: Apply writes w with its unit and ng" \
    [expr {[xschem getprop instance M3 w] eq "[format %.4g $w]u" && [xschem getprop instance M3 ng] == $ng}]
xschem undo
say "size: one undo restores w and ng" [expr {[xschem getprop instance M3 w] eq "5u" && [xschem getprop instance M3 ng] == 1}]
close $out
exit
