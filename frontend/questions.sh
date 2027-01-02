#!/bin/sh
# frontend/questions.sh: the installers' questions, for every platform. Each
# platform's get-info.sh runs it for an install that is not unattended, from
# the top of the source tree. It asks how this host begins and what runs on
# it, then for what those parts need, shows a summary, and writes
# installer.tmpl only when the summary is answered with yes: until then
# nothing is written, installed or changed, and Cancel, Esc or "no" leaves.
#
# Maia has five parts: the mail server (mx) and the scanner (scan), which go
# together on a host; the web interface (web); the database; and the
# maintenance jobs and notices (cron). There is one database, wherever it
# is, and one host runs the maintenance jobs.
#
#   How this host begins     a new Maia Mailguard; one that takes over an
#                            earlier one, from its hosts, over ssh, or from
#                            the files that maia-export wrote there
#                            (frontend/import.sh, import-ssh.sh); or one
#                            more host for a Maia Mailguard that already works
#                            (its database is on another host)
#   What runs on this host   new: everything; everything but the database,
#                            on a server there is already; or, for a Maia
#                            Mailguard on several hosts, the mail server and
#                            scanner, or the web interface.
#                            Joining: the mail server and scanner, the web
#                            interface, or both, with the database that is
#                            there.
#
# The database is made on a host that has everything, and is a database
# server's own otherwise.
#
# How it asks (menus, or plain text) is in frontend/ui.sh.
#
# installer.tmpl gets the lines the installers read (see the platforms'
# unattended-install documents), and PARTS, the parts on this host:
# database, mx, scan, web, cron, separated by spaces.

. ./frontend/ui.sh
. ./frontend/sa-pin.sh
. ./frontend/import.sh

# --------------------------------------------------------------------------
# The questions
# --------------------------------------------------------------------------
one_db="There is one database, wherever it is, and one host only runs the maintenance jobs."

# (MAIA_INSTALL_AGAIN=1: an install that did not finish is started again
# (frontend/unfinished.sh), and its answers are here)
if [ "${MAIA_INSTALL_AGAIN:-0}" = 1 ] && [ -s installer.tmpl ] && ( tmpl_check ) >/dev/null 2>&1; then
    ui_screen_on
    ui_yesno "The answers that were given" "installer.tmpl has the answers for the install that did not finish:

$(tmpl_show | sed 's/^/  /')

Install with these? (No asks the questions again.)" yes
    case $? in
    0)
        ui_screen_off
        stage "The install's parameters (installer.tmpl)"
        tmpl_show
        echo
        exit 0
        ;;
    1) ;;
    *) leave ;;
    esac
fi

# The old hosts' settings, where --import named them, or an install that did
# not finish has them. They are read before anything is asked.
importing=0
import_hosts=
import_begin() {
    importing=1
    # Two hosts with the same part, set up differently: one counts
    _first=${import_hosts%% *}
    _differ=$(import_differ)
    for _h in $_differ; do
        case "$(hostname 2>/dev/null)" in "$_h" | "${_h%%.*}") _first=$_h ;; esac
    done
    if [ -n "$_differ" ]; then
        case " $_differ " in *" $_first "*) ;; *) _first=${_differ%% *} ;; esac
        set --
        for _h in $_differ; do set -- "$@" "$_h" "$_h: $(import_parts_words "$(import_fact "$_h" parts)")"; done
        _first=$(ui_menu "Which old host counts?" "Several of the old hosts have the same part of Maia, set up differently. This host takes the settings of one of them, and from the others what that one does not have. (The domains of all of them are read.)

If this host replaces one of them, choose that one." "$_first" "$@") || leave
    fi
    import_use "$_first"
    import_answers
}
if [ -z "${MAIA_INSTALL_IMPORT:-}" ] && [ "${MAIA_INSTALL_AGAIN:-0}" = 1 ] && import_wanted; then MAIA_INSTALL_IMPORT=$import_home; fi
if [ -n "${MAIA_INSTALL_IMPORT:-}" ]; then
    trap import_done EXIT
    trap 'exit 130' INT TERM HUP
    if ! import_open "$MAIA_INSTALL_IMPORT"; then
        fail "$problem"
        fail "nothing was changed"
        exit 1
    fi
fi

# (MAIA_INSTALL_NOTE: what an installer has to say before anything is
# answered, such as what it does to SELinux)
if [ "$mode" != menus ]; then _out="Ctrl-C"; elif ui_esc; then _out="Cancel or Esc"; else _out="Cancel"; fi
ui_screen_on
ui_note "Maia Mailguard: a few questions first" "No Maia Mailguard was found on this host: this is a new install. It sets up Postfix on this host. Have the system's packages up to date first.${MAIA_INSTALL_NOTE:+

$MAIA_INSTALL_NOTE}

The questions that follow settle what goes on this host; then a summary is shown. Nothing${MAIA_INSTALL_MENUS_ADDED:+ more} is installed or changed until you answer yes to that summary. $_out leaves at any question." || leave
# (the exports that are unpacked go, however this ends)
kept_conf=
at_end() { ui_screen_off; import_done; rm -f "${kept_conf:-}"; }
trap at_end EXIT
[ "$mode" = menus ] || trap 'exit 130' INT TERM HUP
# off_screen COMMAND: one that asks and says things on the terminal itself, such
# as ssh. Its status; the screen is there again after it.
off_screen() {
    ui_screen_off
    "$@"
    _off=$?
    ui_screen_on
    trap at_end EXIT
    return "$_off"
}

# How this host begins
if [ -n "$import_hosts" ]; then
    import_begin
else
    begin=$(ui_menu "How this host begins" "Maia Mailguard has five parts: the mail server (mx) with its scanner, the web interface, the database, and the maintenance jobs (cron). They can all be on one host, or spread over several. $one_db

Is this a new Maia Mailguard? Does it bring in an earlier one, with its settings? Or is it one more host for one that works already, whose database is on another host?" new \
        new "A new Maia Mailguard" \
        join "Join a Maia Mailguard that already works" \
        import "Bring in an earlier Maia Mailguard, from its old hosts") || leave
    while [ "$begin" = import ]; do
        _from=$(ui_input "The old hosts" "This installer can read over ssh what each old host's part of Maia is set up with. Name them all, with your login on each and a space between: you@web1 you@mx1. It need not be root's: sudo, doas or su is used there. A FreeBSD jail goes behind its host: you@host/JAIL. Nothing is changed on them.

Or run maia-export, which is beside ./install here, on each old host yourself, put the files that it writes into one folder on this host, and name that folder.

(Left empty: back to the question before.)" "$(if [ "$mode" = menus ]; then echo "${_from:-}"; fi)") || leave
        if [ -z "$_from" ]; then
            begin=$(ui_menu "How this host begins" "Without the old hosts' files, this is a new Maia Mailguard, or one more host for one that works already." new \
                new "A new Maia Mailguard" \
                join "Join a Maia Mailguard that already works" \
                import "Bring in an earlier Maia Mailguard, from its old hosts") || leave
            continue
        fi
        if import_sources "$_from"; then
            case "$sources" in
            *ssh://*) off_screen import_open "$sources" ;;
            *) import_open "$sources" ;;
            esac && { import_begin; break; }
        fi
        import_done
        import_hosts=
        ui_note "That cannot be used" "$problem"
    done
fi
if [ "$importing" = 1 ]; then
    _said=
    for _h in $import_hosts; do
        _s=$(import_fact "$_h" system)
        _said="$_said
- $_h: $(import_parts_words "$(import_fact "$_h" parts)")${_s:+ ($_s)}"
    done
    # what a host has here that it had not there, or otherwise
    _notes=
    case "$_said" in
    *scanner*"mail server"* | *"mail server"*scanner*) ;;
    *scanner* | *"mail server"*) _notes="$_notes

The mail server and the scanner go together on a host here, and one of the two is not in what was exported. A mail server's own domains and routes are missing then, or a scanner's settings: run maia-export on that host too, if it still exists." ;;
    esac
    [ -z "$imp_pool" ] || _notes="$_notes

$imp_pool. Here, each mail server has its own scanner, and hands mail to that alone. You are free to set up more again once this install is done."
    [ -z "$imp_dbother" ] || _notes="$_notes

$imp_dbother. The first one is meant below: check which one the old Maia Mailguard really used."
    [ "$imp_delivery" != local ] || _notes="$_notes

The old mail server had mailboxes. They are not in the export, and nor is Dovecot's setup: copy the mail over yourself, once this host is set up."
    begin=$(ui_menu "What this host is to be" "These old hosts were exported:
$_said$_notes

Their settings are proposed in the questions that follow, and brought in by this install. Is this the first new host, or do others of the new Maia Mailguard work already?" new \
        new "The first new host, or the only one" \
        join "One more: the new database is there, on another host") || leave
fi

# The old Maia Mailguard's database: copied, gone on with, or left alone. (Not
# where rescue mode kept this host's own.)
import_db=
import_from=
import_through=
_server=
# through_ssh LOGIN: the old database, through ssh to that old host
through_ssh() {
    import_ssh_login "$1" || return 1
    echo "Logging in on $ssh_name with ssh."
    import_ssh_open || return 1
    import_ssh_note "$(import_of database)" "$ssh_name"
}
# db_through_ssh: can the old host read the old database for this one? With what
# it says in $problem where not.
db_through_ssh() {
    import_old_facts "$_server" && import_through=$(import_ssh_for_db) || { import_through= problem=; return 1; }
    import_through_on "$import_through"
    if ! import_through_shut; then return 0; fi
    import_through=
    return 1
}
if [ "$importing" = 1 ] && [ "$begin" = new ] && [ -n "$imp_dbtype" ] && [ ! -f "${MAIA_RESCUE_RECORD:-/var/backups/maia-rescue-database}" ]; then
    case "$imp_dbtype" in pgsql) _kind=PostgreSQL ;; *) _kind="MySQL or MariaDB" ;; esac
    _where=
    [ "$imp_dbhere" = 0 ] || _where=", on the old host itself"
    import_db=$(ui_menu "The old Maia Mailguard's database" "It is $imp_dbname on $imp_dbserver ($_kind$_where). It holds the accounts, their addresses and settings, the lists, the statistics and the quarantine, and what SpamAssassin has learned.

Copied into a new one, it is only read from: the old hosts work on until you switch, and the copy can be made again then. The new one can be of the other kind, and it has this version's layout.

Or this Maia Mailguard goes on with it, on the server where it is. Where its layout is an old one, it is brought up to date, after a dump and a question of its own: old hosts cannot use it any more after that." copy \
        copy "Copy it into a new database" \
        keep "Go on with it, where it is" \
        no "Neither: begin with an empty one (it can be copied later)") || leave
    if [ "$import_db" = no ]; then import_db=later; fi
    if [ "$import_db" = copy ]; then
        _letin="It has to let this host in: maia-export says how, when it runs on that server."
        ! import_ssh_for_db >/dev/null || _letin="Where it does not let this host in, it is read through ssh to $(import_ssh_for_db)."
        while :; do
            _server=$(ask_checked ok_host "The old database's server" "The name or address by which this host reaches the server that $imp_dbname is on. $_letin" "$imp_dbserver") || leave
            import_from=server
            if import_port_closed "$_server" "${imp_dbport:-$([ "$imp_dbtype" = pgsql ] && echo 5432 || echo 3306)}"; then
                # (an old host that is reached over ssh can be gone through)
                if off_screen db_through_ssh; then break; fi
                _whynot=
                set -- again "Try again, or name it otherwise"
                if import_ssh_for_db >/dev/null; then
                    _whynot="

Through ssh it was not reached either: $problem."
                    [ -n "$imp_dump" ] || set -- "$@" make "Have a dump made on the old host now, and copy that"
                else
                    set -- "$@" ssh "Read it through ssh, with a login on the old host"
                fi
                [ -z "$imp_dump" ] || set -- "$@" dump "Copy the dump that was exported with $imp_dump"
                set -- "$@" on "Go on: it is asked again before Maia is set up" later "Copy it later, with ./install --import-db"
                _how=$(ui_menu "The old database's server does not answer" "Nothing on $_server takes this host's connection. MySQL and PostgreSQL often listen for their own host alone, or a firewall is in between.$_whynot$(import_how_text)" again "$@") || leave
                case "$_how" in
                again) continue ;;
                ssh)
                    _login=$(ui_input "Through ssh" "Your login on $(import_of database), such as you@$(import_of database). It has to let ports be forwarded, which is so unless it was turned off:" "") || leave
                    [ -n "$_login" ] || continue
                    off_screen through_ssh "$_login" || ui_note "That cannot be used" "$problem"
                    continue
                    ;;
                make)
                    if off_screen import_ssh_dump "$(import_ssh_for_db)"; then imp_dump=$(import_ssh_for_db) import_from=dump
                    else
                        ui_note "There is no dump" "$problem"
                        continue
                    fi
                    ;;
                dump) import_from=dump ;;
                later) import_db=later ;;
                esac
            elif [ -n "$imp_dump" ]; then
                import_from=$(ui_menu "The server, or the dump" "What was exported with $imp_dump has a dump of the database, as it was then. The server has what came since." server \
                    server "Copy from the server" \
                    dump "Copy the dump") || leave
            fi
            break
        done
    fi
    [ "$import_db" = keep ] || import_old_facts "$_server"
    [ -z "$import_through" ] || import_through_on "$import_through"
fi

# What runs on this host
db_local=0
load_tables=0
if [ "$importing" = 1 ] && [ -n "$imp_layout" ]; then _layout=$imp_layout; else _layout=; fi
if [ "$import_db" = keep ]; then
    # (the database is on its server: nothing is made here)
    [ "$_layout" != all ] || _layout=own
    layout=$(ui_menu "What runs on this host" "This Maia Mailguard goes on with the old one's database, on $imp_dbserver. The rest can be on one host, or each of several gets its parts from this installer. $one_db" "${_layout:-own}" \
        own "Mail server, scanner and web interface" \
        mxscan "Mail server and scanner; the web interface is another host's" \
        web "Web interface; the mail servers are other hosts") || leave
elif [ "$begin" = new ]; then
    layout=$(ui_menu "What runs on this host" "A new Maia Mailguard. On one host, the database can be made here too, or be on a database server you already have. On several hosts, each gets its parts from this installer, and the database is on a database server you already have. $one_db" "${_layout:-all}" \
        all "Everything, on this one host" \
        own "Everything but the database: I have a database server" \
        mxscan "Mail server and scanner; the web interface is another host's" \
        web "Web interface; the mail servers are other hosts") || leave
else
    layout=$(ui_menu "What runs on this host" "This host joins a Maia Mailguard that works already, and uses the database the other hosts use: nothing is made or changed there. It can take mail as one more mail server with its scanner, serve the web interface, or both. $one_db" "$(echo "${_layout:-mxscan}" | sed 's/^all$/mxscanweb/')" \
        mxscan "Mail server and scanner: one more mail server" \
        web "Web interface" \
        mxscanweb "Mail server, scanner and web interface") || leave
fi
case "$layout" in
all) parts="database mx scan web"; db_local=1 ;;
own | mxscanweb) parts="mx scan web" ;;
mxscan) parts="mx scan" ;;
*) parts="web" ;;
esac

# The maintenance jobs: on one host only. Where everything is on this host,
# it is this one; a new Maia Mailguard on several hosts has them with its
# web interface, as a rule; one that works already has them somewhere.
jobs="The maintenance jobs keep the quarantine, the rules and the statistics up to date, and mail users the digest of their quarantine, from cron. One host only of a Maia Mailguard runs them: on two, everything is done twice, and every digest is mailed twice."
cron=0
case "$begin:$layout" in
new:all | new:own) cron=1 ;;
new:*)
    if [ "$layout" = web ]; then _cron=yes; else _cron=no; fi
    ui_yesno "The maintenance jobs" "$jobs

As a rule it is the host with the web interface. (A host with the web interface alone gets Maia's scripts, and the Perl modules they need, to run them.)

Does this host run the maintenance jobs?" "$_cron"
    case $? in 0) cron=1 ;; 1) ;; *) leave ;; esac
    ;;
*)
    ui_yesno "The maintenance jobs" "$jobs

A Maia Mailguard that works already has that host. Answer yes only to move them here: then take them out of the crontab of the host that ran them, between its lines '# begin_maia_cron' and '# end_maia_cron' (docs/cronjob.txt).

Does this host run the maintenance jobs from now on?" no
    case $? in 0) cron=1 ;; 1) ;; *) leave ;; esac
    ;;
esac
[ "$cron" = 1 ] && parts="$parts cron"
# (Maia's tables are loaded by a host that has Maia's scripts: one with the
# scanner, or with the maintenance jobs)
case "$begin: $parts " in
new:*" scan "* | new:*" cron "*) [ "$db_local" = 1 ] || [ "$import_db" = keep ] || load_tables=1 ;;
*) load_tables=0 ;;
esac
case " $parts " in *" web "*) has_web=1 ;; *) has_web=0 ;; esac
# (Maia's scripts copy the old database, so a host with some)
import_elsewhere=0
case "$import_db: $parts " in
copy:*" scan "* | copy:*" cron "*) ;;
copy:*) import_db= import_elsewhere=1 ;;
esac

# The database that rescue mode kept on this host, or left empty there, for
# this install (upgrade/rescue-db.sh): used with the login it has, and
# nothing is asked. It is written down for root alone, until an install has
# used it; from then on, installer.tmpl has it.
db_kept=
import_domains=0
if [ "$db_local" = 1 ]; then
    for _k in "${MAIA_RESCUE_RECORD:-/var/backups/maia-rescue-database}" installer.tmpl; do
        [ -f "$_k" ] || continue
        if [ "$_k" = installer.tmpl ]; then grep -q '^DB_KEPT=yes' "$_k" || continue; fi
        kept_of() { sed -n "s/^$1=//p" "$_k" | head -n 1; }
        # (does it work still? A maia.conf with its login is in _kc)
        _kc=$(mktemp /tmp/maia-kept.XXXXXX) || break
        kept_conf=$_kc
        KT=$(kept_of DBTYPE) KH=$(kept_of DBSERVER) KP=$(kept_of DBPORT) KN=$(kept_of DBNAME) KU=$(kept_of DBUSER) KW=$(kept_of MAIAPASS) \
            perl -e '
                my $pg = $ENV{KT} eq "pgsql";
                my %c = (dsn => "DBI:" . ($pg ? "Pg:dbname" : "mysql:database") . "=$ENV{KN};host=$ENV{KH}" . ($ENV{KP} ne "" ? ";port=$ENV{KP}" : ""),
                         username => $ENV{KU}, password => $ENV{KW});
                for (sort keys %c) { (my $v = $c{$_}) =~ s/([\\\x27])/\\$1/g; print "\$$_ = \x27$v\x27;\n" }
                print "1;\n"' >"$_kc" 2>/dev/null
        _ke=$(db_try "$_kc")
        _ks=$?
        # (without Perl, or its database modules, which the install brings, it
        # is not known: rescue mode has just seen it work)
        command -v perl >/dev/null 2>&1 || _ks=0
        case "$_ks:$_ke" in 0:* | *"Can't locate"* | *install_driver*) ;; *) rm -f "$_kc"; continue ;; esac
        db_kept=kept
        if grep -q -e '^STATE=empty' -e '^DB_LOAD_TABLES=yes' "$_k"; then db_kept=empty; load_tables=1; fi
        db_local=0
        dbserver=$(kept_of DBSERVER); dbtype=$(kept_of DBTYPE); dbport=$(kept_of DBPORT)
        dbname=$(kept_of DBNAME); dbuser=$(kept_of DBUSER); dbpass=$(kept_of MAIAPASS)
        _w=
        for _p in $parts; do [ "$_p" = database ] || _w="$_w $_p"; done
        parts=${_w# }
        break
    done
fi

# The database
if [ "$db_kept" = kept ]; then
    ui_note "The database" "Maia's database is still on this host, as rescue mode left it: $dbname, with its users, their settings and the quarantine. This install uses it, with the login it has (the account $dbuser).

For a new and empty one, leave the installer here, run it again with --rescue, and tick \"Wipe Maia's database\"." || leave
elif [ "$db_kept" = empty ]; then
    ui_note "The database" "Rescue mode left an empty database for this install on this host: $dbname. Maia's tables are loaded into it, with the login it has (the account $dbuser)." || leave
else
dbtype=mysql
dbport=
if [ "$db_local" = 1 ]; then
    dbserver=localhost
    ui_note "The database" "The installer installs a database server on this host (MariaDB, or MySQL 8.4 on FreeBSD), makes Maia's database in it, and an account for Maia. The next questions name them." || leave
elif [ "$import_db" = keep ]; then
    dbserver=$(ask_checked ok_host "The database server" "The name or address by which this host reaches the server that the old Maia Mailguard's database, $imp_dbname, is on. It has to let this host in, with the account $imp_dbuser." "$imp_dbserver") || leave
    dbtype=$imp_dbtype dbport=$imp_dbport
else
    if [ "$begin" = new ]; then
        _dbtext="The database server Maia's database is, or is to be, on: its name or address. The database and its account have to be there already; a database that is empty gets Maia's tables."
    else
        _dbtext="The database server the other hosts use: its name or address."
    fi
    dbserver=$(ask_checked ok_host "The database server" "$_dbtext" "") || leave
    dbtype=$(ui_menu "The database server's kind" "What kind of server is $dbserver?" mysql \
        mysql "MariaDB or MySQL" \
        pgsql "PostgreSQL") || leave
    if [ "$dbtype" = pgsql ]; then _port=5432; else _port=3306; fi
    dbport=$(ask_checked ok_port "The database server's port" "The port $dbserver answers on." "$_port") || leave
    [ "$dbport" = "$_port" ] && dbport=
fi
if [ "$db_local" = 1 ]; then _okn=ok_dbname _oku=ok_dbuser; else _okn=ok_word _oku=ok_word; fi
if [ "$import_db" = keep ]; then
    dbname=$imp_dbname dbuser=$imp_dbuser
else
while :; do
    dbname=$(ask_checked "$_okn" "The database's name" "The name of Maia's database." maia) || leave
    # (not the old one itself, which is to be copied)
    if [ "$import_db" != copy ] || [ "$dbserver:$dbname:$dbtype" != "$_server:$imp_dbname:$imp_dbtype" ]; then break; fi
    ui_note "That answer cannot be used" "$dbname on $dbserver is the old Maia Mailguard's database itself. The new one is another database, which can be on the same server."
done
dbuser=$(ask_checked "$_oku" "The database account" "The account Maia uses in that database." maia) || leave
fi
while :; do
    if [ "$db_local" = 1 ]; then
        _pwtext="A password for the account $dbuser, which the installer makes. It is shown as stars as you type."
    else
        _pwtext="The password of the account $dbuser on $dbserver. It is shown as stars as you type."
    fi
    # (the old hosts' settings have it)
    if [ "$import_db" = keep ] && ok_password "$imp_dbpass"; then
        dbpass=$imp_dbpass
        break
    fi
    dbpass=$(ask_checked ok_password "The database account's password" "$_pwtext" "" secret) || leave
    # (made here: asked twice, as nothing else would show a slip)
    [ "$db_local" = 1 ] || break
    _again=$(ui_input "The password again" "The same password once more." "" secret) || leave
    [ "$dbpass" = "$_again" ] && break
    ui_note "That answer cannot be used" "The two passwords differ."
done
fi

# This host's names
_fqdn=$(hostname -f 2>/dev/null) || _fqdn=
[ -n "$_fqdn" ] || _fqdn=$(hostname 2>/dev/null)
_wasname=
if [ "$importing" = 1 ] && [ -n "$imp_mxname" ]; then
    case " $parts " in *" mx "*) _wasname=" The old mail server was $imp_mxname." ;; esac
    ( ok_fqdn "$_fqdn" ) || _fqdn=$imp_mxname
fi
fqdn=$(ask_checked ok_fqdn "This host's full name" "The name other mail servers and browsers reach this host by, with its domain.$_wasname" "$_fqdn") || leave
shost=${fqdn%%.*}
domain=${fqdn#*.}
_websrv= _wasweb=
if [ "$importing" = 1 ] && [ -n "$imp_websrv" ]; then
    _wasweb=" The old one's address was $imp_weburl."
    # (a name of its own moves along; the old host's own name does not)
    case " $import_hosts " in *" $imp_websrv "*) ;; *) _websrv=$imp_websrv ;; esac
fi
if [ "$has_web" = 1 ]; then
    websrv=$(ask_checked ok_fqdn "The web interface's name" "The name Maia's web interface is reached at, as in http://NAME/maia/. It is this host's own, unless it goes by another name for the web.$_wasweb" "${_websrv:-$fqdn}") || leave
else
    websrv=$(ask_checked ok_fqdn "The web interface's name" "The web interface is on another host. The name it is reached at, as in http://NAME/maia/: the links in the mail Maia sends point there.$_wasweb" "$_websrv") || leave
fi

# FreeBSD: something named maia in Apache's document root already, which is
# no longer served once /maia is Maia's web interface, and could be taken
# for its current files (WEB_MAIA; see docs/README-freebsd.txt)
web_maia=
_wd=/usr/local/www/apache24/data/maia
if [ "$OS" = freebsd ] && [ "$has_web" = 1 ] && { [ -e "$_wd" ] || [ -L "$_wd" ]; } \
    && ! { [ -L "$_wd" ] && [ "$(readlink "$_wd" | sed 's|/*$||')" = /usr/local/www/maia-mailguard ]; }; then
    web_maia=$(ui_menu "Something named maia is in Apache's document root" "$_wd is there already, and is not this installer's. Maia's web interface goes at http://HOST/maia/, from its own directory, /usr/local/www/maia-mailguard: what is in $_wd is no longer served then, and could be taken for Maia's current files.

Moved aside, it goes to /usr/local/www/apache24/maia.moved, which Apache does not serve." keep \
        keep "Keep it where it is" \
        move "Move it aside") || leave
fi

# The mail domain, and where filtered mail goes: for a host with the mail
# server
maildomain=
delivery=
nexthop=
mail_setup=
filter=
case " $parts " in *" mx "*) _has_mx=1 ;; *) _has_mx=0 ;; esac
# (its Postfix has OpenSSL built in, and PostgreSQL's library uses LibreSSL:
# the two got mixed up when the password is worked out, until its package was
# mended: postfix_pgsql_ok, in installer-lib.sh, looks which one there is)
if [ "$_has_mx" = 1 ] && [ "$OS" = openbsd ] && [ "$dbtype" = pgsql ] && ! postfix_pgsql_ok; then
    _go=$(ui_menu "PostgreSQL does not work for a mail server on OpenBSD yet" "OpenBSD's Postfix package, up to 3.11.8v0, crashes when it logs in to a PostgreSQL server with a password. It has to, for each message, to look up the domains that Maia filters: this host would put all mail off. A newer package mends that, and this host found none: run the installer again when there is one (\"pkg_info -Q postfix\" lists them; 3.11.8p0 has it).

Until then, use a MariaDB or MySQL server for Maia's database; or have the mail server on another system, and only the web interface here, which works with PostgreSQL." leave \
        leave "Leave the installer" \
        go "Go on all the same") || leave
    [ "$_go" = go ] || leave
fi
if [ "$_has_mx" = 1 ]; then
_olddomains=
if [ "$importing" = 1 ] && [ "$imp_domains" -gt 0 ]; then
    _olddomains=" The old mail servers took mail for $imp_domains: $(cut -f 1 "$import_in/domains" | head -n 8 | tr '\n' ' ' | sed -e 's/ $//' -e 's/ /, /g')$([ "$imp_domains" -le 8 ] || echo " and more")."
fi
maildomain=$(ask_checked ok_fqdn "The mail domain" "The domain this server takes mail for (user@DOMAIN). More domains are added later, in the web interface.$_olddomains" "$([ "$importing" = 1 ] && [ -n "$imp_maildomain" ] && echo "$imp_maildomain" || echo "$domain")") || leave
if [ "$db_local" = 1 ] || [ -n "$db_kept" ]; then _delivery=local; else _delivery=server; fi
# (a database that rescue mode kept says where that domain's mail goes now:
# that comes first, and another answer changes it there. Where it cannot be
# read, what it has stays: DB_ROUTE=keep)
_now= _nexthop= db_route=
# (where the old mail server sent it)
if [ "$importing" = 1 ] && [ "$maildomain" = "$imp_maildomain" ] && [ -n "$imp_delivery" ]; then
    _delivery=$imp_delivery _nexthop=$imp_nexthop
    if [ "$imp_delivery" = local ]; then _now=" The old mail server kept it in mailboxes of its own."; else _now=" The old mail server sent it on to ${imp_nexthop:-another mail server}."; fi
fi
if [ "$db_kept" = kept ]; then
    _now=$(maia_domain_has "$kept_conf" "$(printf '%s' "$maildomain" | tr 'A-Z' 'a-z')")
    case "$?:$_now" in
    0:=local:*) _now=" In Maia's database, which was kept, it goes to mailboxes on this host now." ;;
    0:=smtp:*)
        _delivery=server
        _nexthop=$(echo "$_now" | sed -e 's/^=smtp://' -e 's/[][]//g' -e 's/:25$//')
        # (an address of IPv6 is no answer here)
        case "$_nexthop" in *:*:*) _nexthop= ;; esac
        _now=" In Maia's database, which was kept, it goes on to ${_nexthop:-another mail server} now."
        ;;
    0:=?*) _delivery=none; _now=" In Maia's database, which was kept, its transport is ${_now#=} now." ;;
    0:= | 2:*) _now= ;;
    *) _now= db_route=keep ;;
    esac
fi
while :; do
    delivery=$(ui_menu "Where filtered mail goes" "Where does mail for $maildomain go once it is filtered?$_now Mailboxes on this host are read with IMAP or POP3, and send through port 587 or 465." "$_delivery" \
        local "To mailboxes on this host, for its system accounts" \
        server "On to another mail server, which has the mailboxes" \
        none "Leave that to me: Postfix's routing stays as it is") || leave
    # mailboxes here, with the database elsewhere: the transport, local:, is
    # kept in the database, for every Maia host that uses it
    if [ "$delivery" = local ] && [ "$db_local" = 0 ] && [ -z "$db_kept" ]; then
        ui_yesno "Mailboxes on this host, with the database elsewhere" "Maia's database is on another server, and the domain's transport, local:, is kept there: every Maia host that uses this database then delivers $maildomain to mailboxes of its own.

Mailboxes on this host all the same?" no
        case $? in
        0) ;;
        1) _delivery=server; continue ;;
        *) leave ;;
        esac
    fi
    break
done
if [ "$delivery" = server ]; then
    nexthop=$(ask_checked ok_nexthop "The mail server with the mailboxes" "That mail server's name or address, with :PORT when it is not 25." "$_nexthop") || leave
fi
# the old mail servers' other domains, on the first new host
if [ "$importing" = 1 ] && [ "$begin" = new ] && [ "$imp_domains" -gt 0 ]; then
    _list=$(awk -F '\t' -v most=12 '
        NR <= most { printf "- %s: %s\n", $1, ($2 == "here" ? "in mailboxes of the old mail server" : $2 != "" ? "to " $2 : $3 != "" ? $3 : "no route of its own") }
        END { if (NR > most) printf "- and %d more\n", NR - most }' "$import_in/domains")
    ui_yesno "The old mail servers' domains" "The old mail servers took mail for these domains, and sent it:

$_list

This host takes mail for the domains in Maia's database, and sends each one's mail where the database says. Add those that are not there, with where their mail went?" yes
    case $? in 0) import_domains=1 ;; 1) ;; *) leave ;; esac
fi
# how mail is filtered, where Maia's database is a new one: an old one has it
if [ "$begin" = new ] && [ "$delivery" != none ] && [ "$db_kept" != kept ] && [ "$import_elsewhere" = 0 ]; then
    case "$import_db" in
    copy | keep) ;;
    *)
        # (in a variable: OpenBSD's shell cannot read an apostrophe in $( ) within
        # quotes)
        _for=$maildomain
        [ "$import_domains" = 0 ] || _for="$maildomain and the old mail servers' domains"
        filter=$(ui_menu "How mail is filtered" "What is to be stopped in mail for $_for? It is kept in the quarantine, where the one it was for can look at it, and release it.

Everyone can change this for their own mail in the web interface, and an administrator for the domain." medium \
            off "Nothing: spam and viruses go through" \
            low "Viruses" \
            medium "Viruses, and spam from a score of 7" \
            high "Viruses, spam from 5, banned attachments, bad headers") || leave
        ;;
    esac
fi
# mailboxes here: a mail setup this host has of its own is kept, unless
# asked otherwise (MAIL_SETUP; mail_setup_found, installer-lib.sh)
if [ "$delivery" = local ]; then
    _found=$(mail_setup_found "$(pf_postconf_path)")
    if [ -n "$_found" ]; then
        mail_setup=$(ui_menu "This host's own mail setup" "This host has a mail setup of its own, which mailboxes here would change:
$_found

Keep it as it is, and Maia sets up only what it leaves to it; or move it aside (each file kept beside itself), for Maia's." keep \
            keep "Keep it as it is" \
            replace "Move it aside, and set up Maia's") || leave
    fi
fi
fi

# SpamAssassin: a host that gets it (one with the scanner, or with the
# maintenance jobs) is offered the release that files/spamassassin.pin
# names, built here from Apache's own download with SpamAssassin's own fixes
# since, in place of the system's package; yes as it comes. Not where
# another package installed here needs the system's, or where that is newer.
sa=
case " $parts " in
*" scan "* | *" cron "*)
    if sa_source_offered; then
        _sap=$(sa_package_version)
        _saneed=$(sa_package_needed_by | tr '\n' ' ' | sed 's/ $//')
        _satext=$(sa_offer "This system's package is SpamAssassin" "$_sap")
        _salock=
        [ -n "$(sa_packages_locked)" ] && _salock=" The package is $(sa_lock_called) on this host: with yes, the installer unlocks it, to remove it."
        if sa_source_here; then
            # a release installed this way is here already: it stays one,
            # and nothing is asked
            sa=source
            sa_here=$(sa_perl_version | cut -d ' ' -f 1)
            grep -q '^PATCH=.' "$sa_marker" && sa_here_patched=" patched"
        elif sa_package_ahead "$_sap"; then
            sa=package
        elif [ -n "$_saneed" ]; then
            ui_note "SpamAssassin" "$_satext

The installer would put Maia's in place of the package, but other packages installed here need the system's package: $_saneed. So SpamAssassin stays the system's package, without these fixes, and the system updates it.

$(sa_needed_way "$_saneed")" || leave
            sa=package
        else
            ui_yesno "SpamAssassin" "$_satext

Maia recommends it:
- It is downloaded from Apache, patched and built on this host, and uses the Perl modules of the system's packages.
- It takes the place of the system's package of SpamAssassin, which is removed. The system's updates no longer cover SpamAssassin.$_salock
- A newer one comes with a newer Maia Mailguard: running its installer again installs it.

With no, the system's package is installed, and the system updates it.

$(sa_offer_ask)" yes
            case $? in 0) sa=source ;; 1) sa=package ;; *) leave ;; esac
        fi
    fi
    ;;
esac

# --------------------------------------------------------------------------
# The summary, and the one yes that starts the install
# --------------------------------------------------------------------------
# FreeBSD: packages that are locked, which pkg would refuse to install over
# (freebsd/scripts/pkg-locks.sh)
_lockline=
if [ "$(uname)" = FreeBSD ] && pkg -N >/dev/null 2>&1; then
    _locked=$(pkg query -a '%k %n' 2>/dev/null | sed -n 's/^1 //p' | tr '\n' ' ' | sed 's/ $//')
    [ -n "$_locked" ] && _lockline="
Locked packages (pkg lock): $_locked. Those that are in the install's way are unlocked for it, and locked again."
fi
part_words() {
    _w=
    for _p in $parts; do
        case "$_p" in
        database) _w="$_w, the database" ;;
        mx) _w="$_w, the mail server" ;;
        scan) _w="$_w, the scanner" ;;
        web) _w="$_w, the web interface" ;;
        cron) _w="$_w, the maintenance jobs" ;;
        esac
    done
    printf '%s' "${_w#, }"
}
case "$dbtype" in pgsql) _kind=PostgreSQL ;; *) _kind="MariaDB or MySQL" ;; esac
if [ "$db_local" = 1 ]; then
    _dbline="made on this host: database $dbname, account $dbuser"
elif [ "$db_kept" = kept ]; then
    _dbline="the one on this host, kept as it is: $dbname ($_kind), account $dbuser"
elif [ "$db_kept" = empty ]; then
    _dbline="the empty one on this host: $dbname ($_kind), account $dbuser; Maia's tables are loaded"
else
    _dbline="$dbname on $dbserver${dbport:+, port $dbport} ($_kind), account $dbuser"
    [ "$load_tables" = 1 ] && _dbline="$_dbline; Maia's tables are loaded if it is empty"
    [ "$begin" = new ] && [ "$load_tables" = 0 ] && [ "$import_db" != keep ] && _dbline="$_dbline; Maia's tables are loaded by the first host with the mail server or the maintenance jobs"
fi
case "$import_db" in
keep) _dbline="the old Maia Mailguard's, $_dbline. Its layout is brought up to date if it is an old one, once you agree to that" ;;
copy)
    if [ "$import_from" = dump ]; then _w="the dump of the old one, $imp_dbname, exported with $imp_dump"; else _w="the old one, $imp_dbname on $_server"; fi
    if [ -n "$import_through" ]; then _w="$_w, $(import_through_words)"; fi
    _dbline="$_dbline. Copied into it: $_w"
    ;;
later) _dbline="$_dbline. It begins empty: the old one can be copied later, with ./install --import-db" ;;
esac
[ "$import_elsewhere" = 0 ] || _dbline="$_dbline. The old one is copied into it by the first host with the mail server or the maintenance jobs"
case "$delivery" in
local) _mailline="to mailboxes on this host" ;;
server) _mailline="on to $nexthop" ;;
*) _mailline="where Postfix's own settings send it" ;;
esac
case "$mail_setup" in
keep) _mailline="$_mailline; this host's own mail setup is kept" ;;
replace) _mailline="$_mailline; this host's own mail setup is moved aside" ;;
esac
case " $parts " in
*" cron "*) _cronline="
Maintenance jobs: this host runs them, from cron" ;;
*) _cronline="
Maintenance jobs: not on this host. One host only runs them." ;;
esac
_maillines=
[ "$_has_mx" = 1 ] && _maillines="
Mail domain: $maildomain
Filtered mail goes: $_mailline"
[ -z "$filter" ] || _maillines="$_maillines
Stopped in it: $(filter_words "$filter")"
case "$web_maia" in
keep) _maillines="$_maillines
$_wd: kept where it is, and no longer served" ;;
move) _maillines="$_maillines
$_wd: moved aside, to /usr/local/www/apache24/maia.moved" ;;
esac
case "$sa" in
source)
    if [ -z "${sa_here:-}" ]; then
        _saline="
SpamAssassin: $(sa_patched_fixes); it replaces $(sa_theirs "$_sap"), which is removed"
    elif [ "$(sa_source_behind)" = release ]; then
        _saline="
SpamAssassin: Maia's, as now; it moves from $sa_here to $(sa_patched_fixes)"
    elif [ "$(sa_source_behind)" = tag ]; then
        _saline="
SpamAssassin: Maia's $sa_here, as now; it is built again, and its version is $(sa_full) then"
    elif ! sa_source_current; then
        _saline="
SpamAssassin: Maia's $sa_here, as now; it is built again, patched with fixes it does not have yet"
    else
        _saline="
SpamAssassin: Maia's${sa_here_patched:-} $sa_here, as now"
    fi ;;
package) _saline="
SpamAssassin: the system's package${_sap:+ ($(sa_theirs "$_sap"))}" ;;
*) _saline= ;;
esac
# (the option --sa-add-channel: frontend/sa-channels.sh)
case " $parts " in
*" scan "* | *" cron "*)
    [ -n "${MAIA_SA_CHANNELS:-}" ] && _saline="$_saline
More rules for SpamAssassin:$MAIA_SA_CHANNELS" ;;
esac
_first="A new Maia Mailguard."
[ "$begin" = new ] || _first="One more host for a Maia Mailguard that works already."
[ "$importing" = 0 ] || _first="$_first It brings in the settings of an earlier one, from $(echo "$import_hosts" | sed 's/ /, /g')."
[ "$import_domains" = 0 ] || _maillines="$_maillines
The old mail servers' domains: added to Maia's database where they are not there"
summary="$_first

On this host: $(part_words)
Database: $_dbline
This host: $fqdn
Web interface: $( if [ "$has_web" = 1 ]; then echo "https://$websrv/maia/, and http"; else echo "on another host, http://$websrv/maia/"; fi )$_maillines$_cronline$_saline$_lockline

The install takes a while (packages, ClamAV's signatures, SpamAssassin's rules), and says what it is doing at each step.

Install Maia Mailguard on this host now?"
ui_yesno "Install Maia Mailguard?" "$summary" none
case $? in
0) ;;
*) leave ;;
esac
ui_screen_off
if [ "$importing" = 1 ]; then
    # (the connection to an old host stays, where the old database may need it)
    _stay=
    if [ "$import_db:$import_from" = copy:server ]; then _stay=$(import_ssh_for_db); fi
    import_keep "$_stay" || { fail "$import_home could not be written"; exit 1; }
fi

# installer.tmpl, which the installer reads; it holds the password
(
    umask 077
    {
        echo "HOST=$shost"
        echo "FQDN=$fqdn"
        echo "DOMAIN=$domain"
        echo "DBSERVER=$dbserver"
        echo "DBUSER=$dbuser"
        echo "DBNAME=$dbname"
        # (not echo, which reads a backslash in some shells)
        printf 'MAIAPASS=%s\n' "$dbpass"
        echo "WEBSRV=$websrv"
        echo "DBTYPE=$dbtype"
        [ -n "$dbport" ] && echo "DBPORT=$dbport"
        [ -n "$maildomain" ] && echo "MAILDOMAIN=$maildomain"
        [ -n "$delivery" ] && echo "DELIVERY=$delivery"
        [ -n "$web_maia" ] && echo "WEB_MAIA=$web_maia"
        [ -n "$nexthop" ] && echo "NEXTHOP=$nexthop"
        [ -n "$mail_setup" ] && echo "MAIL_SETUP=$mail_setup"
        [ -n "$filter" ] && echo "FILTER_LEVEL=$filter"
        [ -n "$sa" ] && echo "SPAMASSASSIN=$sa"
        echo "PARTS=$parts"
        [ "$load_tables" = 1 ] && echo "DB_LOAD_TABLES=yes"
        [ "$importing" = 1 ] && echo "IMPORT=$import_home"
        [ "$import_domains" = 1 ] && echo "IMPORT_DOMAINS=yes"
        [ -n "$import_db" ] && echo "IMPORT_DB=$import_db"
        [ "$import_db:$import_from" = copy:dump ] && echo "IMPORT_DB_FROM=dump"
        [ -n "$db_kept" ] && echo "DB_KEPT=yes"
        [ -n "$db_route" ] && [ "$delivery" != none ] && echo "DB_ROUTE=keep"
        [ "$db_local" = 1 ] && echo "DB_INSTALL"
        :
    } >installer.tmpl.new
) && mv installer.tmpl.new installer.tmpl || { fail "installer.tmpl could not be written"; exit 1; }

stage "The install's parameters (installer.tmpl)"
tmpl_show
echo
# its values, as the installer checks an unattended install's
tmpl_check || exit 1
