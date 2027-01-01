#!/bin/sh
# frontend/import-save.sh FOLDER LOGINS: ./install --import-save: fetches what the
# old hosts of an earlier Maia Mailguard are set up with into FOLDER, over ssh,
# and does no more. LOGINS has a line for each, ssh://USER@HOST or
# ssh://USER@HOST/JAIL. ./install --import FOLDER takes them later, on this host
# or on others. From the top of the source tree. See docs/import.txt.
#
# FOLDER gets maia-export's file of each host, and ssh-logins: how they were
# reached, as the old database can be read through one of them
# (frontend/import-ssh.sh). One that did not work leaves the others there.
. ./frontend/ui.sh
. ./frontend/import.sh
UNATTENDED=${MAIA_INSTALL_UNATTENDED:-0}
folder=$1
umask 077
if ! mkdir -p "$folder" || ! save_to=$(mktemp -d "$folder/.fetching.XXXXXX"); then
    fail "$folder cannot be written to"
    exit 1
fi
import_in=$(mktemp -d "${TMPDIR:-/tmp}/maia-import.XXXXXX") || { rm -rf "${save_to:?}"; fail "No temporary folder could be made."; exit 1; }
at_end() {
    import_done
    rm -rf "${save_to:?}"
}
trap at_end EXIT
trap 'exit 130' INT TERM HUP

# save_one LOGIN: one old host's file. Status 1, with $problem.
save_one() {
    import_ssh_connect "$1" || return 1
    # (somebody who is there is asked about a dump, too: what comes in later has
    # to be fetched from the database anyway)
    if import_ssh_batch; then _so=--yes; else _so=; fi
    import_ssh_export "$save_to" "$_so" || return 1
    _sf=${ssh_got##*/}
    _sh=${_sf#maia-export-}
    _sh=${_sh%-*}
    mv -f "$ssh_got" "$folder/$_sf" || { problem="$folder cannot be written to."; return 1; }
    import_ssh_note "$_sh" "$ssh_name"
    save_logins
    saved="$saved $_sf"
    ok "$folder/$_sf"
    _so=$(ls "$folder" | grep "^maia-export-$_sh-[0-9]*\.tar\.gz\$" | grep -c .)
    [ "$_so" -le 1 ] || echo "    There are $_so files of $_sh now. --import takes the newest."
}
# save_logins: how they were reached, for the folder, with those it had
save_logins() {
    import_ssh_known "$folder/ssh-logins"
    awk -F "$import_tab" '{ printf "%s\t%s\t%s\t-\t%s\n", $1, $2, $3, $5 }' "$(import_ssh_file)" >"$save_to/ssh-logins"
    mv -f "$save_to/ssh-logins" "$folder/ssh-logins"
}

saved= failed=0
printf '%s\n' "$2" >"$import_in/.logins"
more=0
[ "$(grep -c . "$import_in/.logins")" -le 1 ] || more=1
while IFS= read -r login <&3; do
    [ -n "$login" ] || continue
    import_ssh_each save_one "$login" "$more"
    case $? in
    0) ;;
    2) failed=1 ;;
    *)
        # (nobody is there to be asked: the others all the same)
        failed=1
        import_ssh_batch || { fail "$problem"; break; }
        fail "$problem"
        ;;
    esac
done 3<"$import_in/.logins"

echo
if [ -n "$saved" ]; then
    echo "$folder has:"
    ls "$folder" | sed -n 's/^maia-export-.*\.tar\.gz$/  &/p'
    echo
    echo "Nothing was installed or changed. They hold passwords: keep them for root only."
    echo "To add more old hosts, run ./install --import-save $folder again with those."
    echo "With all of them there, on the new host:"
    echo
    echo "  ./install --import $folder"
else
    echo "Nothing was fetched, and nothing was changed."
    rmdir "$folder" 2>/dev/null
fi
exit "$failed"
