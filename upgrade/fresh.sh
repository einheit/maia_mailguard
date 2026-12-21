# upgrade/fresh.sh: starting over, for an installer run with --fresh (or
# MAIA_INSTALL_FRESH=1). What Maia has on this host is moved aside and its
# database cleared, so that the installer then installs as on a new host.
# Read by upgrade/maia-upgrade.sh --fresh, once it has found what this host
# has (has_scanner, has_web, has_scripts, old_package, old_layout, legacy and
# the paths); see "Starting over" in docs/upgrade.txt.
#
# It shows what is here, and nothing changes until it is confirmed by typing
# a word, not y:
#
#   fresh                Maia's configuration, scripts, templates and web
#                        interface move to /var/backups/maia-fresh-DATE
#                        (but for the TLS certificate and key in its
#                        configuration folder's tls/, which Postfix and
#                        Dovecot use: they stay where they are);
#                        maiad stops; the FreeBSD package from before 1.05 is
#                        removed; and Maia's database and its account are
#                        dropped from the database server on this host, when
#                        root can log in to it (a dump first, if asked for).
#   erase all databases  only when that server cannot be used as it is: it
#                        does not start, root cannot log in to it, its data is
#                        here without a server, or its packages are in the way
#                        of what the installer installs (db_conflict, in
#                        installer-lib.sh: on FreeBSD a MariaDB or other
#                        MySQL client, beside the one Maia's Perl driver
#                        needs; on Debian and Ubuntu MySQL's or Percona's
#                        server, beside MariaDB's). Its data folder is renamed
#                        beside itself, every database in it with it (they are
#                        listed first), and those packages are removed. The
#                        installer then installs or starts a server with an
#                        empty data folder.
#
# A database on another host, or a PostgreSQL one, is left as it is.
#
# Unattended (MAIA_INSTALL_UNATTENDED=1): --fresh or MAIA_INSTALL_FRESH=1
# stands for the first word; MAIA_INSTALL_FRESH_DBSERVER=erase for the
# second, and without it that case stops with nothing changed;
# MAIA_INSTALL_FRESH_DUMP=1 dumps Maia's database first.

fresh_dir=/var/backups/maia-fresh-$(date +%Y%m%d-%H%M%S)

# fresh_word WORD TEXT: the TEXT, and the WORD typed to go on
fresh_word() {
    ask "$2 Type \"$1\" to go on, anything else stops:"
    read -r _answer || _answer=
    [ -t 0 ] || echo
    [ "$_answer" = "$1" ]
}
# fresh_sql SQL: SQL as the database server's root, on this host, the way the
# installers reach it: without a password (the Unix socket, or root's
# ~/.my.cnf), or with installer.tmpl's ROOTPASS, which the OpenBSD and
# NetBSD installers use (given here in an option file, not on the command
# line, where ps shows it)
fresh_cnf=
_rp=$(sed -n 's/^ROOTPASS=//p' installer.tmpl 2>/dev/null | tail -n 1)
if [ -n "$_rp" ]; then
    fresh_cnf=$tmp/fresh-root.cnf
    ( umask 077
      printf '[client]\nuser=root\npassword="%s"\n' "$(printf '%s' "$_rp" | sed 's/\\/\\\\/g; s/"/\\"/g')" >"$fresh_cnf" )
fi
# fresh_root PROGRAM ARG...: runs a client program as root, in the same way
fresh_root() {
    _p=$1
    shift
    if [ -n "$fresh_cnf" ]; then "$_p" --defaults-extra-file="$fresh_cnf" "$@"; else "$_p" -u root "$@"; fi
}
fresh_sql() {
    fresh_root db_client -N -B -e "$1" </dev/null 2>/dev/null
}
fresh_login() {
    [ "$(fresh_sql 'SELECT 1')" = 1 ]
}
# fresh_server ACTION: start or stop the database server on this host
fresh_server() {
    case "$OS" in
    freebsd) service mysql-server "one$1" ;;
    openbsd) rcctl "$1" mysqld ;;
    netbsd)
        for _s in mariadb mysqld; do
            [ -x "/etc/rc.d/$_s" ] && { "/etc/rc.d/$_s" "force$1"; return; }
        done
        return 1
        ;;
    *)
        for _s in mariadb mysql mysqld; do
            if systemctl cat "$_s.service" >/dev/null 2>&1; then
                systemctl "$1" "$_s.service"
                return
            fi
        done
        return 1
        ;;
    esac
}
# fresh_server_running: by the processes' programs, as ps shows them (pgrep
# -x mariadbd did not find NetBSD's, started by mariadbd-safe)
fresh_server_running() {
    ps -A -o args 2>/dev/null | awk '{ print $1 }' | grep -q -E '(^|/)(mariadbd|mysqld)$'
}
# fresh_quote TEXT: TEXT as an SQL string, fresh_ident TEXT as a name
fresh_quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/''/g")"; }
fresh_ident() { printf '`%s`' "$(printf '%s' "$1" | sed 's/`/``/g')"; }

# ------------------------------------------------------- what Maia has here

stage "Starting over (--fresh): what is here"

if [ "$legacy" = 1 ]; then
    fail "Maia is installed here as before 1.05, laid out by hand: --fresh does not"
    fail "know all of its places. sh upgrade/maia-upgrade.sh --find shows them; move"
    fail "them away yourself, or upgrade it (the installer without --fresh). Nothing changed."
    exit 1
fi

# Maia's folders, each once (a folder inside one listed already goes with it)
: >"$tmp/fresh-move"
for _d in "$conf_dir" "$scripts_dir" "$templates_dir" "$web_dir"; do
    [ -e "$_d" ] || continue
    _in=0
    while read -r _m; do
        case "$_d/" in "$_m"/*) _in=1 ;; esac
    done <"$tmp/fresh-move"
    [ "$_in" = 1 ] || echo "$_d" >>"$tmp/fresh-move"
done
if [ "$old_layout" = 1 ] && [ -d /usr/local/etc/maia ]; then
    echo /usr/local/etc/maia >>"$tmp/fresh-move"
fi
if [ -s "$tmp/fresh-move" ]; then
    echo "Maia's folders:"
    sed 's/^/  /' "$tmp/fresh-move"
else
    echo "Maia's folders: none"
fi
# the TLS certificate and key that Postfix and Dovecot use (mailboxes on this
# host), perhaps a real one put there: they stay where they are
fresh_tls=0
[ -d "$conf_dir/tls" ] && grep -q -x -F "$conf_dir" "$tmp/fresh-move" && fresh_tls=1 \
    && echo "The TLS certificate and key in $conf_dir/tls stay where they are: Postfix and Dovecot use them."
[ "$old_package" = 1 ] && echo "The maia package from before 1.05 ($(pkg query '%n-%v' maia 2>/dev/null))"
fresh_maiad=0
maiad_running && fresh_maiad=1 && echo "maiad runs"
if [ -n "$web_left" ] && [ "$web_left" != "$web_dir" ]; then
    echo "A web interface from before 1.05 in $web_left is left as it is."
fi

# The database it used: maia.conf's, else config.php's, else installer.tmpl's
db_driver=mysql; db_host=; db_db=; db_user=
for _c in "$conf_dir/maia.conf" /usr/local/etc/maia/maia.conf; do
    [ -f "$_c" ] || continue
    perl -e '
        our ($dsn, $username); do $ARGV[0];
        my ($driver, $rest) = ($dsn // "") =~ /^dbi:(\w+):(.*)$/i or exit 1;
        my %a;
        if ($rest =~ /=/) {
            %a = map { /^([^=]+)=(.*)$/ ? (lc($1), $2) : () } split(/;/, $rest);
            $a{database} //= $a{dbname} // $a{db};
        } else {
            @a{qw(database host)} = split(/:/, $rest);
        }
        for (["driver", lc $driver], ["db", $a{database}], ["host", $a{host}], ["user", $username]) {
            (my $v = $_->[1] // "") =~ s/\x27/\x27\\\x27\x27/g;
            print "db_$_->[0]=\x27$v\x27\n";
        }' "$_c" >"$tmp/fresh-db" 2>/dev/null && . "$tmp/fresh-db" && break
done
if [ -z "$db_db" ] && [ -f "$web_dir/config.php" ]; then
    _dsn=$(sed -n "s/^[[:space:]]*\$maia_sql_dsn[[:space:]]*=[[:space:]]*['\"]\([^'\"]*\)['\"].*/\1/p" "$web_dir/config.php" | tail -n 1)
    case "$_dsn" in
    *:*=*)
        db_driver=${_dsn%%:*}
        db_host=$(printf '%s\n' "${_dsn#*:}" | tr ';' '\n' | sed -n 's/^host=//p')
        db_db=$(printf '%s\n' "${_dsn#*:}" | tr ';' '\n' | sed -n 's/^dbname=//p')
        db_user=$(sed -n "s/^[[:space:]]*\$maia_dbuser[[:space:]]*=[[:space:]]*['\"]\([^'\"]*\)['\"].*/\1/p" "$web_dir/config.php" | tail -n 1)
        ;;
    esac
fi
if [ -z "$db_db" ] && [ -f installer.tmpl ]; then
    db_host=$(sed -n 's/^DBSERVER=//p' installer.tmpl | tail -n 1)
    db_db=$(sed -n 's/^DBNAME=//p' installer.tmpl | tail -n 1)
    db_user=$(sed -n 's/^DBUSER=//p' installer.tmpl | tail -n 1)
fi
: "${db_db:=maia}" "${db_user:=maia}"
case "$db_driver" in mariadb) db_driver=mysql ;; esac
db_local=0
case "$db_host" in
''|localhost|127.0.0.1|::1|"$(hostname)"|"$(hostname -s 2>/dev/null)") db_local=1 ;;
esac

# The database server on this host: its program, whether root can log in to
# it (it is started for that if it is not running), its data folder, and on
# FreeBSD the client packages that cannot stay beside the one Maia's Perl
# driver needs (db_conflict, in installer-lib.sh)
server_bin=
for _d in /usr/sbin /usr/libexec /usr/local/libexec /usr/local/sbin /usr/local/bin /usr/bin \
          /usr/pkg/sbin /usr/pkg/libexec /usr/pkg/bin; do
    for _n in mariadbd mysqld; do
        if [ -x "$_d/$_n" ]; then server_bin=$_d/$_n; break 2; fi
    done
done
server_login=0; server_started=0
if [ -n "$server_bin" ]; then
    if ! fresh_login && ! fresh_server_running; then
        echo "Starting the database server, to see what it holds:"
        if fresh_server start; then
            server_started=1
            _n=0
            until fresh_login || [ "$_n" -ge 60 ]; do sleep 1; _n=$((_n + 1)); done
        fi
    fi
    fresh_login && server_login=1
fi
# its data folder: the server's own answer; else the --datadir a running
# server was started with (FreeBSD's and NetBSD's rc.d scripts give it); else
# the rc.conf setting, the option files', or the system's default
datadir=
if [ "$server_login" = 1 ]; then
    datadir=$(fresh_sql 'SELECT @@datadir')
fi
if [ -z "$datadir" ]; then
    datadir=$(ps -A -o args 2>/dev/null | grep -E '(mariadbd|mysqld)( |$)' | grep -v grep \
        | sed -n 's/.* --datadir=\([^ ]*\).*/\1/p' | head -n 1)
fi
if [ -z "$datadir" ] && [ "$OS" = freebsd ]; then
    datadir=$(sysrc -n mysql_dbdir 2>/dev/null)
elif [ -z "$datadir" ] && [ "$OS" = netbsd ]; then
    datadir=$( . /etc/rc.conf 2>/dev/null; echo "${mariadb_datadir:-}" )
fi
if [ -z "$datadir" ]; then
    for _t in my_print_defaults mariadb-print-defaults; do
        command -v "$_t" >/dev/null 2>&1 || continue
        datadir=$("$_t" mysqld mariadb server 2>/dev/null | sed -n 's/^--datadir=//p' | tail -n 1)
        [ -n "$datadir" ] && break
    done
fi
if [ -z "$datadir" ]; then
    case "$OS" in
    freebsd) datadir=/var/db/mysql ;;
    openbsd) datadir=/var/mysql ;;
    netbsd) datadir=/var/db/mariadb ;;
    *) datadir=/var/lib/mysql ;;
    esac
fi
datadir=${datadir%/}
datadir_full=0
[ -d "$datadir" ] && [ -n "$(ls -A "$datadir" 2>/dev/null)" ] && datadir_full=1
# (on Debian and Ubuntu, MySQL's server is in the way only of a database
# here: MariaDB's server is installed for no other)
conflict=$(db_conflict)
if [ "$OS" != freebsd ] && { [ "$db_local" != 1 ] || [ "$db_driver" != mysql ]; }; then
    conflict=
fi

if [ -n "$server_bin" ]; then
    echo "The database server here: $("$server_bin" --version 2>/dev/null | head -n 1)"
    echo "  its data folder: $datadir"
    if [ "$server_login" = 1 ]; then
        echo "  its databases, with their size in MB:"
        fresh_sql "SELECT s.SCHEMA_NAME, ROUND(COALESCE(SUM(t.DATA_LENGTH + t.INDEX_LENGTH), 0) / 1048576, 1)
            FROM information_schema.SCHEMATA s LEFT JOIN information_schema.TABLES t ON t.TABLE_SCHEMA = s.SCHEMA_NAME
            WHERE s.SCHEMA_NAME NOT IN ('information_schema', 'performance_schema', 'mysql', 'sys')
            GROUP BY s.SCHEMA_NAME ORDER BY s.SCHEMA_NAME" | awk '{ printf "    %-30s %s\n", $1, $2 }' >"$tmp/fresh-dbs"
        [ -s "$tmp/fresh-dbs" ] && cat "$tmp/fresh-dbs" || echo "    (none)"
    else
        echo "  root does not log in to it as the installers do (without a password, or"
        echo "  with installer.tmpl's ROOTPASS),"
        echo "  or it does not start."
    fi
elif [ "$datadir_full" = 1 ]; then
    echo "No database server is installed, but a data folder from one is here: $datadir"
else
    echo "No database server is installed here."
fi
if [ "$server_login" != 1 ] && [ "$datadir_full" = 1 ]; then
    echo "  the databases in its data folder, with their size in MB:"
    for _d in "$datadir"/*/; do
        _n=$(basename "$_d")
        case "$_n" in mysql|performance_schema|sys|'#'*|'*') continue ;; esac
        printf '    %-30s %s\n' "$_n" "$(du -sk "$_d" 2>/dev/null | awk '{ printf "%.1f", $1 / 1024 }')"
    done >"$tmp/fresh-dbs"
    [ -s "$tmp/fresh-dbs" ] && cat "$tmp/fresh-dbs" || echo "    (none)"
fi
if [ -n "$conflict" ]; then
    if [ "$OS" = freebsd ]; then
        echo "Packages in the way of $(db_conflict_wanted), which Maia's Perl"
        echo "database driver (p5-DBD-mysql) needs: $(echo $conflict)"
    else
        echo "Packages in the way of $(db_conflict_wanted), the database server the"
        echo "installer makes Maia's database on: $(echo $conflict)"
    fi
fi

# --------------------------------------------------------- what will be done

# maia_db: what becomes of Maia's database: leave (on another host, or
# PostgreSQL), none, or drop (with its account, from the server here, which
# root can log in to). erase=1: the server here is cleared instead (its data
# folder renamed, and on FreeBSD the conflicting packages removed): it cannot
# be used as it is, or its client packages cannot stay.
maia_db=none; erase=0
[ -n "$conflict" ] && erase=1
if [ "$db_driver" != mysql ]; then
    maia_db=leave
    db_why="Maia's database is a $db_driver one, which --fresh leaves as it is"
elif [ "$db_local" != 1 ]; then
    maia_db=leave
    db_why="Maia's database is on $db_host, which --fresh leaves as it is"
elif [ -n "$server_bin" ] && [ "$server_login" = 1 ]; then
    maia_db=drop
elif [ -n "$server_bin" ] || [ "$datadir_full" = 1 ]; then
    erase=1
fi
[ "$erase" = 1 ] && [ "$maia_db" = drop ] && maia_db=none
db_size=
if [ "$server_login" = 1 ] && [ "$maia_db" != leave ]; then
    db_size=$(fresh_sql "SELECT ROUND(COALESCE(SUM(DATA_LENGTH + INDEX_LENGTH), 0) / 1048576, 1)
        FROM information_schema.TABLES WHERE TABLE_SCHEMA = $(fresh_quote "$db_db")")
    [ "$(fresh_sql "SELECT COUNT(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME = $(fresh_quote "$db_db")")" = 1 ] \
        || db_size=
fi

stage "What --fresh does"
nothing=1
if [ -s "$tmp/fresh-move" ]; then
    nothing=0
    echo "- moves Maia's folders above to $fresh_dir"
fi
[ "$fresh_maiad" = 1 ] && { nothing=0; echo "- stops maiad"; }
[ "$old_package" = 1 ] && { nothing=0; echo "- removes the maia package (its configuration is moved first)"; }
case "$maia_db" in
leave) echo "- $db_why" ;;
drop)
    if [ -n "$db_size" ]; then
        nothing=0
        echo "- drops the database $db_db ($db_size MB) and the account $db_user from the server here;"
        echo "  the other databases there stay, and so does the server"
    else
        echo "- the server here has no database $db_db: it stays as it is"
    fi
    ;;
esac
if [ "$erase" = 1 ]; then
    nothing=0
    if [ -n "$conflict" ]; then
        echo "- the database packages above have to go: it asks next whether to clear the server"
    else
        echo "- the database server here is not usable as it is (above): it asks next whether to clear it"
    fi
fi
if [ "$nothing" = 1 ]; then
    ok "there is nothing of Maia's here to move or drop: the install goes on as a new one"
    [ "$server_started" = 1 ] && fresh_server stop >/dev/null 2>&1
    exit 0
fi

# The first word
if [ "$UNATTENDED" = 1 ]; then
    ok "unattended, with --fresh: going on"
elif ! fresh_word fresh "This is for starting over: the installer does not undo it."; then
    fail "nothing changed"
    exit 1
fi

# The second, for a server to be cleared
if [ "$erase" = 1 ]; then
    stage "Clearing the database server"
    if [ -d "$datadir" ]; then
        echo "The database server's data folder, $datadir, is renamed to"
        echo "$datadir.maia-fresh-${fresh_dir##*-fresh-}, with every database in it:"
        if [ -s "$tmp/fresh-dbs" ]; then cat "$tmp/fresh-dbs"; else echo "    (none but the server's own)"; fi
    fi
    if [ -n "$conflict" ]; then
        echo "and these packages are removed, with what depends on them:"
        db_conflict_removal $conflict | sed 's/^/    /'
        echo "Then the installer installs $(db_conflict_wanted | sed 's/-client$/-server/') if a local server is asked for."
    else
        echo "Then the installer starts it with an empty data folder, when a local server"
        echo "is asked for."
    fi
    if [ "$UNATTENDED" = 1 ]; then
        if [ "${MAIA_INSTALL_FRESH_DBSERVER:-}" != erase ]; then
            fail "unattended: clearing the database server needs MAIA_INSTALL_FRESH_DBSERVER=erase."
            fail "Nothing changed. (Where only root's password is missing, it can go in"
            fail "/root/.my.cnf: then --fresh drops only Maia's database.)"
            [ "$server_started" = 1 ] && fresh_server stop >/dev/null 2>&1
            exit 1
        fi
        ok "MAIA_INSTALL_FRESH_DBSERVER=erase: going on"
    elif ! fresh_word "erase all databases" "Every database listed above goes offline."; then
        fail "nothing changed. A dump of what you need (mysqldump), or root's password in"
        fail "/root/.my.cnf, lets --fresh drop only Maia's database instead."
        [ "$server_started" = 1 ] && fresh_server stop >/dev/null 2>&1
        exit 1
    fi
fi

# A dump of Maia's database first?
dump=0
if [ "$server_login" = 1 ] && [ -n "$db_size" ]; then
    _free=$(df -k /var/backups 2>/dev/null | awk 'NR == 2 { printf "%.0f", $4 / 1024 }')
    [ -n "$_free" ] || _free=$(df -k /var 2>/dev/null | awk 'NR == 2 { printf "%.0f", $4 / 1024 }')
    if [ "$UNATTENDED" = 1 ]; then
        [ "${MAIA_INSTALL_FRESH_DUMP:-0}" = 1 ] && dump=1
    elif confirm "Dump the database $db_db ($db_size MB) to $fresh_dir first? ${_free:-?} MB are free there. (y/N)"; then
        dump=1
    fi
fi

# ---------------------------------------------------------------- do it

stage "Starting over"
mkdir -p "$fresh_dir" && chmod 700 "$fresh_dir" || { fail "could not make $fresh_dir"; exit 1; }
{
    echo "What maia-upgrade.sh --fresh did on $(date), for a new install."
    echo
} >"$fresh_dir/README.txt"
fresh_note() { echo "$*" >>"$fresh_dir/README.txt"; }

if [ "$dump" = 1 ]; then
    _tool=
    for _t in mariadb-dump mysqldump; do command -v "$_t" >/dev/null 2>&1 && { _tool=$_t; break; }; done
    if [ -n "$_tool" ] && fresh_root "$_tool" --single-transaction --routines "$db_db" >"$fresh_dir/database.sql"; then
        chmod 600 "$fresh_dir/database.sql"
        ok "dumped the database $db_db to $fresh_dir/database.sql"
        fresh_note "database.sql: a dump of the database $db_db, before it was dropped."
    else
        fail "the dump failed: nothing else has changed"
        rm -rf "$fresh_dir"
        exit 1
    fi
fi

if [ "$fresh_maiad" = 1 ]; then
    maiad_stop >/dev/null 2>&1 && ok "stopped maiad" || warn "maiad did not stop cleanly"
fi
while read -r _d; do
    mkdir -p "$fresh_dir/moved$(dirname "$_d")"
    if mv "$_d" "$fresh_dir/moved$_d"; then
        ok "moved $_d to $fresh_dir/moved$_d"
        fresh_note "moved$_d: was $_d"
    else
        fail "could not move $_d"
        exit 1
    fi
done <"$tmp/fresh-move"
if [ "$fresh_tls" = 1 ]; then
    if install -d -m 755 "$conf_dir" && mv "$fresh_dir/moved$conf_dir/tls" "$conf_dir/tls"; then
        ok "kept the TLS certificate and key in $conf_dir/tls"
        fresh_note "$conf_dir/tls, the TLS certificate and key, stayed where it was."
    else
        fail "could not put the TLS certificate and key back in $conf_dir/tls: they are in $fresh_dir/moved$conf_dir/tls"
        exit 1
    fi
fi
if [ "$old_package" = 1 ]; then
    pkg unlock -y maia >/dev/null 2>&1
    if pkg delete -y maia >/dev/null; then
        ok "removed the maia package"
        fresh_note "The maia package (before 1.05) was removed; its configuration is in moved/."
    else
        warn "the maia package could not be removed"
    fi
fi

if [ "$maia_db" = drop ]; then
    if [ -n "$db_size" ]; then
        if fresh_sql "DROP DATABASE IF EXISTS $(fresh_ident "$db_db")" >/dev/null || [ "$(fresh_sql "SELECT COUNT(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME = $(fresh_quote "$db_db")")" = 0 ]; then
            ok "dropped the database $db_db"
            fresh_note "The database $db_db was dropped$( [ "$dump" = 1 ] && echo ' (database.sql has it)')."
        else
            fail "could not drop the database $db_db"
            exit 1
        fi
    fi
    # its account, from every host, unless it has rights beyond Maia's
    # database: on another database that is there, or on all of them (another
    # application's account, or root's)
    _u=$(fresh_quote "$db_user")
    _other=$(fresh_sql "SELECT COUNT(*) FROM mysql.db WHERE User = $_u AND Db <> $(fresh_quote "$db_db")
        AND Db IN (SELECT SCHEMA_NAME FROM information_schema.SCHEMATA)")
    _global=$(fresh_sql "SELECT COUNT(*) FROM mysql.user WHERE User = $_u AND (Select_priv = 'Y' OR Insert_priv = 'Y' OR Super_priv = 'Y')")
    if [ "$db_user" = root ] || [ "${_other:-1}" != 0 ] || [ "${_global:-1}" != 0 ]; then
        warn "the account $db_user has rights on other databases here: it stays, and"
        warn "the installer cannot make it again with the new password. Drop it yourself"
        warn "if it is Maia's alone: DROP USER '$db_user'@'%'; (and @'localhost')"
    else
        for _h in $(fresh_sql "SELECT Host FROM mysql.user WHERE User = $_u"); do
            fresh_sql "DROP USER $_u@$(fresh_quote "$_h")" >/dev/null
        done
        if [ "$(fresh_sql "SELECT COUNT(*) FROM mysql.user WHERE User = $_u")" = 0 ]; then
            ok "dropped the account $db_user"
            fresh_note "The database account $db_user was dropped."
        else
            fail "could not drop the account $db_user"
            exit 1
        fi
    fi
fi
if [ "$erase" = 1 ]; then
    _old=$datadir.maia-fresh-${fresh_dir##*-fresh-}
    if [ -n "$server_bin" ] && fresh_server_running; then
        fresh_server stop >/dev/null 2>&1
        _n=0
        while fresh_server_running && [ "$_n" -lt 60 ]; do sleep 1; _n=$((_n + 1)); done
        if fresh_server_running; then
            fail "the database server did not stop: its data folder is left as it is"
            exit 1
        fi
        ok "stopped the database server"
    fi
    if [ -d "$datadir" ]; then
        _owner=$(owner_of "$datadir"); _mode=$(mode_of "$datadir")
        if mv "$datadir" "$_old"; then
            ok "renamed the database server's data folder to $_old"
            fresh_note "The database server's data folder $datadir was renamed to $_old,"
            fresh_note "every database in it with it. To have it back: stop the server, move"
            fresh_note "the new $datadir away and rename $_old to $datadir."
        else
            fail "could not rename $datadir"
            exit 1
        fi
        # an empty one in its place, as the old one was; the server (or the
        # installer) makes its system tables there when it starts
        mkdir "$datadir" && chown "$_owner" "$datadir" && chmod "$_mode" "$datadir"
        command -v restorecon >/dev/null 2>&1 && restorecon "$datadir" 2>/dev/null
    fi
    if [ -n "$conflict" ]; then
        _rm=$(db_conflict_removal $conflict)
        # shellcheck disable=SC2086
        if db_conflict_remove $conflict; then
            ok "removed $(echo $_rm)"
            fresh_note "These packages were removed, for $(db_conflict_wanted): $(echo $_rm)"
        else
            fail "could not remove $(echo $conflict)"
            exit 1
        fi
        # their settings that pkg left, as changed here: the server that
        # comes next has its own, and may not know their options
        if [ "$OS" = freebsd ] && [ -d /usr/local/etc/mysql ]; then
            mkdir -p "$fresh_dir/moved/usr/local/etc"
            mv /usr/local/etc/mysql "$fresh_dir/moved/usr/local/etc/mysql" \
                && ok "moved their settings left in /usr/local/etc/mysql to $fresh_dir/moved" \
                && fresh_note "moved/usr/local/etc/mysql: was /usr/local/etc/mysql, the removed server's settings"
        fi
    fi
fi
[ "$server_started" = 1 ] && [ "$erase" = 0 ] && fresh_server stop >/dev/null 2>&1

stage "Ready for a new install"
echo "What was moved or dropped is described in $fresh_dir/README.txt."
if { [ "$maia_db" = drop ] && [ -n "$db_size" ]; } || { [ "$erase" = 1 ] && [ "$db_local" = 1 ] && [ "$maia_db" != leave ]; }; then
    echo "For Maia's database to be made again here, answer y to \"install a local maia"
    echo "db server?\" next (DB_INSTALL in installer.tmpl, unattended): the installer"
    echo "creates the database and its account on the server here, and installs the"
    echo "server if there is none."
fi
exit 0
