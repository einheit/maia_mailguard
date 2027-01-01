# frontend/import-db.sh: what an earlier Maia Mailguard's database holds, for the
# new one (./install --import and --import-db, docs/import.txt); and a database
# of an old layout that a new host is to use. Read after installer-lib.sh and
# frontend/import.sh, from the top of the source tree.
#
# installer.tmpl says what is to be done:
#
#   IMPORT_DB=copy       the old database is copied into the new one, which the
#                        install makes or has been given (maia-db-import.pl)
#   IMPORT_DB=keep       the new Maia Mailguard goes on with the old one
#   IMPORT_DB_FROM=dump  copied from the dump in what maia-export wrote, and not
#                        from the server
#
# How the old one is reached is in import_home/old-database, as maia-export
# writes it. Where its server does not let this host in, it is read through ssh to
# an old host that it lets in, if one is reached that way (frontend/
# import-ssh.sh).
import_old=$import_home/old-database
# where a dump goes before a layout is brought up to date
db_dump_dir=${MAIA_DUMP_DIR:-/var/backups}

# import_old_write TYPE HOST PORT NAME USER PASSWORD FILE
import_old_write() {
    ( umask 077; printf 'type\t%s\nhost\t%s\nport\t%s\nname\t%s\nuser\t%s\npassword\t%s\n' "$1" "$2" "$3" "$4" "$5" "$6" >"$7" )
}
# import_old_is: the old database, for people
import_old_is() {
    _ov() { sed -n "s/^$1$import_tab//p" "$import_old" | head -n 1; }
    _ot=PostgreSQL
    [ "$(_ov type)" = pgsql ] || _ot="MySQL or MariaDB"
    if [ -n "$(_ov through)" ]; then _ot="$_ot; $(import_through_words)"; fi
    echo "$(_ov name) on $(_ov host) ($_ot)"
}
# import_dump: the dump in what was exported, as a file in import_home. Status 1,
# with $problem.
import_dump() {
    if [ -s "$import_home/database.sql.gz" ]; then return 0; fi
    _dh=
    for _d in $(cd "$import_home" && ls); do
        if [ -s "$import_home/$_d/archive" ]; then _dh=$_d; break; fi
    done
    [ -n "$_dh" ] || { problem="there is no dump of the database in what was exported"; return 1; }
    _da=$(cat "$import_home/$_dh/archive")
    [ -f "$_da" ] || { problem="$_da, which has the dump of the database, is not there any more"; return 1; }
    rm -rf "$import_home/.dump"
    mkdir "$import_home/.dump" || return 1
    # (it was looked at when it was unpacked; it is again, as it may be another)
    if ! gzip -dc <"$_da" | tar tf - 2>/dev/null | awk '("/" $0 "/") ~ /\/\.\.\// || /^\// { bad = 1 } END { exit bad }' \
        || gzip -dc <"$_da" | tar tvf - 2>/dev/null | grep -v '^[-d]' >/dev/null \
        || ! ( cd "$import_home/.dump" && gzip -dc <"$_da" | tar xf - ); then
        rm -rf "$import_home/.dump"
        problem="$_da could not be unpacked in $import_home"
        return 1
    fi
    mv "$import_home/.dump"/*/database.sql.gz "$import_home/database.sql.gz"
    rm -rf "$import_home/.dump"
    chmod 600 "$import_home/database.sql.gz"
}
# import_db_tool CONF ARGS: maia-db-import.pl on the old database and the one in
# CONF
import_db_tool() {
    _ic=$1
    shift
    if [ "${import_from:-server}" = dump ]; then
        import_dump || { echo "report status=no-source"; echo "report error=$problem"; return 1; }
        set -- "$@" --dump "$import_home/database.sql.gz"
    fi
    # (through ssh, its server is at a port of this host)
    {
        cat "$import_old"
        if [ -n "${import_port:-}" ]; then printf 'host\t127.0.0.1\nport\t%s\n' "$import_port"; fi
    } | perl maia_scripts/maia-db-import.pl --config "$_ic" "$@"
}
import_found() { sed -n "s/^report $1=//p" "$import_home/.look" | head -n 1; }
# import_db_report LABEL CONF ARGS: what import_db_tool says of the old database,
# in import_home/.look (import_found). Where its server does not let this host
# in, it is gone through ssh for, if that can be.
import_db_report() {
    _rl=$1
    shift
    import_port=
    if [ "${import_from:-server}" != dump ] && [ -n "$(import_old_value through)" ]; then
        import_through || { import_through_failed; return; }
    fi
    behind "$_rl" import_db_tool "$@" >"$import_home/.look" 2>&1
    [ "$(import_found status)" = unreachable ] || return 0
    if [ -n "$import_port" ]; then
        import_through_named
        ! import_through_shut || import_through_failed
        return 0
    fi
    _rh=$(import_ssh_for_db) || return 0
    _rw=$(import_found error)
    import_through_on "$_rh"
    warn "it cannot be read straight from $(import_old_value host): $_rw"
    echo "It is tried $(import_through_words)."
    if import_through; then
        behind "$_rl" import_db_tool "$@" >"$import_home/.look" 2>&1
        import_through_named
        [ "$(import_found status)" = unreachable ] || return 0
        # (it was reached, and it is the server that says no)
        if ! import_through_shut; then import_through_off; return 0; fi
    fi
    # (the next time, the straight way is tried first again)
    problem="$_rw. And through ssh: $problem"
    import_through_off
    import_through_failed
}
# import_through_named: what was said of this end of the way is said of the server
import_through_named() {
    sed -e "s/127\\.0\\.0\\.1:$import_port/$_tt:$_tp/g" -e "s/\"127\\.0\\.0\\.1\", port $import_port/\"$_tt\", port $_tp/g" "$import_home/.look" >"$import_home/.look.new"
    mv -f "$import_home/.look.new" "$import_home/.look"
}
import_through_failed() { printf 'report status=unreachable\nreport error=%s\n' "$(printf '%s' "$problem" | tr '\n' ' ')" >"$import_home/.look"; }
# import_db_have_dump: can a dump be used where the server cannot? One that was
# exported, or one that is made now, on an old host that is reached over ssh.
# In words, for a question.
import_db_have_dump() {
    if ls "$import_home"/*/archive >/dev/null 2>&1; then echo "use the dump that was exported (d)"
    elif import_ssh_for_db >/dev/null; then echo "have a dump made on $(import_ssh_for_db), and copy that (d)"
    fi
}
import_db_use_dump() {
    if ! ls "$import_home"/*/archive >/dev/null 2>&1; then
        _uh=$(import_ssh_for_db) || return 1
        _ui=$import_in
        import_in=$import_home
        import_ssh_dump "$_uh"
        _us=$?
        import_in=$_ui
        [ "$_us" = 0 ] || { fail "$problem"; return 1; }
    fi
    import_from=dump
}
# import_how_in: what lets this host in, as maia-export wrote it on the old
# database's host
import_how_in() {
    for _d in $(cd "$import_home" && ls); do
        [ -f "$import_home/$_d/database-access.txt" ] || continue
        echo
        sed 's/^/  /' "$import_home/$_d/database-access.txt"
        break
    done
}

# import_db_look: before anything of Maia's is set up: does the old database
# answer, and is it one that can be copied?
import_db_look() {
    import_wanted || return 0
    [ "$(tmpl IMPORT_DB)" = copy ] || return 0
    [ -s "$import_old" ] || return 0
    import_from=$(tmpl IMPORT_DB_FROM)
    stage "Looking at the old Maia Mailguard's database: $(import_old_is)"
    while :; do
        import_db_report "Reading what it holds" none --report --source-only
        if [ "$(import_found status)" = ok ]; then
            [ -z "$import_port" ] || ok "it is read $(import_through_words)"
            ok "it can be read: $(import_found source_version), with $(import_found source_accounts) accounts, $(import_found source_mails) messages and $(import_found source_mb) MB"
            rm -f "$import_home/.look"
            return 0
        fi
        _why=$(import_found error)
        [ -n "$_why" ] || _why=$(tail -n 3 "$import_home/.look")
        fail "it cannot be copied: $_why"
        if [ "$(import_found status)" = unreachable ] && [ -z "$(import_old_value through)" ]; then import_how_in; fi
        rm -f "$import_home/.look"
        if [ "$UNATTENDED" = 1 ]; then
            import_ssh_close
            fail "unattended install: nothing of Maia's configuration is installed yet. Put it"
            fail "right, or leave IMPORT_DB out of installer.tmpl, and copy later (--import-db)"
            exit 1
        fi
        echo
        _dm=
        if [ "$import_from" != dump ]; then _dm=$(import_db_have_dump); fi
        [ -z "$_dm" ] || _dm=" $_dm,"
        ask "Try again (t),$_dm go on and copy it later, with ./install --import-db (l), or stop (s)? [t]"
        read -r _a || _a=s
        case "$_a" in
        d | D) if [ -n "$_dm" ] && import_db_use_dump; then tmpl_set IMPORT_DB_FROM dump; fi ;;
        l | L)
            tmpl_set IMPORT_DB later
            import_ssh_close
            warn "going on without it: this Maia Mailguard starts with an empty database"
            return 0
            ;;
        s | S)
            import_ssh_close
            fail "stopped: nothing of Maia's configuration is installed yet"
            exit 1
            ;;
        esac
    done
}

# import_sa_user: the name that SpamAssassin files its data under here
import_sa_user() {
    _iu=$(sed -n 's/^[[:space:]]*bayes_sql_override_username[[:space:]][[:space:]]*//p' "$cron_sa/10_maia_bayes.cf" 2>/dev/null | head -n 1)
    echo "${_iu:-$cron_account}"
}
# import_db_copy CONF [replace]: all of it, into the database in CONF. What was
# done is in import_home/database-copy.txt.
import_db_copy() {
    _cc=$1
    set -- --copy --keep-routes --sa-user "$(import_sa_user)"
    [ "${2:-}" != replace ] && [ "${import_replace:-0}" = 0 ] || set -- "$@" --replace
    behind "Copying it (a large quarantine takes a while)" import_db_tool "$_cc" "$@" >"$import_home/database-copy.txt" 2>&1
    _cs=$?
    chmod 600 "$import_home/database-copy.txt"
    return "$_cs"
}
# import_db_copied: what was copied, in a line
import_db_copied() {
    awk '$1 == "maia_users" { u = $2 } $1 == "maia_mail" { m = $2 } $1 == "maia_domains" { d = $2 }
        END { printf "%s accounts (with one for each domain and one for all), %s domains, %s messages", u + 0, d + 0, m == "" ? 0 : m }' "$import_home/database-copy.txt"
}
# import_db_install: during the install: the tables are there, and maiad has not
# started yet
import_db_install() {
    [ "$(tmpl IMPORT_DB)" = copy ] && [ -s "$import_old" ] || return 0
    import_from=$(tmpl IMPORT_DB_FROM)
    stage "Copying the old Maia Mailguard's database: $(import_old_is)"
    echo "It is only read from. The old hosts can work on."
    import_port=
    if [ "$import_from" != dump ] && ! import_through; then
        printf '%s\n' "$problem" >"$import_home/database-copy.txt"
        ( exit 1 )
    else
        import_db_copy maia.conf
    fi
    _cs=$?
    import_ssh_close
    case "$_cs" in
    0) ok "copied: $(import_db_copied)" ;;
    2)
        ok "copied: $(import_db_copied)"
        warn "but some rows were left out, as the new database refused them:"
        sed -n '/^Left out/,/^[A-Z]/p' "$import_home/database-copy.txt" | sed 1d | grep '^  '
        ;;
    *)
        if grep 'of its own already, which would go' "$import_home/database-copy.txt" >/dev/null; then
            ok "the new database has accounts already: another new host copied it, or it is in use. It stays as it is"
            tmpl_set IMPORT_DB done
            return 0
        fi
        fail "it was not copied, and the new database is empty:"
        tail -n 3 "$import_home/database-copy.txt" | sed 's/^/  /'
        warn "The install goes on. ./install --import-db copies it once this is put right."
        printf '%s\n' "The old database was NOT copied: $(tail -n 1 "$import_home/database-copy.txt")" >"$import_home/db-failed"
        import_note "The old database was NOT copied: $(tail -n 1 "$import_home/database-copy.txt")"
        import_note ""
        return 0
        ;;
    esac
    rm -f "$import_home/db-failed"
    date '+%Y-%m-%d %H:%M' >"$import_home/db-copied"
    import_note "The old database, $(import_old_is), was copied: $(import_db_copied). database-copy.txt has the list."
    import_note ""
    import_names
}
# import_db_settings: a database that is gone on with has the old host's system
# settings. Those that name what is not here, its mail server and the files of
# its templates, become this host's, and so does the limit of a message's size
# that every old Maia had. (A copy has this host's from the start.)
import_db_settings() {
    [ "$(tmpl IMPORT_DB)" = keep ] || return 0
    _tf=$(dirname "$cron_scripts")/templates
    _sv() {
        perl -MDBI -e '
            our ($dsn, $username, $password);
            do "./maia.conf";
            my $dbh = DBI->connect($dsn, $username, $password, { PrintError => 0, RaiseError => 0 }) or exit 1;
            my ($n, @new) = @ARGV;
            if (@new) { exit(defined $dbh->do("UPDATE maia_config SET $n = ? WHERE id = 0", undef, @new) ? 0 : 1) }
            my ($v) = $dbh->selectrow_array("SELECT $n FROM maia_config WHERE id = 0");
            print defined $v ? $v : "";' "$@" 2>/dev/null
    }
    _sh=$(_sv smtp_server) || return 0
    _sp=$(_sv smtp_port)
    _cg=
    case "$_sh" in
    "" | localhost | 127.* | ::1) ;;
    *)
        if has_part mx && import_port_closed "$_sh" "${_sp:-25}"; then
            _sv smtp_server localhost && _sv smtp_port 10025 && _cg="the mail server that Maia's own mail goes through was $_sh:$_sp, which does not answer; it is this host's now"
        fi
        ;;
    esac
    for _k in reminder newuser; do
        _sf=$(_sv "${_k}_template_file")
        if [ -n "$_sf" ] && [ ! -f "$_sf" ] && [ "$_sf" != "$_tf/$_k.tpl" ]; then
            _sv "${_k}_template_file" "$_tf/$_k.tpl" && _cg="$_cg${_cg:+
}the template $_sf is $_tf/$_k.tpl now"
        fi
    done
    # (1 MB until 1.0.6, which nobody chose; Postfix takes 25 MB here)
    if has_part mx && [ "$(_sv size_limit)" = 1000000 ]; then
        _sv size_limit "$maia_message_size" && _cg="$_cg${_cg:+
}mail of up to 25 MB is scanned: the limit was 1 MB, as every old Maia had it"
    fi
    [ -n "$_cg" ] || return 0
    ok "the database's system settings fit this host: its mail server, templates and message size"
    import_note "In the database's system settings:"
    echo "$_cg" | while read -r _l; do import_note "  $_l"; done
    import_note ""
}
# import_names: accounts that are named after the part of the address before
# the @, in a database that was copied, with mailboxes on this host: people
# log in by that name still (names_as_database, installer-lib.sh)
import_names() {
    [ "$(delivery)" = local ] || return 0
    names_as_database
    _in=$(maia_short_names maia.conf 2>/dev/null) || return 0
    [ "$_in" = 0 ] || [ ! -f "$(maia_conf_dir)/maia.conf" ] || maia_names_type 0 "$(maia_conf_dir)/maia.conf"
}

# --------------------------------------------------------------------------
# A database that is there already: its layout
# --------------------------------------------------------------------------
# db_layout_tool ACTION: maiadbtool.pl on the database in ./maia.conf
db_layout_tool() {
    _lt=$(mktemp /tmp/maia-layout.XXXXXX) || return 1
    sed "s|\"/etc/maia/maia.conf\"|\"$PWD/maia.conf\"|" maia_scripts/maiadbtool.pl >"$_lt"
    perl "$_lt" "$1"
    _ls=$?
    rm -f "$_lt"
    return "$_ls"
}
# db_layout_ready: a database that this host is to use has this version's
# layout; or it gets it now, once that is agreed to, with a dump first: before
# anything of Maia's is set up here. Stops the install otherwise.
db_layout_ready() {
    _lo=$(mktemp /tmp/maia-layout-said.XXXXXX) || return 0
    behind "Reading the database's layout" db_layout_tool --check-layout >"$_lo" 2>&1
    _st=$?
    if [ "$_st" = 0 ]; then
        ok "its layout is the current one"
        rm -f "$_lo"
        return 0
    fi
    if [ "$_st" != 2 ] || ! grep 'upgrade-layout would make these changes' "$_lo" >/dev/null; then
        # (it could not be looked at: ./install --check does so at the end)
        if ! grep -e 'In the way of the upgrade' -e 'or later is needed' "$_lo" >/dev/null; then
            warn "its layout could not be looked at: $(grep . "$_lo" | tail -n 1 | cut -c1-200)"
            rm -f "$_lo"
            return 0
        fi
        sed 's/^/  /' "$_lo"
        rm -f "$_lo"
        fail "the database cannot be used as it is (above). Nothing of Maia's configuration is"
        fail "installed yet, and the database is as it was."
        if import_wanted; then
            fail "Run the installer again, and have it copied into a new one (IMPORT_DB=copy)."
        fi
        exit 1
    fi
    warn "The database has the layout of an older Maia Mailguard. This version needs it"
    warn "brought up to date:"
    sed -e '/upgrade-layout would make/,$d' -e 's/^/  /' "$_lo"
    rm -f "$_lo"
    echo
    echo "That changes the database where it is, for every host that uses it. Old hosts"
    echo "cannot work with it any more after that. Before you agree, stop maiad, the web"
    echo "interface and the maintenance jobs on all of them."
    if import_wanted; then
        echo "(The other way leaves it as it is: stop here, run the installer again, and have"
        echo "the old database copied into a new one.)"
    fi
    db_layout_dump_plan
    if [ "$UNATTENDED" = 1 ]; then
        if ! grep -q -x -e UPGRADE_DB -e 'UPGRADE_DB=.*' installer.tmpl; then
            fail "unattended install, and installer.tmpl has no line UPGRADE_DB: stopped. Nothing"
            fail "was changed in the database, and nothing of Maia's configuration is installed yet"
            exit 1
        fi
        if [ -n "$_nodump" ] && ! grep -q -x 'UPGRADE_DB=nodump' installer.tmpl; then
            fail "$_nodump: stopped. (With a line UPGRADE_DB=nodump"
            fail "it is upgraded without a dump.) Nothing was changed in the database"
            exit 1
        fi
        _la=u
        [ -n "$_nodump" ] || _la=d
    else
        db_layout_ask
    fi
    if [ "$_la" = d ]; then
        db_layout_dump
        case $? in
        0) ;;
        *)
            [ "$UNATTENDED" != 1 ] || { fail "stopped: nothing was changed in the database"; exit 1; }
            _nodump="the dump failed"
            db_layout_ask
            ;;
        esac
    fi
    stage "Bringing the database's layout up to date"
    echo "(with a large quarantine this takes a while)"
    if ! db_layout_tool --upgrade-layout; then
        fail "that stopped: see above. Nothing of Maia's configuration is installed yet."
        [ -z "${db_dump_file:-}" ] || db_layout_back
        exit 1
    fi
    ok "the database has the current layout"
    [ -z "${db_dump_file:-}" ] || db_layout_back
}
# db_layout_facts: the database in maia.conf: _db_type _db_host _db_port _db_name
# _db_user _db_pass, from installer.tmpl
db_layout_facts() {
    _db_type=$(db_type) _db_host=$(tmpl DBSERVER) _db_port=$(db_port) _db_name=$(tmpl DBNAME) _db_user=$(tmpl DBUSER) _db_pass=$(tmpl MAIAPASS)
}
# db_layout_dump_plan: whether a dump can be made here: how large the database
# is, and what room there is. _nodump says why not.
db_layout_dump_plan() {
    db_layout_facts
    _nodump=
    _f=$(mktemp /tmp/maia-facts.XXXXXX) || return 0
    ( umask 077; printf 'type\t%s\nhost\t%s\nport\t%s\nname\t%s\nuser\t%s\npassword\t%s\n' "$_db_type" "$_db_host" "$_db_port" "$_db_name" "$_db_user" "$_db_pass" >"$_f" )
    _mb=$(perl maia_scripts/maia-db-import.pl --report --source-only <"$_f" 2>/dev/null | sed -n 's/^report source_mb=\([0-9]*\).*/\1/p')
    rm -f "$_f"
    mkdir -p "$db_dump_dir"
    _free=$(df -Pk "$db_dump_dir" 2>/dev/null | awk 'NR == 2 { print int($4 / 1024) }')
    echo
    echo "A dump of the database first is the only way back. The database has ${_mb:-an unknown number of} MB."
    echo "The dump goes to $db_dump_dir on this host, which has ${_free:-?} MB free. It is"
    echo "compressed, but with a large quarantine it can take gigabytes, and a long time."
    if [ -n "$_mb" ] && [ -n "$_free" ] && [ "$_free" -lt "$_mb" ]; then
        _nodump="there may not be room for the dump in $db_dump_dir"
        return 0
    fi
    db_dump_tool || _nodump="this host has no program that makes a dump of it ($_dump_wanted)"
}
# db_dump_tool: _dump_tool, installed where a Linux system comes without
db_dump_tool() {
    _dump_tool=
    if [ "$_db_type" = pgsql ]; then _dump_wanted=pg_dump; else _dump_wanted="mariadb-dump mysqldump"; fi
    for _t in $_dump_wanted; do if command -v "$_t" >/dev/null 2>&1; then _dump_tool=$_t; return 0; fi; done
    [ "$(uname -s)" = Linux ] || return 1
    case "$_db_type" in
    pgsql) _pa="postgresql-client" _pd="postgresql" _pp="postgresql" ;;
    *) _pa="mariadb-client" _pd="mariadb" _pp="mariadb-clients" ;;
    esac
    if command -v apt-get >/dev/null 2>&1; then DEBIAN_FRONTEND=noninteractive apt-get install -y -q $_pa
    elif command -v dnf >/dev/null 2>&1; then dnf install -y -q $_pd
    elif command -v pacman >/dev/null 2>&1; then pacman -S --noconfirm --needed $_pp
    fi >/dev/null 2>&1
    for _t in $_dump_wanted; do if command -v "$_t" >/dev/null 2>&1; then _dump_tool=$_t; return 0; fi; done
    return 1
}
# db_layout_ask: what to do, as _la: d (a dump, then upgrade) or u (upgrade
# without one). Stops the install where that is the answer.
db_layout_ask() {
    while :; do
        echo
        if [ -z "$_nodump" ]; then
            ask "Make the dump, then upgrade (d), upgrade without a dump (u), or stop (s)? [s]"
        else
            warn "No dump can be made from here: $_nodump."
            echo "You can make one on the database server itself, now, while this waits:"
            if [ "$_db_type" = pgsql ]; then echo "    pg_dump -Fc $_db_name >$_db_name.pgdump"
            else echo "    mysqldump --single-transaction --hex-blob $_db_name | gzip >$_db_name.sql.gz"; fi
            ask "Try again (d), I have a dump, or need none: upgrade (u), or stop (s)? [s]"
        fi
        read -r _la || _la=s
        case "$_la" in
        u | U)
            ask "Without a dump made here there is no way back from here. Type upgrade to go on:"
            read -r _w || _w=
            if [ "$_w" = upgrade ]; then _la=u; return 0; fi
            ;;
        d | D)
            if [ -z "$_nodump" ]; then _la=d; return 0; fi
            db_layout_dump_plan
            if [ -z "$_nodump" ]; then _la=d; return 0; fi
            ;;
        *)
            fail "stopped: nothing was changed in the database, and nothing of Maia's"
            fail "configuration is installed yet"
            exit 1
            ;;
        esac
    done
}
# db_layout_dump: the dump, as db_dump_file
db_layout_dump() {
    db_layout_facts
    db_dump_file=$db_dump_dir/maia-database-$(date +%Y%m%d-%H%M%S)
    if [ "$_db_type" = pgsql ]; then db_dump_file=$db_dump_file.pgdump; else db_dump_file=$db_dump_file.sql.gz; fi
    stage "A dump of the database: $db_dump_file"
    behind "Dumping the database" db_layout_dump_run "$db_dump_file" 2>"$db_dump_file.said"
    _ds=$?
    if [ "$_ds" != 0 ] || [ ! -s "$db_dump_file" ]; then
        fail "the dump failed: $(tail -n 2 "$db_dump_file.said" | tr '\n' ' ')"
        rm -f "$db_dump_file" "$db_dump_file.said"
        db_dump_file=
        return 1
    fi
    rm -f "$db_dump_file.said"
    ok "dumped the database: $(du -k "$db_dump_file" | awk '{ printf "%d", ($1 + 1023) / 1024 }') MB"
}
db_layout_dump_run() {
    (
        umask 077
        if [ "$_db_type" = pgsql ]; then
            PGPASSWORD=$_db_pass pg_dump -Fc -h "$_db_host" -p "$_db_port" -U "$_db_user" -f "$1" "$_db_name"
        else
            # (its status, and not gzip's)
            { { MYSQL_PWD=$_db_pass "$_dump_tool" --single-transaction --quick --hex-blob --no-tablespaces -h "$_db_host" -P "$_db_port" -u "$_db_user" "$_db_name" \
                || echo "the dump program stopped" >"$1.failed"; } | gzip >"$1"; }
            if [ -f "$1.failed" ]; then rm -f "$1.failed"; exit 1; fi
        fi
    )
}
# db_layout_back: how the dump is put back
db_layout_back() {
    if [ "$_db_type" = pgsql ]; then
        _back="pg_restore --clean --if-exists --no-owner -h $_db_host -p $_db_port -U $_db_user -d $_db_name $db_dump_file"
        # (a dump made with PostgreSQL 17's programs sets transaction_timeout,
        # which an older server does not know: pg_restore reports an error)
        if [ "$(pg_dump --version 2>/dev/null | sed 's/^[^0-9]*\([0-9]*\).*/\1/')" -ge 17 ] 2>/dev/null \
            && [ "$(PGPASSWORD=$_db_pass psql -X -A -t -h "$_db_host" -p "$_db_port" -U "$_db_user" -c 'SHOW server_version_num' "$_db_name" 2>/dev/null)" -lt 170000 ] 2>/dev/null; then
            _back="pg_restore --clean --if-exists --no-owner -f - $db_dump_file | grep -v '^SET transaction_timeout' | psql -q -h $_db_host -p $_db_port -U $_db_user -d $_db_name"
        fi
    else
        case "$_dump_tool" in mariadb-dump) _cl=mariadb ;; *) _cl=mysql ;; esac
        _back="gunzip -c $db_dump_file | $_cl -h $_db_host -P $_db_port -u $_db_user -p $_db_name"
    fi
    echo "The way back, should you need it, with maiad stopped on every host that uses the"
    echo "database. It asks for the database account's password, and puts the database back"
    echo "as it was before: what came since is lost then."
    echo
    echo "  $_back"
    if import_wanted; then
        printf '%s\n' "The database's layout was brought up to date. The way back:" "  $_back" "" >"$import_home/db-back"
    fi
}
