# xschem-tools: PVT batches through klayout-tools (contract pvt-results.md, klayout-tools' SIM-9). A sweep whose
# rows are only corners, temperatures and one supply source can run as a batch: the Sweep dialog's "PVT batch"
# netlists the testbench and runs `python3 -m klayout_tools.sim.pvt <netlist> --config <tb>.sim.json ...` in the
# background; klayout-tools assembles the deck with the config's views, writes one deck and raw file per condition
# in <netlist>.kt/pvt/, runs them, and writes results.json there. Simulation > Open PVT results… shows any
# results.json: a table of the conditions and their measurements, and the sweep's plotted nodes of every condition
# in the testbench's sweep graph.
#
#   xschem_tools::pvt::run       run the testbench's <name>.sweep.json as a PVT batch
#   xschem_tools::pvt::open_results   choose a results.json and show it
#   xschem_tools::pvt::show F G N     show results.json F (G: into the sweep graph, nodes N)
#
# Plain Tcl parts (cli_args, load, measure_names, label, waves, y_range, has_cli) run in tclsh. No proc here is
# named open or read: inside the namespace it would hide Tcl's own.

package require json

namespace eval xschem_tools::pvt {
    variable busy 0
    variable W .xt_pvt
}

# -- plain Tcl ------------------------------------------------------------------------------------------------
# The command's options for a sweep `sw` (as sweep::read gives it) under the sim config `sim`: a list, or an error
# saying why the sweep can't be a PVT batch. A row it doesn't have stays at the config's value, as in an
# interactive sweep: the config's corner and temperature, and the supply as the netlist has it.
proc xschem_tools::pvt::cli_args {sw sim} {
    set corners [list [dict get $sim models corner]]
    set temps [list [dict get $sim models temperature]]
    set supply {}
    foreach a [dict get $sw axes] {
        set vals [xschem_tools::sweep::values $a]
        switch -- [dict get $a type] {
            corner      { set corners $vals }
            temperature { set temps [lmap v $vals {format %.12g [xschem_tools::sweep::num $v]}] }
            source {
                if {$supply ne {}} { error "a PVT batch steps one supply source, not two" }
                set supply [dict get $a name]
                if {![string match -nocase v* $supply]} { error "a PVT batch's supply is a voltage source, not $supply" }
                set supplies [lmap v $vals {format %.12g [xschem_tools::sweep::num $v]}]
            }
            default { error "a PVT batch steps corners, temperatures and one supply, not a [dict get $a type]" }
        }
    }
    # --name=value: argparse would take "--temps -40,125" for an option -40,125 and refuse it
    set out [list --corners=[join $corners ,] --temps=[join $temps ,]]
    if {$supply ne {}} { lappend out --supply=$supply --supplies=[join $supplies ,] }
    return $out
}

# results.json as a dict, checked for what this file uses (pvt-results.schema.json has the rest)
proc xschem_tools::pvt::load {file} {
    if {[catch {set f [open $file]; fconfigure $f -encoding utf-8; set text [::read $f]; close $f} err]} {
        error "can't read $file: $err"
    }
    if {[catch {json::json2dict $text} d]} { error "[file tail $file] is not JSON: $d" }
    foreach k {version config pdk supply axes conditions} {
        if {![dict exists $d $k]} { error "[file tail $file] is not PVT results (no '$k')" }
    }
    if {![regexp {^0\.([0-9]+)\.[0-9]+$} [dict get $d version] -> minor] || $minor < 8} {
        error "[file tail $file]: contract version [dict get $d version], this add-on reads 0.8 and later 0.x"
    }
    foreach c [dict get $d conditions] {
        foreach k {tag corner supply temperature status results raw} {
            if {![dict exists $c $k]} { error "[file tail $file]: a condition has no '$k'" }
        }
    }
    return $d
}

# Every measurement name of the conditions, in first-seen order
proc xschem_tools::pvt::measure_names {res} {
    set out {}
    foreach c [dict get $res conditions] {
        foreach k [dict keys [dict get $c results]] { if {$k ni $out} { lappend out $k } }
    }
    return $out
}

proc xschem_tools::pvt::value {v} { expr {$v eq "null" ? "" : $v} }

# A condition's label: its tag's parts, readable ("ss 1.62 V 125°C")
proc xschem_tools::pvt::label {c} {
    set out [dict get $c corner]
    if {[value [dict get $c supply]] ne {}} { append out " [dict get $c supply] V" }
    append out " [xschem_tools::sweep::fmt [dict get $c temperature]]°C"
    return $out
}

# Graph wave lines: one per condition that has a raw file, and node, dataset 0 of its raw file (`dir` holds it)
proc xschem_tools::pvt::waves {res dir nodes type} {
    set out {}
    foreach c [dict get $res conditions] {
        set raw [value [dict get $c raw]]
        if {$raw eq {} || [dict get $c status] ne "ok"} { continue }
        foreach n $nodes {
            set name [expr {[llength $nodes] > 1 ? "$n [label $c]" : [label $c]}]
            set vec [xschem_tools::sweep::graph_vec $n]
            if {$type eq "ac"} { set vec "$vec db20()" }
            lappend out "$name; $vec % 0 [file join $dir $raw] $type"
        }
    }
    return [join $out \n]
}

# The y range of lists of values (dB of the magnitudes for ac), 5% margin: {y1 y2}, or {} with no values
proc xschem_tools::pvt::y_range {lists type} {
    set lo {}; set hi {}
    foreach l $lists {
        foreach v $l {
            if {![string is double -strict $v]} { continue }
            if {$type eq "ac"} { if {$v <= 0} continue; set v [expr {20 * log10($v)}] }
            set lo [expr {$lo eq {} ? $v : min($lo, $v)}]
            set hi [expr {$hi eq {} ? $v : max($hi, $v)}]
        }
    }
    if {$lo eq {}} { return {} }
    set m [expr {$hi > $lo ? ($hi - $lo) * 0.05 : (abs($hi) > 0 ? abs($hi) * 0.05 : 1)}]
    return [list [xschem_tools::sweep::fmt [expr {$lo - $m}]] [xschem_tools::sweep::fmt [expr {$hi + $m}]]]
}

# Whether klayout-tools at `py` (a python folder, or "" for an installed one) has the PVT batch command
proc xschem_tools::pvt::has_cli {py} {
    if {$py eq {}} {
        return [expr {![catch {exec python3 -c "import klayout_tools.sim.pvt as p; assert hasattr(p, 'main')"}]}]
    }
    set f [file join $py klayout_tools sim pvt.py]
    if {![file readable $f]} { return 0 }
    set h [open $f]; set text [::read $h]; close $h
    return [string match "*def main(*" $text]
}

proc xschem_tools::pvt::sha256 {file} {
    lindex [exec sha256sum $file] 0
}

# -- in xschem ------------------------------------------------------------------------------------------------
proc xschem_tools::pvt::say {ok text} { xschem_tools::layout::say $ok $text }
proc xschem_tools::pvt::fail {text} {
    say 0 $text
    tk_messageBox -icon error -title "PVT batch" -parent [xschem get topwindow] -message $text
}

# Run the testbench's sweep file as a PVT batch
proc xschem_tools::pvt::run {} {
    variable busy
    if {$busy || $xschem_tools::sweeprun::busy} { say 0 "PVT batch: a run is going on."; return }
    if {[xschem get sch_path] ne "."} { say 0 "A PVT batch runs the top schematic: go back up to it first."; return }
    lassign [xschem_tools::sweeprun::files] sch simcfg swcfg
    if {![file exists $simcfg]} { fail "No [file tail $simcfg]: set up the analyses with Simulation command… first."; return }
    if {![file exists $swcfg]} { fail "No [file tail $swcfg]: set the sweep up in Simulation > Sweep (.step)…"; return }
    if {[catch {xschem_tools::simcfg::read $simcfg} sim]} { fail $sim; return }
    if {[catch {xschem_tools::sweep::read $swcfg} sw]} { fail $sw; return }
    if {[catch {cli_args $sw $sim} args]} { fail "Can't run this sweep as a PVT batch: $args."; return }
    if {[catch {xschem_tools::simrun::python_env} env]} { fail $env; return }
    if {![has_cli [xschem_tools::simrun::python_path]]} {
        fail "This klayout-tools ([xschem_tools::simrun::python_path]) has no PVT batch command\
            (python3 -m klayout_tools.sim.pvt, contract 0.8.0): update it."
        return
    }
    if {![xschem_tools::simrun::blocks_current $simcfg "PVT batch"]} { return }
    if {[catch {xschem_tools::simrun::netlist $sch} net]} { fail $net; return }
    set busy 1
    set n [llength [lindex [xschem_tools::sweep::plan $sw $sim] 0 1]]
    set n [expr {$n * [llength [xschem_tools::sweep::plan $sw $sim]]}]
    say 1 "PVT batch: $n conditions in klayout-tools…"
    xschem_tools::simrun::spawn [file dirname $net] $env \
        [list python3 -m klayout_tools.sim.pvt $net --config $simcfg {*}$args] \
        [namespace code [list finished $sw [list [xschem get current_name] [xschem get sch_path]]]]
}

proc xschem_tools::pvt::finished {sw where code text} {
    variable busy 0
    variable last_output $text
    set path [string trim [lindex [split [string trim $text] \n] end]]
    if {$code ni {0 1} || ![file exists $path]} {
        set why [string trim [regsub -all -line {^error: } $text {}]]
        fail "The PVT batch didn't run (exit $code):\n[string range $why end-1500 end]"
        return
    }
    show $path [expr {[list [xschem get current_name] [xschem get sch_path]] eq $where}] \
        [expr {[dict exists $sw plot] ? [dict get $sw plot] : {}}]
}

# Simulation > Open PVT results…
proc xschem_tools::pvt::open_results {} {
    set sch [xschem get schname 0]
    set dir [file dirname $sch]
    if {[set_netlist_dir 0] ne {}} {
        set guess [file join [regsub {/$} $::netlist_dir {}] [file rootname [file tail $sch]].spice.kt pvt]
        if {[file isdirectory $guess]} { set dir $guess }
    }
    set f [tk_getOpenFile -parent [xschem get topwindow] -title "Open PVT results" -initialdir $dir \
        -initialfile results.json -filetypes {{{PVT results} {.json}} {{All files} *}}]
    if {$f eq {}} { return }
    set nodes {}
    lassign [xschem_tools::sweeprun::files] - - swcfg
    if {[file exists $swcfg] && ![catch {xschem_tools::sweep::read $swcfg} sw] && [dict exists $sw plot]} {
        set nodes [dict get $sw plot]
    }
    show $f [expr {[xschem get sch_path] eq "."}] $nodes
}

# Show results.json `file`: the table, and when `graph` and there are `nodes`, the testbench's sweep graph
proc xschem_tools::pvt::show {file graph nodes} {
    variable last
    if {[catch {load $file} res]} { fail $res; return }
    set dir [file dirname [file normalize $file]]
    set notes {}
    set cfg [dict get $res config path]
    if {![file exists $cfg]} {
        lappend notes "The sim config [file tail $cfg] is gone."
    } elseif {[sha256 $cfg] ne [dict get $res config sha256]} {
        lappend notes "[file tail $cfg] changed since this batch ran: the results may be of other analyses."
    }
    set failed [lmap c [dict get $res conditions] {if {[dict get $c status] eq "ok"} continue; dict get $c tag}]
    set last [dict create file $file dir $dir results $res notes $notes graph 0]
    if {$graph && [llength $nodes] && ![catch {xschem_tools::simcfg::read $cfg} sim]} {
        set type [xschem_tools::sweep::plot_type $sim]
        if {$type ne {}} {
            set axes [xschem_tools::sweep::axes $sim {}]
            set yr [y_range [ranges $res $dir $nodes $type] $type]
            if {[llength $yr]} { dict set axes y1 [lindex $yr 0]; dict set axes y2 [lindex $yr 1] }
            xschem_tools::sweeprun::place_graph [waves $res $dir $nodes $type] $axes
            dict set last graph 1
        }
    }
    window
    set n [llength [dict get $res conditions]]
    set text "PVT results: $n conditions"
    if {[llength $failed]} { append text ", [llength $failed] failed ([join $failed {, }])" }
    if {[llength $notes]} { append text ". [join $notes { }]" }
    say [expr {![llength $failed]}] $text
}

# The plotted nodes' values in each condition's raw file (read through xschem, which loads one at a time)
proc xschem_tools::pvt::ranges {res dir nodes type} {
    set out {}
    foreach c [dict get $res conditions] {
        set raw [value [dict get $c raw]]
        if {$raw eq {} || [dict get $c status] ne "ok" || ![file exists [file join $dir $raw]]} { continue }
        if {[catch {xschem raw_read [file join $dir $raw] $type}]} { continue }
        foreach n $nodes {
            if {![catch {xschem raw values [xschem_tools::sweep::graph_vec $n] 0} v]} { lappend out $v }
        }
    }
    return $out
}

# The results window: a row per condition, sortable; a failed one in red, its error below when selected.
# Double-click loads the condition's raw file into xschem.
proc xschem_tools::pvt::window {} {
    variable W
    variable last
    set res [dict get $last results]
    set names [measure_names $res]
    destroy $W
    toplevel $W
    wm title $W "PVT results: [file tail [file dirname [dict get $last dir]]]"
    ttk::frame $W.f -padding 8
    pack $W.f -fill both -expand 1
    set row 0
    foreach n [dict get $last notes] {
        ttk::label $W.f.n$row -text $n -foreground firebrick -wraplength 700 -justify left
        grid $W.f.n$row -sticky w -columnspan 2
        incr row
    }
    set cols [list tag corner supply temperature status {*}$names]
    set t $W.f.t
    ttk::treeview $t -columns $cols -show headings -height [expr {min(20, [llength [dict get $res conditions]])}] \
        -yscrollcommand [list $W.f.sy set]
    ttk::scrollbar $W.f.sy -orient vertical -command [list $t yview]
    set heads [dict create supply "supply (V)" temperature "°C"]
    foreach c $cols {
        $t heading $c -text [expr {[dict exists $heads $c] ? [dict get $heads $c] : $c}] \
            -command [list xschem_tools::sweeprun::sort $t $c 0]
        $t column $c -width [expr {$c eq "tag" ? 130 : 90}] -anchor [expr {$c eq "tag" ? "w" : "e"}]
    }
    $t tag configure failed -foreground firebrick
    foreach c [dict get $res conditions] {
        set vals [list [dict get $c tag] [dict get $c corner] [value [dict get $c supply]] \
            [xschem_tools::sweep::fmt [dict get $c temperature]] [dict get $c status]]
        foreach k $names {
            lappend vals [expr {[dict exists $c results $k] ? [format %.4g [dict get $c results $k]] : ""}]
        }
        $t insert {} end -id [dict get $c tag] -values $vals -tags [expr {[dict get $c status] eq "ok" ? "" : "failed"}]
    }
    grid $t $W.f.sy -sticky nsew
    grid columnconfigure $W.f 0 -weight 1
    grid rowconfigure $W.f $row -weight 1
    ttk::label $W.f.info -text "Double-click a condition to load its waveforms." -wraplength 700 -justify left
    grid $W.f.info -sticky w -columnspan 2 -pady {6 0}
    ttk::frame $W.f.b
    ttk::button $W.f.b.close -text Close -command [list destroy $W]
    pack $W.f.b.close -side right
    grid $W.f.b -sticky e -columnspan 2 -pady {6 0}
    bind $t <<TreeviewSelect>> [namespace code [list selected $t]]
    bind $t <Double-1> [namespace code [list load_selected $t]]
    bind $W <Escape> [list destroy $W]
}

proc xschem_tools::pvt::condition {tag} {
    variable last
    foreach c [dict get $last results conditions] { if {[dict get $c tag] eq $tag} { return $c } }
    error "no condition $tag"
}

proc xschem_tools::pvt::selected {t} {
    variable last
    variable W
    set tag [lindex [$t selection] 0]
    if {$tag eq {}} { return }
    set c [condition $tag]
    if {[dict get $c status] ne "ok"} {
        $W.f.info configure -text "$tag failed: [value [dict get $c error]]" -foreground firebrick
    } else {
        $W.f.info configure -text "$tag: [file join [dict get $last dir] [value [dict get $c raw]]]\
            (double-click to load it)" -foreground {}
    }
}

# Load the selected condition's raw file: the config's first tran, ac or dc, else its op (annotated)
proc xschem_tools::pvt::load_selected {t} {
    variable last
    set tag [lindex [$t selection] 0]
    if {$tag eq {}} { return }
    set c [condition $tag]
    set raw [value [dict get $c raw]]
    if {$raw eq {}} { say 0 "$tag has no raw file."; return }
    set raw [file join [dict get $last dir] $raw]
    set plan {}
    set cfg [dict get $last results config path]
    if {![catch {xschem_tools::simcfg::read $cfg} sim]} { set plan [xschem_tools::simrun::load_plan $sim] }
    if {[lindex $plan 0] eq "raw_read"} {
        xschem raw_read $raw [lindex $plan 1]
        xschem redraw
    } elseif {$plan eq "annotate_op"} {
        xschem annotate_op $raw
    } else {
        xschem raw_read $raw
        xschem redraw
    }
    say 1 "PVT: $tag loaded ([file tail $raw])."
}
