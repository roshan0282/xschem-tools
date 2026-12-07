# Prints 1 when tcl/simcfg.tcl's PDK table is contract/sim-config.md's Models table, row for row in the order the
# lines are written, else what differs.
#   tclsh tests/tcl/pdk_table.tcl <repo> [<contract folder>]
set here [lindex $argv 0]
set contract [expr {[llength $argv] > 1 ? [lindex $argv 1] : "$here/contract"}]
source $here/tcl/simcfg.tcl
set f [open $contract/sim-config.md]; set md [read $f]; close $f
set none {{} {} {} {} {}}
set bad {}
dict for {pdk p} $xschem_tools::simcfg::PDKS {
    set want {}
    foreach o [dict get $p osdi] { lappend want [list "pre_osdi \$PDK_ROOT/$pdk/$o" $none] }
    foreach i [dict get $p include] { lappend want [list ".include \$PDK_ROOT/$pdk/$i" $none] }
    foreach lib [dict get $p lib] {
        lassign $lib file sections
        lappend want [list ".lib \$PDK_ROOT/$pdk/$file <section>" [lmap c $xschem_tools::simcfg::CORNERS {dict get $sections $c}]]
    }
    set have {}
    foreach line [split $md \n] {
        if {![string match "| $pdk |*" $line]} { continue }
        # drop only the outer | of the row: empty corner cells stay cells
        set cells [lmap c [split [string range [string trim $line] 1 end-1] |] {string trim $c " `"}]
        lappend have [list [lindex $cells 1] [lrange $cells 2 end]]
    }
    if {$have ne $want} { lappend bad "$pdk: contract [llength $have] rows, simcfg [llength $want]; first difference:"
        foreach h $have w $want { if {$h ne $w} { lappend bad "contract {$h} simcfg {$w}"; break } } }
}
puts [expr {$bad eq {} ? 1 : [join $bad \n]}]
