# xschem-tools: LTspice-style hotkeys. Set before the hook in an xschemrc:
#
#   set xschem_tools_keys free      ;# default: only keys xschem leaves unused (F2-F9, Shift-F9, Ctrl-R, Ctrl-Y,
#                                   ;#   Ctrl-Shift-D, Ctrl-Shift-L, Ctrl-Shift-G)
#   set xschem_tools_keys ltspice   ;# also R C L D G A, Ctrl-E, Ctrl-Z, which replace xschem's own keys
#   set xschem_tools_keys none      ;# no keys
#
# Keys that stand for an xschem action go into xschem's replace_key table (rc-time: set_replace_keys, called from
# xschemrc.snippet). Keys that run add-on code are bound on a bind tag, XschemTools, put in front of each
# drawing window's own tags (bind_windows, from tcl/xschem_tools.tcl). A key the user has already put in
# replace_key is left alone in both.

namespace eval xschem_tools::keys {
    # key (Tk event, as replace_key writes it) -> xschem key it acts as
    variable REMAP {
        free {
            F2 Insert          F3 Key-w          F4 Alt-l          F5 Delete
            F6 Key-c           F7 Key-m          F8 Control-m      F9 Key-u
            Shift-F9 Shift-U   Control-r Shift-R Control-y Shift-U
        }
        ltspice {
            Control-e Shift-F  Control-z Key-u
        }
    }
    # key -> Tcl command (run with the drawing window current)
    variable COMMANDS {
        free {
            Control-Shift-D {xschem_tools::simdlg::open}
            Control-Shift-L {xschem_tools::layout::show_selection}
            Control-Shift-G {xschem_tools::gmid::show}
        }
        ltspice {
            Key-r {xschem_tools::keys::place devices/res.sym}
            Key-c {xschem_tools::keys::place devices/capa.sym}
            Key-l {xschem_tools::keys::place devices/ind.sym}
            Key-d {xschem_tools::keys::place devices/diode.sym}
            Key-g {xschem_tools::keys::place devices/gnd.sym}
            Key-a {xschem_tools::simdlg::open}
        }
    }
    # what each key does, for the help list
    variable HELP {
        F2 "Place a symbol (xschem's Insert)"  F3 "Draw a wire"  F4 "Place a net label"  F5 Delete
        F6 "Copy (duplicate)"  F7 Move  F8 "Move, stretching wires (drag)"  F9 Undo  Shift-F9 Redo
        Control-r Rotate  Control-y Redo  Control-Shift-D "Simulation command dialog"
        Control-Shift-L "Show the selection in the layout (KLayout)"
        Control-Shift-G "gm/ID of the selected transistor (after an op run)"
        Key-r "Place a resistor"  Key-c "Place a capacitor"  Key-l "Place an inductor"  Key-d "Place a diode"
        Key-g "Place ground"  Key-a "Simulation command dialog"  Control-e "Mirror"  Control-z Undo
    }
    # the replace_key entries this file made
    variable mine {}
}

proc xschem_tools::keys::mode {} {
    set m [expr {[info exists ::xschem_tools_keys] ? $::xschem_tools_keys : "free"}]
    if {$m ni {free ltspice none}} {
        puts stderr "xschem-tools: xschem_tools_keys is '$m'; use free, ltspice or none. Using free."
        set m free
    }
    return $m
}

# The keymaps in force: free, or free and ltspice
proc xschem_tools::keys::maps {} {
    switch -- [mode] { none { return {} } free { return free } ltspice { return {free ltspice} } }
}

proc xschem_tools::keys::user_has {key} {
    variable mine
    return [expr {[info exists ::replace_key($key)] && $key ni $mine}]
}

# rc-time: add the remaps to replace_key (xschem binds it on every drawing window it makes)
proc xschem_tools::keys::set_replace_keys {} {
    variable REMAP
    variable mine
    foreach map [maps] {
        dict for {key as} [dict get $REMAP $map] {
            if {[user_has $key]} { continue }
            set ::replace_key($key) $as
            lappend mine $key
        }
    }
}

# The keys in force with what they do: {key help ...}
proc xschem_tools::keys::list_keys {} {
    variable REMAP
    variable COMMANDS
    variable HELP
    set out {}
    foreach map [maps] {
        foreach key [concat [dict keys [dict get $REMAP $map]] [dict keys [dict get $COMMANDS $map]]] {
            if {[user_has $key]} { continue }
            lappend out $key [dict get $HELP $key]
        }
    }
    return $out
}

# -- GUI ------------------------------------------------------------------------------------------------------
proc xschem_tools::keys::place {sym} {
    xschem place_symbol $sym
}

proc xschem_tools::keys::tag_window {w} {
    if {[winfo exists $w] && "XschemTools" ni [bindtags $w]} {
        bindtags $w [linsert [bindtags $w] 0 XschemTools]
    }
}

# Bind the command keys on the XschemTools tag and put it on the drawing windows: the main one now, later ones
# as xschem sets them up (an execution trace on its set_bindings; the procedure itself is not changed). Tabs share
# the main window's .drw; with tabs off, each window has its own <top>.drw.
proc xschem_tools::keys::bind_windows {} {
    variable COMMANDS
    foreach map [maps] {
        dict for {key cmd} [dict get $COMMANDS $map] {
            if {[user_has $key]} { continue }
            bind XschemTools <$key> "$cmd; break"
            # Tk lets <Key-r> also catch Ctrl-r and Alt-r: hand those on to xschem
            if {[string match Key-* $key]} {
                foreach mod {Control Alt Mod1 Control-Alt} { bind XschemTools <$mod-$key> continue }
            }
        }
    }
    foreach w [list .drw {*}[lmap t [winfo children .] {expr {[winfo exists $t.drw] ? "$t.drw" : [continue]}}]] {
        tag_window $w
    }
    if {[info commands set_bindings] ne {} &&
        [lsearch -exact [trace info execution set_bindings] {leave xschem_tools::keys::on_set_bindings}] < 0} {
        trace add execution set_bindings leave xschem_tools::keys::on_set_bindings
    }
}

proc xschem_tools::keys::on_set_bindings {cmd code result op} {
    set w [lindex $cmd 1]
    tag_window $w
    # a new top-level window (tabs off) has its own menus
    if {[info commands ::xschem_tools::add_menus] ne {} && [winfo exists $w]} {
        ::xschem_tools::add_menus [winfo toplevel $w]
    }
}
