# upgrade/ask.sh: how the upgrade asks (upgrade/maia-upgrade.sh reads this).
#
# Each question follows what was found: that goes to the file $tmp/finding,
# and the question after it. Where the installer has menus (frontend/ui.sh),
# both come as a box, and what was found and the answer are then printed too,
# so that the terminal and install.log have them; else the text is printed,
# and the answer read. Unattended, nothing here is called.
#
# up_menus: 1 where the questions are boxes
up_menus=0
up_menus_find() {
    [ "$UNATTENDED" != 1 ] && sh ./frontend/ask.sh menus && up_menus=1
    return 0
}

# up_left: Esc or Cancel at a question that comes before anything is changed
up_left() {
    echo
    fail "${up_name:-the upgrade} was left: ${nothing:-nothing was changed}"
    exit 1
}

# up_finding: what was found, for a box: with what was printed before it, when
# that is in $tmp/finding-above, and without colours, or what maiadbtool.pl
# puts before each of its lines
up_finding() {
    _esc=$(printf '\033')
    { [ ! -s "$tmp/finding-above" ] || cat "$tmp/finding-above"; cat "$tmp/finding"; } \
        | sed -e "s/$_esc\\[[0-9;]*m//g" -e 's/^ *[0-9-]* [0-9:]* .*\[maiadbtool\] //' >"$tmp/finding-box"
    : >"$tmp/finding-above"
}

# question DEFAULT TITLE QUESTION [YES NO]: yes or no, with DEFAULT (yes or
# no) as the answer as it comes: status 0 for yes, 1 for no. TITLE is the
# box's; YES and NO name its buttons.
question() {
    if [ "$up_menus" = 1 ]; then
        up_finding
        sh ./frontend/ask.sh yesno "$2" "$tmp/finding-box" "$3" "$1" "${4:-}" "${5:-}"
        _qs=$?
        cat "$tmp/finding"
        : >"$tmp/finding"
        case "$_qs" in
        0) ask "$3"; echo "yes"; return 0 ;;
        1) ask "$3"; echo "no"; return 1 ;;
        esac
        up_left
    fi
    cat "$tmp/finding"
    : >"$tmp/finding"
    if [ "$1" = yes ]; then ask "$3 (Y/n)"; else ask "$3 (y/N)"; fi
    read -r answer || answer=
    case "$1:$answer" in
    yes:[nN]*) return 1 ;;
    yes:* | no:[yY]*) return 0 ;;
    esac
    return 1
}
