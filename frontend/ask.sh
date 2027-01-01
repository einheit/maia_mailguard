#!/bin/sh
# frontend/ask.sh: one question, for a script that prints its own text and
# asks as it goes (upgrade/ask.sh): as a box, where the installer has menus.
#
#   sh frontend/ask.sh menus
#       whether it has: status 0 or 1, and nothing is shown
#   sh frontend/ask.sh yesno TITLE FILE QUESTION yes|no [YES NO]
#       the text in FILE and the QUESTION under it, with that button chosen as
#       it comes; YES and NO name the buttons. Status 0 for yes, 1 for no,
#       2 when it was left (Esc)
#   sh frontend/ask.sh menu TITLE FILE QUESTION DEFAULT TAG LABEL [TAG LABEL ...]
#       one of several: prints its tag. Status 1 when it was left
#   sh frontend/ask.sh parts TITLE FILE TAG LABEL on|off [TAG LABEL on|off ...]
#       a list to tick: prints the tags that are ticked, one a line. Status 1
#       when it was left
#
# FILE has its lines broken for a terminal of 80 columns: here they are put
# together again, and broken for the box's width, a list's lines set in.
#
# Run from the top of the source tree.
. ./frontend/ui.sh

# fit FILE: its paragraphs and "- " lines, for the box; other lines that are
# set in stay as they are
fit() {
    awk -v wide="$(($(box_cols) - 6))" '
        function out(   first, rest, cut, lead) {
            if (!open) return
            lead = head; rest = text
            while (length(lead rest) > wide) {
                cut = wide - length(lead)
                while (cut > 0 && substr(rest, cut + 1, 1) != " ") cut--
                if (cut <= 0) break
                print lead substr(rest, 1, cut)
                rest = substr(rest, cut + 1); sub(/^ +/, "", rest)
                lead = pad
            }
            print lead rest
            open = 0
        }
        function start(h, p, t) { out(); head = h; pad = p; text = t; open = 1 }
        { sub(/[ \t]+$/, "") }
        /^$/ { out(); print ""; next }
        match($0, /^ *- /) {
            h = substr($0, 1, RLENGTH); p = h; gsub(/./, " ", p)
            start(h, p, substr($0, RLENGTH + 1)); next
        }
        {
            match($0, /^ */); set = RLENGTH
            if (open && set == length(pad)) { text = text " " substr($0, set + 1); next }
            if (set == 0) { start("", "", $0); next }
            out(); print
        }
        END { out() }' "$1"
}

what=$1
[ "$#" = 0 ] || shift
case "$what" in
menus)
    [ "$mode" = menus ]
    exit $?
    ;;
yesno)
    ui_screen_on
    yes_label=${5:-} no_label=${6:-}
    ui_yesno "$1" "$(fit "$2")

$3" "$4"
    status=$?
    ui_screen_off
    case "$status" in 0 | 1) exit "$status" ;; esac
    exit 2
    ;;
menu)
    title=$1 text=$(fit "$2") question=$3 default=$4
    shift 4
    ui_screen_on
    chosen=$(ui_menu "$title" "$text

$question" "$default" "$@") || exit 1
    ui_screen_off
    printf '%s\n' "$chosen"
    ;;
parts)
    title=$1 text=$(fit "$2")
    shift 2
    ui_screen_on
    chosen=$(ui_checklist "$title" "$text" "$@") || exit 1
    ui_screen_off
    printf '%s\n' "$chosen"
    ;;
*)
    echo "ask.sh: $what is not something it asks" >&2
    exit 2
    ;;
esac
