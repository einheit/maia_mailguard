#!/bin/sh
# frontend/import-db-run.sh: ./install --import-db: copies an earlier Maia
# Mailguard's database into the one that this host's Maia uses, now, or once
# more: when a new host takes the old one's place, for what has come in there
# since the first copy. From the top of the source tree, as root. See
# docs/import.txt.
#
# How the old one is reached is what ./install --import left in
# /var/backups/maia-import, or what maia-export wrote (--import PATH), or is
# asked. maiad, the web server and cron on this host stand still meanwhile.
. ./frontend/ui.sh
. ./frontend/import.sh
. ./frontend/import-db.sh
. ./frontend/sa-sql.sh
. ./upgrade/services.sh
UNATTENDED=${MAIA_INSTALL_UNATTENDED:-0}
db_conf=$(maia_conf_dir)/maia.conf
if [ "$(id -u)" != 0 ]; then fail "run it as root"; exit 1; fi
if [ ! -f "$db_conf" ]; then
    fail "There is no $db_conf: this host has not got Maia's scripts, which"
    fail "copy the database. Run it on the new host with the mail server or the"
    fail "maintenance jobs."
    exit 1
fi
cron_values
PATH=$cron_path:$PATH
export PATH

# --- the old database
import_from=server
if [ -n "${MAIA_INSTALL_IMPORT:-}" ]; then
    trap import_done EXIT
    trap 'exit 130' INT TERM HUP
    import_open "$MAIA_INSTALL_IMPORT" || { fail "$problem"; exit 1; }
    import_use "${import_hosts%% *}"
    import_old_facts "" || { fail "none of the exported hosts said which database it used"; exit 1; }
    # (an earlier import's report and lists stay)
    mkdir -p "$import_home" && chmod 700 "$import_home" || exit 1
    for _h in $import_hosts; do rm -rf "${import_home:?}/$_h"; cp -R "$import_in/$_h" "$import_home/$_h"; done
    cp "$import_in/old-database" "$import_old"
    # (the connections to old hosts stay, for the database)
    if [ -s "$import_in/ssh-logins" ]; then
        import_kept=1
        cp "$import_in/ssh-logins" "$import_home/ssh-logins"
        cp "$import_in/used" "$import_home/used.new"
        { grep "^database$import_tab" "$import_home/used.new"; grep -v "^database$import_tab" "$import_home/used" 2>/dev/null; } >"$import_home/used.both"
        mv -f "$import_home/used.both" "$import_home/used"
        rm -f "$import_home/used.new"
    fi
    [ -s "$import_home/domains" ] || [ ! -s "$import_in/domains" ] || cp "$import_in/domains" "$import_home/domains"
    chmod -R go-rwx "$import_home"
    rm -f "$import_home/database.sql.gz"
    import_done
    import_in=$import_home
fi
import_in=$import_home
# (what is done however this ends, more of it further on)
start_again() { :; }
asked=0
at_end() {
    ui_screen_off
    start_again
    # (answers that nothing came of are not kept)
    [ "$asked" = 0 ] || rm -f "$import_old"
    import_ssh_close
}
at_end_too() {
    trap at_end EXIT
    trap 'exit 130' INT TERM HUP
}
at_end_too
# (ui_screen_on has traps of its own)
screen_on() { ui_screen_on; at_end_too; }
# ask_old: how it is reached, asked, with what is known filled in
ask_old() {
    _was() { sed -n "s/^$1$import_tab//p" "$import_old" 2>/dev/null | head -n 1; }
    screen_on
    _s=$(ask_checked ok_host "The old database's server" "The name or address by which this host reaches it." "$(_was host)") || return 1
    _t=$(ui_menu "Its kind" "What kind of server is $_s?" "$([ "$(_was type)" = pgsql ] && echo pgsql || echo mysql)" mysql "MySQL or MariaDB" pgsql "PostgreSQL") || return 1
    _p=
    [ "$_t" != "$(_was type)" ] || _p=$(_was port)
    if [ -z "$_p" ]; then if [ "$_t" = pgsql ]; then _p=5432; else _p=3306; fi; fi
    _p=$(ask_checked ok_port "Its port" "The port $_s answers on." "$_p") || return 1
    _n=$(_was name) _u=$(_was user)
    _n=$(ask_checked ok_word "The old database's name" "The name of the old Maia Mailguard's database." "${_n:-maia}") || return 1
    _u=$(ask_checked ok_word "Its account" "An account that may read it: the old Maia Mailguard's own does." "${_u:-maia}") || return 1
    _w=$(ui_input "The account's password" "The password of $_u on $_s. It is shown as stars as you type." "" secret) || return 1
    _x=$(import_ssh_field "$(_was through)" 2)
    _y=$(ui_menu "The way there" "$_s has to let this host in. Where it does not, the database can be read through ssh to a host that it lets in, such as the old mail server, or the server itself." "$(if [ -n "$_x" ]; then echo ssh; else echo straight; fi)" \
        straight "Straight from $_s" ssh "Through ssh, with a login of yours") || return 1
    while [ "$_y" = ssh ]; do
        _x=$(ui_input "Through ssh" "Your login on that host, such as you@mx1.example.com:" "$_x") || return 1
        if import_ssh_login "$_x"; then break; fi
        ui_note "That cannot be used" "$problem"
    done
    ui_screen_off
    mkdir -p "$import_home" && chmod 700 "$import_home"
    import_old_write "$_t" "$_s" "$_p" "$_n" "$_u" "$_w" "$import_old"
    [ "$_y" = ssh ] || return 0
    case "$_s" in localhost | 127.* | ::1) _s=127.0.0.1 ;; esac
    printf 'there\t%s\n' "$_s" >>"$import_old"
    ssh_how= ssh_dir=
    import_ssh_note "${_x##*@}" "$_x"
    import_through_on "${_x##*@}"
}
if [ ! -s "$import_old" ]; then
    if [ "$UNATTENDED" = 1 ]; then
        fail "how the old database is reached is not known: name what maia-export wrote, --import PATH"
        exit 1
    fi
    asked=1
    ask_old || leave
fi

# --- both, looked at
stage "Copying the old Maia Mailguard's database: $(import_old_is)"
while :; do
    import_db_report "Reading what both databases hold" "$db_conf" --report
    [ "$(import_found status)" != ok ] || break
    _why=$(import_found error)
    [ -n "$_why" ] || _why=$(tail -n 3 "$import_home/.look")
    fail "it cannot be copied: $_why"
    if [ "$(import_found status)" = unreachable ] && [ -z "$(import_old_value through)" ]; then import_how_in; fi
    if [ "$UNATTENDED" = 1 ]; then rm -f "$import_home/.look"; fail "nothing was changed"; exit 1; fi
    _dm=
    if [ "$(import_found status)" = unreachable ] && [ "$import_from" != dump ]; then _dm=$(import_db_have_dump); fi
    [ -z "$_dm" ] || _dm=" $_dm,"
    ask "Try again (t), say otherwise how it is reached (o),$_dm or stop (s)? [s]"
    read -r _a || _a=s
    case "$_a" in
    t | T) ;;
    o | O) ask_old && import_from=server ;;
    d | D) [ -z "$_dm" ] || import_db_use_dump ;;
    *) rm -f "$import_home/.look"; fail "stopped: nothing was changed"; exit 1 ;;
    esac
done
_oa=$(import_found source_accounts) _om=$(import_found source_mails) _omb=$(import_found source_mb) _ov=$(import_found source_version)
_na=$(import_found target_accounts) _nm=$(import_found target_mails)
rm -f "$import_home/.look"
import_replace=0
if [ "$_na" != 0 ] || [ "$_nm" != 0 ]; then import_replace=1; fi

# --- the question
# (they were right)
asked=0
if [ "$UNATTENDED" = 1 ]; then
    if [ "$import_replace" = 1 ] && [ "${MAIA_IMPORT_REPLACE:-0}" != 1 ]; then
        fail "the new database has $_na accounts and $_nm messages, which would go. With"
        fail "MAIA_IMPORT_REPLACE=1 they do. Nothing was changed"
        exit 1
    fi
else
    screen_on
    _text="The old database: $(import_old_is), $_ov: $_oa accounts, $_om messages, $_omb MB. It is only read from.

The new one: $_na accounts, $_nm messages."
    if [ "$import_replace" = 1 ]; then
        _text="$_text ALL OF THAT GOES, and what the old one holds takes its place: also what has come in on the new hosts since the last copy. Where each domain's mail goes on the new hosts stays as it is there."
    fi
    _text="$_text

Before you say yes:
- When the new hosts take over now, stop Maia, its maintenance jobs and Postfix on the old ones. What comes in there after the copy has begun is not in it.
- Stop maiad and the web interface on every other new host. On this one, maiad, the web server and cron stand still while it is copied.

With a large quarantine this takes a while. It is done completely, or not at all.

Copy the old database now?"
    ui_yesno "Copy the old database?" "$_text" "$([ "$import_replace" = 1 ] && echo none || echo yes)"
    case $? in 0) ;; *) leave ;; esac
fi

# --- whether the new hosts take over now: what people get from the maintenance
# jobs, digests and reminders, waits until then (import_cron)
jobs=elsewhere switch=0 mail_digests=yes mail_reminders=yes mail_unknown=0
if cron_lines "$cron_account" | grep "^[^#].*$cron_scripts/process-quarantine\.pl" >/dev/null; then jobs=here; fi
if import_mail_held; then
    jobs=held
    if import_mail_held unknown; then mail_unknown=1 mail_reminders=no; fi
fi
if [ "$UNATTENDED" = 1 ]; then
    [ "${MAIA_IMPORT_SWITCH:-0}" != 1 ] || switch=1
elif [ "$jobs" != here ]; then
    ui_yesno "Do the new hosts take over now?" "Digests and reminders of the quarantine are not sent by the new hosts yet, as people would get them from the old ones too.

Yes: the old hosts are stopped, or will be before this goes on, and the new ones take their place. Digests and reminders are sent from here on.

No: this is a rehearsal. The old hosts go on, and send them. Run ./install --import-db once more when you switch." none
    case $? in 0) switch=1 ;; 1) ;; *) leave ;; esac
    if [ "$switch$mail_unknown" = 11 ]; then
        _m=$(ui_menu "What the new hosts send" "No export of an old host says what mail people got about their quarantine. A digest goes to those who asked for it in their settings, twice a day at most. The reminder goes once a week to everyone with mail that waits in the quarantine, unless they turned it off." digests \
            digests "Digests" \
            both "Digests, and the weekly reminder" \
            none "Neither") || leave
        case "$_m" in both) mail_reminders=yes ;; none) mail_digests=no ;; esac
    fi
fi
[ "$UNATTENDED" = 1 ] || ui_screen_off

# --- what stands still meanwhile, and starts again however this ends
service_halt() {
    case "$OS" in
    freebsd) service "$1" onestop ;;
    openbsd) rcctl stop "$1" ;;
    netbsd) "/etc/rc.d/$1" onestop ;;
    *) systemctl stop "$1.service" ;;
    esac >/dev/null 2>&1 </dev/null
}
halted=
start_again() {
    for _s in $halted; do
        service_start "$_s" >/dev/null 2>&1 || warn "$_s did not start again: $(service_turn_on "$_s")"
    done
    [ -z "$halted" ] || ok "running again:$halted"
    halted=
}
# (the web server has two names on some, one of them the other's)
for _s in maiad apache2 apache24 httpd apache cron crond cronie; do
    service_runs "$_s" || continue
    if service_halt "$_s"; then halted="$halted $_s"; fi
done
[ -z "$halted" ] || ok "stopped for the time of the copy:$halted"

import_db_copy "$db_conf"
_st=$?
case "$_st" in
0 | 2)
    ok "copied: $(import_db_copied)"
    if [ "$_st" = 2 ]; then
        warn "but some rows were left out, as the new database refused them:"
        sed -n '/^Left out/,/^[A-Z]/p' "$import_home/database-copy.txt" | sed 1d | grep '^  '
    fi
    rm -f "$import_home/db-failed"
    date '+%Y-%m-%d %H:%M' >"$import_home/db-copied"
    ;;
*)
    fail "it was not copied, and the new database is as it was:"
    tail -n 3 "$import_home/database-copy.txt" | sed 's/^/  /'
    exit 1
    ;;
esac
# the domains that only the new hosts had, with where their mail goes
grep '^Only the new database had the domain ' "$import_home/database-copy.txt" | sed 's/^Only the new database had the domain \([^ ]*\) (transport \(.*\))\.$/\1 \2/' \
    | while read -r _d _r; do
        if "$cron_scripts/maiadbtool.pl" --add-domain "$_d" >/dev/null 2>&1 </dev/null; then
            [ "$_r" = : ] || maia_domain_set "$db_conf" "$_d" "$_r" >/dev/null
            if [ "$_r" = : ]; then _w="without a transport, as it was"; else _w=$_r; fi
            ok "the domain $_d, which only the new hosts had, is there again ($_w)"
        else
            warn "the domain $_d, which only the new hosts had, could not be added again: do so in the web interface ($_r)"
        fi
    done
# (and where the old mail servers sent a domain's mail that has no transport in
# the old database)
import_domains "$db_conf" known
"$cron_scripts/load-sa-rules.pl" >/dev/null 2>&1 </dev/null
case "$switch:$jobs" in
1:held)
    if import_mail_on "$mail_digests" "$mail_reminders"; then
        _on=$(cron_lines "$cron_account" | sed -n -e 's/^[^#].*send-quarantine-\(digests\)\.pl.*/\1/p' -e 's/^[^#].*send-quarantine-\(reminders\)\.pl.*/\1/p' | tr '\n' ' ' | sed -e 's/ $//' -e 's/ / and /')
        if [ -n "$_on" ]; then ok "sent from here from now on: $_on (crontab -u $cron_account -l)"; else ok "no digests and no reminders are sent from here (crontab -u $cron_account -l)"; fi
    else
        warn "the crontab of $cron_account could not be changed: take \"#held: \" off its lines yourself"
    fi
    ;;
1:elsewhere)
    echo
    echo "The maintenance jobs run on another of the new hosts. Digests and reminders of"
    echo "the quarantine wait there. To have them sent from now on, take \"#held: \" off the"
    echo "front of the lines that have it, on that host, in"
    echo "  crontab -u maia -e      (Linux; on FreeBSD vscan, on OpenBSD and NetBSD _maia)"
    ;;
0:held | 0:elsewhere)
    ok "digests and reminders of the quarantine go on waiting until the new hosts take over"
    [ "$UNATTENDED" != 1 ] || echo "(unattended, MAIA_IMPORT_SWITCH=1 says that they do)"
    ;;
esac
echo
echo "The list of what was copied is $import_home/database-copy.txt."
if [ "$import_replace" = 1 ]; then echo "Start maiad and the web interface on the other new hosts again."; fi
exit 0
