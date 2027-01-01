#!/bin/sh
# frontend/menus.sh: on a terminal that could show menus, when the system
# has no program for them: says so where it cannot be missed, and offers to
# install the package that brings one, so that the questions that follow
# come as menus. An installer runs it once, before anything else, when it
# is not unattended (upgrade_if_installed, in installer-lib.sh).
#
# Its status says how the questions come from here on:
#
#   0  as they would anyway: with menus, or as plain text for a reason of
#      the terminal's or the user's (MAIA_INSTALL_PLAIN=1, answers on
#      standard input)
#   4  with menus: it installed the package, whose name it prints
#   3  as plain text: that was the answer, the package could not be
#      installed, or this system's package for menus is not known
#   1  the installer is left
#
# The package is the one thing an installer installs before the summary's
# yes, and only on this answer.
#
# Run from the top of the source tree: sh frontend/menus.sh
. ./frontend/ui.sh

[ "$menus_missing" = 1 ] || exit 0

# in bold yellow where the terminal takes colour (NO_COLOR: not at all), and
# between lines of stars everywhere
if [ -n "${NO_COLOR:-}" ]; then
    on= off=
else
    on=$(printf '\033[1;33m') off=$(printf '\033[0m')
fi
stars="************************************************************************"
banner() {
    say ""
    say "$on$stars$off"
    for _line in "$@"; do
        say "$on***$off  $_line"
    done
    say "$on$stars$off"
}

if [ -z "$menus_pkg" ]; then
    if [ "$OS" = freebsd ]; then
        banner "These questions are easier with menus. bsddialog, which shows them," \
            "is part of FreeBSD's base system, and was not found here." \
            "The questions come as plain text."
    else
        banner "These questions are easier with menus, and this system has no" \
            "program for them. For menus: install whiptail (often packaged as" \
            "newt) or dialog, and run the installer again." \
            "The questions come as plain text."
    fi
    exit 3
fi

banner "These questions are easier with menus, and this system has no" \
    "program for them yet. For menus:" \
    "" \
    "    $on$menus_how$off" \
    "" \
    "and run the installer again; or have the installer do it now."
answer=$(ui_menu "Menus for the questions" "" install \
    install "Install $menus_pkg now, and go on with menus" \
    plain "Go on as plain text" \
    leave "Leave") || leave
case "$answer" in
plain) exit 3 ;;
leave) leave ;;
esac

say ""
say "Installing $menus_pkg: the package manager may take a moment..."
if menus_install >&2 && _prog=$(menus_program) && [ -n "$_prog" ]; then
    say ""
    say "$menus_pkg is installed: the questions come as menus."
    echo "$menus_pkg"
    exit 4
fi
banner "$menus_pkg could not be installed, or brought no program for menus:" \
    "the questions come as plain text."
exit 3
