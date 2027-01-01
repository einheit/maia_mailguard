#!/bin/sh
# frontend/release-note.sh: the release of this host, which has Maia Mailguard,
# has reached the end of its support (frontend/releases.sh). Says so before the
# upgrade asks what to do. Run by release_check (installer-lib.sh) for one
# that is not unattended, from the top of the source tree. How it shows it is
# in frontend/ui.sh.
. ./frontend/ui.sh
. ./frontend/releases.sh
release_here
[ -n "$rel_state" ] || exit 0

ui_screen_on
ui_note "This system: $rel_name" "$(release_text upgrade)"
# (menus leave nothing in install.log)
if [ "$mode" = menus ]; then
    ui_screen_off
    warn "$rel_name has reached the end of its support${rel_ended:+ ($rel_ended)}. For Maia Mailguard: $rel_go"
fi
exit 0
