# xschem-tools: the simulation-command dialog (LTspice's "Edit Simulation Command"). It edits the testbench's
# <name>.sim.json (contract/sim-config.md) and, on OK, writes it and regenerates the SIMCMD and SIMMODELS blocks
# (tcl/simcfg.tcl).
#
#   xschem_tools::simdlg::open      open the dialog for the schematic shown in xschem
#
# The state procs (defaults, from_config, to_config, preview) are plain Tcl and run in tclsh; only `open` and
# what it calls need Tk and xschem.

namespace eval xschem_tools::simdlg {
    # v(...) holds every field the dialog shows: v(<type>,on), v(<type>,<field>), v(models,<key>), ...
    variable v
    variable cfg {}
    variable base {}
    variable W .xt_simcmd
    variable TYPES {op tran ac dc noise}
    variable TITLES {op "DC op pnt" tran Transient ac "AC Analysis" dc "DC Sweep" noise Noise}
    variable ORDER {
        op    {type}
        tran  {type step stop start max_step uic}
        ac    {type sweep points start stop}
        dc    {type source start stop step sweep2}
        noise {type output input sweep points start stop points_per_summary}
    }
    # per type: field, label, optional?
    variable FORM {
        op    {}
        tran  {{stop "Stop time" 0} {step "Time step" 0} {start "Start saving data at" 1}
               {max_step "Maximum time step" 1}}
        ac    {{points "Number of points (per decade or octave; total for lin)" 0} {start "Start frequency" 0}
               {stop "Stop frequency" 0}}
        dc    {{source "Source to sweep (V... or I...)" 0} {start "Start value" 0} {stop "Stop value" 0}
               {step "Increment" 0} {source2 "Second source (optional)" 1} {start2 "Its start value" 1}
               {stop2 "Its stop value" 1} {step2 "Its increment" 1}}
        noise {{output "Output node (node, or node,ref)" 0} {input "Input source (V... or I...)" 0}
               {points "Number of points (per decade or octave; total for lin)" 0} {start "Start frequency" 0}
               {stop "Stop frequency" 0} {points_per_summary "Points per summary (optional)" 1}}
    }
}

# -- state (plain Tcl) ----------------------------------------------------------------------------------------
proc xschem_tools::simdlg::defaults {{pdk {}}} {
    variable v
    variable TYPES
    array unset v
    foreach t $TYPES { set v($t,on) 0 }
    array set v {
        tran,stop 1u tran,step 1n tran,start {} tran,max_step {} tran,uic 0
        ac,sweep dec ac,points 20 ac,start 1 ac,stop 1G
        dc,source {} dc,start 0 dc,stop 1.8 dc,step 10m dc,source2 {} dc,start2 {} dc,stop2 {} dc,step2 {}
        noise,output out noise,input {} noise,sweep dec noise,points 10 noise,start 1 noise,stop 1G
        noise,points_per_summary {}
        models,corner tt models,temperature 27 models,includes {} output,raw {} control {}
    }
    set v(tran,on) 1
    set v(models,pdk) [expr {$pdk in [dict keys $xschem_tools::simcfg::PDKS] ? $pdk : "sky130A"}]
}

# Fill v from a config dict. One analysis per type: a config with two of one type is refused (edit the file).
proc xschem_tools::simdlg::from_config {d} {
    variable v
    defaults [dict get $d models pdk]
    set v(tran,on) 0
    foreach a [dict get $d analyses] {
        set t [dict get $a type]
        if {$v($t,on)} { error "has two '$t' analyses; the dialog edits one of each: edit the file instead" }
        set v($t,on) 1
        # fields the config leaves out keep no value (not the defaults), except the dialog's choices
        foreach f [dict keys [array get v $t,*]] {
            if {$f ni [list $t,on $t,sweep $t,uic]} { set v($f) {} }
        }
        dict for {k val} $a {
            switch -- $k {
                type {}
                sweep2 { foreach s {source start stop step} { set v($t,${s}2) [dict get $val $s] } }
                uic { set v($t,uic) [expr {[string is true $val] ? 1 : 0}] }
                default { set v($t,$k) $val }
            }
        }
    }
    set m [dict get $d models]
    set v(models,corner) [dict get $m corner]
    if {[dict exists $m temperature]} { set v(models,temperature) [dict get $m temperature] }
    if {[dict exists $m includes]} { set v(models,includes) [join [dict get $m includes] \n] }
    if {[dict exists $d output raw]} { set v(output,raw) [dict get $d output raw] }
    if {[dict exists $d control]} { set v(control) [join [dict get $d control] \n] }
}

proc xschem_tools::simdlg::analysis {t} {
    variable v
    variable FORM
    variable ORDER
    set a [dict create type $t]
    foreach row [dict get $FORM $t] {
        lassign $row f
        if {[string match *2 $f]} { continue }
        set val [string trim $v($t,$f)]
        if {$val ne {}} { dict set a $f $val }
    }
    if {$t in {ac noise}} { dict set a sweep $v($t,sweep) }
    if {$t eq "tran" && $v(tran,uic)} { dict set a uic true }
    if {$t eq "dc" && [string trim $v(dc,source2)] ne {}} {
        set s [dict create]
        foreach f {source start stop step} { dict set s $f [string trim $v(dc,${f}2)] }
        dict set a sweep2 $s
    }
    # keys in the contract's order
    set out [dict create]
    foreach k [dict get $ORDER $t] { if {[dict exists $a $k]} { dict set out $k [dict get $a $k] } }
    return $out
}

# The config dict from v. `base` is the config the dialog opened (its view bindings and layouts are kept).
proc xschem_tools::simdlg::to_config {{base {}}} {
    variable v
    variable TYPES
    set d [dict create version [contract_version]]
    foreach k {default cells instances layouts substrate views} {
        if {[dict exists $base $k]} { dict set d $k [dict get $base $k] }
    }
    set m [dict create pdk $v(models,pdk) corner $v(models,corner)]
    set temp [string trim $v(models,temperature)]
    # 27 is the default: written only if the config had a temperature or it changed
    if {$temp ne {} && ($temp ne "27" || [dict exists $base models temperature])} { dict set m temperature $temp }
    set inc [lmap l [split $v(models,includes) \n] {set l [string trim $l]; if {$l eq {}} continue; set l}]
    if {[llength $inc]} { dict set m includes $inc }
    dict set d models $m
    # the config's order for the analyses it had, then new ones in the dialog's order
    set order [list]
    if {[dict exists $base analyses]} { foreach a [dict get $base analyses] { lappend order [dict get $a type] } }
    foreach t $TYPES { if {$t ni $order} { lappend order $t } }
    set analyses [list]
    foreach t $order { if {$v($t,on)} { lappend analyses [analysis $t] } }
    dict set d analyses $analyses
    if {[string trim $v(output,raw)] ne {}} { dict set d output [dict create raw [string trim $v(output,raw)]] }
    set ctl [lmap l [split $v(control) \n] {set l [string trimright $l]; if {[string trim $l] eq {}} continue; set l}]
    if {[llength $ctl]} { dict set d control $ctl }
    return $d
}

# The ngspice line an analysis tab stands for, as the SIMCMD block will have it ("" while incomplete).
proc xschem_tools::simdlg::preview {t} {
    if {[catch {xschem_tools::simcfg::check_analysis preview $t [analysis $t]}]} { return "(incomplete)" }
    return [xschem_tools::simcfg::analysis_line [analysis $t]]
}

proc xschem_tools::simdlg::contract_version {} {
    set f [file join [file dirname [file dirname [file normalize [info script]]]] contract VERSION]
    variable VERSION
    if {![info exists VERSION]} {
        set VERSION 0.1.0
        if {[file readable $f]} { set h [::open $f]; set VERSION [string trim [::read $h]]; close $h }
    }
    return $VERSION
}
# info script is only right while this file is being sourced
xschem_tools::simdlg::contract_version

# -- the dialog (Tk, xschem) ----------------------------------------------------------------------------------
# What the open schematic already has: SIMCMD's status against the config, and other blocks with .lib lines
# (a PDK template's TT_MODELS would load the models twice).
proc xschem_tools::simdlg::blocks_report {cfg} {
    set notes [list]
    set simcmd {}
    for {set i 0} {$i < [xschem get instances]} {incr i} {
        set name [xschem getprop instance $i name]
        set val [xschem getprop instance_notcl $i value]
        if {$name eq "SIMCMD"} { set simcmd $val; continue }
        if {$name ne "SIMMODELS" && [regexp -line {^\s*\.lib\s} $val]} {
            lappend notes "$name also has .lib lines: delete it, or the models load twice."
        }
    }
    if {$simcmd ne {}} {
        switch -- [xschem_tools::simcfg::status $cfg $simcmd] {
            current { set s "SIMCMD matches [file tail $cfg]." }
            stale   { set s "SIMCMD is older than [file tail $cfg]: OK regenerates it." }
            foreign { set s "SIMCMD was made from another config: OK replaces it." }
            none    { set s "SIMCMD was written by hand: OK replaces it." }
        }
        set notes [linsert $notes 0 $s]
    }
    return [list [expr {$simcmd ne {} && [xschem_tools::simcfg::status $cfg $simcmd] eq "none"}] $notes]
}

proc xschem_tools::simdlg::open {} {
    variable v
    variable cfg
    variable base
    variable W
    variable TYPES
    variable TITLES
    variable FORM
    if {[winfo exists $W]} { raise $W; focus $W; return }
    set sch [xschem get schname]
    if {$sch eq {} || [string match *untitled* [file tail $sch]]} {
        tk_messageBox -icon info -title "Simulation command" -message "Save the testbench first: its config is\
            written next to it as <name>.sim.json."
        return
    }
    set cfg [xschem_tools::simcfg::config_of_schematic $sch]
    set base {}
    if {[file exists $cfg]} {
        if {[catch {set base [xschem_tools::simcfg::read $cfg]; from_config $base} err]} {
            tk_messageBox -icon error -title "Simulation command" -message "Can't edit [file tail $cfg]:\n$err"
            return
        }
    } else {
        defaults [expr {[info exists ::env(PDK)] ? $::env(PDK) : {}}]
    }

    toplevel $W
    wm title $W "Simulation command: [file tail $sch]"
    catch {wm transient $W [xschem get topwindow]}
    ttk::frame $W.f -padding 8
    pack $W.f -fill both -expand 1
    set nb [ttk::notebook $W.f.nb]
    grid $nb -sticky nsew -columnspan 3

    foreach t $TYPES {
        set p [ttk::frame $nb.$t -padding 10]
        $nb add $p -text [dict get $TITLES $t]
        ttk::checkbutton $p.on -text "Run this analysis" -variable [namespace current]::v($t,on) \
            -command [namespace code refresh]
        grid $p.on -sticky w -columnspan 2 -pady {0 8}
        if {$t in {ac noise}} {
            ttk::label $p.swl -text "Type of sweep"
            ttk::frame $p.sw
            foreach s {dec oct lin} l {Decade Octave Linear} {
                ttk::radiobutton $p.sw.$s -text $l -value $s -variable [namespace current]::v($t,sweep) \
                    -command [namespace code refresh]
                pack $p.sw.$s -side left -padx {0 8}
            }
            grid $p.swl $p.sw -sticky w -pady 2
        }
        foreach row [dict get $FORM $t] {
            lassign $row f label
            ttk::label $p.l_$f -text $label
            ttk::entry $p.e_$f -width 16 -textvariable [namespace current]::v($t,$f)
            bind $p.e_$f <KeyRelease> [namespace code refresh]
            grid $p.l_$f $p.e_$f -sticky w -pady 2
            grid configure $p.l_$f -padx {0 12}
        }
        if {$t eq "tran"} {
            ttk::checkbutton $p.uic -text "Skip the operating point (uic: start from initial conditions)" \
                -variable [namespace current]::v(tran,uic) -command [namespace code refresh]
            grid $p.uic -sticky w -columnspan 2 -pady {6 0}
        }
        if {$t eq "op"} {
            ttk::label $p.txt -text "Finds the DC operating point: capacitors open, inductors shorted."
            grid $p.txt -sticky w -columnspan 2
        }
        ttk::label $p.syn -text "Syntax:" -foreground gray40
        ttk::label $p.pre -textvariable [namespace current]::v($t,preview) -font TkFixedFont
        grid $p.syn $p.pre -sticky w -pady {14 0}
    }

    # models, output and extra control lines
    set p [ttk::frame $nb.models -padding 10]
    $nb add $p -text "Models and output"
    ttk::label $p.l_pdk -text "PDK"
    ttk::combobox $p.pdk -state readonly -width 14 -values [dict keys $xschem_tools::simcfg::PDKS] \
        -textvariable [namespace current]::v(models,pdk)
    ttk::label $p.l_corner -text "Corner"
    ttk::combobox $p.corner -state readonly -width 14 -values $xschem_tools::simcfg::CORNERS \
        -textvariable [namespace current]::v(models,corner)
    ttk::label $p.l_temp -text "Temperature (°C)"
    ttk::entry $p.temp -width 16 -textvariable [namespace current]::v(models,temperature)
    ttk::label $p.l_raw -text "Raw file (empty: [file rootname [file tail $sch]].raw)"
    ttk::entry $p.raw -width 24 -textvariable [namespace current]::v(output,raw)
    foreach w {pdk corner temp raw} {
        grid $p.l_$w $p.$w -sticky w -pady 2
        grid configure $p.l_$w -padx {0 12}
    }
    ttk::label $p.l_inc -text "Extra model files, one per line\n(relative to the testbench)"
    text $p.inc -width 48 -height 3 -font TkFixedFont -background white -wrap none
    $p.inc insert end $v(models,includes)
    ttk::label $p.l_ctl -text "Extra .control lines\n(meas, print, let), one per line"
    text $p.ctl -width 48 -height 6 -font TkFixedFont -background white -wrap none
    $p.ctl insert end $v(control)
    grid $p.l_inc $p.inc -sticky nw -pady {8 2}
    grid $p.l_ctl $p.ctl -sticky nw -pady 2

    variable handwritten
    lassign [blocks_report $cfg] handwritten notes
    set note "Config: [file tail $cfg][expr {[file exists $cfg] ? {} : { (new)}}]"
    foreach n $notes { append note "\n$n" }
    ttk::label $W.f.note -text $note -justify left -foreground gray30
    ttk::button $W.f.ok -text OK -default active -command [namespace code ok]
    ttk::button $W.f.cancel -text Cancel -command [list destroy $W]
    grid $W.f.note -row 1 -column 0 -sticky w -pady {8 0}
    grid $W.f.cancel -row 1 -column 1 -sticky se -padx 4 -pady {8 0}
    grid $W.f.ok -row 1 -column 2 -sticky se -pady {8 0}
    grid columnconfigure $W.f 0 -weight 1
    bind $W <Escape> [list destroy $W]
    bind $W <Return> [namespace code ok]
    # open on the first analysis that runs
    foreach t $TYPES { if {$v($t,on)} { $nb select $nb.$t; break } }
    refresh
}

proc xschem_tools::simdlg::refresh {} {
    variable v
    variable TYPES
    variable W
    foreach t $TYPES {
        set v($t,preview) [expr {$v($t,on) ? [preview $t] : "(not run)"}]
        if {[winfo exists $W.f.nb.$t]} {
            $W.f.nb tab $W.f.nb.$t -text "[expr {$v($t,on) ? {✓ } : {}}][dict get $::xschem_tools::simdlg::TITLES $t]"
        }
    }
}

# OK: write the config, regenerate the blocks, close. On an error the dialog stays open.
proc xschem_tools::simdlg::ok {} {
    variable v
    variable cfg
    variable base
    variable W
    variable handwritten
    set p $W.f.nb.models
    set v(models,includes) [$p.inc get 1.0 end-1c]
    set v(control) [$p.ctl get 1.0 end-1c]
    set d [to_config $base]
    if {[catch {xschem_tools::simcfg::write $cfg $d} err]} {
        tk_messageBox -parent $W -icon error -title "Simulation command" -message $err
        return
    }
    if {$handwritten && [tk_messageBox -parent $W -icon warning -type okcancel -title "Simulation command" \
            -message "SIMCMD was written by hand. Replace it with the generated block?\n\
                      ([file tail $cfg] is saved either way.)"] ne "ok"} {
        destroy $W
        return
    }
    if {[catch {xschem_tools::simcfg::apply $cfg} err]} {
        tk_messageBox -parent $W -icon error -title "Simulation command" -message "Writing the blocks failed:\n$err"
        return
    }
    destroy $W
}
