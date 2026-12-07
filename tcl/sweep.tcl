# xschem-tools: LTspice-style .step sweeps (docs/integration-map.md, L1). A testbench's <name>.sweep.json, next to
# its <name>.sim.json, lists the axes to step: corner, temperature, a .param, a voltage or current source's DC
# value. The sweep runs the testbench's netlist with its SIMCMD block replaced by a loop over every axis but the
# corner, and one deck (one ngspice process, one raw file) per corner, since a .lib section can't change inside a
# run. Every run of a deck lands in its raw file as one dataset (checked: integration-map.md, §5.1).
#
#   xschem_tools::sweep::read     file           -> dict (validated; errors name the key)
#   xschem_tools::sweep::values   axis           -> the axis's values (a list, lin/dec/oct expanded)
#   xschem_tools::sweep::plan     sweep sim      -> {corner {runs}} per deck; a run is {axis value ...}
#   xschem_tools::sweep::decks    net sweepcfg simcfg -> {corner deck_text} per deck
#   xschem_tools::sweep::measures text           -> {run_index {name value ...}} from ngspice's output
#   xschem_tools::sweep::waves    ...            -> wave lines for an xschem graph, one per dataset and node
#
# This file's procs are plain Tcl and run in tclsh; tcl/sweeprun.tcl runs a sweep in xschem.

package require json

namespace eval xschem_tools::sweep {
    variable TYPES {corner temperature param source}
    variable MAX_RUNS 1000
    variable SUFFIX {t 1e12 g 1e9 meg 1e6 k 1e3 m 1e-3 u 1e-6 n 1e-9 p 1e-12 f 1e-15 a 1e-18}
}

proc xschem_tools::sweep::fail {file msg} { error "[file tail $file]: $msg" }

# -- numbers --------------------------------------------------------------------------------------------------
# A SPICE number ("10p", "1meg", "2.5k", "-40") as a double; error if it isn't one.
proc xschem_tools::sweep::num {v} {
    variable SUFFIX
    if {![regexp -nocase {^([+-]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:e[+-]?[0-9]+)?)(meg|[tgkmunpfa])?[a-z]*$} \
            [string trim $v] -> mant suf]} {
        error "'$v' is not a number"
    }
    set x [expr {double($mant)}]
    if {$suf ne {}} { set x [expr {$x * [dict get $SUFFIX [string tolower $suf]]}] }
    return $x
}

proc xschem_tools::sweep::fmt {x} {
    set s [format %.6g $x]
    if {[string match *e* $s]} { regsub {e([+-])0*([0-9])} $s {e\1\2} s }
    return $s
}

# -- reading and checking -------------------------------------------------------------------------------------
proc xschem_tools::sweep::read {file} {
    variable TYPES
    variable MAX_RUNS
    if {![file readable $file]} { fail $file "cannot read the file" }
    set f [open $file r]; fconfigure $f -encoding utf-8; set text [::read $f]; close $f
    if {[catch {json::json2dict $text} d]} { fail $file "not JSON: $d" }
    foreach k [dict keys $d] {
        if {$k ni {version axes plot}} { fail $file "unknown key '$k'" }
    }
    foreach k {version axes} {
        if {![dict exists $d $k]} { fail $file "missing '$k'" }
    }
    if {![regexp {^0\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$} [dict get $d version]]} {
        fail $file "version '[dict get $d version]' is not 0.MINOR.PATCH"
    }
    set axes [dict get $d axes]
    if {![llength $axes]} { fail $file "axes: none" }
    set seen {}
    set n 1
    set i 0
    foreach a $axes {
        set where "axes\[$i\]"
        if {![dict exists $a type]} { fail $file "$where: missing 'type'" }
        set type [dict get $a type]
        if {$type ni $TYPES} { fail $file "$where: unknown type '$type' (have: $TYPES)" }
        set keys [list type name values lin dec oct]
        foreach k [dict keys $a] { if {$k ni $keys} { fail $file "$where: unknown key '$k'" } }
        if {$type in {param source}} {
            if {![dict exists $a name]} { fail $file "$where ($type): missing 'name'" }
            set name [dict get $a name]
            if {$type eq "param" && ![regexp {^[A-Za-z_][A-Za-z0-9_]*$} $name]} {
                fail $file "$where: '$name' is not a parameter name"
            }
            if {$type eq "source" && ![regexp {^[VvIi][^\s.]*$} $name]} {
                fail $file "$where: '$name' is not a source name (V... or I...)"
            }
        } elseif {[dict exists $a name]} {
            fail $file "$where ($type): takes no 'name'"
        }
        set id [key $a]
        if {$id in $seen} { fail $file "$where: '$id' is stepped twice" }
        lappend seen $id
        set how [lmap k {values lin dec oct} {if {[dict exists $a $k]} {set k} else continue}]
        if {[llength $how] != 1} { fail $file "$where: give one of values, lin, dec or oct" }
        if {$type eq "corner" && $how ne "values"} { fail $file "$where: corners are a list (values)" }
        if {[catch {values $a} vals]} { fail $file "$where: $vals" }
        if {![llength $vals]} { fail $file "$where: no values" }
        if {$type eq "corner"} {
            foreach c $vals {
                if {$c ni $xschem_tools::simcfg::CORNERS} {
                    fail $file "$where: unknown corner '$c' (have: $xschem_tools::simcfg::CORNERS)"
                }
            }
        }
        set n [expr {$n * [llength $vals]}]
        incr i
    }
    if {$n > $MAX_RUNS} { fail $file "$n runs: more than $MAX_RUNS" }
    if {[dict exists $d plot]} {
        foreach node [dict get $d plot] {
            if {![regexp {^[^\s;%"]+$} $node]} { fail $file "plot: '$node' is not a node name" }
        }
    }
    return $d
}

# The axis's name in a run: corner, temperature, the .param's name, the source's name
proc xschem_tools::sweep::key {a} {
    if {[dict exists $a name]} { return [dict get $a name] }
    return [dict get $a type]
}

# The values an axis steps through. values: as written (numbers checked); lin {start stop step};
# dec/oct {start stop points} (points per decade/octave), both ends included, as LTspice's .step.
proc xschem_tools::sweep::values {a} {
    if {[dict exists $a values]} {
        set vals [dict get $a values]
        if {[dict get $a type] ne "corner"} { foreach v $vals { num $v } }
        return $vals
    }
    foreach how {lin dec oct} {
        if {![dict exists $a $how]} { continue }
        set s [dict get $a $how]
        set need [expr {$how eq "lin" ? {start stop step} : {start stop points}}]
        foreach k $need { if {![dict exists $s $k]} { error "$how: missing '$k'" } }
        foreach k [dict keys $s] { if {$k ni $need} { error "$how: unknown key '$k'" } }
        set start [num [dict get $s start]]
        set stop [num [dict get $s stop]]
        set out {}
        if {$how eq "lin"} {
            set step [num [dict get $s step]]
            if {$step == 0 || ($stop - $start) / $step < 0} { error "lin: step doesn't go from start to stop" }
            set n [expr {int(floor(($stop - $start) / $step + 1e-9))}]
            for {set i 0} {$i <= $n} {incr i} { lappend out [fmt [expr {$start + $i * $step}]] }
        } else {
            set pts [dict get $s points]
            if {![string is integer -strict $pts] || $pts < 1} { error "$how: points must be a whole number >= 1" }
            if {$start <= 0 || $stop <= $start} { error "$how: needs 0 < start < stop" }
            set base [expr {$how eq "dec" ? 10.0 : 2.0}]
            set n [expr {int(floor(log($stop / $start) / log($base) * $pts + 1e-9))}]
            for {set i 0} {$i <= $n} {incr i} { lappend out [fmt [expr {$start * pow($base, double($i) / $pts)}]] }
        }
        return $out
    }
}

# -- the runs -------------------------------------------------------------------------------------------------
# One entry per deck: {corner runs}, a run being a dict {key value ...} of the in-loop axes, in the order ngspice's
# nested foreach loops visit them (first axis outermost). Without a corner axis, one deck at the config's corner.
proc xschem_tools::sweep::plan {sw sim} {
    set corners [list [dict get $sim models corner]]
    set loop {}
    foreach a [dict get $sw axes] {
        if {[dict get $a type] eq "corner"} { set corners [values $a] } else { lappend loop $a }
    }
    set runs [list [dict create]]
    foreach a $loop {
        set next {}
        foreach r $runs { foreach v [values $a] { lappend next [dict merge $r [dict create [key $a] $v]] } }
        set runs $next
    }
    return [lmap c $corners {list $c $runs}]
}

# The analysis a sweep's graph shows: the first tran, ac or dc of the config ("" if it has none)
proc xschem_tools::sweep::plot_type {sim} {
    foreach a [dict get $sim analyses] {
        if {[dict get $a type] in {tran ac dc}} { return [dict get $a type] }
    }
    return {}
}

# A plotted node as ngspice names it (v(out), i(vdd)) and as xschem's graphs name it (out, i(vdd))
proc xschem_tools::sweep::spice_vec {node} { expr {[string match *(* $node] ? $node : "v($node)"} }
proc xschem_tools::sweep::graph_vec {node} {
    if {[regexp -nocase {^v\(([^,()]+)\)$} $node -> n]} { return $n }
    return $node
}

# The .control block replacing SIMCMD: nested foreach over the in-loop axes; each pass sets the parameters
# (alterparam, before reset), resets, sets the temperature and sources (after reset, which would undo them), runs
# the analyses, writing each to `raw` (appending from the second write on), then the config's control lines.
#
# mode "opt" (tcl/opt.tcl): each pass starts with the line "* xt-opt-params", where python/xt_opt.py puts each
# evaluation's alterparam lines; nothing is written to a raw file and no range measures are added.
proc xschem_tools::sweep::loop_block {sw sim raw marker {mode sweep}} {
    set loop [lmap a [dict get $sw axes] {if {[dict get $a type] eq "corner"} continue; set a}]
    set out [list $marker .control "save all"]
    set indent ""
    set i 0
    set var [dict create]
    foreach a $loop {
        set v xt_$i
        dict set var [key $a] $v
        # plain numbers for ngspice: "27C" or "1V" pass the check (units are ignored) but not ngspice
        lappend out "${indent}foreach $v [join [lmap x [values $a] {format %.12g [num $x]}] { }]"
        append indent "  "
        incr i
    }
    foreach a $loop {
        if {[dict get $a type] eq "param"} { lappend out "${indent}alterparam [dict get $a name] = \$[dict get $var [key $a]]" }
    }
    if {$mode eq "opt"} { lappend out "${indent}* xt-opt-params" }
    lappend out "${indent}reset"
    foreach a $loop {
        set v "\$[dict get $var [key $a]]"
        switch -- [dict get $a type] {
            temperature { lappend out "${indent}option temp = $v" }
            source      { lappend out "${indent}alter [dict get $a name] dc = $v" }
        }
    }
    lappend out "${indent}echo xt-run"
    set first 1
    foreach an [dict get $sim analyses] {
        lappend out "${indent}[xschem_tools::simcfg::analysis_line $an]"
        if {$mode eq "opt"} { continue }
        lappend out "${indent}write $raw"
        if {$first} { lappend out "${indent}set appendwrite"; set first 0 }
    }
    if {[dict exists $sim control]} { foreach l [dict get $sim control] { lappend out "${indent}$l" } }
    # the plotted nodes' range in each run, for the graph's y axis (xt_ measures are not shown in the table)
    set type [plot_type $sim]
    if {$type ne {} && [dict exists $sw plot] && $mode ne "opt"} {
        set i 0
        foreach n [dict get $sw plot] {
            set vec [spice_vec $n]
            if {$type eq "ac"} {
                # meas has vdb() for voltages only: a current's range is left out (the graph scales itself)
                if {![regexp -nocase {^v\((.*)\)$} $vec -> inner]} { incr i; continue }
                set vec "vdb($inner)"
            }
            lappend out "${indent}meas $type xt_hi$i max $vec" "${indent}meas $type xt_lo$i min $vec"
            incr i
        }
    }
    while {$indent ne ""} {
        set indent [string range $indent 2 end]
        lappend out "${indent}end"
    }
    lappend out .endc
    return "[join $out \n]\n"
}

# A block's text as it appears in the netlist: tcleval(...) evaluated (only $::env(PDK_ROOT) is used in it)
proc xschem_tools::sweep::expanded {block} {
    if {[regexp {^tcleval\((.*)\)$} [string trimright $block \n] -> inner]} {
        return [string trimright [subst -nocommands -nobackslashes $inner] \n]
    }
    return [string trimright $block \n]
}

# Replace `old` (exactly once) in `text`, else error with `what`
proc xschem_tools::sweep::replace_once {text old new what} {
    set at [string first $old $text]
    if {$at < 0 || [string first $old $text [expr {$at + 1}]] >= 0} {
        error "the netlist's $what block is not the config's: regenerate the blocks (Simulation command…, OK)"
    }
    return [string replace $text $at [expr {$at + [string length $old] - 1}] $new]
}

# The decks of a sweep: {corner deck_text raw_name} per corner. `net` is the testbench's netlist (as xschem wrote
# it, with the SIMCMD and SIMMODELS blocks of `simcfg`), `stem` names the raw files (<stem>.<corner>.raw).
proc xschem_tools::sweep::decks {net sweepcfg simcfg stem} {
    decks_of [read $sweepcfg] $net $simcfg $stem "xt-sweep [file tail $sweepcfg]" sweep
}

# The same from a sweep dict `sw`; `what` starts each SIMCMD's marker comment, `mode` as in loop_block
proc xschem_tools::sweep::decks_of {sw net simcfg stem what mode} {
    set sim [xschem_tools::simcfg::read $simcfg]
    set cmd [expanded [xschem_tools::simcfg::simcmd $simcfg]]
    set models [expanded [xschem_tools::simcfg::simmodels $simcfg]]
    set out {}
    foreach p [plan $sw $sim] {
        lassign $p corner runs
        set raw "$stem.$corner.raw"
        set marker "* $what corner=$corner runs=[llength $runs]"
        set text [replace_once $net $cmd [string trimright [loop_block $sw $sim $raw $marker $mode] \n] SIMCMD]
        set text [replace_once $text $models [expanded [xschem_tools::simcfg::simmodels $simcfg $corner]] SIMMODELS]
        lappend out $corner $text $raw
    }
    return $out
}

# -- results --------------------------------------------------------------------------------------------------
# The measurements of each run in ngspice's output: {index {name value ...}}, runs counted from the "xt-run"
# markers (0, 1, ...). A failed measure prints no "name = value" line, so it is missing from its run.
proc xschem_tools::sweep::measures {text} {
    set out [dict create]
    set run -1
    foreach line [split $text \n] {
        if {[string trim $line] eq "xt-run"} { incr run; dict set out $run {}; continue }
        if {$run >= 0 && [regexp {^(\S+)\s+=\s+([-+0-9.eE]+)(\s|$)} $line -> name val]} {
            dict set out $run $name $val
        }
    }
    return $out
}

# A run's label: the corner (when stepped), then each in-loop value: "ss 125°C VDD=1.62 rl=2k"
proc xschem_tools::sweep::label {sw corner run} {
    set parts {}
    foreach a [dict get $sw axes] {
        switch -- [dict get $a type] {
            corner      { lappend parts $corner }
            temperature { lappend parts "[dict get $run temperature]°C" }
            default     { lappend parts "[key $a]=[dict get $run [key $a]]" }
        }
    }
    return [join $parts " "]
}

# Wave lines for an xschem graph's `node` attribute: one per deck, run and node, so each run has its own color
# and legend ("label; node % dataset rawfile type"). xschem names vectors without v(): "out", not "v(out)".
proc xschem_tools::sweep::waves {sw plan dir nodes type} {
    set out {}
    foreach p $plan {
        lassign $p corner runs raw
        set i 0
        foreach r $runs {
            set l [label $sw $corner $r]
            foreach n $nodes {
                set name [expr {[llength $nodes] > 1 ? "$n $l" : $l}]
                set vec [graph_vec $n]
                if {$type eq "ac"} { set vec "$vec db20()" }
                lappend out "$name; $vec % $i [file join $dir $raw] $type"
            }
            incr i
        }
    }
    return [join $out \n]
}

# The measure table as CSV: corner, the in-loop axes, then every measure seen (empty where one failed).
proc xschem_tools::sweep::csv {sw results} {
    set axes [lmap a [dict get $sw axes] {if {[dict get $a type] eq "corner"} continue; key $a}]
    set names {}
    foreach r $results { dict for {k v} [shown [dict get $r measures]] { if {$k ni $names} { lappend names $k } } }
    set lines [list [join [list corner {*}$axes {*}$names] ,]]
    foreach r $results {
        set row [list [dict get $r corner]]
        foreach k $axes { lappend row [dict get $r values $k] }
        foreach k $names { lappend row [expr {[dict exists $r measures $k] ? [dict get $r measures $k] : ""}] }
        lappend lines [join $row ,]
    }
    return "[join $lines \n]\n"
}

# The graph's axes: x from the analysis (log10 of the frequencies for ac, as xschem's logx graphs take them), y
# from the xt_hi/xt_lo measures of every run, with 5% margin. A dict of graph attributes; empty values are left out.
proc xschem_tools::sweep::axes {sim results} {
    set type [plot_type $sim]
    set a [lsearch -inline -index 1 [lmap x [dict get $sim analyses] {list $x [dict get $x type]}] $type]
    set a [lindex $a 0]
    set out [dict create]
    switch -- $type {
        tran {
            set x1 [expr {[dict exists $a start] ? [num [dict get $a start]] : 0}]
            dict set out x1 [fmt $x1]
            dict set out x2 [fmt [num [dict get $a stop]]]
        }
        ac {
            dict set out logx 1
            dict set out x1 [fmt [expr {log10([num [dict get $a start]])}]]
            dict set out x2 [fmt [expr {log10([num [dict get $a stop]])}]]
        }
        dc {
            set s [num [dict get $a start]]; set e [num [dict get $a stop]]
            dict set out x1 [fmt [expr {min($s, $e)}]]
            dict set out x2 [fmt [expr {max($s, $e)}]]
        }
    }
    set lo {}; set hi {}
    foreach r $results {
        dict for {k v} [dict get $r measures] {
            if {[string match xt_hi* $k]} { set hi [expr {$hi eq {} ? $v : max($hi, $v)}] }
            if {[string match xt_lo* $k]} { set lo [expr {$lo eq {} ? $v : min($lo, $v)}] }
        }
    }
    if {$lo ne {} && $hi ne {}} {
        set m [expr {$hi > $lo ? ($hi - $lo) * 0.05 : (abs($hi) > 0 ? abs($hi) * 0.05 : 1)}]
        dict set out y1 [fmt [expr {$lo - $m}]]
        dict set out y2 [fmt [expr {$hi + $m}]]
    }
    return $out
}

# A run's measures without the add-on's own (xt_*)
proc xschem_tools::sweep::shown {measures} {
    dict filter $measures script {k v} {expr {![string match xt_* $k]}}
}
