#!/bin/sh
# frontend/choose.sh: a list to tick, for a script that asks nothing else
# with the front end (upgrade/rescue.sh): with menus where the installer
# has them, else a yes or no for each line (ui_checklist, in ui.sh).
#
#   sh frontend/choose.sh TITLE TEXT TAG LABEL on|off [TAG LABEL on|off ...]
#
# Prints the tags that are ticked, one a line. Status 1 when it was left
# (Cancel, Esc, or the end of the answers): nothing is printed then.
#
# Run from the top of the source tree.
. ./frontend/ui.sh
ui_screen_on

chosen=$(ui_checklist "$@") || exit 1
ui_screen_off
printf '%s\n' "$chosen"
