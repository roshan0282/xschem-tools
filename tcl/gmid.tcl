# xschem-tools: gm/ID for the selected transistor (docs/integration-map.md, L3). After an operating-point run,
# Simulation > gm/ID of selected transistor (Ctrl+Shift+G) reads the device's terminal voltages from the op raw
# file and looks up gm/ID, fT, gm/gds and its inversion level in a gm/ID table; Size… finds the W for a chosen
# gm/ID, L and drain current and writes it to the instance (one undo step). The lookups run in
# python/xt_gmid.py (pygmid), as a separate process.
#
# Tables: pygmid techsweep files named <model>.mat, looked for in $XT_GMID_DIR (colon separated), the testbench's
# folder's gmid/, then /foss/examples/analog-course/gmid (IIC-OSIC-TOOLS' IHP tables).
#
# Plain Tcl parts (to_um, fmt_um, table_dirs, find_table, bias, ask) run in tclsh.

package require json

namespace eval xschem_tools::gmid {
    variable W .xt_gmid
    variable SUFFIX {t 1e12 g 1e9 meg 1e6 k 1e3 m 1e-3 u 1e-6 n 1e-9 p 1e-12 f 1e-15}
    variable COURSE /foss/examples/analog-course/gmid
}

# -- plain Tcl ------------------------------------------------------------------------------------------------
# A length attribute in um: "0.5u" and "5e-7" are metres, a plain number of 1e-3 or more is um (sky130's W=1)
proc xschem_tools::gmid::to_um {v} {
    variable SUFFIX
    set v [string trim $v]
    if {![regexp -nocase {^([+-]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:e[+-]?[0-9]+)?)(meg|[tgkmunpf])?$} $v -> x s]} {
        error "'$v' is not a length"
    }
    if {$s ne {}} { return [expr {$x * [dict get $SUFFIX [string tolower $s]] * 1e6}] }
    return [expr {$x < 1e-3 ? $x * 1e6 : double($x)}]
}

# A length typed in a dialog: um ("0.5"), or with a unit ("0.5u", "500n")
proc xschem_tools::gmid::entry_um {v} {
    set v [string trim $v]
    if {[string is double -strict $v]} { return [expr {double($v)}] }
    return [to_um $v]
}

# A width or length in um, written the way the instance had it: with "u" (IHP: w=10u), or a plain um number
proc xschem_tools::gmid::fmt_um {um like} {
    set n [format %.4g $um]
    if {[regexp -nocase {[0-9.]u$} [string trim $like]]} { return ${n}u }
    if {[regexp -nocase {e-[0-9]+$} [string trim $like]]} { return [format %.4g [expr {$um * 1e-6}]] }
    return $n
}

proc xschem_tools::gmid::table_dirs {sch} {
    variable COURSE
    set dirs {}
    if {[info exists ::env(XT_GMID_DIR)]} { lappend dirs {*}[split $::env(XT_GMID_DIR) :] }
    if {$sch ne {}} { lappend dirs [file join [file dirname $sch] gmid] }
    lappend dirs $COURSE
    return [lmap d $dirs {if {$d eq {}} continue; set d}]
}

proc xschem_tools::gmid::find_table {model sch} {
    foreach d [table_dirs $sch] {
        set f [file join $d $model.mat]
        if {[file readable $f]} { return $f }
    }
    error "No gm/ID table $model.mat (looked in [join [table_dirs $sch] {, }]). Make one with pygmid's sweep mode\
        (python3 -m pygmid --mode sweep --config <file>) and put it in the testbench's gmid/ folder."
}

# The table's bias from the terminal voltages: magnitudes, as the tables hold them (a PMOS table has VSG, VSD,
# VBS). Source and drain swap when the drain is the lower (NMOS) or higher (PMOS) end.
proc xschem_tools::gmid::bias {kind vd vg vs vb} {
    if {$kind eq "pmos"} {
        if {$vd > $vs} { lassign [list $vs $vd] vd vs }
        set out [dict create VGS [expr {$vs - $vg}] VDS [expr {$vs - $vd}] VSB [expr {$vb - $vs}]]
    } else {
        if {$vd < $vs} { lassign [list $vs $vd] vd vs }
        set out [dict create VGS [expr {$vg - $vs}] VDS [expr {$vd - $vs}] VSB [expr {$vs - $vb}]]
    }
    # tiny negatives (a bulk a few uV off its source) read as 0
    dict for {k v} $out { if {$v < 0 && $v > -1e-3} { dict set out $k 0.0 } }
    return $out
}

proc xschem_tools::gmid::helper {} {
    file join [file dirname [file dirname [file normalize [info script]]]] python xt_gmid.py
}
# info script is only right while this file is being sourced
set ::xschem_tools::gmid::HELPER [xschem_tools::gmid::helper]

# One request to python/xt_gmid.py: `q` is a dict (numbers as numbers); returns the answer as a dict, error with the
# helper's message when it fails.
proc xschem_tools::gmid::ask {q} {
    package require json::write
    set obj {}
    dict for {k v} $q {
        # numbers as JSON numbers (Tcl takes ".5" and "0x10", JSON doesn't)
        lappend obj $k [expr {[string is double -strict $v] ? double($v) : [json::write string $v]}]
    }
    # exits 1 on an error, with its answer still on stdout (and Tcl's "child process exited abnormally" after it)
    catch {exec python3 -I $::xschem_tools::gmid::HELPER [json::write object {*}$obj] 2>@1} out
    set line [lsearch -inline -glob [lreverse [split [string trim $out] \n]] "\{*"]
    if {$line eq {} || [catch {json::json2dict $line} a]} {
        error "the gm/ID helper failed: [string trim $out]"
    }
    if {![dict get $a ok]} { error [dict get $a error] }
    return $a
}

# -- in xschem ------------------------------------------------------------------------------------------------
proc xschem_tools::gmid::say {ok text} { xschem_tools::layout::say $ok $text }

# The first instance attribute set among `names` ("" if none)
proc xschem_tools::gmid::attr {inst names} {
    foreach n $names {
        set v [xschem getprop instance $inst $n]
        if {$v ne {}} { return [list $n $v] }
    }
    return [list [lindex $names 0] {}]
}

# The selected MOSFET: {name kind model w l ng m wattr lattr ngattr wraw lraw nets {D G S B}}
proc xschem_tools::gmid::device {} {
    foreach i [xschem selected_set] {
        set kind [xschem getprop instance $i cell::type]
        if {$kind ni {nmos pmos}} { continue }
        set name [xschem getprop instance $i name]
        set model [xschem getprop instance $i model]
        if {$model eq {}} { set model [xschem get_sym_name $i 0 0] }
        lassign [attr $i {w W}] wattr wraw
        lassign [attr $i {l L}] lattr lraw
        lassign [attr $i {ng nf NF}] ngattr ng
        lassign [attr $i {m mult}] - m
        if {$wraw eq {} || $lraw eq {}} { error "$name has no W or L attribute" }
        set nets {}
        foreach p {D G S B} {
            if {[catch {xschem instance_net $i $p} n] || $n eq {}} { error "$name: no net on pin $p" }
            dict set nets $p $n
        }
        return [dict create name $name kind $kind model $model w [to_um $wraw] l [to_um $lraw] \
            ng [expr {$ng eq {} ? 1 : $ng}] m [expr {$m eq {} ? 1 : $m}] wattr $wattr lattr $lattr \
            ngattr $ngattr wraw $wraw lraw $lraw nets $nets]
    }
    error "Select a transistor (nmos or pmos) first."
}

# The op raw file of the top testbench, loaded (xschem's own op raw if one is loaded, else <netlist>.raw's op)
proc xschem_tools::gmid::op_loaded {} {
    if {[set_netlist_dir 0] eq {}} { error "No netlist folder." }
    set top [xschem get schname 0]
    # <testbench>.raw, or the sim config's output.raw
    set name "[file rootname [file tail $top]].raw"
    set cfg [xschem_tools::simcfg::config_of_schematic $top]
    if {[file exists $cfg] && ![catch {xschem_tools::simcfg::read $cfg} d]} {
        set name [xschem_tools::simrun::raw_file $cfg $d]
    }
    set raw [file join [regsub {/$} $::netlist_dir {}] $name]
    # read again every time (raw_read replaces what is loaded): a run since the last look rewrote the file
    if {![file exists $raw]} {
        if {![catch {xschem raw sim_type} t] && $t eq "op"} { return [xschem raw rawfile] }
        error "No operating point: run the testbench with an op analysis first ($raw)."
    }
    if {[catch {xschem raw_read $raw op} e] || [catch {xschem raw sim_type} t] || $t ne "op"} {
        error "[file tail $raw] has no operating point (op) plot."
    }
    # the file is the top testbench's: read inside a subcircuit, xschem would tie it to that level, and its
    # ports would no longer map up to the testbench's nets (resolved_net)
    xschem set raw_level 0
    return $raw
}

# A net's voltage in the loaded op: through its top-level name (ports map up); ground is not in the raw file
proc xschem_tools::gmid::volts {net} {
    set r [xschem resolved_net $net]
    if {[string tolower $r] in {0 gnd}} { return 0.0 }
    if {[catch {xschem raw value $r 0} v] || ![string is double -strict $v]} {
        error "No voltage for net $net ($r) in the op results: is it saved?"
    }
    return $v
}

# Simulation > gm/ID of selected transistor
proc xschem_tools::gmid::show {} {
    variable last
    if {[catch {
        set dev [device]
        set sch [xschem get schname 0]
        set table [find_table [dict get $dev model] $sch]
        set raw [op_loaded]
        set v {}
        foreach p {D G S B} { lappend v [volts [dict get $dev nets $p]] }
        set b [bias [dict get $dev kind] {*}$v]
        set a [ask [dict create op point table $table L [dict get $dev l] VGS [dict get $b VGS] \
            VDS [dict get $b VDS] VSB [dict get $b VSB] W [dict get $dev w] NG [dict get $dev ng] M [dict get $dev m]]]
        set info [ask [dict create op info table $table]]
    } err]} {
        say 0 "gm/ID: $err"
        tk_messageBox -icon error -title "gm/ID" -parent [xschem get topwindow] -message $err
        return
    }
    set last [dict create dev $dev table $table bias $b answer $a info $info raw $raw \
        where [list [xschem get current_name] [xschem get sch_path]]]
    window
}

proc xschem_tools::gmid::window {} {
    variable W
    variable last
    set dev [dict get $last dev]
    set a [dict get $last answer]
    set b [dict get $last bias]
    set info [dict get $last info]
    set kind [dict get $dev kind]
    set p [expr {$kind eq "pmos" ? {VSG VSD VBS} : {VGS VDS VSB}}]
    set lines [list \
        [list Device "[dict get $dev name] ([dict get $dev model]), W [format %.4g [dict get $dev w]] um,\
            L [format %.4g [dict get $dev l]] um, ng [dict get $dev ng], m [dict get $dev m]"] \
        [list Bias "[lindex $p 0] [format %.4g [dict get $b VGS]] V, [lindex $p 1] [format %.4g [dict get $b VDS]] V,\
            [lindex $p 2] [format %.4g [dict get $b VSB]] V"] \
        [list gm/ID "[format %.3g [dict get $a gm_id]] /V ([dict get $a region] inversion)"] \
        [list fT "[fmt_hz [dict get $a ft]]"] \
        [list gm/gds "[format %.3g [dict get $a gm_gds]]"] \
        [list VT "[format %.3g [dict get $a vt]] V"] \
        [list "ID (table)" "[fmt_a [dict get $a id]]"]]
    set note {}
    set wf [dict get $a w_finger]
    set wt [dict get $a w_table]
    if {abs($wf - $wt) / $wt > 0.2} {
        set note "Finger width [format %.3g $wf] um is not the table's [format %.3g $wt] um: ID/W, and so the ID\
            estimate, can be off by 10% or more. gm/ID, fT and gm/gds change less."
    }
    set src "Table: [file tail [dict get $last table]]"
    if {[dict exists $info corner]} { append src ", [dict get $info corner]" }
    if {[dict exists $info temp_c]} { append src ", [format %.0f [dict get $info temp_c]] °C" }
    destroy $W
    toplevel $W
    wm title $W "gm/ID: [dict get $dev name]"
    catch {wm transient $W [xschem get topwindow]}
    ttk::frame $W.f -padding 10
    pack $W.f -fill both -expand 1
    set r 0
    foreach l $lines {
        ttk::label $W.f.k$r -text [lindex $l 0] -font TkHeadingFont
        ttk::label $W.f.v$r -text [lindex $l 1]
        grid $W.f.k$r $W.f.v$r -sticky w -padx {0 12} -pady 1
        incr r
    }
    if {$note ne {}} {
        ttk::label $W.f.note -text $note -foreground firebrick -wraplength 420 -justify left
        grid $W.f.note -columnspan 2 -sticky w -pady {6 0}
    }
    ttk::label $W.f.src -text $src -foreground gray40
    grid $W.f.src -columnspan 2 -sticky w -pady {6 0}
    ttk::frame $W.f.b
    ttk::button $W.f.b.size -text "Size…" -command [namespace code size_dialog]
    ttk::button $W.f.b.close -text Close -command [list destroy $W]
    pack $W.f.b.close $W.f.b.size -side right -padx {4 0}
    grid $W.f.b -columnspan 2 -sticky e -pady {10 0}
    bind $W <Escape> [list destroy $W]
    say 1 "gm/ID of [dict get $dev name]: [format %.3g [dict get $a gm_id]] /V, fT [fmt_hz [dict get $a ft]]"
}

proc xschem_tools::gmid::fmt_hz {f} {
    if {$f eq {} || $f eq "null"} { return "-" }
    foreach {d u} {1e9 GHz 1e6 MHz 1e3 kHz 1 Hz} { if {$f >= $d} { return "[format %.3g [expr {$f / $d}]] $u" } }
    return "[format %.3g $f] Hz"
}

proc xschem_tools::gmid::fmt_a {i} {
    if {$i eq {} || $i eq "null"} { return "-" }
    foreach {d u} {1 A 1e-3 mA 1e-6 uA 1e-9 nA} { if {abs($i) >= $d} { return "[format %.4g [expr {$i / $d}]] $u" } }
    return "[format %.3g $i] A"
}

# -- sizing ---------------------------------------------------------------------------------------------------
proc xschem_tools::gmid::size_dialog {} {
    variable last
    variable s
    set w .xt_gmid_size
    destroy $w
    set dev [dict get $last dev]
    set a [dict get $last answer]
    array unset s
    set s(gm_id) [format %.3g [dict get $a gm_id]]
    set s(id) [format %.4g [dict get $a id]]
    set s(l) [format %.4g [dict get $dev l]]
    set s(vds) [format %.3g [dict get $last bias VDS]]
    set s(vsb) [format %.3g [dict get $last bias VSB]]
    set s(result) {}
    toplevel $w
    wm title $w "Size [dict get $dev name] for gm/ID"
    catch {wm transient $w [xschem get topwindow]}
    ttk::frame $w.f -padding 10
    pack $w.f -fill both -expand 1
    set ds [expr {[dict get $dev kind] eq "pmos" ? {VSD VBS} : {VDS VSB}}]
    foreach {k label} [list gm_id "gm/ID (1/V)" id "Drain current ID (A; 10u works)" l "L (um)" \
            vds "[lindex $ds 0] (V)" vsb "[lindex $ds 1] (V)"] {
        ttk::label $w.f.l$k -text $label
        ttk::entry $w.f.e$k -width 12 -textvariable [namespace current]::s($k)
        grid $w.f.l$k $w.f.e$k -sticky w -padx {0 12} -pady 2
    }
    ttk::label $w.f.res -textvariable [namespace current]::s(result) -justify left -font TkFixedFont
    grid $w.f.res -columnspan 2 -sticky w -pady {8 0}
    ttk::frame $w.f.b
    ttk::button $w.f.b.calc -text Compute -command [namespace code compute]
    ttk::button $w.f.b.apply -text Apply -state disabled -command [namespace code apply]
    ttk::button $w.f.b.close -text Close -command [list destroy $w]
    pack $w.f.b.close $w.f.b.apply $w.f.b.calc -side right -padx {4 0}
    grid $w.f.b -columnspan 2 -sticky e -pady {10 0}
    bind $w <Return> [namespace code compute]
    # an entry changed after Compute: Apply waits for the next Compute
    trace remove variable [namespace current]::s write [namespace code edited]
    trace add variable [namespace current]::s write [namespace code edited]
    bind $w <Escape> [list destroy $w]
}

proc xschem_tools::gmid::edited {name key op} {
    if {$key in {gm_id id l vds vsb} && [winfo exists .xt_gmid_size.f.b.apply]} {
        .xt_gmid_size.f.b.apply state disabled
    }
}

proc xschem_tools::gmid::compute {} {
    variable last
    variable s
    set w .xt_gmid_size
    if {[catch {
        set id [xschem_tools::sweep::num $s(id)]
        set a [ask [dict create op size table [dict get $last table] L [entry_um $s(l)] GM_ID $s(gm_id) ID $id M [dict get $last dev m] \
            VDS $s(vds) VSB $s(vsb)]]
    } err]} {
        set s(result) "Can't size: $err"
        $w.f.b.apply state disabled
        return
    }
    set s(answer) $a
    set s(answer_l) [entry_um $s(l)]
    set s(result) [format "W   %.4g um in %d finger(s) of %.3g um\nVGS %.3g V   fT %s   gm/gds %.3g   (%s)" \
        [dict get $a w] [dict get $a ng] [dict get $a w_finger] [dict get $a vgs] [fmt_hz [dict get $a ft]] \
        [dict get $a gm_gds] "[dict get $a region] inversion"]
    set wf [dict get $a w_finger]
    set wt [dict get $a w_table]
    if {abs($wf - $wt) / $wt > 0.2} {
        append s(result) [format "\nFingers of %.3g um, not the table's %.3g um: ID will be off by some percent." $wf $wt]
    }
    $w.f.b.apply state !disabled
}

# Write W, L and the fingers to the instance: one undo step
proc xschem_tools::gmid::apply {} {
    variable last
    variable s
    set dev [dict get $last dev]
    set a $s(answer)
    set name [dict get $dev name]
    if {[list [xschem get current_name] [xschem get sch_path]] ne [dict get $last where]} {
        set s(result) "Go back to the schematic of $name first: Apply writes to it there."
        return
    }
    xschem push_undo
    xschem setprop -fast instance $name [dict get $dev wattr] [fmt_um [dict get $a w] [dict get $dev wraw]]
    xschem setprop -fast instance $name [dict get $dev lattr] [fmt_um $s(answer_l) [dict get $dev lraw]]
    xschem setprop -fast instance $name [dict get $dev ngattr] [dict get $a ng]
    xschem set_modify 1
    xschem redraw
    say 1 "$name: W [fmt_um [dict get $a w] [dict get $dev wraw]], L [format %.4g $s(answer_l)] um, [dict get $dev ngattr]\
        [dict get $a ng]. Run the op again to check it (Ctrl+Z undoes it)."
    destroy .xt_gmid_size
}
