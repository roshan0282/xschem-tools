# xschem-tools: simulate a testbench whose config binds a cell to an extracted view (contract/sim-config.md,
# Netlist source). xschem netlists the testbench, klayout-tools assembles the deck with the kpex netlists
# (`python3 -m klayout_tools.sim <netlist> --config <tb>.sim.json --deck-only`, which prints the deck's path),
# ngspice runs the deck in its folder (<netlist>.kt/) and the raw file it writes there is loaded into xschem.
#
#   xschem_tools::simrun::extracted    open the testbench shown in xschem, simulate it as above
#
# A testbench with only schematic views is simulated with xschem's own Simulate; this refuses it. Every step runs
# in the background (pipes and fileevents): xschem stays responsive, and its own Simulate is left as it is.
#
# The state procs (views, raw_file, load_plan, python_path, deck_of) are plain Tcl and run in tclsh.

namespace eval xschem_tools::simrun {
    variable EXTRACTED {devices rc c cc}
    variable busy 0
}

# -- state (plain Tcl) ----------------------------------------------------------------------------------------
# The extracted views a config dict binds ("default", "cells.<cell>", "instances.<path>" -> view); empty when every
# cell is simulated from its schematic.
proc xschem_tools::simrun::views {d} {
    variable EXTRACTED
    set out [list]
    if {[dict exists $d default] && [dict get $d default] in $EXTRACTED} {
        lappend out default [dict get $d default]
    }
    foreach k {cells instances} {
        if {![dict exists $d $k]} { continue }
        dict for {n v} [dict get $d $k] { if {$v in $EXTRACTED} { lappend out "$k.$n" $v } }
    }
    return $out
}

# The raw file ngspice writes in the deck's folder: output.raw, or <stem>.raw (as in the SIMCMD block)
proc xschem_tools::simrun::raw_file {cfg d} {
    if {[dict exists $d output raw]} { return [dict get $d output raw] }
    return "[xschem_tools::simcfg::stem $cfg].raw"
}

# What to show from the raw file: {raw_read <type>} for the first tran, ac or dc analysis; {annotate_op} when the
# config runs only op (and noise, which xschem's waveform viewer does not load by name).
proc xschem_tools::simrun::load_plan {d} {
    foreach a [dict get $d analyses] {
        set t [dict get $a type]
        if {$t in {tran ac dc}} { return [list raw_read $t] }
    }
    foreach a [dict get $d analyses] { if {[dict get $a type] eq "op"} { return annotate_op } }
    return {}
}

# The folder holding the klayout_tools package: $KLAYOUT_TOOLS/python, then KLayout's Salt folder, then the
# checkout in /foss/designs (contract/environment.md). Empty when none has it (it may be installed for python3).
proc xschem_tools::simrun::python_path {} {
    set tries [list]
    if {[info exists ::env(KLAYOUT_TOOLS)]} { lappend tries [file join $::env(KLAYOUT_TOOLS) python] }
    if {[info exists ::env(KLAYOUT_HOME)] && $::env(KLAYOUT_HOME) ne {}} {
        lappend tries [file join $::env(KLAYOUT_HOME) salt klayout-tools python]
    } elseif {[info exists ::env(HOME)]} {
        lappend tries [file join $::env(HOME) .klayout salt klayout-tools python]
    }
    lappend tries /foss/designs/klayout-tools/python
    foreach p $tries {
        if {[file exists [file join $p klayout_tools sim __main__.py]]} { return [file normalize $p] }
    }
    return {}
}

# The environment for running klayout-tools' modules ({PYTHONPATH ...}, or {} when python3 has it installed);
# error when there is none
proc xschem_tools::simrun::python_env {} {
    set py [python_path]
    if {$py eq {}} {
        if {![catch {exec python3 -c "import klayout_tools.sim"}]} { return {} }
        error "klayout-tools not found. Set \$KLAYOUT_TOOLS to its installation folder or install it in KLayout's Salt folder."
    }
    set pp $py
    if {[info exists ::env(PYTHONPATH)] && $::env(PYTHONPATH) ne {}} { append pp : $::env(PYTHONPATH) }
    return [list PYTHONPATH $pp]
}

# The deck path from --deck-only's output (its first line; "note: ..." lines follow) and the notes
proc xschem_tools::simrun::deck_of {text} {
    set lines [lmap l [split [string trim $text] \n] {string trim $l}]
    set deck [lindex $lines 0]
    set notes [lmap l [lrange $lines 1 end] {if {![string match "note: *" $l]} continue; string range $l 6 end}]
    return [list $deck $notes]
}

# -- running a command in the background ----------------------------------------------------------------------
# Run `cmd` (a list) in `dir`, collect stdout and stderr; when it ends call `done` with {exit_code output}.
proc xschem_tools::simrun::spawn {dir env cmd done} {
    set save [pwd]
    set saved_env [array get ::env]
    try {
        cd $dir
        dict for {k v} $env { set ::env($k) $v }
        set pipe [open |[list {*}$cmd 2>@1] r]
    } on error err {
        after 0 [list {*}$done -1 $err]
        return
    } finally {
        cd $save
        dict for {k v} $env {
            if {[dict exists $saved_env $k]} {
                set ::env($k) [dict get $saved_env $k]
            } else {
                unset -nocomplain ::env($k)
            }
        }
    }
    fconfigure $pipe -blocking 0
    set ::xschem_tools::simrun::out($pipe) {}
    fileevent $pipe readable [namespace code [list collect $pipe $done]]
}

proc xschem_tools::simrun::collect {pipe done} {
    variable out
    append out($pipe) [read $pipe]
    if {![eof $pipe]} { return }
    fconfigure $pipe -blocking 1
    set code 0
    if {[catch {close $pipe} err opts]} {
        set ec [dict get $opts -errorcode]
        set code [expr {[lindex $ec 0] eq "CHILDSTATUS" ? [lindex $ec 2] : 1}]
    }
    set text $out($pipe)
    unset out($pipe)
    {*}$done $code $text
}

# -- in xschem ------------------------------------------------------------------------------------------------
proc xschem_tools::simrun::say {ok text} { xschem_tools::layout::say $ok $text }

proc xschem_tools::simrun::fail {text} {
    variable busy 0
    say 0 $text
    if {[info exists ::has_x]} {
        tk_messageBox -icon error -title "Simulate extracted views" -parent [xschem get topwindow] -message $text
    }
}

# The netlist carries SIMCMD and SIMMODELS: they must be the config's. Offers to regenerate them; returns 0 when
# they are not current after that (the user declined, or writing failed).
proc xschem_tools::simrun::blocks_current {cfg title} {
    foreach name {SIMCMD SIMMODELS} {
        if {![xschem_tools::simcfg::has_instance $name]} { set st none; break }
        set st [xschem_tools::simcfg::status $cfg [xschem getprop instance_notcl $name value]]
        if {$st ne "current"} { break }
    }
    if {$st eq "current"} { return 1 }
    if {[tk_messageBox -icon question -type okcancel -title $title -parent [xschem get topwindow] \
            -message "The SIMCMD and SIMMODELS blocks don't match [file tail $cfg]. Regenerate them from it\
            first?"] ne "ok"} { return 0 }
    if {[catch {xschem_tools::simcfg::apply $cfg} err]} { fail "Writing the blocks failed: $err"; return 0 }
    return 1
}

# Netlist the schematic shown into the folder and file xschem's own Simulate uses (proc simulate in xschem.tcl);
# returns the netlist's path, error when there is none.
proc xschem_tools::simrun::netlist {sch} {
    if {[set_netlist_dir 0] eq {}} { error "No netlist folder." }
    set dir [regsub {/$} $::netlist_dir {}]
    set name [xschem get netlist_name]
    set s [expr {$name ne {} ? [file rootname $name] : [file tail [file rootname $sch]]}]
    set net [file join $dir $s.spice]
    file delete -force $net
    xschem netlist -noalert
    if {![file exists $net]} { error "Netlisting failed: no $net." }
    return $net
}

proc xschem_tools::simrun::extracted {} {
    variable busy
    if {$busy} { say 0 "Simulate extracted views: a run is going on."; return }
    if {[xschem get sch_path] ne "."} {
        say 0 "Simulate extracted views runs the top schematic: go back up to it first."
        return
    }
    set sch [xschem get schname]
    set cfg [xschem_tools::simcfg::config_of_schematic $sch]
    if {![file exists $cfg]} {
        fail "[file tail $sch] has no [file tail $cfg]: make one with Simulation command…, then bind the cell to\
              an extracted view (cells: rc, c, cc or devices) in the file."
        return
    }
    if {[catch {xschem_tools::simcfg::read $cfg} d]} { fail $d; return }
    set views [views $d]
    if {![llength $views]} {
        fail "[file tail $cfg] simulates every cell from its schematic: use Simulate. To use a layout, bind its cell\
              to rc, c, cc or devices under \"cells\"."
        return
    }
    if {[xschem get netlist_type] ne "spice"} {
        fail "Simulate extracted views needs the spice netlist format."
        return
    }
    if {![blocks_current $cfg "Simulate extracted views"]} { return }
    if {[catch {python_env} env]} { fail $env; return }

    # 1. xschem's netlist, where its own Simulate puts it
    if {[catch {netlist $sch} net]} { fail $net; return }

    set busy 1
    set bound [join [lmap {k v} $views {set _ "$k=$v"}] {, }]
    say 1 "Simulate extracted views: assembling the deck ($bound)…"
    spawn [file dirname $net] $env [list python3 -m klayout_tools.sim $net --config $cfg --deck-only] \
        [namespace code [list assembled $cfg $d]]
}

# The deck to run for the netlist `net` under the config dict `sim` (file `simcfg`): the netlist itself when every
# cell is its schematic, else klayout-tools' assembled deck (--deck-only, in the background). Calls
# `done ok text notes`: ok 1 with the deck's text and klayout-tools' notes, ok 0 with the reason in text. `what`
# names the caller in messages.
proc xschem_tools::simrun::deck_text {net simcfg sim what done} {
    set views [views $sim]
    if {![llength $views]} {
        set f [open $net]; set text [read $f]; close $f
        after 0 [list {*}$done 1 $text {}]
        return
    }
    if {[catch {python_env} env]} {
        after 0 [list {*}$done 0 "$what: [file tail $simcfg] binds extracted views, and $env" {}]
        return
    }
    say 1 "$what: assembling the deck ([join [lmap {k v} $views {set _ "$k=$v"}] {, }])…"
    spawn [file dirname $net] $env [list python3 -m klayout_tools.sim $net --config $simcfg --deck-only] \
        [namespace code [list deck_assembled $what $done]]
}

proc xschem_tools::simrun::deck_assembled {what done code text} {
    if {$code != 0} {
        {*}$done 0 "$what: klayout-tools could not assemble the deck:\n[string trim [regsub -all -line {^error: } $text {}]]" {}
        return
    }
    lassign [deck_of $text] deck notes
    if {![file exists $deck]} { {*}$done 0 "$what: klayout-tools gave no deck:\n$text" {}; return }
    set f [open $deck]; set body [read $f]; close $f
    {*}$done 1 $body $notes
}

# 2. the deck is written: run ngspice on it in its folder
proc xschem_tools::simrun::assembled {cfg d code text} {
    if {$code != 0} {
        fail "klayout-tools could not assemble the deck:\n[string trim [regsub -all -line {^error: } $text {}]]"
        return
    }
    lassign [deck_of $text] deck notes
    if {![file exists $deck]} { fail "klayout-tools gave no deck:\n$text"; return }
    set raw [file join [file dirname $deck] [raw_file $cfg $d]]
    file delete -force $raw
    say 1 "Simulate extracted views: ngspice on [file tail $deck]…"
    spawn [file dirname $deck] {} [list ngspice -b [file tail $deck]] \
        [namespace code [list simulated $d $deck $raw $notes]]
}

# ngspice can exit successfully after a failed .measure and still write the raw file.
proc xschem_tools::simrun::measure_failed {text} {
    return [regexp -nocase -line {^[ \t]*(error:[ \t]*measure(ment)?\M|\.?meas(ure)?[ \t]+.*failed!)} $text]
}

# 3. ngspice ended: keep its output next to the deck, load the raw file
proc xschem_tools::simrun::simulated {d deck raw notes code text} {
    variable busy 0
    variable last
    set log [file rootname $deck].log
    catch {set f [open $log w]; puts -nonewline $f $text; close $f}
    set meas [regexp -all -inline -line {^\S+\s+=\s+\S+.*$} $text]
    set last [dict create deck $deck raw $raw log $log notes $notes meas $meas code $code]
    if {![file exists $raw]} { fail "ngspice wrote no [file tail $raw] (exit $code); see $log"; return }
    if {$code != 0 || [measure_failed $text]} { fail "ngspice failed; see $log"; return }
    set plan [load_plan $d]
    if {[lindex $plan 0] eq "raw_read"} {
        xschem raw_read $raw [lindex $plan 1]
        xschem redraw
    } elseif {$plan eq "annotate_op"} {
        xschem annotate_op $raw
    }
    set text "Extracted views simulated: [file tail $raw] loaded"
    if {[llength $meas]} { append text "; " [join [lmap m $meas {lrange $m 0 2}] "; "] }
    if {[llength $notes]} { append text " (" [join $notes "; "] ")" }
    say [expr {$code == 0}] $text
}
