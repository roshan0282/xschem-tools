# Run inside xschem (GUI, under Xvfb) by tests/test_keys.sh with tb_inv.sch open; the project's xschemrc sets
# xschem_tools_keys from $XT_KEYS before the hook. Writes "ok/FAIL name" lines to $::env(OUT), then exits.
set out [open $::env(OUT) w]
proc bgerror {msg} { puts $::out "FAIL error: $msg"; flush $::out }
proc say {name ok} { puts $::out "[expr {$ok ? "ok  " : "FAIL"}] $::env(XT_KEYS): $name"; flush $::out }
proc key {ev} {
    focus -force .drw; update
    event generate .drw $ev -x 300 -y 300 -when tail; update; after 50; update
}
proc click {} {
    event generate .drw <Motion> -x 320 -y 320 -when tail; update
    foreach ev {<ButtonPress-1> <ButtonRelease-1>} { event generate .drw $ev -x 320 -y 320 -when tail; update }
    after 50; update
}
proc count {sym} {
    set n 0
    for {set i 0} {$i < [xschem get instances]} {incr i} {
        if {[file tail [xschem getprop instance $i cell::name]] eq $sym} { incr n }
    }
    return $n
}
proc rot {inst} { lindex [xschem instance_coord $inst] 4 }
proc flip {inst} { lindex [xschem instance_coord $inst] 5 }
set mode $::env(XT_KEYS)
say "the drawing window has the XschemTools tag" [expr {[lindex [bindtags .drw] 0] eq "XschemTools"}]

if {$mode eq "none"} {
    say "no keys" [expr {[bind XschemTools] eq {} && [xschem_tools::keys::list_keys] eq {}}]
    say "no replace_key entries of ours" [expr {![info exists replace_key(F3)]}]
    close $out; exit
}

# the free keys, in both keymaps
xschem select instance VIN; key <Control-Key-r>
say "Ctrl-R rotates" [expr {[rot VIN] == 1}]
key <Key-F9>
say "F9 undoes" [expr {[rot VIN] == 0}]
key <Shift-Key-F9>
say "Shift-F9 redoes" [expr {[rot VIN] == 1}]
key <Key-F9>
set n [xschem get instances]
xschem select instance VIN; key <Key-F5>
say "F5 deletes" [expr {[xschem get instances] == $n - 1}]
key <Control-Key-y>
say "Ctrl-Y redoes (nothing to redo: no change)" [expr {[xschem get instances] == $n - 1}]
key <Key-F9>
say "F9 brings it back" [expr {[xschem get instances] == $n}]
key <Key-F3>
say "F3 starts a wire" [expr {[xschem get ui_state] != 0}]
key <Key-Escape>
key <Control-Shift-Key-D>
say "Ctrl-Shift-D opens the simulation dialog" [winfo exists .xt_simcmd]
destroy .xt_simcmd

if {$mode eq "ltspice"} {
    foreach {k sym} {r res.sym c capa.sym l ind.sym d diode.sym g gnd.sym} {
        set before [count $sym]
        key <Key-$k>; click; key <Key-Escape>
        say "[string toupper $k] places $sym" [expr {[count $sym] == $before + 1}]
    }
    key <Key-a>
    say "A opens the simulation dialog" [winfo exists .xt_simcmd]
    destroy .xt_simcmd
    xschem unselect_all; xschem select instance VIN; key <Control-Key-e>
    say "Ctrl-E mirrors" [expr {[flip VIN] == 1}]
    key <Control-Key-z>
    say "Ctrl-Z undoes" [expr {[flip VIN] == 0}]
    say "the menu shows A" [expr {[.menubar.simulation entrycget 0 -accelerator] eq "A"}]
} else {
    set before [count res.sym]
    key <Key-r>; click; key <Key-Escape>
    say "r is still xschem's rectangle, not a resistor" [expr {[count res.sym] == $before}]
    say "xschem's F3 setting from the user's rc is kept" [expr {$replace_key(F3) eq "Key-l"}]
    say "F3 is not listed as ours" [expr {"F3" ni [xschem_tools::keys::list_keys]}]
    say "the menu shows Ctrl+Shift+D" [expr {[.menubar.simulation entrycget 0 -accelerator] eq "Ctrl+Shift+D"}]
}

# a window opened later (tabs off: its own drawing window) gets the tag and the menu entry
set tabbed_interface 0
xschem new_schematic create
update; after 300; update
set new [xschem get current_win_path]
say "a new window ($new) gets the keys" [expr {$new ne ".drw" && [lindex [bindtags $new] 0] eq "XschemTools"}]
set top [winfo toplevel $new]
say "a new window gets the menu entry" [expr {[$top.menubar.simulation entrycget 0 -label] eq "Simulation command…"}]
close $out
exit
