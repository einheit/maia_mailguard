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
#                        A server that does not work may still run, or keep
#                        being restarted (mysqld_safe restarts one that
#                        crashes): it is stopped whatever it takes, by the
#                        system, then what restarts it, then by signal
#                        (fresh_stop_server); a server in a jail or container
#                        is not touched. Its socket and lock files go. For the
#                        same server again (no packages removed), its settings
#                        (option files) move aside too, with the packages' own
#                        put back, and it is started once on the new, empty
#                        data folder, to see now that it does: if it does not,
#                        the install stops there, with its log.
#
# A database on another host, or a PostgreSQL one, is left as it is.
#
# Unattended (MAIA_INSTALL_UNATTENDED=1): --fresh or MAIA_INSTALL_FRESH=1
# stands for the first word; MAIA_INSTALL_FRESH_DBSERVER=erase for the
# second, and without it that case stops with nothing changed;
# MAIA_INSTALL_FRESH_DUMP=1 dumps Maia's database first.

fresh_dir=/var/backups/maia-fresh-$(date +%Y%m%d-%H%M%S)
fresh_policy_rc=0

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
    openbsd)
        if [ "$1" = start ]; then rcctl -f start mysqld; else rcctl "$1" mysqld; fi
        ;;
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
# -x mariadbd did not find NetBSD's, started by mariadbd-safe), this host's
# own only
# fresh_host_procs NAME...: this host's own processes (not a FreeBSD jail's,
# nor a Linux container's) that run one of the programs NAME, one
# "PID COMMAND LINE" a line; a script (mysqld_safe) by its script's name
fresh_host_procs() {
    _names=" $* "
    if [ "$OS" = freebsd ]; then
        ps -ax -o jid= -o pid= -o args= 2>/dev/null | awk '$1 == 0 { $1 = ""; sub(/^ +/, ""); print }'
    else
        ps -A -o pid= -o args= 2>/dev/null
    fi | while read -r _pid _a1 _a2 _rest; do
        _p=${_a1##*/}
        case "$_p" in sh|bash|dash|ksh|mksh) _p=${_a2##*/} ;; esac
        case "$_names" in *" $_p "*) ;; *) continue ;; esac
        if [ "$OS" = linux ] && [ -e "/proc/$_pid/ns/pid" ] \
            && [ "$(readlink "/proc/$_pid/ns/pid")" != "$(readlink /proc/self/ns/pid)" ]; then
            continue
        fi
        echo "$_pid $_a1 ${_a2:-} ${_rest:-}"
    done
}
# fresh_this_datadir: of the processes read, those of the server whose data
# folder this is: one started with another --datadir is another server (a
# second one on this host, or a desktop program's own), and is left alone
# fresh_real FOLDER: FOLDER without symbolic links, as the system shows a
# process's files (FOLDER itself where it is not there)
fresh_real() {
    ( cd "$1" 2>/dev/null && pwd -P ) || echo "$1"
}
fresh_this_datadir() {
    awk -v d="${datadir:-}" -v r="$(fresh_real "${datadir:-}")" '{
        keep = 1
        if (d != "") for (i = 2; i <= NF; i++) if ($i ~ /^--datadir=/) {
            x = substr($i, 11); sub(/\/+$/, "", x)
            if (x != d && x != r) keep = 0
        }
        if (keep) print
    }'
}
fresh_server_procs() { fresh_host_procs mysqld mariadbd | fresh_this_datadir; }
fresh_restarter_procs() { fresh_host_procs mysqld_safe mariadbd-safe mysqld_safe_helper | fresh_this_datadir; }
# fresh_folder_procs FOLDER: this host's processes with a file open in FOLDER
# (or working in it), where the system shows it (Linux, FreeBSD)
fresh_folder_procs() {
    case "$OS" in
    linux)
        for _pd in /proc/[0-9]*; do
            _pid=${_pd#/proc/}
            [ "$(readlink "$_pd/ns/pid" 2>/dev/null)" = "$(readlink /proc/self/ns/pid)" ] || continue
            if ls -l "$_pd/fd" "$_pd/cwd" 2>/dev/null | grep -q -E " -> $1(/|\$)"; then
                echo "$_pid $(tr '\0' ' ' <"$_pd/cmdline" 2>/dev/null)"
            fi
        done
        ;;
    freebsd)
        procstat -a -f 2>/dev/null | awk -v d="$1" '$NF == d || index($NF, d "/") == 1 { print $1 }' | sort -u \
            | while read -r _pid; do
                [ "$(ps -o jid= -p "$_pid" 2>/dev/null | tr -d ' ')" = 0 ] || continue
                echo "$_pid $(ps -o args= -p "$_pid" 2>/dev/null)"
            done
        ;;
    esac
}
fresh_server_running() {
    [ -n "$(fresh_server_procs)" ]
}
# fresh_unit: Linux's systemd unit for the database server, as fresh_server
# finds it
fresh_unit() {
    for _s in mariadb mysql mysqld; do
        systemctl cat "$_s.service" >/dev/null 2>&1 && { echo "$_s.service"; return 0; }
    done
    return 1
}
# fresh_stop_server: the database server on this host stopped, whatever it
# takes: as the system stops it (for a minute and a half at most); then what
# restarts it (mysqld_safe, which ignores SIGTERM, and mariadbd-safe: killed);
# then the server, and any other MySQL or MariaDB program with a file open in
# its data folder: SIGTERM, a clean shutdown, again every 15 seconds; after a
# minute SIGKILL. A server in a jail or a container is not touched.
fresh_stop_server() {
    ( fresh_server stop >/dev/null 2>&1 ) &
    _sp=$!
    _n=0
    while kill -0 "$_sp" 2>/dev/null && [ "$_n" -lt 90 ]; do sleep 1; _n=$((_n + 1)); done
    kill "$_sp" 2>/dev/null
    wait "$_sp" 2>/dev/null
    [ "$OS" = linux ] && _u=$(fresh_unit) && systemctl reset-failed "$_u" >/dev/null 2>&1
    _r=$(fresh_restarter_procs)
    if [ -n "$_r" ]; then
        echo "$_r" | sed 's/^/  killed what restarts the server: /'
        kill -KILL $(echo "$_r" | awk '{ print $1 }') 2>/dev/null
    fi
    _kill_list() {
        { fresh_server_procs
          [ -d "$datadir" ] && fresh_folder_procs "$(fresh_real "$datadir")" | awk '{ p = $2; sub(/.*\//, "", p) } p ~ /^(mysql|mariadb)/'
        } | awk '{ print $1 }' | sort -u
    }
    _n=0
    _pids=$(_kill_list)
    while [ -n "$_pids" ] && [ "$_n" -lt 60 ]; do
        [ $((_n % 15)) = 0 ] && kill -TERM $_pids 2>/dev/null
        sleep 1
        _n=$((_n + 1))
        _pids=$(_kill_list)
    done
    if [ -n "$_pids" ]; then
        warn "the database server did not stop in a minute: killed (its data folder is"
        warn "renamed next, as it is)"
        kill -KILL $_pids 2>/dev/null
        sleep 2
        _pids=$(_kill_list)
    fi
    [ -z "$_pids" ]
}
# fresh_server_user: the account the database server runs as
fresh_server_user() {
    _us="mysql _mysql mariadb"
    [ "$OS" = netbsd ] && _us="mariadb mysql"   # (pkgsrc's MariaDB has its own)
    for _u in $_us; do
        id "$_u" >/dev/null 2>&1 && { echo "$_u"; return 0; }
    done
    return 1
}
# fresh_sockets: the database server's socket files, and MySQL 8's lock
# files beside them: its settings', and the systems' usual places
# The sockets the server's settings name, as its rc.d script or unit gives
# them to it (FreeBSD's rc.conf can add an option file: mysql_optfile).
# MariaDB's packages put the socket in a folder of its own, /var/run/mysql
# on FreeBSD, which their rc.d script makes; MySQL's, /tmp/mysql.sock.
fresh_socket_settings() {
    _xf=
    [ "$OS" = freebsd ] && _xf=$(sysrc -n mysql_optfile 2>/dev/null)
    for _t in my_print_defaults mariadb-print-defaults; do
        command -v "$_t" >/dev/null 2>&1 || continue
        if [ -n "$_xf" ] && [ -f "$_xf" ]; then
            "$_t" --defaults-extra-file="$_xf" mysqld mariadb server client-server client 2>/dev/null
        else
            "$_t" mysqld mariadb server client-server client 2>/dev/null
        fi
    done | sed -n 's/^--socket=//p; s/^--mysqlx[-_]socket=//p' | sort -u
}

# The folders those sockets go in, made for the server where missing: a
# setting from MariaDB's time (socket = /var/run/mysql/mysql.sock), left for
# MySQL 8.4, whose rc.d script does not make the folder, stops it starting.
fresh_socket_dirs() {
    fresh_socket_settings | while read -r _s; do
        [ -n "$_s" ] || continue
        _d=$(dirname "$_s")
        [ -d "$_d" ] && continue
        install -d -o "$1" -g "$(id -gn "$1")" -m 755 "$_d" \
            && ok "made $_d, the folder its settings put its socket ($_s) in"
    done
    return 0
}

fresh_sockets() {
    {
        fresh_socket_settings
        echo /tmp/mysql.sock
        echo /tmp/mysqlx.sock
        echo /run/mysqld/mysqld.sock
        echo /var/run/mysqld/mysqld.sock
        echo /var/run/mysql/mysql.sock
        echo /var/run/mysql/mysqlx.sock
        echo /var/lib/mysql/mysql.sock
    } | sort -u | while read -r _s; do
        [ -n "$_s" ] || continue
        # (one that a server answers on is not left over: another server's,
        # as a container's put here. MySQL's X protocol socket, mysqlx.sock,
        # goes by the socket beside it.)
        _c=$_s
        case "${_s##*/}" in mysqlx*) _c=${_s%/*}/mysql${_s##*/mysqlx} ;; esac
        if [ -S "$_c" ] && db_admin -h localhost --protocol=socket --socket="$_c" --connect-timeout=3 ping >/dev/null 2>&1; then
            echo "left $_s: a database server answers on it" >&2
            continue
        fi
        [ -S "$_s" ] && echo "$_s"
        [ -f "$_s.lock" ] && echo "$_s.lock"
    done
    return 0
}
# fresh_port_users: what listens on MySQL's port, 3306, on this host
fresh_port_users() {
    case "$OS" in
    linux) command -v ss >/dev/null 2>&1 && ss -H -ltnp 'sport = :3306' 2>/dev/null ;;
    freebsd) sockstat -46 -l -j 0 -p 3306 2>/dev/null | sed 1d ;;
    netbsd) sockstat -l -p 3306 2>/dev/null | sed 1d ;;
    openbsd) fstat 2>/dev/null | grep -E '[:.]3306$' ;;
    esac
    return 0
}
# fresh_ping: whether the database server answers (even one that refuses
# root's login)
fresh_ping() {
    db_admin ping >/dev/null 2>&1 || fresh_root db_admin ping >/dev/null 2>&1
}
# fresh_start_wait CHECK MAX AFTER LOG: starts the database server, its
# output in LOG, and waits until CHECK holds: for MAX seconds while the start
# itself runs (an rc.d script makes the system tables first, and systemd
# waits for a server that hangs: up to 15 minutes for MariaDB), and AFTER
# seconds more once it has returned
fresh_start_wait() {
    ( fresh_server start >"$4" 2>&1 ) &
    _sp=$!
    _n=0; _after=0
    while ! "$1"; do
        if kill -0 "$_sp" 2>/dev/null; then
            [ "$_n" -ge "$2" ] && break
        else
            [ "$_after" -ge "$3" ] && break
            _after=$((_after + 1))
        fi
        sleep 1
        _n=$((_n + 1))
    done
    kill "$_sp" 2>/dev/null
    wait "$_sp" 2>/dev/null
    "$1"
}
# fresh_up: the database server of this data folder runs, and answers
fresh_up() { fresh_server_running && fresh_ping; }
# fresh_server_log: the end of the database server's log, to see why it did
# not start
fresh_server_log() {
    if [ "$OS" = linux ] && _u=$(fresh_unit); then
        journalctl -u "$_u" -n 25 --no-pager -q 2>/dev/null
    fi
    _log=
    for _t in my_print_defaults mariadb-print-defaults; do
        command -v "$_t" >/dev/null 2>&1 || continue
        _log=$("$_t" mysqld mariadb server 2>/dev/null | sed -n 's/^--log[-_]error=//p' | tail -n 1)
        [ -n "$_log" ] && break
    done
    case "$_log" in ""|/*) ;; *) _log=$datadir/$_log ;; esac
    [ -n "$_log" ] && [ -f "$_log" ] || _log=$(ls -t "$datadir"/*.err /var/log/mysql*.err /var/log/mysql/error.log /var/log/mariadb/mariadb.log /var/log/mariadb/error.log 2>/dev/null | head -n 1)
    if [ -n "$_log" ] && [ -f "$_log" ]; then
        echo "$_log:"
        tail -n 25 "$_log"
    fi
}
# fresh_default_datadir: the data folder the system's server uses without
# settings of its own
fresh_default_datadir() {
    case "$OS" in
    freebsd) _dd=$(sysrc -n mysql_dbdir 2>/dev/null); echo "${_dd:-/var/db/mysql}" ;;
    openbsd) echo /var/mysql ;;
    netbsd) _dd=$( . /etc/rc.conf 2>/dev/null; echo "${mariadb_datadir:-}" ); echo "${_dd:-/var/db/mariadb}" ;;
    *) echo /var/lib/mysql ;;
    esac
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
        echo "Starting the database server, to see what it holds (3 minutes at most):"
        server_started=1
        fresh_start_wait fresh_login 180 60 "$tmp/fresh-look.log" || sed 's/^/  /' "$tmp/fresh-look.log" | tail -n 5
    fi
    fresh_login && server_login=1
fi
# its data folder: the server's own answer; else the one its service starts
# it with. FreeBSD's and NetBSD's rc.d scripts give it on the command line
# (rc.conf's, or their own), which the option files' does not change;
# elsewhere the option files'. Else the --datadir of a server that runs, or
# the system's default. (A running process comes after the service's: it
# may be another server's.)
datadir=
if [ "$server_login" = 1 ]; then
    datadir=$(fresh_sql 'SELECT @@datadir')
fi
if [ -z "$datadir" ]; then
    case "$OS" in freebsd|netbsd) datadir=$(fresh_default_datadir) ;; esac
fi
if [ -z "$datadir" ]; then
    for _t in my_print_defaults mariadb-print-defaults; do
        command -v "$_t" >/dev/null 2>&1 || continue
        datadir=$("$_t" mysqld mariadb server 2>/dev/null | sed -n 's/^--datadir=//p' | tail -n 1)
        [ -n "$datadir" ] && break
    done
fi
if [ -z "$datadir" ]; then
    datadir=$(fresh_server_procs | sed -n 's/.* --datadir=\([^ ]*\).*/\1/p' | head -n 1)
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
    _ver=$("$server_bin" --version 2>/dev/null | head -n 1)
    if [ -n "$_ver" ]; then
        echo "The database server here: $_ver"
    else
        # a new data folder does not help a program that does not run at all
        echo "The database server here: $server_bin, which does not run: its --version fails."
        echo "  Reinstall its package first (a library may be missing), as here:"
        case "$OS" in
        freebsd) echo "    pkg install -f $(pkg which -q "$server_bin" 2>/dev/null | sed 's/-[^-]*$//')" ;;
        openbsd) echo "    pkg_add -r mariadb-server" ;;
        netbsd) echo "    pkgin -y install $(pkg_info -Fe "$server_bin" 2>/dev/null | sed 's/-[^-]*$//')" ;;
        *)
            if command -v dpkg-query >/dev/null 2>&1; then
                echo "    apt-get install --reinstall $(dpkg-query -S "$server_bin" 2>/dev/null | cut -d: -f1)"
            elif command -v rpm >/dev/null 2>&1; then
                echo "    dnf reinstall $(rpm -qf --qf '%{NAME}' "$server_bin" 2>/dev/null)"
            elif command -v pacman >/dev/null 2>&1; then
                echo "    pacman -S $(pacman -Qoq "$server_bin" 2>/dev/null)"
            fi
            ;;
        esac
    fi
    echo "  its data folder: $datadir"
    # a full disk, a common reason a database server does not start
    for _f in "$datadir" /tmp; do
        _fd=$_f
        [ -d "$_fd" ] || _fd=$(dirname "$_fd")
        _free=$(df -kP "$_fd" 2>/dev/null | awk 'NR == 2 && $4 ~ /^[0-9]+$/ { printf "%.0f", $4 / 1024 }')
        if [ -n "$_free" ] && [ "$_free" -lt 200 ]; then
            echo "  only $_free MB are free for $_f: a full disk is a common reason a database"
            echo "  server does not start"
        fi
    done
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
        if [ "$datadir" = "$(fresh_default_datadir)" ]; then
            echo "Its settings (option files) move aside too, and its packages' own are put"
            echo "back. It is started once on the empty data folder, to see that it does."
        else
            echo "It is started once on the empty data folder, to see that it does."
        fi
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

# fresh_settings_aside: with the data folder, the server's own settings (its
# option files) move aside too, and its packages' own are put back: a
# setting that stops the old server would stop the new one. Not where the
# data folder is not the system's own, which only the settings may give.
# FreeBSD: those of the files given that a package has. (A case stays out
# of $( ... ): OpenBSD's ksh reads its pattern's ")" as the end of it.)
fresh_pkg_files() {
    for _x in "$@"; do
        _o=$(pkg which -q "$_x" 2>/dev/null) || continue
        case "$_o" in ""|*" "*) ;; *) echo "$_x" ;; esac
    done
}

# Those of the folders read, one a line, that are there and in or under
# one of the folders given: each with its owner, group and mode.
fresh_dirs_under() {
    while read -r _d; do
        for _h in "$@"; do
            case "$_d" in "$_h"|"$_h"/*) [ -d "$_d" ] && echo "$_d $(stat -f '%Su %Sg %Lp' "$_d")" ;; esac
        done
    done
}

fresh_settings_aside() {
    if [ "$datadir" != "$(fresh_default_datadir)" ]; then
        ok "the server's settings stay as they are: its data folder, $datadir, is not the system's own"
        return 0
    fi
    # (where the server reads them: the system's own folder and files.
    # FreeBSD's rc.conf may name another folder, mysql_confdir; an option
    # file it names, mysql_optfile, stays, as the rc.d script needs it.)
    case "$OS" in
    freebsd)
        _cd=$(sysrc -n mysql_confdir 2>/dev/null)
        _files="${_cd:-/usr/local/etc/mysql} /etc/my.cnf /etc/mysql"
        ;;
    openbsd) _files="/etc/my.cnf /etc/mysql" ;;
    netbsd) _files="/usr/pkg/etc/my.cnf /etc/my.cnf /etc/mysql" ;;
    *) _files="/etc/mysql /etc/my.cnf /etc/my.cnf.d" ;;
    esac
    _have=
    for _f in $_files; do [ -e "$_f" ] && _have="$_have $_f"; done
    [ -n "$_have" ] || return 0
    # (the packages that have them, found before they move. FreeBSD: their
    # files and folders, as pkg makes no settings from its .sample files for
    # MySQL 8.4, and its keyring folder is the server's own, mode 750)
    _owners=
    _pfiles=
    _pdirs=
    if [ "$OS" = freebsd ]; then
        _pfiles=$(fresh_pkg_files $(find $_have -type f 2>/dev/null))
        # (folders: those pkg has, where it still tracks them, and MySQL's
        # keyring folder, which its build puts in etc/mysql/keyring)
        _pdirs=$( { pkg query -a '%D' 2>/dev/null; for _h in $_have; do echo "$_h/keyring"; done; } \
            | sort -u | fresh_dirs_under $_have)
    fi
    if [ "$OS" = linux ]; then
        if command -v dpkg-query >/dev/null 2>&1; then
            _owners=$(dpkg-query -S $_have 2>/dev/null | sed 's/:[^:]*$//' | tr ',' '\n' | sed 's/^ *//; s/ *$//' | sort -u)
        elif command -v rpm >/dev/null 2>&1; then
            _owners=$(find $_have -type f -exec rpm -qf --qf '%{NAME}\n' {} + 2>/dev/null | grep -v ' ' | sort -u)
        elif command -v pacman >/dev/null 2>&1; then
            _owners=$(find $_have -type f -exec pacman -Qoq {} + 2>/dev/null | sort -u)
        fi
        if [ -z "$_owners" ]; then
            ok "the server's settings stay as they are: no package here has them, to put its own back"
            return 0
        fi
    fi
    for _f in $_have; do
        mkdir -p "$fresh_dir/moved$(dirname "$_f")"
        mv "$_f" "$fresh_dir/moved$_f" || { fail "could not move $_f"; return 1; }
        ok "moved the server's settings, $_f, to $fresh_dir/moved$_f"
        fresh_note "moved$_f: was $_f, the database server's settings."
    done
    _back=0
    case "$OS" in
    freebsd)
        echo "$_pdirs" | while read -r _d _u _g _m; do
            [ -n "$_d" ] && install -d -o "$_u" -g "$_g" -m "$_m" "$_d"
        done
        for _x in $_pfiles; do
            install -d -m 755 "$(dirname "$_x")"
            cp -p "$fresh_dir/moved$_x" "$_x"
        done
        _back=1
        ;;
    openbsd)
        # (the example the package makes /etc/my.cnf from, @sample)
        _ex=$(pkg_info -L mariadb-server mariadb-client 2>/dev/null | grep -E '/share/examples/.*/my\.cnf$' | head -n 1)
        [ -n "$_ex" ] || _ex=$(find /usr/local/share/examples -name my.cnf -type f 2>/dev/null \
            | grep -E '/(mysql|mariadb)[^/]*/my\.cnf$' | head -n 1)
        [ -n "$_ex" ] && [ -f "$_ex" ] && cp -p "$_ex" /etc/my.cnf && _back=1
        ;;
    netbsd)
        # (pkgsrc's MariaDB has no settings of its own: it starts with none)
        _back=1
        ;;
    *)
        # shellcheck disable=SC2086
        if command -v apt-get >/dev/null 2>&1; then
            # (without the packages' scripts restarting the server meanwhile,
            # on a data folder without its system tables yet: policy-rc.d)
            # (fresh_policy_rc: maia-upgrade.sh's on_exit removes it too, if
            # this is interrupted: left there, it keeps every package's
            # service from starting)
            if [ ! -e /usr/sbin/policy-rc.d ]; then
                fresh_policy_rc=1
                printf '#!/bin/sh\nexit 101\n' >/usr/sbin/policy-rc.d && chmod 755 /usr/sbin/policy-rc.d
            fi
            DEBIAN_FRONTEND=noninteractive apt-get install --reinstall -y -q \
                -o Dpkg::Options::=--force-confmiss -o Dpkg::Options::=--force-confnew $_owners \
                >"$tmp/fresh-reinstall.log" 2>&1 && _back=1
            [ "$fresh_policy_rc" = 1 ] && rm -f /usr/sbin/policy-rc.d
            fresh_policy_rc=0
        elif command -v dnf >/dev/null 2>&1; then
            dnf -y -q reinstall $_owners >"$tmp/fresh-reinstall.log" 2>&1 && _back=1
        elif command -v yum >/dev/null 2>&1; then
            yum -y -q reinstall $_owners >"$tmp/fresh-reinstall.log" 2>&1 && _back=1
        elif command -v pacman >/dev/null 2>&1; then
            pacman -S --noconfirm $_owners >"$tmp/fresh-reinstall.log" 2>&1 && _back=1
        fi
        ;;
    esac
    if [ "$_back" = 1 ] && [ "$OS" = netbsd ]; then
        ok "the server's package has no settings of its own (pkgsrc's MariaDB): it starts with none"
        fresh_note "The server's package has no settings of its own: none were put back."
    elif [ "$_back" = 1 ]; then
        ok "the server's packages' own settings are back in their place"
        fresh_note "The packages' own settings were put back in their place."
    else
        # the old ones back, rather than none at all
        for _f in $_have; do
            rm -rf "$_f"
            mv "$fresh_dir/moved$_f" "$_f"
        done
        warn "the packages could not put their own settings back: the server's settings"
        warn "are as they were. $(tail -n 2 "$tmp/fresh-reinstall.log" 2>/dev/null | tr '\n' ' ')"
        fresh_note "(They were put back as they were: the packages could not put their own back.)"
    fi
}
# fresh_prove_server: the database server started on its new, empty data
# folder, as the installer will start it, to see now that it does; then
# stopped, and the folder emptied again for the installer
fresh_prove_server() {
    [ -n "$server_bin" ] || return 0
    if [ "$OS" = linux ]; then fresh_unit >/dev/null || return 0; fi
    _pu=$(fresh_port_users)
    if [ -n "$_pu" ]; then
        warn "something else listens on MySQL's port, 3306, which the new server needs:"
        echo "$_pu" | sed 's/^/  /'
    fi
    echo "Starting the database server on its new, empty data folder, to see that it does:"
    _su=$(fresh_server_user) || _su=mysql
    fresh_socket_dirs "$_su"
    _init=0
    # The system tables first, but on FreeBSD, whose rc.d script makes them
    # when the server first starts. mariadb-install-db is run from the
    # folder its bin/ is in: pkgsrc builds it to look for its files from
    # the folder it is run in, where it cannot tell from its own path.
    #
    # It needs my_print_defaults beside it. On NetBSD that is not always
    # there: pkgsrc has it in MariaDB 11.8's client package and in 11.4's
    # server package, and the installer's Postfix (postfix-mysql) brings
    # 11.4's client beside 11.8's server, so neither has it until the next
    # install puts 11.8's client back for a while. Without it nothing can
    # make the system tables now: the check is left out, and said.
    _idb=$(command -v mariadb-install-db 2>/dev/null) || _idb=$(command -v mysql_install_db 2>/dev/null) || _idb=
    if [ "$OS" != freebsd ] && [ ! -d "$datadir/mysql" ] && [ -n "$_idb" ] \
        && [ ! -x "${_idb%/*}/my_print_defaults" ] && ! command -v my_print_defaults >/dev/null 2>&1; then
        ok "the start check is left out: $_idb, which makes the server's"
        ok "system tables, has no my_print_defaults beside it here (the installer's packages bring it)"
        return 0
    fi
    case "$OS" in
    freebsd) ;;
    *)
        if [ -d "$datadir/mysql" ]; then
            :   # (made already: Debian's package scripts make them when reinstalled)
        elif _idb=$(command -v mariadb-install-db 2>/dev/null) && [ -n "$_idb" ]; then
            ( cd "${_idb%/bin/*}/" 2>/dev/null
              "$_idb" --force --user="$_su" --datadir="$datadir" --skip-test-db ) >"$tmp/fresh-init.log" 2>&1 || _init=1
        elif _idb=$(command -v mysql_install_db 2>/dev/null) && [ -n "$_idb" ] && [ "${server_bin##*/}" = mariadbd ]; then
            ( cd "${_idb%/bin/*}/" 2>/dev/null
              "$_idb" --force --user="$_su" --datadir="$datadir" --skip-test-db ) >"$tmp/fresh-init.log" 2>&1 || _init=1
        else
            "$server_bin" --initialize-insecure --user="$_su" --datadir="$datadir" >"$tmp/fresh-init.log" 2>&1 || _init=1
        fi
        ;;
    esac
    _up=0
    : >"$tmp/fresh-start.log"
    if [ "$_init" = 0 ]; then
        fresh_start_wait fresh_up 300 90 "$tmp/fresh-start.log" && _up=1
    fi
    if ! fresh_stop_server >/dev/null 2>&1; then
        fail "the database server, started on its new data folder, did not stop again:"
        { fresh_server_procs; fresh_restarter_procs; } | sed 's/^/  /'
        fail "What --fresh moved is in $fresh_dir (README.txt)."
        return 1
    fi
    # (its log first, which may be in the data folder: hostname.err)
    [ "$_up" = 1 ] || fresh_server_log >"$tmp/fresh-server.log" 2>&1
    for _s in $(fresh_sockets 2>/dev/null); do rm -f "$_s"; done
    find "$datadir" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null
    if [ "$_up" = 1 ]; then
        ok "the database server starts on the new data folder (stopped again, the folder emptied for the installer)"
        return 0
    fi
    if [ "$_init" = 1 ]; then
        fail "the database server's system tables could not be made in $datadir:"
        grep -v '^[[:space:]]*$' "$tmp/fresh-init.log" | tail -n 20
    else
        fail "the database server does not start, even on an empty data folder: what stops"
        fail "it is not its data. Its log:"
        # (what starting it said: an rc.d script that makes the system
        # tables first says at the start why it could not)
        grep -v '^[[:space:]]*$' "$tmp/fresh-start.log" | sed -n '1,12p; 13s/.*/  .../p'
        grep -v '^[[:space:]]*$' "$tmp/fresh-start.log" | sed '1,13d' | tail -n 5
        cat "$tmp/fresh-server.log" 2>/dev/null
        if [ "$OS" = freebsd ] && [ -n "$(sysrc -a 2>/dev/null | grep '^mysql_')" ]; then
            fail "What /etc/rc.conf gives its rc.d script:"
            sysrc -a 2>/dev/null | grep '^mysql_' | sed 's/^/  /'
        fi
    fi
    fail "What --fresh moved is in $fresh_dir (README.txt). Once the server starts,"
    fail "run the installer again (without --fresh: there is nothing of Maia's left here)."
    fresh_note "The database server did not start on the new, empty data folder: the install stopped there."
    return 1
}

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
    # a server that does not work may still run, or keep being restarted
    # (mysqld_safe restarts one that crashes): stopped for good, whatever it
    # takes (fresh_stop_server)
    # (always, seen running or not: a service that keeps restarting it is
    # between two starts at times, and a server whose package is gone may
    # still run)
    _was=0
    { fresh_server_running || [ -n "$(fresh_restarter_procs)" ]; } && _was=1
    [ "$_was" = 1 ] && echo "Stopping the database server (a few minutes at most, for one that does not answer):"
    if fresh_stop_server; then
        [ "$_was" = 1 ] && ok "stopped the database server"
    else
        fail "the database server did not stop: its data folder is left as it is. Still running:"
        { fresh_server_procs; fresh_restarter_procs; [ -d "$datadir" ] && fresh_folder_procs "$(fresh_real "$datadir")"; } \
            | sort -u | sed 's/^/  /'
        fail "What --fresh moved so far is in $fresh_dir (README.txt)."
        exit 1
    fi
    [ "$OS" = linux ] && _u=$(fresh_unit) && systemctl reset-failed "$_u" >/dev/null 2>&1
    # what a server that stopped badly leaves, which would stop the next one:
    # its socket files, and MySQL 8's lock files beside them
    for _s in $(fresh_sockets); do
        rm -f "$_s" && ok "removed $_s, which the old server left"
    done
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
        # an empty one in its place, the server's own account's (not as the
        # old one was, which may be why it did not start); the server (or the
        # installer) makes its system tables there when it starts
        if _su=$(fresh_server_user); then
            _owner=$_su:$(id -gn "$_su")
            _mode=750
        fi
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
    else
        # the same server again: without its settings, and seen to start
        fresh_settings_aside || exit 1
        fresh_prove_server || exit 1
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
