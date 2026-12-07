# xschem-tools: design optimization (docs/integration-map.md, L4; phase 6). Simulation > Optimize… edits
# <name>.opt.json next to the testbench: the design variables (the testbench's .params, which the circuit uses as
# W={wn} and so on), the conditions every candidate is checked at (corners, temperatures, a supply), and goals on
# the testbench's meas results. Run netlists the testbench (klayout-tools assembles it when the config binds an
# extracted view), writes one deck per corner into <netlist folder>/<name>.opt/, and runs python/xt_opt.py: a
# PyOPUS optimizer (Hooke-Jeeves, BoxComplex or PSADE) that runs every corner's deck for each candidate, with
# alterparam setting the variables, and scores the worst case over all conditions. A window shows its progress
# (Stop keeps the best point so far); at the end, the result: each variable's start and best value, each goal's
# worst case before and after. Apply writes the best values into the testbench's .param definitions, one undo step.
#
#   xschem_tools::opt::dialog     the Optimize dialog for the testbench shown
#   xschem_tools::opt::run        run its <name>.opt.json as it is
#
# The file:
#   {"version": "0.1.0",
#    "variables":  [{"name": "wn", "min": "0.42", "max": "5", "scale": "lin"|"log", "init": "1"}],   init optional
#    "conditions": [sweep axes of type corner, temperature, source (one)],                            optional
#    "goals":      [{"measure": "tpd_hl", "kind": "min"|"max"|"below"|"above"|"target", "value": "40p"}],
#    "method": "hj"|"boxcomplex"|"psade", "max_evals": 200}
#
# Plain Tcl parts (load, params, set_param, fmt_like, sweep_of, to_json) run in tclsh. No proc is named open or
# read (they would hide Tcl's own in this namespace).

package require json

namespace eval xschem_tools::opt {
    variable busy 0
    variable W .xt_opt
    variable KINDS {min max below above target}
    variable METHODS {hj boxcomplex psade}
    variable NVARS 4
    variable NGOALS 4
    # a .param's value: {expression}, 'expression' or a word (braced here, so \{ and \} don't count as braces)
    variable VALUE {(\{[^\}]*\}|'[^']*'|[^\s]+)}
}

# -- plain Tcl ------------------------------------------------------------------------------------------------
proc xschem_tools::opt::fail_file {file msg} { error "[file tail $file]: $msg" }

# An optimization file as a dict, checked; numbers stay as written (SPICE suffixes allowed)
proc xschem_tools::opt::load {file} {
    variable KINDS
    variable METHODS
    if {![file readable $file]} { fail_file $file "cannot read the file" }
    set f [::open $file]; fconfigure $f -encoding utf-8; set text [::read $f]; close $f
    if {[catch {json::json2dict $text} d]} { fail_file $file "not JSON: $d" }
    foreach k [dict keys $d] {
        if {$k ni {version variables conditions goals method max_evals}} { fail_file $file "unknown key '$k'" }
    }
    foreach k {version variables goals} { if {![dict exists $d $k]} { fail_file $file "missing '$k'" } }
    if {![regexp {^0\.[0-9]+\.[0-9]+$} [dict get $d version]]} { fail_file $file "version is not 0.MINOR.PATCH" }
    if {![llength [dict get $d variables]]} { fail_file $file "variables: none" }
    set seen {}
    set i 0
    foreach v [dict get $d variables] {
        set where "variables\[$i\]"
        foreach k {name min max} { if {![dict exists $v $k]} { fail_file $file "$where: missing '$k'" } }
        set name [dict get $v name]
        if {![regexp {^[A-Za-z_][A-Za-z0-9_]*$} $name]} { fail_file $file "$where: '$name' is not a parameter name" }
        if {[string tolower $name] in $seen} { fail_file $file "$where: '$name' twice" }
        lappend seen [string tolower $name]
        foreach k {min max init} {
            if {[dict exists $v $k] && [catch {xschem_tools::sweep::num [dict get $v $k]}]} {
                fail_file $file "$where: $k '[dict get $v $k]' is not a number"
            }
        }
        set lo [xschem_tools::sweep::num [dict get $v min]]
        set hi [xschem_tools::sweep::num [dict get $v max]]
        if {$lo >= $hi} { fail_file $file "$where ($name): min must be below max" }
        set scale [expr {[dict exists $v scale] ? [dict get $v scale] : "lin"}]
        if {$scale ni {lin log}} { fail_file $file "$where ($name): scale is lin or log" }
        if {$scale eq "log" && $lo <= 0} { fail_file $file "$where ($name): a log scale needs min > 0" }
        if {[dict exists $v init]} {
            set x [xschem_tools::sweep::num [dict get $v init]]
            if {$x < $lo || $x > $hi} { fail_file $file "$where ($name): init is outside min..max" }
        }
        incr i
    }
    if {[dict exists $d conditions]} {
        set nsrc 0
        foreach a [dict get $d conditions] {
            if {![dict exists $a type] || [dict get $a type] ni {corner temperature source}} {
                fail_file $file "conditions: corner, temperature and source rows only"
            }
            if {[dict get $a type] eq "source" && [incr nsrc] > 1} { fail_file $file "conditions: one source" }
        }
        # the same checks as a sweep file's rows
        set tmp [file join [expr {[info exists ::env(TMPDIR)] ? $::env(TMPDIR) : "/tmp"}] xt-opt-[pid].sweep.json]
        set f [::open $tmp w]
        puts -nonewline $f [xschem_tools::sweeprun::to_json [dict create version 0.1.0 axes [dict get $d conditions]]]
        close $f
        set rc [catch {xschem_tools::sweep::read $tmp} err]
        file delete $tmp
        if {$rc && ![string match "*axes: none" $err]} { fail_file $file "conditions: [regsub {^[^:]*: } $err {}]" }
    }
    if {![llength [dict get $d goals]]} { fail_file $file "goals: none" }
    set i 0
    foreach g [dict get $d goals] {
        set where "goals\[$i\]"
        foreach k {measure kind} { if {![dict exists $g $k]} { fail_file $file "$where: missing '$k'" } }
        if {![regexp {^[A-Za-z_][A-Za-z0-9_.]*$} [dict get $g measure]]} {
            fail_file $file "$where: '[dict get $g measure]' is not a measurement name"
        }
        if {[dict get $g kind] ni $KINDS} { fail_file $file "$where: kind is one of $KINDS" }
        if {[dict get $g kind] in {below above target}} {
            if {![dict exists $g value] || [catch {xschem_tools::sweep::num [dict get $g value]}]} {
                fail_file $file "$where: [dict get $g kind] needs a number 'value'"
            }
        }
        incr i
    }
    set m [expr {[dict exists $d method] ? [dict get $d method] : "hj"}]
    if {$m ni $METHODS} { fail_file $file "method is one of $METHODS" }
    if {[dict exists $d max_evals]} {
        set n [dict get $d max_evals]
        if {![string is integer -strict $n] || $n < 1 || $n > 10000} { fail_file $file "max_evals: 1 to 10000" }
    }
    return $d
}

# The sweep dict whose plan and decks the optimization uses (its conditions; none: the config's)
proc xschem_tools::opt::sweep_of {d} {
    dict create axes [expr {[dict exists $d conditions] ? [dict get $d conditions] : {}}]
}

# The .params a text defines: {name value ...} from its ".param a=1 b={2*a}" lines; with `pairs`, the whole text
# is pairs (param.sym's value, "w=10u l=1u")
proc xschem_tools::opt::params {text {pairs 0}} {
    variable VALUE
    set out {}
    foreach line [split $text \n] {
        if {$pairs} {
            set body $line
        } elseif {![regexp -nocase {^\s*\.param\s+(.*)$} $line -> body]} {
            continue
        }
        foreach {- name value} [regexp -all -inline "(\[A-Za-z_\]\[A-Za-z0-9_\]*)\\s*=\\s*$VALUE" $body] {
            dict set out $name $value
        }
    }
    return $out
}

# `text` with the .param `name` set to `value` (its first definition); error if the text doesn't define it
proc xschem_tools::opt::set_param {text name value {pairs 0}} {
    variable VALUE
    set lines [split $text \n]
    set i 0
    foreach line $lines {
        if {$pairs || [regexp -nocase {^\s*\.param\s} $line]} {
            set re "(^|\\s)(${name})(\\s*=\\s*)$VALUE"
            if {[regexp -nocase -indices $re $line -> - - - v]} {
                lset lines $i [string replace $line [lindex $v 0] [lindex $v 1] $value]
                return [join $lines \n]
            }
        }
        incr i
    }
    error "no .param $name"
}

# `x` written like `old`: with old's SPICE suffix (1u, 2.5k), else as a plain number
proc xschem_tools::opt::fmt_like {x old} {
    set scale {t 1e12 g 1e9 meg 1e6 k 1e3 m 1e-3 u 1e-6 n 1e-9 p 1e-12 f 1e-15}
    if {[regexp -nocase {^[+-]?[0-9.]+(?:e[+-]?[0-9]+)?(meg|[tgkmunpf])[a-z]*$} [string trim $old] -> suf]} {
        set s [string tolower $suf]
        return "[format %.4g [expr {$x / [dict get $scale $s]}]]$suf"
    }
    return [format %.4g $x]
}

# The optimization file as JSON (from the dialog's dict)
proc xschem_tools::opt::to_json {d} {
    package require json::write
    json::write indented 1
    json::write aligned 0
    set S {json::write string}
    set vars [lmap v [dict get $d variables] {
        set o {}
        dict for {k x} $v { lappend o $k [{*}$S $x] }
        json::write object {*}$o
    }]
    set goals [lmap g [dict get $d goals] {
        set o {}
        dict for {k x} $g { lappend o $k [{*}$S $x] }
        json::write object {*}$o
    }]
    set obj [list version [{*}$S [dict get $d version]] variables [json::write array {*}$vars]]
    if {[dict exists $d conditions] && [llength [dict get $d conditions]]} {
        lappend obj conditions [json::write array {*}[lmap a [dict get $d conditions] {xschem_tools::sweeprun::axis_json $a}]]
    }
    lappend obj goals [json::write array {*}$goals]
    foreach k {method max_evals} {
        if {[dict exists $d $k]} {
            lappend obj $k [expr {$k eq "max_evals" ? [dict get $d $k] : [{*}$S [dict get $d $k]]}]
        }
    }
    return "[json::write object {*}$obj]\n"
}

# -- in xschem ------------------------------------------------------------------------------------------------
proc xschem_tools::opt::say {ok text} { xschem_tools::layout::say $ok $text }
proc xschem_tools::opt::fail {text} {
    say 0 $text
    tk_messageBox -icon error -title "Optimize" -parent [xschem get topwindow] -message $text
}

proc xschem_tools::opt::helper {} {
    file join [file dirname [file dirname [file normalize [info script]]]] python xt_opt.py
}
set ::xschem_tools::opt::HELPER [xschem_tools::opt::helper]

proc xschem_tools::opt::files {} {
    lassign [xschem_tools::sweeprun::files] sch sim
    set opt "[file rootname $sim].opt.json"
    regsub {\.sim\.opt\.json$} $opt {.opt.json} opt
    return [list $sch $sim $opt]
}

# The testbench's .param definitions: {name {instance value pairs}}: where each is defined, its value there,
# and whether the instance is a param.sym (its value is "name=value" pairs) rather than a code block
proc xschem_tools::opt::schematic_params {} {
    set out {}
    for {set i 0} {$i < [xschem get instances]} {incr i} {
        set name [xschem getprop instance $i name]
        set text [xschem getprop instance $i value]
        if {$text eq {}} { continue }
        set pairs [string match "*param.sym" [xschem getprop instance $i cell::name]]
        if {!$pairs && ![regexp -nocase -line {^\s*\.param\s} $text]} { continue }
        dict for {k v} [params $text $pairs] {
            if {![dict exists $out $k]} { dict set out $k [list $name $v $pairs] }
        }
    }
    return $out
}

# Run the testbench's <name>.opt.json
proc xschem_tools::opt::run {} {
    variable busy
    if {$busy} { say 0 "Optimize: one is running."; return }
    if {[xschem get sch_path] ne "."} { say 0 "Optimize runs the top schematic: go back up to it first."; return }
    lassign [files] sch simcfg optcfg
    if {![file exists $simcfg]} { fail "No [file tail $simcfg]: set up the analyses with Simulation command… first."; return }
    if {![file exists $optcfg]} { fail "No [file tail $optcfg]: set it up in Simulation > Optimize…"; return }
    if {[catch {xschem_tools::simcfg::read $simcfg} sim]} { fail $sim; return }
    if {[catch {load $optcfg} d]} { fail $d; return }
    if {![dict exists $sim control] || ![llength [dict get $sim control]]} {
        fail "[file tail $simcfg] has no control lines: the goals need meas results (Simulation command…, Measurements)."
        return
    }
    if {![xschem_tools::simrun::blocks_current $simcfg "Optimize"]} { return }
    if {[catch {xschem_tools::simrun::netlist $sch} net]} { fail $net; return }
    set busy 1
    xschem_tools::simrun::deck_text $net $simcfg $sim "Optimize" \
        [namespace code [list got_text $d $sim $simcfg $optcfg $net [schematic_params]]]
}

proc xschem_tools::opt::got_text {d sim simcfg optcfg net defs ok text notes} {
    variable busy 0
    variable state
    if {!$ok} { fail $text; return }
    set stem [xschem_tools::simcfg::stem $simcfg]
    set sw [sweep_of $d]
    if {[catch {xschem_tools::sweep::decks_of $sw $text $simcfg $stem "xt-opt [file tail $optcfg]" opt} decks]} {
        fail $decks
        return
    }
    set dir [file join [file dirname $net] $stem.opt]
    file delete -force $dir
    file mkdir $dir
    set jdecks {}
    foreach {corner deck raw} $decks p [xschem_tools::sweep::plan $sw $sim] {
        set path [file join $dir $stem.$corner.spice]
        set f [::open $path w]; puts -nonewline $f $deck; close $f
        lappend jdecks [dict create corner $corner path $path \
            runs [lmap r [lindex $p 1] {xschem_tools::sweep::label $sw $corner $r}]]
    }
    # each variable's start: the file's init, else its value in the schematic, else the middle of its range
    set vars {}
    set missing {}
    foreach v [dict get $d variables] {
        set name [dict get $v name]
        set lo [xschem_tools::sweep::num [dict get $v min]]
        set hi [xschem_tools::sweep::num [dict get $v max]]
        set scale [expr {[dict exists $v scale] ? [dict get $v scale] : "lin"}]
        set def [lsearch -inline -nocase -exact [dict keys $defs] $name]
        if {[dict exists $v init]} {
            set x [xschem_tools::sweep::num [dict get $v init]]
        } elseif {$def ne {} && ![catch {xschem_tools::sweep::num [lindex [dict get $defs $def] 1]} x0]
                  && $x0 >= $lo && $x0 <= $hi} {
            set x $x0
        } else {
            set x [expr {$scale eq "log" ? sqrt($lo * $hi) : ($lo + $hi) / 2.0}]
        }
        if {$def eq {}} { lappend missing $name }
        lappend vars [dict create name $name lo $lo hi $hi init $x scale $scale]
    }
    set goals [lmap g [dict get $d goals] {
        set o [dict create measure [dict get $g measure] kind [dict get $g kind]]
        if {[dict exists $g value]} { dict set o value [xschem_tools::sweep::num [dict get $g value]] }
        set o
    }]
    set result [file join $dir result.json]
    set job [dict create decks $jdecks variables $vars goals $goals \
        method [expr {[dict exists $d method] ? [dict get $d method] : "hj"}] \
        max_evals [expr {[dict exists $d max_evals] ? [dict get $d max_evals] : 200}] \
        jobs [xschem_tools::sweeprun::jobs] out $result]
    set jf [file join $dir job.json]
    set f [::open $jf w]; puts -nonewline $f [job_json $job]; close $f
    set state [dict create dir $dir result $result job $job defs $defs missing $missing \
        where [list [xschem get current_name] [xschem get sch_path]] notes $notes last {} pipe {}]
    if {[catch {
        set save [pwd]; cd $dir
        set pipe [::open |[list python3 -P -s $::xschem_tools::opt::HELPER $jf 2>@1] r]
        cd $save
    } err]} {
        catch {cd $save}
        fail "Optimize: can't start python3: $err"
        return
    }
    set busy 1
    dict set state pipe $pipe
    fconfigure $pipe -blocking 0 -buffering line
    fileevent $pipe readable [namespace code [list line $pipe]]
    progress_window
    set runs [expr {[llength [lindex [xschem_tools::sweep::plan $sw $sim] 0 1]] * [llength $jdecks]}]
    set note [expr {[llength $missing] ? " ([join $missing {, }] not defined by a .param in the schematic)" : ""}]
    say 1 "Optimize: [dict get $job method], up to [dict get $job max_evals] candidates, $runs runs each…$note"
}

proc xschem_tools::opt::job_json {job} {
    package require json::write
    json::write indented 0
    set S {json::write string}
    set decks [lmap d [dict get $job decks] {
        json::write object corner [{*}$S [dict get $d corner]] path [{*}$S [dict get $d path]] \
            runs [json::write array {*}[lmap r [dict get $d runs] {{*}$S $r}]]
    }]
    set vars [lmap v [dict get $job variables] {
        json::write object name [{*}$S [dict get $v name]] lo [dict get $v lo] hi [dict get $v hi] \
            init [dict get $v init] scale [{*}$S [dict get $v scale]]
    }]
    set goals [lmap g [dict get $job goals] {
        set o [list measure [{*}$S [dict get $g measure]] kind [{*}$S [dict get $g kind]]]
        if {[dict exists $g value]} { lappend o value [dict get $g value] }
        json::write object {*}$o
    }]
    json::write object decks [json::write array {*}$decks] variables [json::write array {*}$vars] \
        goals [json::write array {*}$goals] method [{*}$S [dict get $job method]] \
        max_evals [dict get $job max_evals] jobs [dict get $job jobs] out [{*}$S [dict get $job out]]
}

# A line from the helper: progress, or its last word
proc xschem_tools::opt::line {pipe} {
    variable state
    if {[gets $pipe l] >= 0} {
        if {![catch {json::json2dict $l} m] && [dict exists $m eval]} {
            dict set state last $m
            progress_update $m
        }
        return
    }
    if {![eof $pipe]} { return }
    fconfigure $pipe -blocking 1
    catch {close $pipe}
    finished
}

proc xschem_tools::opt::progress_window {} {
    set w .xt_opt_progress
    destroy $w
    toplevel $w
    wm title $w "Optimizing…"
    catch {wm transient $w [xschem get topwindow]}
    ttk::frame $w.f -padding 10
    pack $w.f -fill both -expand 1
    ttk::label $w.f.n -text "Starting…" -width 60
    ttk::progressbar $w.f.bar -length 380 -mode determinate
    ttk::label $w.f.best -text "" -justify left -font TkFixedFont
    ttk::button $w.f.stop -text Stop -command [namespace code stop]
    grid $w.f.n -sticky w
    grid $w.f.bar -sticky we -pady 6
    grid $w.f.best -sticky w
    grid $w.f.stop -sticky e -pady {8 0}
}

proc xschem_tools::opt::progress_update {m} {
    set w .xt_opt_progress
    if {![winfo exists $w]} { return }
    $w.f.n configure -text "Candidate [dict get $m eval] of at most [dict get $m max]: cost [format %.4g [dict get $m cost]]"
    $w.f.bar configure -maximum [dict get $m max] -value [dict get $m eval]
    set lines [list "best cost [format %.4g [dict get $m best]]"]
    dict for {k v} [dict get $m bestx] { lappend lines [format "%-12s %.4g" $k $v] }
    $w.f.best configure -text [join $lines \n]
}

# Stop: the helper's result file keeps the best point so far
proc xschem_tools::opt::stop {} {
    variable state
    if {[info exists state] && [dict get $state pipe] ne {}} {
        catch {exec kill {*}[pid [dict get $state pipe]]}
    }
}

proc xschem_tools::opt::finished {} {
    variable busy 0
    variable state
    variable last
    destroy .xt_opt_progress
    if {[catch {set f [::open [dict get $state result]]; set text [::read $f]; close $f; json::json2dict $text} r]} {
        fail "Optimize: no result (the helper stopped before its first candidate)."
        return
    }
    if {[dict get $r status] eq "failed" && (![dict exists $r best] || [dict get $r best] in {{} null})} {
        fail "Optimize failed: [dict get $r error]"
        return
    }
    if {[dict get $r status] eq "running"} { dict set r status stopped }
    set last [dict merge $state [dict create result_doc $r]]
    result_window
    set text "Optimize [dict get $r status] after [dict get $r evals] candidates: "
    append text [join [lmap {k v} [dict get $r best x] {format "%s %.4g" $k $v}] ", "]
    set missed [lmap {k ok} [dict get $r best met] {if {$ok ne "false" && $ok ne "0"} continue; set k}]
    if {[llength $missed]} { append text "; not met: [join $missed {, }]" }
    say [expr {![llength $missed]}] $text
}

proc xschem_tools::opt::result_window {} {
    variable last
    set r [dict get $last result_doc]
    set w .xt_opt_result
    destroy $w
    toplevel $w
    wm title $w "Optimization result"
    ttk::frame $w.f -padding 10
    pack $w.f -fill both -expand 1
    set row 0
    ttk::label $w.f.h -text "[dict get $r method]: [dict get $r status] after [dict get $r evals] candidates,\
        [dict get $r seconds] s" -font TkHeadingFont
    grid $w.f.h -row $row -column 0 -columnspan 4 -sticky w; incr row
    foreach {c t} {0 Variable 1 Start 2 Best 3 {}} { ttk::label $w.f.vh$c -text $t -font TkHeadingFont; grid $w.f.vh$c -row $row -column $c -sticky w -padx {0 14} }
    incr row
    set i 0
    dict for {k v} [dict get $r best x] {
        set s [expr {[dict exists $r initial x $k] ? [format %.4g [dict get $r initial x $k]] : ""}]
        set where [expr {[dict exists $last defs $k] ? "in [lindex [dict get $last defs $k] 0]" : "no .param in the schematic"}]
        foreach {c t} [list 0 $k 1 $s 2 [format %.4g $v] 3 $where] {
            ttk::label $w.f.v$i$c -text $t; grid $w.f.v$i$c -row $row -column $c -sticky w -padx {0 14}
        }
        incr row; incr i
    }
    foreach {c t} {0 Goal 1 Start 2 Best 3 {}} { ttk::label $w.f.gh$c -text $t -font TkHeadingFont; grid $w.f.gh$c -row $row -column $c -sticky w -padx {0 14} -pady {8 0} }
    incr row
    set i 0
    dict for {k v} [dict get $r best worst] {
        set s [expr {[dict exists $r initial worst $k] && [dict get $r initial worst $k] ne "null" ? [format %.4g [dict get $r initial worst $k]] : "-"}]
        set b [expr {$v ne "null" ? [format %.4g $v] : "-"}]
        set ok [dict get $r best met $k]
        set mark [expr {$ok eq "null" ? "worst case" : ($ok eq "true" || $ok eq 1 ? "met" : "NOT met")}]
        foreach {c t} [list 0 $k 1 $s 2 $b 3 $mark] {
            ttk::label $w.f.g$i$c -text $t; grid $w.f.g$i$c -row $row -column $c -sticky w -padx {0 14}
        }
        if {$mark eq "NOT met"} { $w.f.g${i}3 configure -foreground firebrick }
        incr row; incr i
    }
    ttk::label $w.f.note -text "Worst case over [llength [dict get $r best runs]] runs (every condition).\
        Apply writes the best values into the .param lines; Ctrl+Z undoes it." -foreground gray30 -wraplength 520
    grid $w.f.note -row $row -column 0 -columnspan 4 -sticky w -pady {8 0}; incr row
    ttk::frame $w.f.b
    ttk::button $w.f.b.apply -text Apply -command [namespace code apply_best]
    ttk::button $w.f.b.close -text Close -command [list destroy $w]
    pack $w.f.b.close $w.f.b.apply -side right -padx {4 0}
    grid $w.f.b -row $row -column 0 -columnspan 4 -sticky e -pady {10 0}
    if {![llength [lmap k [dict keys [dict get $r best x]] {if {[dict exists $last defs $k]} {set k} else continue}]]} {
        $w.f.b.apply state disabled
    }
    bind $w <Escape> [list destroy $w]
}

# Write the best values into the .param definitions (one undo step)
proc xschem_tools::opt::apply_best {} {
    variable last
    if {[list [xschem get current_name] [xschem get sch_path]] ne [dict get $last where]} {
        fail "Go back to the testbench first: Apply writes its .param lines."
        return
    }
    set r [dict get $last result_doc]
    set texts {}
    set done {}
    dict for {k v} [dict get $r best x] {
        if {![dict exists $last defs $k]} { continue }
        lassign [dict get $last defs $k] inst old pairs
        if {![dict exists $texts $inst]} { dict set texts $inst [list [xschem getprop instance $inst value] $pairs] }
        lassign [dict get $texts $inst] text pairs
        set new [fmt_like $v $old]
        if {[catch {set_param $text $k $new $pairs} text]} { continue }
        dict set texts $inst [list $text $pairs]
        lappend done "$k=$new"
    }
    if {![llength $done]} { say 0 "Optimize: nothing to write."; return }
    xschem push_undo
    dict for {inst tp} $texts { xschem setprop -fast instance $inst value [lindex $tp 0] }
    xschem set_modify 1
    xschem redraw
    say 1 "Optimize: wrote [join $done {, }]. Simulate to check; Ctrl+Z undoes it."
    destroy .xt_opt_result
}

# -- the dialog -----------------------------------------------------------------------------------------------
proc xschem_tools::opt::dialog {} {
    variable W
    variable v
    variable NVARS
    variable NGOALS
    variable KINDS
    variable METHODS
    if {[xschem get sch_path] ne "."} { say 0 "Optimize works on the top schematic: go back up to it first."; return }
    lassign [files] sch simcfg optcfg
    array unset v
    for {set i 0} {$i < $NVARS} {incr i} { foreach k {name min max scale init} { set v(v$i,$k) [expr {$k eq "scale" ? "lin" : ""}] } }
    for {set i 0} {$i < $NGOALS} {incr i} { foreach k {measure kind value} { set v(g$i,$k) {} } }
    foreach k {corners temps supply supplies} { set v($k) {} }
    set v(method) hj
    set v(max_evals) 200
    set defs [schematic_params]
    if {[file exists $optcfg] && ![catch {load $optcfg} d]} {
        set i 0
        foreach x [dict get $d variables] {
            foreach k {name min max scale init} { if {[dict exists $x $k]} { set v(v$i,$k) [dict get $x $k] } }
            incr i
        }
        set i 0
        foreach g [dict get $d goals] {
            foreach k {measure kind value} { if {[dict exists $g $k]} { set v(g$i,$k) [dict get $g $k] } }
            incr i
        }
        if {[dict exists $d conditions]} {
            foreach a [dict get $d conditions] {
                set vals [join [xschem_tools::sweep::values $a] " "]
                switch -- [dict get $a type] {
                    corner      { set v(corners) $vals }
                    temperature { set v(temps) $vals }
                    source      { set v(supply) [dict get $a name]; set v(supplies) $vals }
                }
            }
        }
        foreach k {method max_evals} { if {[dict exists $d $k]} { set v($k) [dict get $d $k] } }
    } else {
        # a first look: the testbench's .params as variables, from a quarter to four times their value
        set i 0
        dict for {k def} $defs {
            if {$i >= $NVARS} break
            if {[catch {xschem_tools::sweep::num [lindex $def 1]} x] || $x <= 0} { continue }
            set v(v$i,name) $k
            set v(v$i,min) [fmt_like [expr {$x / 4}] [lindex $def 1]]
            set v(v$i,max) [fmt_like [expr {$x * 4}] [lindex $def 1]]
            set v(v$i,scale) log
            incr i
        }
    }
    destroy $W
    toplevel $W
    wm title $W "Optimize: [file tail $sch]"
    catch {wm transient $W [xschem get topwindow]}
    set f $W.f
    ttk::frame $f -padding 10
    pack $f -fill both -expand 1
    set r 0
    ttk::label $f.vh -text "Variables (.params of the testbench; the circuit uses them as W={wn} and so on)" -font TkHeadingFont
    grid $f.vh -row $r -column 0 -columnspan 6 -sticky w; incr r
    foreach {c t} {0 Name 1 Min 2 Max 3 Scale 4 Start 5 {Now in the schematic}} {
        ttk::label $f.vc$c -text $t -foreground gray30; grid $f.vc$c -row $r -column $c -sticky w
    }
    incr r
    for {set i 0} {$i < $NVARS} {incr i} {
        ttk::entry $f.vn$i -width 10 -textvariable [namespace current]::v(v$i,name)
        ttk::entry $f.vl$i -width 8 -textvariable [namespace current]::v(v$i,min)
        ttk::entry $f.vh$i -width 8 -textvariable [namespace current]::v(v$i,max)
        ttk::combobox $f.vs$i -width 4 -state readonly -values {lin log} -textvariable [namespace current]::v(v$i,scale)
        ttk::entry $f.vi$i -width 8 -textvariable [namespace current]::v(v$i,init)
        ttk::label $f.vnow$i -foreground gray30
        grid $f.vn$i $f.vl$i $f.vh$i $f.vs$i $f.vi$i $f.vnow$i -row $r -sticky w -padx {0 4} -pady 1
        incr r
    }
    ttk::label $f.ch -text "Conditions (each candidate runs at all; empty: the config's)" -font TkHeadingFont
    grid $f.ch -row $r -column 0 -columnspan 6 -sticky w -pady {8 0}; incr r
    foreach {k t} {corners "Corners (tt ss ff sf fs)" temps "Temperatures (°C)"} {
        ttk::label $f.l$k -text $t
        ttk::entry $f.e$k -textvariable [namespace current]::v($k)
        grid $f.l$k -row $r -column 0 -columnspan 2 -sticky w
        grid $f.e$k -row $r -column 2 -columnspan 4 -sticky we -pady 1
        incr r
    }
    ttk::label $f.lsup -text "Supply source and values (V)"
    ttk::entry $f.esup -width 8 -textvariable [namespace current]::v(supply)
    ttk::entry $f.esups -textvariable [namespace current]::v(supplies)
    grid $f.lsup -row $r -column 0 -columnspan 2 -sticky w
    grid $f.esup -row $r -column 2 -sticky w
    grid $f.esups -row $r -column 3 -columnspan 3 -sticky we -pady 1
    incr r
    ttk::label $f.gh -text "Goals (the testbench's meas results, worst case over the conditions)" -font TkHeadingFont
    grid $f.gh -row $r -column 0 -columnspan 6 -sticky w -pady {8 0}; incr r
    for {set i 0} {$i < $NGOALS} {incr i} {
        ttk::entry $f.gm$i -width 14 -textvariable [namespace current]::v(g$i,measure)
        ttk::combobox $f.gk$i -width 7 -state readonly -values [list {} {*}$KINDS] -textvariable [namespace current]::v(g$i,kind)
        ttk::entry $f.gv$i -width 10 -textvariable [namespace current]::v(g$i,value)
        grid $f.gm$i -row $r -column 0 -columnspan 2 -sticky w -pady 1
        grid $f.gk$i -row $r -column 2 -sticky w
        grid $f.gv$i -row $r -column 3 -columnspan 2 -sticky w
        incr r
    }
    ttk::label $f.mh -text "Method"
    ttk::combobox $f.mm -width 10 -state readonly -values $METHODS -textvariable [namespace current]::v(method)
    ttk::label $f.mxl -text "Most candidates"
    ttk::entry $f.mx -width 6 -textvariable [namespace current]::v(max_evals)
    grid $f.mh -row $r -column 0 -sticky w -pady {8 0}
    grid $f.mm -row $r -column 1 -columnspan 2 -sticky w -pady {8 0}
    grid $f.mxl -row $r -column 3 -sticky e -pady {8 0}
    grid $f.mx -row $r -column 4 -sticky w -pady {8 0}
    incr r
    ttk::label $f.hint -foreground gray30 -wraplength 560 -justify left -text "min / max: the objective.\
        below / above: a limit (40p, 1.2meg). target: as close as possible to the value.\
        hj: Hooke-Jeeves (local, few variables); boxcomplex: local, robust; psade: global, many candidates."
    grid $f.hint -row $r -column 0 -columnspan 6 -sticky w -pady {6 0}; incr r
    ttk::frame $f.b
    ttk::button $f.b.run -text Run -default active -command [namespace code {ok 1}]
    ttk::button $f.b.save -text Save -command [namespace code {ok 0}]
    ttk::button $f.b.cancel -text Cancel -command [list destroy $W]
    pack $f.b.cancel $f.b.save $f.b.run -side right -padx {4 0}
    grid $f.b -row $r -column 0 -columnspan 6 -sticky e -pady {10 0}
    grid columnconfigure $f 5 -weight 1
    variable defs_now $defs
    refresh
    # the "Now in the schematic" column follows the names however they change (typed, pasted, set by a script)
    set tr [list [namespace current]::refresh]
    trace remove variable [namespace current]::v write $tr
    trace add variable [namespace current]::v write $tr
    bind $W <Escape> [list destroy $W]
}

# Each variable row's value in the schematic, or that it has none
proc xschem_tools::opt::refresh {args} {
    variable W
    variable v
    variable NVARS
    variable defs_now
    for {set i 0} {$i < $NVARS} {incr i} {
        if {![winfo exists $W.f.vnow$i]} { return }
        set n [string trim $v(v$i,name)]
        set k [lsearch -inline -nocase -exact [dict keys $defs_now] $n]
        set t [expr {$n eq {} ? "" : ($k ne {} ? "[lindex [dict get $defs_now $k] 1] ([lindex [dict get $defs_now $k] 0])" : "no .param")}]
        $W.f.vnow$i configure -text $t -foreground [expr {$n ne {} && $k eq {} ? "firebrick" : "gray30"}]
    }
}

# The dialog as an optimization dict
proc xschem_tools::opt::current {} {
    variable v
    variable NVARS
    variable NGOALS
    set vars {}
    for {set i 0} {$i < $NVARS} {incr i} {
        if {[string trim $v(v$i,name)] eq {}} { continue }
        set x [dict create name [string trim $v(v$i,name)] min [string trim $v(v$i,min)] max [string trim $v(v$i,max)] \
            scale $v(v$i,scale)]
        if {[string trim $v(v$i,init)] ne {}} { dict set x init [string trim $v(v$i,init)] }
        lappend vars $x
    }
    set goals {}
    for {set i 0} {$i < $NGOALS} {incr i} {
        if {[string trim $v(g$i,measure)] eq {} || $v(g$i,kind) eq {}} { continue }
        set g [dict create measure [string trim $v(g$i,measure)] kind $v(g$i,kind)]
        if {$v(g$i,kind) in {below above target}} { dict set g value [string trim $v(g$i,value)] }
        lappend goals $g
    }
    set conds {}
    set words [regexp -all -inline {[^\s,]+} $v(corners)]
    if {[llength $words]} { lappend conds [dict create type corner values $words] }
    set words [regexp -all -inline {[^\s,]+} $v(temps)]
    if {[llength $words]} { lappend conds [dict create type temperature values $words] }
    set words [regexp -all -inline {[^\s,]+} $v(supplies)]
    if {[string trim $v(supply)] ne {} && [llength $words]} {
        lappend conds [dict create type source name [string trim $v(supply)] values $words]
    }
    set d [dict create version 0.1.0 variables $vars goals $goals method $v(method) max_evals [string trim $v(max_evals)]]
    if {[llength $conds]} { dict set d conditions $conds }
    return $d
}

proc xschem_tools::opt::ok {runit} {
    variable W
    lassign [files] sch simcfg optcfg
    set d [current]
    set text [to_json $d]
    set tmp [file join [expr {[info exists ::env(TMPDIR)] ? $::env(TMPDIR) : "/tmp"}] xt-opt-check-[pid].opt.json]
    set f [::open $tmp w]; fconfigure $f -encoding utf-8; puts -nonewline $f $text; close $f
    set rc [catch {load $tmp} err]
    file delete $tmp
    if {$rc} {
        tk_messageBox -parent $W -icon error -title "Optimize" -message [regsub {^[^:]*: } $err {}]
        return
    }
    set f [::open $optcfg w]; fconfigure $f -encoding utf-8; puts -nonewline $f $text; close $f
    destroy $W
    if {$runit} { run }
}
