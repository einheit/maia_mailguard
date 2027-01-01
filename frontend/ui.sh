# frontend/ui.sh: how the installers' front end asks, read by
# frontend/questions.sh (a new install's questions) and frontend/found.sh
# (what to do with a Maia Mailguard that is here already), from the top of
# the source tree.
#
# It asks with menus where the system has a program for them: bsddialog
# (FreeBSD's base system), whiptail or dialog; else as plain text. On
# NetBSD the first choice is the Perl module Curses::UI, which
# frontend/cui.pl draws the same boxes with ("cui" here): NetBSD's dialog
# draws its boxes with pieces missing.
# MAIA_INSTALL_PLAIN=1 asks as plain text anyway; so does a terminal that is
# not one (answers on standard input). MAIA_INSTALL_MENUS=whiptail (or
# dialog, bsddialog, cui) picks among the programs that are here. The boxes
# are drawn on the terminal itself, and plain questions go to standard
# error, so that what a script prints is its answer alone.
#
# A password is shown as stars while it is typed, with menus and as plain
# text.
#
# Where a terminal could show menus and no program for them is here,
# menus_missing is 1, and menus_package says which package brings one:
# frontend/menus.sh, which an installer runs first, says so and offers to
# install it.

case "$(uname -s)" in
FreeBSD) OS=freebsd ;;
OpenBSD) OS=openbsd ;;
NetBSD) OS=netbsd ;;
*) OS=linux ;;
esac
# the messages, tmpl, tmpl_check and the mail setup's functions
. "./$OS/scripts/installer-lib.sh"

say() { printf '%s\n' "$*" >&2; }

# --------------------------------------------------------------------------
# Asking: with menus on the terminal ($menu_prog), or as plain text
# --------------------------------------------------------------------------
mode=plain
menu_prog=
menu_perl=
backtitle="Maia Mailguard: the installer"
no_names= default_no= text_as_is= stars=

# menus_package: no program for menus here: the package that brings one
# on this system, as menus_pkg; how its install is written for someone to
# read, as menus_how; and menus_install, which installs it. No menus_pkg
# where this cannot say (FreeBSD has bsddialog in its base system; a Linux
# it does not know).
menus_missing=0
menus_pkg=
menus_how=
menus_package() {
    case "$OS" in
    freebsd) ;;
    openbsd)
        menus_pkg=dialog; menus_how="pkg_add dialog"
        menus_install() { . ./openbsd/scripts/packages-lib.sh && pkg_add_all dialog; }
        ;;
    netbsd)
        menus_pkg=p5-Curses-UI; menus_how="pkgin install p5-Curses-UI"
        menus_install() { . ./netbsd/scripts/packages-lib.sh && pkgin_all p5-Curses-UI; }
        ;;
    *)
        _like=
        [ -r /etc/os-release ] && _like=$(. /etc/os-release 2>/dev/null; printf '%s %s' "${ID:-}" "${ID_LIKE:-}")
        case " $_like " in
        *" debian "* | *" ubuntu "*)
            menus_pkg=whiptail; menus_how="apt install whiptail"
            menus_install() { DEBIAN_FRONTEND=noninteractive apt-get install -y whiptail; }
            ;;
        *" arch "*)
            menus_pkg=libnewt; menus_how="pacman -S libnewt"
            menus_install() { pacman -S --noconfirm --needed libnewt; }
            ;;
        *" fedora "* | *" rhel "* | *" centos "*)
            menus_pkg=newt; menus_how="dnf install newt"
            menus_install() { if command -v dnf >/dev/null 2>&1; then dnf install -y newt; else yum install -y newt; fi; }
            ;;
        esac
        ;;
    esac
}
# cui_perl: the Perl that has Curses::UI, which frontend/cui.pl needs
# (pkgsrc's is in /usr/pkg/bin, where root's PATH may not look)
cui_perl() {
    for _perl in perl /usr/pkg/bin/perl; do
        if "$_perl" -MCurses::UI -e 1 >/dev/null 2>&1; then
            echo "$_perl"
            return 0
        fi
    done
    return 1
}
# menus_program: the first program for menus that is here. cui, which is
# frontend/cui.pl with Curses::UI, comes first on NetBSD, and elsewhere
# when it is asked for.
menus_program() {
    _first=
    [ "$OS" = netbsd ] && _first=cui
    for _p in "$@" $_first bsddialog whiptail dialog; do
        case "$OS:$_p" in
        # (bsddialog is FreeBSD's own; a Linux that has one has another's)
        linux:bsddialog) continue ;;
        *:cui) cui_perl >/dev/null || continue ;;
        *) command -v "$_p" >/dev/null 2>&1 || continue ;;
        esac
        echo "$_p"
        return 0
    done
    return 1
}
if [ "${MAIA_INSTALL_PLAIN:-0}" = 1 ] || [ ! -t 0 ] || [ "${TERM:-dumb}" = dumb ] \
    || ! (: >/dev/tty) 2>/dev/null; then
    mode=plain
else
    # (MAIA_INSTALL_MENUS names the one to use, of those that are here; none
    # is as if there were none, for the tests)
    if [ "${MAIA_INSTALL_MENUS:-}" != none ]; then
        # shellcheck disable=SC2086
        menu_prog=$(menus_program ${MAIA_INSTALL_MENUS:-}) || menu_prog=
    fi
    case "$menu_prog" in
    # (stars: the option that shows a password as stars; whiptail and cui
    # do without being asked)
    bsddialog) mode=menus; no_names=--no-names; default_no=--default-no; text_as_is=--text-unchanged; stars=--insecure ;;
    whiptail) mode=menus; no_names=--notags; default_no=--defaultno ;;
    dialog) mode=menus; no_names=--no-tags; default_no=--defaultno; text_as_is="--no-collapse --cr-wrap"; stars=--insecure ;;
    cui) mode=menus; menu_perl=$(cui_perl); default_no=--defaultno ;;
    *) mode=plain; menus_missing=1; menus_package ;;
    esac
fi

# The boxes are drawn on the terminal's second screen, where it has one, as
# editors are: what was said before them is there again after them, and
# above, for whoever scrolls back. Elsewhere (a system's own console), the
# screen is cleared after them.
#
# ui_screen_on: before a script's first box; ui_screen_off: after its last
# one, and whenever the script ends. ui_second: this terminal has two.
ui_on=0 ui_second=0
case "${TERM:-}" in
xterm* | screen* | tmux* | rxvt* | konsole* | vte* | gnome* | alacritty* | foot* | *kitty* | st | st-*) ui_second=1 ;;
esac
ui_screen_on() {
    [ "$mode" = menus ] && [ "$ui_on" = 0 ] || return 0
    ui_on=1
    trap ui_screen_off EXIT
    trap 'ui_screen_off; exit 130' INT TERM HUP
    if [ "$ui_second" = 1 ]; then printf '\033[?1049h\033[H\033[2J' >/dev/tty; fi
}
ui_screen_off() {
    [ "$ui_on" = 1 ] || return 0
    ui_on=0
    if [ "$ui_second" = 1 ]; then
        printf '\033[?1049l' >/dev/tty
    else
        clear >/dev/tty 2>/dev/null || true
    fi
}

# ui_esc: whether Esc leaves a box. Debian and Ubuntu have taught it to their
# whiptail; everywhere else whiptail takes no notice of it.
ui_esc() {
    [ "$menu_prog" != whiptail ] || grep -q -E '^(ID|ID_LIKE)=.*(debian|ubuntu)' "${MAIA_OS_RELEASE:-/etc/os-release}" 2>/dev/null
}

# leave: Cancel, Esc, "no" at the summary, or the end of the answers
leave() {
    ui_screen_off
    say ""
    if [ -n "${MAIA_INSTALL_MENUS_ADDED:-}" ]; then
        say "The installer was left: nothing of Maia was installed, and nothing changed."
        say "(The package $MAIA_INSTALL_MENUS_ADDED, installed for the menus, stays.)"
    else
        say "The installer was left: nothing was installed, and nothing changed."
    fi
    exit 1
}

# box_cols: how wide a box is, as the terminal is now: 74 of 80 columns; on
# a wider one its width less a margin, up to 110, past which a paragraph is
# hard to read. (A terminal that does not say is taken for 80.)
box_cols() {
    _cols=$(stty size </dev/tty 2>/dev/null) || _cols=
    _cols=${_cols##* }
    case "$_cols" in "" | *[!0-9]*) _cols=80 ;; esac
    [ "$_cols" -ge 46 ] || _cols=80
    _cols=$((_cols - 6))
    [ "$_cols" -le 110 ] || _cols=110
    echo "$_cols"
}
# box_height TEXT EXTRA: rows for a box with that text, wrapped at its width
# less its border and margins: no more than the terminal has (24, where it
# does not say), less the lines around a box
box_rows() {
    _rows=$(stty size </dev/tty 2>/dev/null) || _rows=
    _rows=${_rows%% *}
    case "$_rows" in "" | *[!0-9]*) _rows=24 ;; esac
    [ "$_rows" -ge 12 ] || _rows=24
    echo $((_rows - 3))
}
box_need() {
    printf '%s\n' "$1" | awk -v extra="$2" -v wide="$(($(box_cols) - 6))" '
        { n += (length($0) == 0) ? 1 : int((length($0) + wide - 1) / wide) }
        END { print n + extra }'
}
box_height() {
    _need=$(box_need "$1" "$2") _most=$(box_rows)
    if [ "$_need" -gt "$_most" ]; then echo "$_most"; else echo "$_need"; fi
}
# wt ARGS: one box, drawn by $menu_prog on the terminal; the answer is
# printed. The programs take the same boxes and arguments; the options that
# differ are in no_names, default_no, text_as_is and stars. They write the
# answer to standard error; cui.pl to file descriptor 3, which leaves
# standard error for what Perl may have to say.
# shellcheck disable=SC2086
wt() {
    # (these go back to the first screen after each box: to the second again.
    # dialog draws on the first one, unless told to leave that to the terminal)
    _tite=
    if [ "$ui_on$ui_second" = 11 ]; then
        case "$menu_prog" in cui | bsddialog | dialog) printf '\033[?1049h' >/dev/tty ;; esac
        [ "$menu_prog" = dialog ] && _tite=--keep-tite
    fi
    if [ "$menu_prog" = cui ]; then
        "$menu_perl" ./frontend/cui.pl --backtitle "$backtitle" "$@" 3>&1 1>/dev/tty </dev/tty
    else
        "$menu_prog" $_tite $text_as_is --backtitle "$backtitle" "$@" 3>&1 1>/dev/tty 2>&3 </dev/tty
    fi
}

# ui_pages TITLE TEXT EXTRA: a text that is taller than there is room for, in
# a box that needs EXTRA rows beside it: all but its last part, in boxes of
# their own, with Enter for the next. ui_text is what is left for the box
# itself, and ui_title its title; both are what they were where all of it
# fits. Status 1 when it was left (Esc).
#
# (Else whiptail puts the cursor into such a text, and takes no Enter for an
# answer before a Tab, or cuts it short above a list. dialog shows no box at
# all where there is no room for a list under its text.) A page ends with a
# paragraph where it can, but for the last, which would leave a question with
# nothing above it; or before a line of a list.
ui_pages() {
    ui_title=$1 ui_text=$2
    [ "$(box_need "$2" "$3")" -gt "$(box_rows)" ] || return 0
    _most=$(box_rows)
    _pages=$(printf '%s\n' "$2" | fold -s -w "$(($(box_cols) - 6))" | awk -v full="$((_most - 7))" -v last="$((_most - $3))" '
        { sub(/[ \t]+$/, ""); line[++n] = $0 }
        function put(from, to,   i) {
            while (from <= to && line[from] == "") from++
            while (to >= from && line[to] == "") to--
            for (i = from; i <= to; i++) print line[i]
        }
        END {
            if (last < 3) last = 3
            for (i = 1; i <= n; i++) if (line[i] == "") final = i
            more = int((n - last + full - 1) / full)
            at = 0
            while (more > 0) {
                # the page ends after this many lines at least, and at most
                low = n - at - last - (more - 1) * full
                if (low < 1) low = 1
                high = full < n - at - 1 ? full : n - at - 1
                end = 0
                for (i = high; i >= low && !end; i--) if (line[at + i] == "" && at + i != final) end = i
                for (i = high; i >= low && !end; i--) if (line[at + i + 1] ~ /^ *- /) end = i
                if (!end && final > at && final - at >= low && final - at <= high) end = final - at
                if (!end) end = high
                put(at + 1, at + end); print "\f"
                at += end; more--
            }
            put(at + 1, n)
        }')
    _of=$(($(printf '%s\n' "$_pages" | grep -c "$(printf '\f')") + 1))
    _ok=--ok-label
    [ "$menu_prog" = whiptail ] && _ok=--ok-button
    _page=1
    while [ "$_page" -lt "$_of" ]; do
        ui_text=$(printf '%s\n' "$_pages" | awk -v page="$_page" 'BEGIN { p = 1 } /^\f$/ { p++; next } p == page')
        wt --title "$1 ($_page of $_of)" "$_ok" More --msgbox "$ui_text" "$(box_height "$ui_text" 7)" "$(box_cols)" || return 1
        _page=$((_page + 1))
    done
    ui_text=$(printf '%s\n' "$_pages" | awk -v page="$_of" 'BEGIN { p = 1 } /^\f$/ { p++; next } p == page')
    ui_title="$1 ($_of of $_of)"
}

# show_text TEXT: for plain text questions, wrapped and set in a little
show_text() { printf '%s\n' "$1" | fold -s -w 74 | sed -e 's/[[:space:]]*$//' -e 's/^/  /' >&2; }

# ui_note TITLE TEXT: status 1 when it was left (Esc)
ui_note() {
    case "$mode" in
    menus)
        ui_title=$1 ui_text=$2
        # (dialog, bsddialog and cui.pl scroll a text alone themselves, and
        # Enter is an answer there)
        [ "$menu_prog" != whiptail ] || ui_pages "$1" "$2" 7 || return 1
        wt --title "$ui_title" --msgbox "$ui_text" "$(box_height "$ui_text" 7)" "$(box_cols)" || return 1
        ;;
    *) say ""; say "$1"; show_text "$2" ;;
    esac
}

# read_secret: a line typed at the keyboard, as _answer: shown as a star
# for each character, which Backspace takes back one at a time and Ctrl-U
# all at once. Status 1 when there is nothing more to read.
read_secret() {
    _answer=
    _tty=$(stty -g 2>/dev/null) || _tty=
    if [ -z "$_tty" ] || ! stty -echo -icanon min 1 time 0 2>/dev/null; then
        IFS= read -r _answer
        return
    fi
    # It is read a byte at a time, as numbers. _kinds has a letter for each
    # byte of _answer: c for one that continues a character of several
    # bytes (UTF-8), which has its star already, and l for any other.
    _lc=${LC_ALL-}; _lc_set=${LC_ALL+1}
    LC_ALL=C
    # shellcheck disable=SC2064
    trap "stty '$_tty' 2>/dev/null; exit 130" INT TERM HUP
    _kinds=
    _seq=
    _ended=0
    while :; do
        # (od sets the number among spaces on NetBSD, and writes it with
        # zeros in front on OpenBSD: 097)
        _n=$(dd bs=1 count=1 2>/dev/null | od -An -tu1 | tr -c -d 0-9)
        case "$_n" in 0?*) _n=${_n#0} ;; esac
        case "$_n" in 0?*) _n=${_n#0} ;; esac
        # An arrow or another such key sends Esc and more ("Esc [ A"): no
        # part of a password. _seq says how far into one this is.
        case "$_seq:$_n" in
        *:) ;;
        esc:91) _seq=csi; continue ;;
        esc:79) _seq=one; continue ;;
        esc:* | one:*) _seq=; continue ;;
        csi:*)
            if [ "$_n" -ge 64 ] && [ "$_n" -le 126 ]; then _seq=; fi
            continue
            ;;
        esac
        case "$_n" in
        "") _ended=1; break ;;
        # Enter
        10 | 13) break ;;
        # Ctrl-D on an empty line: no more answers
        4) [ -n "$_answer" ] || { _ended=1; break; } ;;
        # Backspace
        8 | 127) secret_back || true ;;
        # Ctrl-U
        21) while secret_back; do :; done ;;
        27) _seq=esc ;;
        # Tab
        0 | 9) ;;
        *)
            _answer=$_answer$(printf "\\$(printf '%o' "$_n")")
            if [ "$_n" -ge 128 ] && [ "$_n" -lt 192 ] && [ -n "$_kinds" ]; then
                _kinds=${_kinds}c
            else
                _kinds=${_kinds}l
                printf '*' >&2
            fi
            ;;
        esac
    done
    stty "$_tty" 2>/dev/null
    trap - INT TERM HUP
    if [ -n "$_lc_set" ]; then LC_ALL=$_lc; else unset LC_ALL; fi
    say ""
    return "$_ended"
}
# secret_back: takes the last character off _answer, and its star
secret_back() {
    [ -n "$_answer" ] || return 1
    while :; do
        _k=${_kinds#"${_kinds%?}"}
        _answer=${_answer%?}
        _kinds=${_kinds%?}
        if [ "$_k" = l ] || [ -z "$_kinds" ]; then break; fi
    done
    printf '\b \b' >&2
}

# ui_input TITLE TEXT DEFAULT [secret]: prints the answer. As plain text,
# Enter keeps what is offered.
# shellcheck disable=SC2086
ui_input() {
    case "$mode" in
    menus)
        _box=--inputbox _stars=
        if [ "${4:-}" = secret ]; then _box=--passwordbox _stars=$stars; fi
        ui_title=$1 ui_text=$2
        [ "$menu_prog" = cui ] || ui_pages "$1" "$2" 8 || return 1
        wt --title "$ui_title" $_stars "$_box" "$ui_text" "$(box_height "$ui_text" 8)" "$(box_cols)" "$3" || return 1
        ;;
    *)
        say ""
        say "$1"
        show_text "$2"
        if [ "${4:-}" = secret ]; then
            printf '  : ' >&2
            if [ -t 0 ]; then
                read_secret || return 1
            else
                IFS= read -r _answer || return 1
            fi
        else
            if [ -z "$3" ]; then printf '  : ' >&2; else printf '  [%s]: ' "$3" >&2; fi
            IFS= read -r _answer || return 1
        fi
        [ -n "$_answer" ] || _answer=$3
        printf '%s' "$_answer"
        ;;
    esac
}

# ui_room: how long a line of a menu or a list can be: a box's width less what
# the programs draw beside it: the sides of the box, and of the list in it,
# "[*] " before each line, and a bar where the list scrolls
ui_room() { echo $(($(box_cols) - 12)); }
# ui_fit ROOM LABEL: a line of a menu or a list, no longer than ROOM. What is
# after a tab in it, a path for instance, is there only where all of it fits;
# a line that is too long without that ends with "..." after a whole word.
# (whiptail draws a longer one over the side of its box, which is broken from
# there on, and bsddialog cuts it in the middle of a word.)
ui_fit() {
    printf '%s\n' "$2" | awk -v room="$1" -F '\t' '{
        all = $0; gsub(/\t/, "", all)
        line = length(all) <= room ? all : $1
        if (length(line) > room) {
            t = substr(line, 1, room - 2)
            sub(/[^ ]*$/, "", t)
            if (length(t) < room / 2) t = substr(line, 1, room - 3)
            sub(/[ ,;:(]+$/, "", t)
            line = t "..."
        }
        print line
    }'
}
# ui_whole LABEL: all of it, where there is no box
ui_whole() { printf '%s\n' "$1" | tr -d '\t'; }

# ui_menu TITLE TEXT DEFAULT TAG LABEL [TAG LABEL ...]: prints the chosen tag
# (LABEL: see ui_fit)
ui_menu() {
    _title=$1 _text=$2 _default=$3
    shift 3
    case "$mode" in
    menus)
        _count=$(($# / 2))
        _room=$(ui_room) _n=$_count
        while [ "$_n" -gt 0 ]; do
            set -- "$@" "$1" "$(ui_fit "$_room" "$2")"
            shift 2
            _n=$((_n - 1))
        done
        [ "$_count" -gt 12 ] && _count=12
        ui_title=$_title ui_text=$_text
        [ "$menu_prog" = cui ] || ui_pages "$_title" "$_text" $((7 + _count)) || return 1
        wt --title "$ui_title" --default-item "$_default" $no_names \
            --menu "$ui_text" "$(box_height "$ui_text" $((7 + _count)))" "$(box_cols)" "$_count" "$@" || return 1
        ;;
    *)
        say ""
        say "$_title"
        show_text "$_text"
        _i=0 _default_number=1 _tags=""
        while [ "$#" -ge 2 ]; do
            _i=$((_i + 1))
            say "   $_i) $(ui_whole "$2")"
            [ "$1" = "$_default" ] && _default_number=$_i
            _tags="$_tags $1"
            shift 2
        done
        while :; do
            printf '  Number [%s]: ' "$_default_number" >&2
            IFS= read -r _answer || return 1
            [ -n "$_answer" ] || _answer=$_default_number
            _i=0
            for _tag in $_tags; do
                _i=$((_i + 1))
                if [ "$_answer" = "$_i" ] || [ "$_answer" = "$_tag" ]; then
                    printf '%s' "$_tag"
                    return 0
                fi
            done
            say "  Please give one of the numbers."
        done
        ;;
    esac
}

# ui_checklist TITLE TEXT TAG LABEL on|off [TAG LABEL on|off ...]: a list to
# tick; prints the tags that are ticked, one a line. As plain text, a yes or
# no for each line, Enter for how it is offered. A line whose label begins
# with spaces is under the line before it, and goes with that one: as plain
# text it is not asked when the line above is answered yes, and is ticked
# with it. (LABEL: see ui_fit)
# shellcheck disable=SC2086
ui_checklist() {
    _title=$1 _text=$2
    shift 2
    case "$mode" in
    menus)
        _count=$(($# / 3))
        _room=$(ui_room) _n=$_count
        while [ "$_n" -gt 0 ]; do
            set -- "$@" "$1" "$(ui_fit "$_room" "$2")" "$3"
            shift 3
            _n=$((_n - 1))
        done
        [ "$_count" -gt 14 ] && _count=14
        ui_title=$_title ui_text=$_text
        [ "$menu_prog" = cui ] || ui_pages "$_title" "$_text" $((7 + _count)) || return 1
        _got=$(wt --title "$ui_title" $no_names --checklist "$ui_text" \
            "$(box_height "$ui_text" $((7 + _count)))" "$(box_cols)" "$_count" "$@") || return 1
        # (whiptail puts each tag in quotes)
        printf '%s\n' $_got | tr -d '"' | sed '/^$/d'
        ;;
    *)
        say ""
        say "$_title"
        show_text "$_text"
        _above=no
        while [ "$#" -ge 3 ]; do
            _label=$(ui_whole "$2")
            case "$_label" in
            "  "*)
                if [ "$_above" = yes ]; then
                    say "  ${_label#  }: with the line above"
                    printf '%s\n' "$1"
                    shift 3
                    continue
                fi
                ;;
            esac
            while :; do
                if [ "$3" = on ]; then printf '  %s [Y/n]: ' "$_label" >&2; else printf '  %s [y/N]: ' "$_label" >&2; fi
                IFS= read -r _answer || return 1
                [ -n "$_answer" ] || { if [ "$3" = on ]; then _answer=y; else _answer=n; fi; }
                case "$_answer" in
                y | Y | yes | Yes | YES) _answer=yes; printf '%s\n' "$1"; break ;;
                n | N | no | No | NO) _answer=no; break ;;
                esac
            done
            case "$_label" in "  "*) ;; *) _above=$_answer ;; esac
            shift 3
        done
        ;;
    esac
}

# ui_yesno TITLE TEXT DEFAULT(yes|no|none): as plain text, "none" takes no
# Enter for an answer: yes or no has to be typed. Status 0 for yes, 1 for
# no, 2 when the answers ran out. yes_label, no_label: other names for the
# two buttons.
yes_label= no_label=
# shellcheck disable=SC2086
ui_yesno() {
    case "$mode" in
    menus)
        ui_title=$1 ui_text=$2 _opts=
        [ "$menu_prog" != whiptail ] || ui_pages "$1" "$2" 7 || return 255
        [ "$3" = yes ] || _opts=$default_no
        if [ -n "$yes_label" ]; then
            _yl=--yes-label _nl=--no-label
            [ "$menu_prog" = whiptail ] && _yl=--yes-button _nl=--no-button
            wt --title "$ui_title" $_opts "$_yl" "$yes_label" "$_nl" "$no_label" --yesno "$ui_text" "$(box_height "$ui_text" 7)" "$(box_cols)"
            return
        fi
        wt --title "$ui_title" $_opts --yesno "$ui_text" "$(box_height "$ui_text" 7)" "$(box_cols)"
        ;;
    *)
        say ""
        say "$1"
        show_text "$2"
        while :; do
            case "$3" in
            yes) printf '  [Y/n]: ' >&2 ;;
            no) printf '  [y/N]: ' >&2 ;;
            *) printf '  yes or no: ' >&2 ;;
            esac
            IFS= read -r _answer || return 2
            [ -n "$_answer" ] || { [ "$3" = none ] && continue; _answer=$3; }
            case "$_answer" in
            y | Y | yes | Yes | YES) return 0 ;;
            n | N | no | No | NO) return 1 ;;
            esac
        done
        ;;
    esac
}

# ask_checked CHECK TITLE TEXT DEFAULT [secret]: ui_input, asked again until
# CHECK takes the answer ($problem says what is wrong with one); prints it
problem=
ask_checked() {
    _check=$1
    shift
    while :; do
        _v=$(ui_input "$@") || return 1
        if "$_check" "$_v"; then
            printf '%s' "$_v"
            return 0
        fi
        ui_note "That answer cannot be used" "$problem"
    done
}
ok_word() {
    case "$1" in
    "") problem="It cannot be empty."; return 1 ;;
    *[!A-Za-z0-9_.-]*) problem="Use letters, digits, '_', '-' and '.' only."; return 1 ;;
    esac
}
# ok_dbname, ok_dbuser: for a database and an account that the installer makes:
# not the database server's own, and no longer than each server takes
ok_dbname() {
    ok_word "$1" || return 1
    case "$1" in
    mysql | sys | information_schema | performance_schema)
        problem="'$1' is the database server's own database: Maia gets one of its own."; return 1 ;;
    esac
    [ "${#1}" -le 64 ] || { problem="It can have 64 characters at most."; return 1; }
}
ok_dbuser() {
    ok_word "$1" || return 1
    case "$1" in
    root | mysql | mysql.* | mariadb.sys)
        problem="'$1' is the database server's own account: Maia gets one of its own."; return 1 ;;
    esac
    [ "${#1}" -le 32 ] || { problem="It can have 32 characters at most."; return 1; }
}
ok_host() {
    case "$1" in
    "") problem="It cannot be empty."; return 1 ;;
    *[!A-Za-z0-9.:_-]* | .* | *.) problem="'$1' is not a host's name or address."; return 1 ;;
    esac
}
ok_fqdn() {
    ok_host "$1" || return 1
    case "$1" in
    *.*) ;;
    *) problem="'$1' has no domain: give the host's full name, like mx.example.com."; return 1 ;;
    esac
}
ok_port() {
    case "$1" in
    "" | *[!0-9]*) problem="'$1' is not a port number."; return 1 ;;
    esac
    if [ "$1" -lt 1 ] || [ "$1" -gt 65535 ]; then
        problem="'$1' is not a port number (1 to 65535)."
        return 1
    fi
}
ok_nexthop() {
    case "$1" in
    "") problem="It cannot be empty."; return 1 ;;
    *[!A-Za-z0-9.:-]* | :* | *: | *:*:*) problem="'$1' is not a name or address with an optional :PORT."; return 1 ;;
    esac
}
ok_password() {
    case "$1" in
    "") problem="The password cannot be empty."; return 1 ;;
    *[[:space:]]*) problem="The password cannot have a space in it."; return 1 ;;
    esac
}
