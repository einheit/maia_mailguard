#!/bin/sh
# frontend/found.sh: Maia Mailguard is on this host already. Shows what was
# found here (upgrade/maia-upgrade.sh --show-roles: the mail server, the scanner,
# the web interface, the database and the maintenance jobs), and asks what
# the installer is here for. Prints the answer:
#
#   upgrade   upgrade what is here (upgrade/maia-upgrade.sh, which shows it
#             again in detail and lets each part be corrected)
#   check     look over what is here, and change nothing (upgrade/check.sh)
#   rescue    rescue mode: what is here is moved aside, and Maia installed
#             as on a new host (the installer's --rescue)
#   again     start the install again, where one did not finish: only then is
#             this offered (MAIA_UNFINISHED says so, and MAIA_UNFINISHED_FIRST
#             has the choice that is offered first; frontend/unfinished.sh)
#
# and leaves, with status 1, for the last answer: nothing changes.
# Run by upgrade_if_installed (installer-lib.sh) for an install that is not
# unattended, from the top of the source tree. How it asks is in
# frontend/ui.sh.

. ./frontend/ui.sh

found=$(sh ./upgrade/maia-upgrade.sh --show-roles 2>/dev/null)
[ -n "$found" ] || found="  (what it has could not be listed: the upgrade shows it)"

ui_screen_on
if [ -n "${MAIA_UNFINISHED:-}" ]; then
    do=$(ui_menu "An install did not finish on this host" "$MAIA_UNFINISHED

This is what was found here:

$found

Started again, the install goes over all of it. An upgrade keeps this host's configuration, and does not bring what the install had not come to." "${MAIA_UNFINISHED_FIRST:-again}" \
        again "Start the install again" \
        upgrade "Upgrade what is here (each part can be corrected first)" \
        check "Check this install: say what is wrong, change nothing" \
        rescue "Rescue mode: move files and config aside, install as if new" \
        quit "Leave: change nothing") || leave
else
    do=$(ui_menu "Maia Mailguard is on this host already" "This is what was found here:

$found

An upgrade keeps these parts and this host's configuration as they are. If a part is wrong, choose Upgrade: its next screen lets you correct each part before anything changes." upgrade \
        upgrade "Upgrade what is here (each part can be corrected first)" \
        check "Check this install: say what is wrong, change nothing" \
        rescue "Rescue mode: move files and config aside, install as if new" \
        quit "Leave: change nothing") || leave
fi
[ "$do" = quit ] && leave
ui_screen_off
printf '%s\n' "$do"
