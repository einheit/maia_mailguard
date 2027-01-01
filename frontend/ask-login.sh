#!/bin/sh
# frontend/ask-login.sh: an account and its password, for a script that asks
# little else with the front end (upgrade/rescue.sh): with menus where the
# installer has them, else as plain text (ui_input, in ui.sh). The password is
# shown as stars.
#
#   sh frontend/ask-login.sh TITLE TEXT
#
# Prints the account, and the password on the line after it. Status 1 when
# none was given: an empty account, Cancel, Esc, or the end of the answers;
# nothing is printed then.
#
# Run from the top of the source tree.
. ./frontend/ui.sh

ui_screen_on
account=$(ui_input "$1" "$2" "") || account=
if [ -z "$account" ]; then exit 1; fi
password=$(ui_input "$1" "The password of $account. It is shown as stars as you type." "" secret) || exit 1
ui_screen_off
printf '%s\n%s\n' "$account" "$password"
