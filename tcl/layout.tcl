# xschem-tools: xschem -> KLayout cross-probing (contract/messages.md, section 2). klayout-tools listens on
# 127.0.0.1:$KT_LAYOUT_PORT (else 2023) for newline-delimited JSON; this side connects, sends one request, reads
# one reply, closes. Nothing here blocks xschem's event loop: the socket is asynchronous, with the contract's
# timeouts (connect 1 s, reply 2 s).
#
#   xschem_tools::layout::show_selection   Show the selected instances in the layout (select_instances)
#   xschem_tools::layout::push             Save if needed and run Update from schematic in KLayout (push_to_layout)
#   xschem_tools::layout::ping             Check that KLayout is listening
#
# The message and path procs (message, paths_of, request) are plain Tcl and run in tclsh.

package require json
package require json::write

namespace eval xschem_tools::layout {
    variable seq 0
    variable CONNECT_MS 1000
    variable REPLY_MS 2000
    # symbol types that are not instances in the layout: never sent
    variable NOT_DEVICES {label ipin opin iopin probe noconn netlist_commands title launcher logo
                          architecture use package port_attributes show_label}
    variable BAD_SEGMENT {[/\s,#:.]}
    variable MAX_LINE 65536
}

proc xschem_tools::layout::port {} {
    if {[info exists ::env(KT_LAYOUT_PORT)] && [string is integer -strict $::env(KT_LAYOUT_PORT)]} {
        return $::env(KT_LAYOUT_PORT)
    }
    return 2023
}

proc xschem_tools::layout::version {} {
    variable VERSION
    if {![info exists VERSION]} {
        set VERSION 0.1.0
        set f [file join [file dirname [file dirname [file normalize [info script]]]] contract VERSION]
        if {[file readable $f]} { set h [open $f]; set VERSION [string trim [read $h]]; close $h }
    }
    return $VERSION
}
# info script is only right while this file is being sourced
xschem_tools::layout::version

# -- messages -------------------------------------------------------------------------------------------------
# One request line. type: ping | select_instances | push_to_layout; fields as the contract names them.
proc xschem_tools::layout::message {type args} {
    variable seq
    set S {json::write string}
    json::write indented 0
    set o [list version [{*}$S [version]] type [{*}$S $type] id [{*}$S "xt[incr seq]"]]
    foreach {k v} $args {
        switch -- $k {
            schematic { lappend o schematic [{*}$S $v] }
            instances { lappend o instances [json::write array {*}[lmap i $v {{*}$S $i}]] }
            default { error "unknown field $k" }
        }
    }
    return [json::write object {*}$o]
}

# Instance paths for select_instances (contract section 3): the hierarchy from the top ("." or ".x2[1]."), then
# each instance's drawn name, vectors expanded one bit per entry. `insts` is {name type ...}; `expand` turns a
# name into its bits (xschem expandlabel in xschem). Returns {paths skipped}; skipped are names that can't be sent.
proc xschem_tools::layout::paths_of {sch_path insts expand} {
    variable NOT_DEVICES
    variable BAD_SEGMENT
    set prefix [string trim $sch_path .]
    set prefix [expr {$prefix eq {} ? {} : "[string map {. /} $prefix]/"}]
    set paths {}
    set skipped {}
    foreach {name type} $insts {
        if {$type in $NOT_DEVICES} { continue }
        foreach bit [{*}$expand $name] {
            if {$bit eq {} || [regexp $BAD_SEGMENT $bit]} { lappend skipped $name; break }
            if {"$prefix$bit" ni $paths} { lappend paths "$prefix$bit" }
        }
    }
    return [list $paths [lsort -unique $skipped]]
}

# -- the connection -------------------------------------------------------------------------------------------
# Send one request line; later call `done` with {status reply}: status ok (reply is the decoded dict),
# not_listening, timeout or bad_reply (reply is a message for people).
proc xschem_tools::layout::request {line done} {
    variable CONNECT_MS
    variable MAX_LINE
    if {[string length $line] + 1 > $MAX_LINE} { after 0 [list {*}$done bad_reply "the request is too large"]; return }
    if {[catch {socket -async 127.0.0.1 [port]} sock]} {
        after 0 [list {*}$done not_listening $sock]
        return
    }
    fconfigure $sock -blocking 0 -buffering line -encoding utf-8 -translation {auto lf}
    set timer [after $CONNECT_MS [namespace code [list finish $sock $done not_listening "no answer"]]]
    fileevent $sock writable [namespace code [list connected $sock $line $done $timer]]
}

proc xschem_tools::layout::connected {sock line done timer} {
    variable REPLY_MS
    after cancel $timer
    fileevent $sock writable {}
    set err [fconfigure $sock -error]
    if {$err ne {}} { finish $sock $done not_listening $err; return }
    if {[catch {puts $sock $line; flush $sock} err]} { finish $sock $done not_listening $err; return }
    set timer [after $REPLY_MS [namespace code [list finish $sock $done timeout "no reply in [expr {$REPLY_MS / 1000}] s"]]]
    fileevent $sock readable [namespace code [list readable $sock $done $timer]]
}

proc xschem_tools::layout::readable {sock done timer} {
    if {[catch {gets $sock reply} n]} { after cancel $timer; finish $sock $done bad_reply $n; return }
    if {$n < 0} {
        if {[eof $sock]} { after cancel $timer; finish $sock $done bad_reply "KLayout closed the connection" }
        return
    }
    after cancel $timer
    if {[catch {json::json2dict $reply} d] || ![dict exists $d type]} {
        finish $sock $done bad_reply "not a message: [string range $reply 0 80]"
        return
    }
    finish $sock $done ok $d
}

proc xschem_tools::layout::finish {sock done status reply} {
    catch {fileevent $sock writable {}}
    catch {fileevent $sock readable {}}
    catch {close $sock}
    {*}$done $status $reply
}

# What a reply means for people: {ok text}. `what` names the request ("Show in layout", ...).
proc xschem_tools::layout::describe {what status reply} {
    switch -- $status {
        not_listening {
            return [list 0 "KLayout is not listening on port [port]: open the layout in KLayout with klayout-tools."]
        }
        timeout { return [list 0 "$what: KLayout did not answer ($reply)."] }
        bad_reply { return [list 0 "$what: $reply"] }
    }
    set type [dict get $reply type]
    if {$type eq "error"} {
        set code [expr {[dict exists $reply code] ? [dict get $reply code] : "failed"}]
        set msg [expr {[dict exists $reply message] ? [dict get $reply message] : ""}]
        set known {
            not_linked "no open layout is linked to this schematic"
            ambiguous "several open layouts are linked to this schematic: make the one you want active in KLayout"
            busy "KLayout is still updating the layout from the last push"
        }
        set text [expr {[dict exists $known $code] ? [dict get $known $code] : "$code: $msg"}]
        return [list 0 "$what: $text."]
    }
    if {$type eq "pong"} {
        set app [expr {[dict exists $reply app] ? [dict get $reply app] : "?"}]
        set v [expr {[dict exists $reply app_version] ? " [dict get $reply app_version]" : ""}]
        return [list 1 "KLayout is listening on port [port] ($app$v)."]
    }
    if {$type ne "ack"} { return [list 0 "$what: unexpected reply '$type'."] }
    set where {}
    if {[dict exists $reply layout cell]} {
        set file [dict get $reply layout file]
        set where " in [dict get $reply layout cell][expr {$file in {{} null} ? {} : " ([file tail $file])"}]"
    }
    if {![dict exists $reply found]} { return [list 1 "$what: KLayout is updating the layout$where; its report is shown there."] }
    set found [dict get $reply found]
    set missing [dict get $reply missing]
    set text "$what: [llength $found] shown$where"
    if {[llength $missing]} {
        set more [expr {[llength $missing] > 6 ? ", ..." : ""}]
        append text "; not in the layout: [join [lrange $missing 0 5] {, }]$more"
    }
    return [list [expr {[llength $missing] == 0}] "$text."]
}

# -- in xschem ------------------------------------------------------------------------------------------------
# A message in an xschem-tools label at the end of xschem's status bar (xschem's own text there changes with
# every mouse move), cleared after 15 s. Never printed: output during a Tcl server command would end up in its
# answer (contract/messages.md, section 1).
proc xschem_tools::layout::say {ok text} {
    variable last [list $ok $text]
    variable clear
    if {![info exists ::has_x]} { return }
    set top [winfo toplevel [xschem get current_win_path]]
    set bar [expr {$top eq "." ? "" : $top}].statusbar
    if {![winfo exists $bar]} { return }
    if {![winfo exists $bar.xt]} {
        label $bar.xt -anchor e
        pack $bar.xt -side right -padx 6
    }
    $bar.xt configure -text $text -foreground [expr {$ok ? "dark green" : "firebrick"}]
    if {[info exists clear]} { after cancel $clear }
    set clear [after 15000 [list catch [list $bar.xt configure -text {}]]]
}

proc xschem_tools::layout::reply {what status reply} {
    say {*}[describe $what $status $reply]
}

proc xschem_tools::layout::selection_paths {} {
    set insts {}
    foreach i [xschem selected_set] {
        lappend insts $i [xschem getprop instance $i cell::type]
    }
    return [paths_of [xschem get sch_path] $insts xschem_tools::layout::expand]
}

proc xschem_tools::layout::expand {name} {
    split [lindex [xschem expandlabel $name] 0] ,
}

proc xschem_tools::layout::top_schematic {} {
    xschem get schname 0
}

proc xschem_tools::layout::show_selection {} {
    lassign [selection_paths] paths skipped
    if {[llength $skipped]} {
        say 0 "Show in layout: can't send [join $skipped {, }] (a name with / , # : . or a space): rename it."
        if {![llength $paths]} { return }
    }
    request [message select_instances schematic [top_schematic] instances $paths] \
        [namespace code [list reply "Show in layout"]]
}

proc xschem_tools::layout::push {} {
    if {[xschem get sch_path] ne "."} {
        say 0 "Push to layout sends the top schematic: go back up to it first."
        return
    }
    if {[xschem_tools::simcfg::has_instance SIMCMD]} {
        say 0 "This is a testbench (it has a SIMCMD block): testbenches are not linked to a layout."
        return
    }
    set sch [top_schematic]
    if {![file exists $sch]} { say 0 "Save the schematic first: KLayout imports the file."; return }
    set saved {}
    if {[xschem get modified]} {
        xschem save
        if {[xschem get modified]} { say 0 "Push to layout: saving [file tail $sch] failed."; return }
        set saved "Saved [file tail $sch]; "
    }
    request [message push_to_layout schematic $sch] [namespace code [list pushed $saved]]
}

proc xschem_tools::layout::pushed {saved status reply} {
    lassign [describe "Push to layout" $status $reply] ok text
    say $ok "$saved$text"
}

proc xschem_tools::layout::ping {} {
    request [message ping] [namespace code [list reply "Check KLayout"]]
}
