# Prints 1 when tcl/simcfg.tcl's PDK table is contract/sim-config.md's Models table, else what differs.
#   tclsh tests/tcl/pdk_table.tcl <repo>
set here [lindex $argv 0]
source $here/tcl/simcfg.tcl
set f [open $here/contract/sim-config.md]; set md [read $f]; close $f
set bad {}
dict for {pdk p} $xschem_tools::simcfg::PDKS {
    set row {}
    foreach line [split $md \n] { if {[string match "| $pdk |*" $line]} { set row $line } }
    if {$row eq {}} { lappend bad "$pdk: no row"; continue }
    set cells [lmap c [split [string trim $row |] |] {string trim $c " `"}]
    set lines [lindex $cells 1]
    if {[string first ".lib \$PDK_ROOT/$pdk/[dict get $p lib] <section>" $lines] < 0} { lappend bad "$pdk: lib" }
    foreach inc [dict get $p includes] {
        if {[string first ".include \$PDK_ROOT/$pdk/$inc" $lines] < 0} { lappend bad "$pdk: include $inc" }
    }
    set i 2
    foreach c {tt ss ff sf fs} {
        set want [dict get [dict get $p sections] $c]
        if {[lindex $cells $i] ne $want} { lappend bad "$pdk $c: contract [lindex $cells $i], simcfg $want" }
        incr i
    }
}
puts [expr {$bad eq {} ? 1 : $bad}]
