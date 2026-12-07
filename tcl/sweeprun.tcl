# xschem-tools: run a sweep (tcl/sweep.tcl) from xschem. Simulation > Sweep (.step)… opens a dialog that edits
# <name>.sweep.json next to the testbench and runs it: xschem netlists the testbench, one deck per corner is
# written to <netlist folder>/<name>.sweep/, the decks run in parallel in the background (one ngspice each), then
# a graph below the drawing shows every run of the plotted nodes and a window lists each run's measurements
# (also saved as <name>.sweep/measures.csv). When the sim config binds a cell to an extracted view, klayout-tools
# assembles the deck first (`--deck-only`, as Simulate extracted views does) and the corners' decks are made from it:
# post-layout corners.
#
#   xschem_tools::sweeprun::dialog     open the sweep dialog for the testbench shown
#   xschem_tools::sweeprun::run        run its <name>.sweep.json as it is
#
# Plain Tcl parts (to_json, rows_to_axes, axes_to_rows, colors) run in tclsh.

namespace eval xschem_tools::sweeprun {
    variable busy 0
    variable W .xt_sweep
    variable ROWS 4
    variable MODES {list lin dec oct}
    # xschem's wave colors (layers 4..21, skipping the ones close to the background)
    variable COLORS {4 7 8 10 11 12 13 14 15 16 17 18 19 20 21 6 5 9}
}

# -- plain Tcl ------------------------------------------------------------------------------------------------
proc xschem_tools::sweeprun::colors {n} {
    variable COLORS
    set out {}
    for {set i 0} {$i < $n} {incr i} { lappend out [lindex $COLORS [expr {$i % [llength $COLORS]}]] }
    return $out
}

# The JSON text of a sweep dict, as xschem_tools::sweep::read returns it
proc xschem_tools::sweeprun::to_json {d} {
    package require json::write
    json::write indented 1
    json::write aligned 0
    set S {json::write string}
    set axes {}
    foreach a [dict get $d axes] {
        set o [list type [{*}$S [dict get $a type]]]
        if {[dict exists $a name]} { lappend o name [{*}$S [dict get $a name]] }
        foreach how {values lin dec oct} {
            if {![dict exists $a $how]} { continue }
            if {$how eq "values"} {
                lappend o values [json::write array {*}[lmap v [dict get $a values] {value $v}]]
            } else {
                set s {}
                dict for {k v} [dict get $a $how] { lappend s $k [value $v] }
                lappend o $how [json::write object {*}$s]
            }
        }
        lappend axes [json::write object {*}$o]
    }
    set obj [list version [{*}$S [dict get $d version]] axes [json::write array {*}$axes]]
    if {[dict exists $d plot] && [llength [dict get $d plot]]} {
        lappend obj plot [json::write array {*}[lmap n [dict get $d plot] {{*}$S $n}]]
    }
    return "[json::write object {*}$obj]\n"
}

proc xschem_tools::sweeprun::value {v} {
    # a JSON number as JSON spells one (not ".5", "+5" or "0x10"); anything else, "10p" included, a string
    if {[regexp {^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$} $v]} { return $v }
    return [json::write string $v]
}

# Dialog rows ({type name mode text} each; type "" is an unused row) to axes, and back. `text` is the values for
# "list" (space or comma separated), "start stop step" for lin, "start stop points" for dec and oct.
proc xschem_tools::sweeprun::rows_to_axes {rows} {
    set axes {}
    set i 1
    foreach r $rows {
        lassign $r type name mode text
        if {$type eq {}} { incr i; continue }
        set a [dict create type $type]
        if {$type in {param source}} { dict set a name [string trim $name] }
        set words [regexp -all -inline {[^\s,]+} $text]
        if {$mode eq "list" || $type eq "corner"} {
            dict set a values $words
        } else {
            set keys [expr {$mode eq "lin" ? {start stop step} : {start stop points}}]
            if {[llength $words] != 3} { error "row $i: $mode needs [join $keys {, }]" }
            dict set a $mode [dict create {*}[concat {*}[lmap k $keys w $words {list $k $w}]]]
        }
        lappend axes $a
        incr i
    }
    return $axes
}

proc xschem_tools::sweeprun::axes_to_rows {axes} {
    set rows {}
    foreach a $axes {
        set name [expr {[dict exists $a name] ? [dict get $a name] : ""}]
        set mode list
        set text {}
        foreach how {values lin dec oct} {
            if {![dict exists $a $how]} { continue }
            if {$how eq "values"} {
                set text [join [dict get $a values] " "]
            } else {
                set mode $how
                set s [dict get $a $how]
                set keys [expr {$how eq "lin" ? {start stop step} : {start stop points}}]
                set text [join [lmap k $keys {dict get $s $k}] " "]
            }
        }
        lappend rows [list [dict get $a type] $name $mode $text]
    }
    return $rows
}

# -- in xschem ------------------------------------------------------------------------------------------------
proc xschem_tools::sweeprun::say {ok text} { xschem_tools::layout::say $ok $text }

proc xschem_tools::sweeprun::fail {text} {
    variable busy 0
    say 0 $text
    tk_messageBox -icon error -title "Sweep" -parent [xschem get topwindow] -message $text
}

proc xschem_tools::sweeprun::files {} {
    set sch [xschem get schname]
    set sim [xschem_tools::simcfg::config_of_schematic $sch]
    set sw "[file rootname $sim].sweep.json"
    regsub {\.sim\.sweep\.json$} $sw {.sweep.json} sw
    return [list $sch $sim $sw]
}

# Run the testbench's sweep config. Returns at once; the runs go on in the background.
proc xschem_tools::sweeprun::run {} {
    variable busy
    if {$busy} { say 0 "Sweep: a sweep is running."; return }
    if {[xschem get sch_path] ne "."} { say 0 "Sweep runs the top schematic: go back up to it first."; return }
    lassign [files] sch simcfg swcfg
    if {![file exists $simcfg]} { fail "No [file tail $simcfg]: set up the analyses with Simulation command… first."; return }
    if {![file exists $swcfg]} { fail "No [file tail $swcfg]: set the sweep up in Simulation > Sweep (.step)…"; return }
    if {[catch {xschem_tools::simcfg::read $simcfg} sim]} { fail $sim; return }
    if {[catch {xschem_tools::sweep::read $swcfg} sw]} { fail $sw; return }
    if {![xschem_tools::simrun::blocks_current $simcfg "Sweep"]} { return }
    if {[catch {xschem_tools::simrun::netlist $sch} net]} { fail $net; return }
    set views [xschem_tools::simrun::views $sim]
    if {![llength $views]} {
        set f [open $net]; set text [read $f]; close $f
        start $sw $sim $simcfg $swcfg $net $text {}
        return
    }
    # extracted views: klayout-tools assembles the deck once (contract sim-config.md, SIM-8); every corner's deck
    # is that deck with its SIMCMD and SIMMODELS blocks replaced, as for a schematic netlist
    if {[catch {xschem_tools::simrun::python_env} env]} {
        fail "Sweep: [file tail $simcfg] binds extracted views, and $env"
        return
    }
    set busy 1
    say 1 "Sweep: assembling the deck ([join [lmap {k v} $views {set _ "$k=$v"}] {, }])…"
    xschem_tools::simrun::spawn [file dirname $net] $env \
        [list python3 -m klayout_tools.sim $net --config $simcfg --deck-only] \
        [namespace code [list assembled $sw $sim $simcfg $swcfg $net]]
}

proc xschem_tools::sweeprun::assembled {sw sim simcfg swcfg net code text} {
    variable busy 0
    if {$code != 0} {
        fail "Sweep: klayout-tools could not assemble the deck:\n[string trim [regsub -all -line {^error: } $text {}]]"
        return
    }
    lassign [xschem_tools::simrun::deck_of $text] deck notes
    if {![file exists $deck]} { fail "Sweep: klayout-tools gave no deck:\n$text"; return }
    set f [open $deck]; set body [read $f]; close $f
    start $sw $sim $simcfg $swcfg $net $body $notes
}

# Write one deck per corner from `text` (the netlist, or klayout-tools' assembled deck) and start running them
proc xschem_tools::sweeprun::start {sw sim simcfg swcfg net text notes} {
    variable busy
    set stem [xschem_tools::simcfg::stem $simcfg]
    if {[catch {xschem_tools::sweep::decks $text $swcfg $simcfg $stem} decks]} { fail $decks; return }
    set dir [file join [file dirname $net] $stem.sweep]
    file delete -force $dir
    file mkdir $dir
    variable state
    set plan [xschem_tools::sweep::plan $sw $sim]
    set views [xschem_tools::simrun::views $sim]
    set state [dict create sw $sw sim $sim dir $dir stem $stem left {} running 0 done {} plan {} \
        t0 [clock milliseconds] views $views notes $notes \
        where [list [xschem get current_name] [xschem get sch_path]]]
    foreach {corner deck raw} $decks p $plan {
        set name "$stem.$corner.spice"
        set f [open [file join $dir $name] w]; puts -nonewline $f $deck; close $f
        dict lappend state left [list $corner $name $raw]
        dict lappend state plan [list $corner [lindex $p 1] $raw]
    }
    set busy 1
    set runs [expr {[llength [lindex $plan 0 1]] * [llength $plan]}]
    set note [expr {[llength $views] ? " ([join [lmap {k v} $views {set _ "$k=$v"}] {, }])" : ""}]
    if {[llength $notes]} { append note " ([join $notes {; }])" }
    say 1 "Sweep: $runs runs in [llength $plan] ngspice process[expr {[llength $plan] > 1 ? "es" : ""}]…$note"
    next_decks
}

proc xschem_tools::sweeprun::jobs {} {
    if {[catch {exec nproc} n] || ![string is integer -strict $n]} { set n 2 }
    return [expr {max(1, $n)}]
}

proc xschem_tools::sweeprun::next_decks {} {
    variable state
    while {[llength [dict get $state left]] && [dict get $state running] < [jobs]} {
        set job [lindex [dict get $state left] 0]
        dict set state left [lrange [dict get $state left] 1 end]
        dict incr state running
        lassign $job corner name raw
        xschem_tools::simrun::spawn [dict get $state dir] {} [list ngspice -b $name] \
            [namespace code [list deck_done $corner $name $raw]]
    }
}

proc xschem_tools::sweeprun::deck_done {corner name raw code text} {
    variable state
    dict incr state running -1
    set f [open [file join [dict get $state dir] [file rootname $name].log] w]; puts -nonewline $f $text; close $f
    dict lappend state done [list $corner $raw $code [xschem_tools::sweep::measures $text]]
    if {[llength [dict get $state left]] || [dict get $state running]} {
        say 1 "Sweep: [llength [dict get $state done]] of [llength [dict get $state plan]] corners done…"
        next_decks
        return
    }
    finished
}

proc xschem_tools::sweeprun::finished {} {
    variable busy 0
    variable state
    variable last
    set dir [dict get $state dir]
    set sw [dict get $state sw]
    set bad {}
    set results {}
    foreach p [dict get $state plan] {
        lassign $p corner runs raw
        set d [lsearch -inline -index 0 [dict get $state done] $corner]
        lassign $d - - code meas
        if {![file exists [file join $dir $raw]]} { lappend bad "$corner (see [file rootname $raw].log)" }
        set i 0
        foreach r $runs {
            set m [expr {[dict exists $meas $i] ? [dict get $meas $i] : {}}]
            lappend results [dict create corner $corner index $i values $r measures $m raw $raw]
            incr i
        }
    }
    set csv [file join $dir measures.csv]
    set f [open $csv w]; puts -nonewline $f [xschem_tools::sweep::csv $sw $results]; close $f
    set last [dict create dir $dir results $results csv $csv bad $bad]
    if {[llength $bad] == [llength [dict get $state plan]]} { fail "Sweep: ngspice wrote no raw file: [join $bad {; }]"; return }
    set type [xschem_tools::sweep::plot_type [dict get $state sim]]
    set nodes [expr {[dict exists $sw plot] ? [dict get $sw plot] : {}}]
    # the runs end in the background: the graph goes into the testbench only if it is still the one shown
    set moved [expr {[list [xschem get current_name] [xschem get sch_path]] ne [dict get $state where]}]
    if {[llength $nodes] && $type ne {} && !$moved} {
        graph $sw [dict get $state plan] $dir $nodes $type [xschem_tools::sweep::axes [dict get $state sim] $results]
    }
    set secs [format %.1f [expr {([clock milliseconds] - [dict get $state t0]) / 1000.0}]]
    set text "Sweep done: [llength $results] runs in $secs s"
    if {[llength $bad]} { append text "; no results for [join $bad {, }]" }
    if {$moved} { append text "; no graph: the testbench is no longer shown (the raw files are in $dir)" }
    say [expr {![llength $bad]}] $text
    if {[llength [concat {*}[lmap r $results {dict keys [xschem_tools::sweep::shown [dict get $r measures]]}]]]} { table }
}

# The sweep's graph: the one this add-on placed before (attribute xt_sweep=1), else a new one below the drawing.
# autoload=1 makes the graph load each wave's raw file itself; no base raw file is loaded or changed. The axes are
# set from the analysis and the runs' ranges: fullxzoom and fullyzoom need a base raw file (checked in 3.4.8RC).
# A value inside an xschem attribute string's double quotes
proc xschem_tools::sweeprun::escape {s} { string map {\\ \\\\ \" \\\"} $s }

proc xschem_tools::sweeprun::graph {sw plan dir nodes type axes} {
    place_graph [xschem_tools::sweep::waves $sw $plan $dir $nodes $type] $axes
}

# Put `waves` (an xschem graph's node lines) into the testbench's sweep graph (xt_sweep=1), placed below the
# drawing the first time, with the graph attributes in the dict `axes` (logx, x1, x2, y1, y2)
proc xschem_tools::sweeprun::place_graph {waves axes} {
    set n [llength [split $waves \n]]
    set color [join [colors $n] " "]
    set found -1
    for {set i 0} {$i < [xschem get rects 2]} {incr i} {
        if {[xschem getprop rect 2 $i xt_sweep] eq "1"} { set found $i; break }
    }
    # a new graph gets its waves when it is placed; an existing one through setprop. Not setprop -fast: it crashes
    # xschem 3.4.8RC on a graph's attributes.
    if {$found < 0} {
        lassign [xschem get bbox] x1 y1 x2 y2
        if {![string is double -strict $x1]} { lassign {0 0 0 0} x1 y1 x2 y2 }
        set gx [expr {round($x1 / 10.0) * 10}]
        set gy [expr {round($y2 / 10.0) * 10 + 100}]
        set save [xschem get rectcolor]
        xschem push_undo
        xschem set rectcolor 2
        set props "flags=graph\nxt_sweep=1\nautoload=1\nvlegend=1\ndivx=8\ndivy=5"
        dict for {k v} $axes { append props "\n$k=$v" }
        append props "\nnode=\"[escape $waves]\"\ncolor=\"$color\""
        xschem rect $gx $gy [expr {$gx + 900}] [expr {$gy + 450}] -1 $props 0
        xschem set rectcolor $save
        set found [expr {[xschem get rects 2] - 1}]
    } else {
        xschem setprop rect 2 $found node $waves
        xschem setprop rect 2 $found color $color
        foreach k {logx x1 x2 y1 y2} {
            if {[dict exists $axes $k]} {
                xschem setprop rect 2 $found $k [dict get $axes $k]
            } elseif {$k eq "logx"} {
                xschem setprop rect 2 $found logx 0
            }
        }
    }
    xschem set_modify 1
    xschem redraw
}

# The measure table: one row per run (corner, the stepped values, each measure), sortable by clicking a heading.
proc xschem_tools::sweeprun::table {} {
    variable last
    set w .xt_sweep_meas
    destroy $w
    toplevel $w
    wm title $w "Sweep measurements"
    catch {wm transient $w [xschem get topwindow]}
    set lines [split [string trim [xschem_tools::sweep::csv [dict get $::xschem_tools::sweeprun::state sw] \
        [dict get $last results]]] \n]
    set cols [split [lindex $lines 0] ,]
    ttk::frame $w.f -padding 6
    pack $w.f -fill both -expand 1
    ttk::treeview $w.f.t -columns $cols -show headings -height [expr {min(20, [llength $lines] - 1)}] \
        -yscrollcommand [list $w.f.y set]
    ttk::scrollbar $w.f.y -command [list $w.f.t yview]
    foreach c $cols {
        $w.f.t heading $c -text $c -command [namespace code [list sort $w.f.t $c 0]]
        $w.f.t column $c -width 110 -anchor e
    }
    foreach l [lrange $lines 1 end] { $w.f.t insert {} end -values [split $l ,] }
    ttk::label $w.f.csv -text "Saved as [dict get $last csv]" -foreground gray30
    ttk::button $w.f.close -text Close -command [list destroy $w]
    grid $w.f.t $w.f.y -sticky nsew
    grid $w.f.csv $w.f.close -sticky w -pady {6 0}
    grid configure $w.f.close -sticky e
    grid columnconfigure $w.f 0 -weight 1
    grid rowconfigure $w.f 0 -weight 1
    bind $w <Escape> [list destroy $w]
}

proc xschem_tools::sweeprun::sort {tree col down} {
    set rows [lmap id [$tree children {}] {list [$tree set $id $col] $id}]
    set num [expr {[llength $rows] && ![catch {foreach r $rows { if {[lindex $r 0] ne {}} { expr {double([lindex $r 0])} } }}]}]
    set rows [lsort {*}[expr {$num ? {-real} : {-dictionary}}] {*}[expr {$down ? {-decreasing} : {}}] -index 0 \
        [lmap r $rows {if {[lindex $r 0] eq {}} {lset r 0 [expr {$num ? 1e300 : "~"}]}; set r}]]
    set i 0
    foreach r $rows { $tree move [lindex $r 1] {} $i; incr i }
    $tree heading $col -command [namespace code [list sort $tree $col [expr {!$down}]]]
}

# -- the dialog -----------------------------------------------------------------------------------------------
proc xschem_tools::sweeprun::dialog {} {
    variable W
    variable ROWS
    variable MODES
    variable v
    if {[winfo exists $W]} { raise $W; focus $W; return }
    lassign [files] sch simcfg swcfg
    if {$sch eq {} || [string match *untitled* [file tail $sch]]} {
        tk_messageBox -icon info -title "Sweep" -message "Save the testbench first: the sweep is written next to\
            it as <name>.sweep.json."
        return
    }
    array unset v
    set rows {}
    set v(plot) {}
    if {[file exists $swcfg]} {
        if {[catch {xschem_tools::sweep::read $swcfg} d]} {
            tk_messageBox -icon error -title "Sweep" -message "Can't edit [file tail $swcfg]:\n$d"
            return
        }
        set rows [axes_to_rows [dict get $d axes]]
        if {[dict exists $d plot]} { set v(plot) [join [dict get $d plot] " "] }
    }
    if {![llength $rows]} { set rows {{temperature {} list {-40 27 125}}} }
    for {set i 0} {$i < $ROWS} {incr i} {
        lassign [lindex $rows $i] v($i,type) v($i,name) v($i,mode) v($i,text)
        if {$v($i,mode) eq {}} { set v($i,mode) list }
    }

    toplevel $W
    wm title $W "Sweep (.step): [file tail $sch]"
    catch {wm transient $W [xschem get topwindow]}
    ttk::frame $W.f -padding 10
    pack $W.f -fill both -expand 1
    set f $W.f
    ttk::label $f.intro -justify left -text "Step up to $ROWS things, each run with every combination (first row\
        outermost).\nCorners run as separate ngspice processes; everything else in one loop per corner."
    grid $f.intro -columnspan 4 -sticky w -pady {0 8}
    foreach c {Step Name How Values} col {0 1 2 3} { ttk::label $f.h$col -text $c -font TkHeadingFont; grid $f.h$col -row 1 -column $col -sticky w }
    for {set i 0} {$i < $ROWS} {incr i} {
        set r [expr {$i + 2}]
        ttk::combobox $f.type$i -state readonly -width 12 -values {{} corner temperature param source} \
            -textvariable [namespace current]::v($i,type)
        ttk::entry $f.name$i -width 10 -textvariable [namespace current]::v($i,name)
        ttk::combobox $f.mode$i -state readonly -width 5 -values $MODES -textvariable [namespace current]::v($i,mode)
        ttk::entry $f.text$i -width 34 -textvariable [namespace current]::v($i,text)
        grid $f.type$i $f.name$i $f.mode$i $f.text$i -row $r -sticky w -padx {0 6} -pady 2
        foreach wdg [list $f.type$i $f.mode$i] { bind $wdg <<ComboboxSelected>> [namespace code refresh] }
        foreach wdg [list $f.name$i $f.text$i] { bind $wdg <KeyRelease> [namespace code refresh] }
    }
    ttk::label $f.help -foreground gray40 -justify left -text "Name: the .param (param) or the V/I source (source).\
        Values: a list (1k 2k 4k; corners tt ss ff sf fs),\nor start stop step (lin), start stop points-per-decade\
        (dec) or -per-octave (oct). Temperature in °C; a source sets its DC value."
    grid $f.help -columnspan 4 -sticky w -pady {4 8}
    ttk::label $f.lplot -text "Plot (nodes, space separated)"
    ttk::entry $f.plot -width 34 -textvariable [namespace current]::v(plot)
    grid $f.lplot -row [expr {$ROWS + 3}] -column 0 -columnspan 2 -sticky w
    grid $f.plot -row [expr {$ROWS + 3}] -column 2 -columnspan 2 -sticky w
    ttk::label $f.count -textvariable [namespace current]::v(count) -foreground gray30
    ttk::frame $f.b
    ttk::button $f.b.run -text Run -default active -command [namespace code {ok 1}]
    ttk::button $f.b.save -text Save -command [namespace code {ok 0}]
    ttk::button $f.b.pvt -text "PVT batch" -command [namespace code {ok pvt}]
    ttk::button $f.b.cancel -text Cancel -command [list destroy $W]
    pack $f.b.cancel $f.b.save $f.b.pvt $f.b.run -side right -padx {4 0}
    grid $f.count -row [expr {$ROWS + 4}] -column 0 -columnspan 2 -sticky w -pady {10 0}
    grid $f.b -row [expr {$ROWS + 4}] -column 2 -columnspan 2 -sticky e -pady {10 0}
    bind $W <Escape> [list destroy $W]
    bind $W <Return> [namespace code {ok 1}]
    refresh
}

proc xschem_tools::sweeprun::current {} {
    variable v
    variable ROWS
    set rows {}
    for {set i 0} {$i < $ROWS} {incr i} { lappend rows [list $v($i,type) $v($i,name) $v($i,mode) $v($i,text)] }
    set d [dict create version 0.1.0 axes [rows_to_axes $rows]]
    set plot [regexp -all -inline {\S+} $v(plot)]
    if {[llength $plot]} { dict set d plot $plot }
    return $d
}

# The run count, or what is wrong, under the rows
proc xschem_tools::sweeprun::refresh {} {
    variable v
    variable ROWS
    variable W
    for {set i 0} {$i < $ROWS} {incr i} {
        if {![winfo exists $W.f.name$i]} { return }
        $W.f.name$i state [expr {$v($i,type) in {param source} ? "!disabled" : "disabled"}]
        $W.f.mode$i state [expr {$v($i,type) ni {{} corner} ? "!disabled" : "disabled"}]
    }
    if {[catch {check [current]} n]} {
        set v(count) $n
        if {[winfo exists $W.f.b.pvt]} { $W.f.b.pvt state disabled }
        return
    }
    set v(count) "$n runs"
    # a PVT batch (klayout-tools) takes corners, temperatures and one supply
    if {[winfo exists $W.f.b.pvt]} {
        set ok [expr {![catch {xschem_tools::pvt::cli_args [current] {models {corner tt temperature 27}}}]}]
        $W.f.b.pvt state [expr {$ok ? "!disabled" : "disabled"}]
    }
}

# Check a sweep dict through the same reader as a file; returns the number of runs
proc xschem_tools::sweeprun::check {d} {
    set tmp [file join [expr {[info exists ::env(TMPDIR)] ? $::env(TMPDIR) : "/tmp"}] xt-sweep-[pid].sweep.json]
    set f [open $tmp w]; puts -nonewline $f [to_json $d]; close $f
    set rc [catch {xschem_tools::sweep::read $tmp} r]
    file delete $tmp
    if {$rc} { error [regsub {^[^:]*: } $r {}] }
    set n 1
    foreach a [dict get $r axes] { set n [expr {$n * [llength [xschem_tools::sweep::values $a]]}] }
    return $n
}

proc xschem_tools::sweeprun::ok {runit} {
    variable W
    lassign [files] sch simcfg swcfg
    if {[catch {set d [current]; check $d} err]} {
        tk_messageBox -parent $W -icon error -title "Sweep" -message $err
        return
    }
    set f [open $swcfg w]; fconfigure $f -encoding utf-8; puts -nonewline $f [to_json $d]; close $f
    destroy $W
    if {$runit eq "pvt"} { xschem_tools::pvt::run } elseif {$runit} { run }
}
