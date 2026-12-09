# xschem-tools: the simulation config <testbench>.sim.json and the SIMCMD and SIMMODELS code blocks made from it
# (contract/sim-config.md). The config file is the source of truth; the blocks are generated.
#
#   xschem_tools::simcfg::read      cfg        -> dict (validated; errors name the key)
#   xschem_tools::simcfg::simcmd    cfg        -> the SIMCMD block's value
#   xschem_tools::simcfg::simmodels cfg        -> the SIMMODELS block's value
#   xschem_tools::simcfg::status    cfg value  -> current | stale | foreign | none (a block's marker vs the file)
#   xschem_tools::simcfg::apply     cfg        -> writes both blocks into the schematic open in xschem
#
# Everything but `apply` is plain Tcl (tcllib json, sha256) and runs in tclsh.

package require json
package require sha256

namespace eval xschem_tools::simcfg {
    variable KEYS {version default cells instances layouts substrate views models analyses output control}
    variable VIEWS {schematic devices rc c cc}
    variable CORNERS {tt ss ff sf fs}
    # per PDK, in the order written (contract/sim-config.md, Models): osdi files (one .control block of pre_osdi),
    # include files, then lib: one {file {corner section ...}} per device family. Paths under $PDK_ROOT/<pdk>/.
    # tests/tcl/pdk_table.tcl checks this against the contract's table.
    variable PDKS {
        sky130A {
            osdi {}
            include {}
            lib {
                {libs.tech/ngspice/sky130.lib.spice {tt tt ss ss ff ff sf sf fs fs}}
            }
        }
        gf180mcuD {
            osdi {}
            include {libs.tech/ngspice/design.ngspice}
            lib {
                {libs.tech/ngspice/sm141064.ngspice {tt typical ss ss ff ff sf sf fs fs}}
                {libs.tech/ngspice/sm141064.ngspice {tt bjt_typical ss bjt_ss ff bjt_ff sf bjt_typical fs bjt_typical}}
                {libs.tech/ngspice/sm141064.ngspice {tt diode_typical ss diode_ss ff diode_ff sf diode_typical fs diode_typical}}
                {libs.tech/ngspice/sm141064.ngspice {tt res_typical ss res_typical ff res_typical sf res_typical fs res_typical}}
                {libs.tech/ngspice/sm141064.ngspice {tt mimcap_typical ss mimcap_typical ff mimcap_typical sf mimcap_typical fs mimcap_typical}}
                {libs.tech/ngspice/sm141064.ngspice {tt moscap_typical ss moscap_typical ff moscap_typical sf moscap_typical fs moscap_typical}}
            }
        }
        ihp-sg13g2 {
            osdi {libs.tech/ngspice/osdi/psp103.osdi
                  libs.tech/ngspice/osdi/psp103_nqs.osdi
                  libs.tech/ngspice/osdi/r3_cmc.osdi
                  libs.tech/ngspice/osdi/mosvar.osdi
                  libs.tech/ngspice/osdi/cap_cmomi.osdi
                  libs.tech/ngspice/osdi/cap_cmomf.osdi}
            include {}
            lib {
                {libs.tech/ngspice/models/cornerMOSlv.lib {tt mos_tt ss mos_ss ff mos_ff sf mos_sf fs mos_fs}}
                {libs.tech/ngspice/models/cornerMOShv.lib {tt mos_tt ss mos_ss ff mos_ff sf mos_sf fs mos_fs}}
                {libs.tech/ngspice/models/cornerHBT.lib {tt hbt_typ ss hbt_typ ff hbt_typ sf hbt_typ fs hbt_typ}}
                {libs.tech/ngspice/models/cornerRES.lib {tt res_typ ss res_typ ff res_typ sf res_typ fs res_typ}}
                {libs.tech/ngspice/models/cornerCAP.lib {tt cap_typ ss cap_typ ff cap_typ sf cap_typ fs cap_typ}}
                {libs.tech/ngspice/models/cornerDIO.lib {tt dio_tt ss dio_ss ff dio_ff sf dio_tt fs dio_tt}}
                {libs.tech/ngspice/models/cornerMOSCAP.lib {tt moscap_tt ss moscap_tt ff moscap_tt sf moscap_tt fs moscap_tt}}
            }
        }
    }
    variable FIELDS {
        op    {required {} optional {}}
        tran  {required {step stop} optional {start max_step uic}}
        ac    {required {sweep points start stop} optional {}}
        dc    {required {source start stop step} optional {sweep2}}
        noise {required {output input sweep points start stop} optional {points_per_summary}}
    }
    # code_shown.sym text: about 20 units per line (measured on a render)
    variable LINE_HEIGHT 20
    variable NUMBER {^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?([Mm][Ee][Gg]|[TtGgKkMmUuNnPpFfAa])?$}
}

proc xschem_tools::simcfg::fail {cfg msg} {
    error "[file tail $cfg]: $msg"
}

# -- reading and checking -------------------------------------------------------------------------------------
proc xschem_tools::simcfg::read {cfg} {
    variable KEYS; variable VIEWS; variable CORNERS; variable PDKS
    if {![file readable $cfg]} { fail $cfg "cannot read the file" }
    set f [open $cfg r]; fconfigure $f -encoding utf-8; set text [::read $f]; close $f
    if {[catch {json::json2dict $text} d]} { fail $cfg "not JSON: $d" }
    foreach k [dict keys $d] {
        if {$k ni $KEYS} { fail $cfg "unknown key '$k'" }
    }
    foreach k {version models analyses} {
        if {![dict exists $d $k]} { fail $cfg "missing '$k'" }
    }
    if {![regexp {^0\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$} [dict get $d version]]} {
        fail $cfg "version '[dict get $d version]' is not 0.MINOR.PATCH"
    }
    set views [list]
    if {[dict exists $d default]} { lappend views default [dict get $d default] }
    foreach k {cells instances} {
        if {[dict exists $d $k]} { dict for {n v} [dict get $d $k] { lappend views "$k.$n" $v } }
    }
    foreach {where v} $views {
        if {$v ni $VIEWS} { fail $cfg "$where: unknown view '$v' (have: $VIEWS)" }
    }
    set m [dict get $d models]
    foreach k [dict keys $m] {
        if {$k ni {pdk corner temperature includes}} { fail $cfg "models: unknown key '$k'" }
    }
    foreach k {pdk corner} {
        if {![dict exists $m $k]} { fail $cfg "models: missing '$k'" }
    }
    if {![dict exists $PDKS [dict get $m pdk]]} { fail $cfg "models: unknown pdk '[dict get $m pdk]' (have: [dict keys $PDKS])" }
    if {[dict get $m corner] ni $CORNERS} { fail $cfg "models: unknown corner '[dict get $m corner]' (have: $CORNERS)" }
    if {[dict exists $m temperature] && ![string is double -strict [dict get $m temperature]]} {
        fail $cfg "models: temperature is not a number"
    }
    set analyses [dict get $d analyses]
    if {[llength $analyses] == 0} { fail $cfg "analyses: none" }
    set i 0
    foreach a $analyses {
        check_analysis $cfg "analyses\[$i\]" $a
        incr i
    }
    if {[dict exists $d output]} {
        foreach k [dict keys [dict get $d output]] {
            if {$k ne "raw"} { fail $cfg "output: unknown key '$k'" }
        }
        if {[dict exists $d output raw] && ![regexp {^[A-Za-z0-9_.+-]+\.raw$} [dict get $d output raw]]} {
            fail $cfg "output.raw must be a bare file name ending in .raw"
        }
    }
    if {[dict exists $d control]} {
        foreach line [dict get $d control] {
            if {[regexp {[\n\r]} $line] || [regexp -nocase {^[ \t]*\.(control|endc|end)\M} $line]} {
                fail $cfg "control: '$line' is not allowed (one line each, no .control/.endc/.end)"
            }
        }
    }
    return $d
}

proc xschem_tools::simcfg::check_value {cfg where v} {
    variable NUMBER
    if {![regexp $NUMBER $v]} { fail $cfg "$where: '$v' is not a number" }
}

proc xschem_tools::simcfg::check_analysis {cfg where a} {
    variable FIELDS
    if {![dict exists $a type]} { fail $cfg "$where: missing 'type'" }
    set type [dict get $a type]
    if {![dict exists $FIELDS $type]} { fail $cfg "$where: unknown type '$type' (have: [dict keys $FIELDS])" }
    set req [dict get $FIELDS $type required]
    set opt [dict get $FIELDS $type optional]
    foreach k [dict keys $a] {
        if {$k ne "type" && $k ni $req && $k ni $opt} { fail $cfg "$where ($type): unknown field '$k'" }
    }
    foreach k $req {
        if {![dict exists $a $k]} { fail $cfg "$where ($type): missing '$k'" }
    }
    dict for {k v} $a {
        switch -- $k {
            type {}
            sweep { if {$v ni {dec oct lin}} { fail $cfg "$where: sweep '$v' is not dec, oct or lin" } }
            points - points_per_summary {
                if {![string is integer -strict $v] || $v < 1} { fail $cfg "$where: $k must be a whole number >= 1" }
            }
            uic { if {![string is boolean -strict $v]} { fail $cfg "$where: uic must be true or false" } }
            source - input {
                if {![regexp {^[VvIi][^\s.]*$} $v]} { fail $cfg "$where: $k '$v' is not a source name (V... or I...)" }
            }
            output {
                if {![regexp {^[^\s,()]+(,[^\s,()]+)?$} $v]} { fail $cfg "$where: output '$v' is not 'node' or 'node,ref'" }
            }
            sweep2 {
                foreach s {source start stop step} {
                    if {![dict exists $v $s]} { fail $cfg "$where: sweep2 missing '$s'" }
                }
                foreach s [dict keys $v] {
                    if {$s ni {source start stop step}} { fail $cfg "$where: sweep2 unknown field '$s'" }
                }
                if {![regexp {^[VvIi][^\s.]*$} [dict get $v source]]} { fail $cfg "$where: sweep2 source is not a source name" }
                foreach s {start stop step} { check_value $cfg "$where.sweep2.$s" [dict get $v $s] }
            }
            default { check_value $cfg "$where.$k" $v }
        }
    }
}

# -- the blocks -----------------------------------------------------------------------------------------------
proc xschem_tools::simcfg::marker {cfg} {
    return "* kt-sim-config [file tail $cfg] sha256=[sha2::sha256 -hex -filename $cfg]"
}

proc xschem_tools::simcfg::stem {cfg} {
    set name [file tail $cfg]
    if {[string match *.sim.json $name]} { return [string range $name 0 end-9] }
    return [file rootname $name]
}

proc xschem_tools::simcfg::analysis_line {a} {
    set type [dict get $a type]
    switch -- $type {
        op { return op }
        tran {
            set line "tran [dict get $a step] [dict get $a stop]"
            if {[dict exists $a start] || [dict exists $a max_step]} {
                append line " " [expr {[dict exists $a start] ? [dict get $a start] : 0}]
                if {[dict exists $a max_step]} { append line " " [dict get $a max_step] }
            }
            if {[dict exists $a uic] && [string is true [dict get $a uic]]} { append line " uic" }
            return $line
        }
        ac { return "ac [dict get $a sweep] [dict get $a points] [dict get $a start] [dict get $a stop]" }
        dc {
            set line "dc [dict get $a source] [dict get $a start] [dict get $a stop] [dict get $a step]"
            if {[dict exists $a sweep2]} {
                set s [dict get $a sweep2]
                append line " [dict get $s source] [dict get $s start] [dict get $s stop] [dict get $s step]"
            }
            return $line
        }
        noise {
            set line "noise v([dict get $a output]) [dict get $a input] [dict get $a sweep] [dict get $a points]"
            append line " [dict get $a start] [dict get $a stop]"
            if {[dict exists $a points_per_summary]} { append line " " [dict get $a points_per_summary] }
            return $line
        }
    }
}

proc xschem_tools::simcfg::simcmd {cfg} {
    set d [read $cfg]
    set raw [expr {[dict exists $d output raw] ? [dict get $d output raw] : "[stem $cfg].raw"}]
    set out [list [marker $cfg] .control "save all"]
    set first 1
    foreach a [dict get $d analyses] {
        lappend out [analysis_line $a] "write $raw"
        # every analysis lands in the same raw file, each as its own plot
        if {$first} { lappend out "set appendwrite"; set first 0 }
    }
    if {[dict exists $d control]} { lappend out {*}[dict get $d control] }
    lappend out .endc
    return "[join $out \n]\n"
}

# `corner` (optional) replaces the config's corner: the sweep (tcl/sweep.tcl) writes one deck per corner.
proc xschem_tools::simcfg::simmodels {cfg {corner {}}} {
    variable PDKS
    set d [read $cfg]
    set m [dict get $d models]
    set pdk [dict get $m pdk]
    set p [dict get $PDKS $pdk]
    set root "\$::env(PDK_ROOT)/$pdk"
    set out [list [marker $cfg]]
    if {$corner eq {}} { set corner [dict get $m corner] }
    if {[llength [dict get $p osdi]]} {
        # compiled models (ihp-sg13g2): loaded before ngspice reads the netlist
        lappend out .control
        foreach o [dict get $p osdi] { lappend out "pre_osdi $root/$o" }
        lappend out .endc
    }
    foreach inc [dict get $p include] { lappend out ".include $root/$inc" }
    foreach lib [dict get $p lib] {
        lassign $lib file sections
        lappend out ".lib $root/$file [dict get $sections $corner]"
    }
    if {[dict exists $m includes]} {
        foreach inc [dict get $m includes] {
            set path [file normalize [file join [file dirname [file normalize $cfg]] $inc]]
            if {[regexp {\s} $path]} { set path "'$path'" }
            lappend out ".include $path"
        }
    }
    set temp [expr {[dict exists $m temperature] ? [dict get $m temperature] : 27}]
    lappend out ".temp $temp"
    return "tcleval([join $out \n]\n)"
}

# A block value's marker against the config file now: current (same file, same hash), stale (same file, the file
# changed since or is gone), foreign (names another file), none (no marker: hand-written).
proc xschem_tools::simcfg::status {cfg value} {
    if {![regexp {\* kt-sim-config ([^\r\n]+) sha256=([0-9a-f]{64})} $value -> name hash]} { return none }
    if {$name ne [file tail $cfg]} { return foreign }
    if {![file readable $cfg] || $hash ne [sha2::sha256 -hex -filename $cfg]} { return stale }
    return current
}

# -- into the open schematic (needs xschem) -------------------------------------------------------------------
# The config next to the open schematic: <dir>/<stem>.sim.json
proc xschem_tools::simcfg::config_of_schematic {{sch {}}} {
    if {$sch eq {}} { set sch [xschem get schname] }
    return [file join [file dirname $sch] "[file rootname [file tail $sch]].sim.json"]
}

proc xschem_tools::simcfg::has_instance {name} {
    for {set i 0} {$i < [xschem get instances]} {incr i} {
        if {[xschem getprop instance $i name] eq $name} { return 1 }
    }
    return 0
}

# Write both blocks from `cfg` into the open schematic: set the value of existing SIMMODELS/SIMCMD instances, or
# place code_shown.sym instances above the drawing, stacked (their first lines are long), SIMCMD nearest the
# drawing. One undoable change per block. Returns what it did.
proc xschem_tools::simcfg::apply {{cfg {}}} {
    variable LINE_HEIGHT
    if {$cfg eq {}} { set cfg [config_of_schematic] }
    set texts [list SIMCMD [simcmd $cfg] SIMMODELS [simmodels $cfg]]
    lassign [xschem get bbox] x1 y1 x2 y2
    if {![string is double -strict $x1]} { lassign {0 0 0 0} x1 y1 x2 y2 }
    set x [expr {round($x1 / 10.0) * 10}]
    set y [expr {round($y1 / 10.0) * 10}]
    set did [list]
    foreach {name text} $texts {
        if {![has_instance $name]} {
            # code_shown's text hangs below its origin: room for its lines (+ the title), then a gap
            set y [expr {$y - 60 - ([llength [split $text \n]] + 1) * $LINE_HEIGHT}]
            xschem instance code_shown.sym $x $y 0 0 "name=$name only_toplevel=true"
            lappend did "placed $name"
        } else {
            lappend did "updated $name"
        }
        xschem setprop instance $name value $text
    }
    return [lreverse $did]
}

# -- writing a config -----------------------------------------------------------------------------------------
# The JSON text of a config dict (as `read` returns it). Types follow contract/sim-config.schema.json: values
# that are plain numbers are written as numbers, SPICE values with a suffix ('10p') as strings.
proc xschem_tools::simcfg::to_json {d} {
    package require json::write
    json::write indented 1
    json::write aligned 0
    set S {json::write string}
    set obj [list]
    foreach k {version default cells instances layouts substrate views models analyses output control} {
        if {![dict exists $d $k]} { continue }
        set v [dict get $d $k]
        switch -- $k {
            version - default { lappend obj $k [{*}$S $v] }
            cells - instances - layouts - substrate { lappend obj $k [json_strings $v] }
            views {
                set o [list]
                dict for {cell m} $v { lappend o $cell [json_strings $m] }
                lappend obj $k [json::write object {*}$o]
            }
            models {
                set o [list pdk [{*}$S [dict get $v pdk]] corner [{*}$S [dict get $v corner]]]
                if {[dict exists $v temperature]} { lappend o temperature [json_value [dict get $v temperature]] }
                if {[dict exists $v includes]} {
                    lappend o includes [json::write array {*}[lmap i [dict get $v includes] {{*}$S $i}]]
                }
                lappend obj $k [json::write object {*}$o]
            }
            analyses { lappend obj $k [json::write array {*}[lmap a $v {json_analysis $a}]] }
            output { lappend obj $k [json_strings $v] }
            control { lappend obj $k [json::write array {*}[lmap l $v {{*}$S $l}]] }
        }
    }
    return "[json::write object {*}$obj]\n"
}

proc xschem_tools::simcfg::json_strings {d} {
    set o [list]
    dict for {k v} $d { lappend o $k [json::write string $v] }
    return [json::write object {*}$o]
}

proc xschem_tools::simcfg::json_value {v} {
    if {[string is double -strict $v] && [regexp {^[+-]?[0-9.]} $v]} { return $v }
    return [json::write string $v]
}

proc xschem_tools::simcfg::json_analysis {a} {
    set o [list]
    dict for {k v} $a {
        switch -- $k {
            type - sweep - source - input - output { lappend o $k [json::write string $v] }
            points - points_per_summary { lappend o $k [expr {int($v)}] }
            uic { lappend o $k [expr {[string is true $v] ? "true" : "false"}] }
            sweep2 {
                set s [list source [json::write string [dict get $v source]]]
                foreach f {start stop step} { lappend s $f [json_value [dict get $v $f]] }
                lappend o $k [json::write object {*}$s]
            }
            default { lappend o $k [json_value $v] }
        }
    }
    return [json::write object {*}$o]
}

# Check `d` (through the same `read` as any config) and write it to `cfg`. Nothing is written if it is invalid;
# the error names the key.
proc xschem_tools::simcfg::write {cfg d} {
    set text [to_json $d]
    set dir [file join [expr {[info exists ::env(TMPDIR)] ? $::env(TMPDIR) : "/tmp"}] xt-simcfg-[pid]-[clock clicks]]
    file mkdir $dir
    set tmp [file join $dir [file tail $cfg]]
    set f [open $tmp w]; fconfigure $f -encoding utf-8; puts -nonewline $f $text; close $f
    set rc [catch {read $tmp} err]
    file delete -force $dir
    if {$rc} { return -code error $err }
    set f [open $cfg w]; fconfigure $f -encoding utf-8; puts -nonewline $f $text; close $f
    return $cfg
}
