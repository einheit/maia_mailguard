# upgrade/rescue.sh: rescue mode, for an installer run with --rescue (or
# MAIA_INSTALL_RESCUE=1): for a host whose Maia Mailguard, or the mail setup
# around it, is past upgrading. What is ticked of the list below is moved
# aside, so that the installer then installs as on a new host. Read by
# upgrade/maia-upgrade.sh --rescue, once it has found what this host has
# (has_scanner, has_web, has_scripts, old_package, old_layout, legacy and
# the paths); see "Rescue mode" in docs/upgrade.txt.
#
# It shows what is here, then the list, every line of it, ticked where
# something of that line was found (a host in trouble may have lost a package
# or its settings, so either counts), but for the database and the web server:
#
#   maia          Maia's configuration, scripts, templates and web interface
#                 move to /var/backups/maia-rescue-DATE (but for the TLS
#                 certificate and key in its configuration folder's tls/,
#                 which Postfix and Dovecot use: they stay); maiad stops;
#                 the FreeBSD package from before 1.05 is removed.
#   dbserver      The database server on this host is started over empty:
#                 stopped whatever it takes (rescue_stop_server; a server in
#                 a jail or container is not touched), its data folder
#                 renamed beside itself with every database in it, its
#                 settings moved aside with its packages' own put back, and
#                 it is started once on the new data folder, to see that it
#                 does. Packages in the way of what the installer installs
#                 (db_conflict, in installer-lib.sh) are removed. Ticked as
#                 it comes only when the server cannot be used: it does not
#                 start, its packages are in the way, or no login to it
#                 works. With other databases than Maia's there it asks for
#                 a second word.
#   maiadb        Maia's database is wiped: with the login of the server's
#                 root, it is dropped with its account; with Maia's own login
#                 alone, or in PostgreSQL, Maia's tables are dropped. (A dump
#                 first, if asked for.) Ticked as it comes when it is there
#                 and not in order. Left unticked, Maia's database is kept,
#                 brought up to this version's layout where it has an earlier
#                 one's, and used by the new install, with its login. It goes
#                 with the server when that is ticked.
#   postfix       Each has its settings moved to the backup folder, and its
#   dovecot       packages that are installed removed, and installed as on a
#   clamav        new host, with the packages' own settings (rescue_remove,
#   spamassassin  rescue_install). The packages are downloaded before
#                 anything changes (rescue_fetch); if one cannot be removed
#                 or installed, --rescue stops there (rescue_gave_up).
#                 Mailboxes and the mail in Postfix's queue are not touched;
#                 ClamAV's signatures and SpamAssassin's rules are kept.
#                 A SpamAssassin that is a release of its own, which the
#                 installer put in the place of the system's package
#                 (frontend/sa-source.sh), is removed too,
#                 and the pinned release installed as on a new host: it is
#                 downloaded and built before anything changes.
#   cron          Maia's maintenance jobs, and the installer's sa-update,
#                 are taken out of the crontabs they are in.
#   apache        The web server's settings, with every other site's on
#                 this host: not ticked as it comes.
#
# Nothing changes until the list is answered and a word is typed, not y:
# "rescue"; and "erase all databases" for a server that holds other
# databases than Maia's.
#
# A database on another host is left as it is, and so is a PostgreSQL server.
# How it logs in to the database is in upgrade/rescue-db.sh: Maia's own login
# first.
#
# Unattended (MAIA_INSTALL_UNATTENDED=1): --rescue or MAIA_INSTALL_RESCUE=1
# stands for the list as it comes and for the first word. The database
# server is cleared only where it cannot be used as it is, and only with
# MAIA_INSTALL_RESCUE_DBSERVER=erase: without it that case stops with nothing
# changed. MAIA_INSTALL_RESCUE_MAIADB=wipe ticks the line that wipes Maia's
# database; MAIA_INSTALL_RESCUE_DUMP=1 dumps it first;
# MAIA_INSTALL_RESCUE_APACHE=1 ticks the web server's line; and
# MAIA_INSTALL_RESCUE_KEEP="postfix dovecot" leaves those lines alone.

rescue_dir=/var/backups/maia-rescue-$(date +%Y%m%d-%H%M%S)
rescue_policy_rc=0

# rescue_word WORD TEXT: the TEXT, and the WORD typed to go on
rescue_word() {
    ask "$2 Type \"$1\" to go on, anything else stops:"
    read -r _answer || _answer=
    [ -t 0 ] || echo
    [ "$_answer" = "$1" ]
}
# The list of databases is kept as "name size tables" lines. rescue_dbs_show
# prints it without the last; rescue_dbs_others keeps the ones that are not
# Maia's, leaving out the empty "test" a new MariaDB or MySQL comes with.
rescue_dbs_show() { awk '{ printf "    %-30s %s\n", $1, $2 }'; }
rescue_dbs_others() { awk -v maia="$db_db" '$1 != maia && !($1 == "test" && $3 == 0)'; }
# rescue_pause: what was said above can be read, before the questions' first
# box clears the screen
rescue_pause() {
    [ "$UNATTENDED" != 1 ] && [ -t 0 ] || return 0
    echo
    if [ "${do_maia:-1}" = 1 ]; then
        ask "Rescue mode is done. Press Enter to continue as a new install."
    else
        ask "Rescue mode is done. Press Enter to continue with the upgrade of Maia."
    fi
    read -r _answer || :
}
# rescue_count N THING: "1 thing", "3 things"
rescue_count() { if [ "$1" = 1 ]; then echo "1 $2"; else echo "$1 ${2}s"; fi; }

# the logins to the database: Maia's own, the server's root, or one that is
# asked for; and what Maia's database holds
. ./upgrade/rescue-db.sh
# rescue_server ACTION: start or stop the database server on this host
rescue_server() {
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
# rescue_server_running: by the processes' programs, as ps shows them (pgrep
# -x mariadbd did not find NetBSD's, started by mariadbd-safe), this host's
# own only
# rescue_host_procs NAME...: this host's own processes (not a FreeBSD jail's,
# nor a Linux container's) that run one of the programs NAME, one
# "PID COMMAND LINE" a line; a script (mysqld_safe) by its script's name
rescue_host_procs() {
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
# rescue_this_datadir: of the processes read, those of the server whose data
# folder this is: one started with another --datadir is another server (a
# second one on this host, or a desktop program's own), and is left alone
# rescue_real FOLDER: FOLDER without symbolic links, as the system shows a
# process's files (FOLDER itself where it is not there)
rescue_real() {
    ( cd "$1" 2>/dev/null && pwd -P ) || echo "$1"
}
rescue_this_datadir() {
    awk -v d="${datadir:-}" -v r="$(rescue_real "${datadir:-}")" '{
        keep = 1
        if (d != "") for (i = 2; i <= NF; i++) if ($i ~ /^--datadir=/) {
            x = substr($i, 11); sub(/\/+$/, "", x)
            if (x != d && x != r) keep = 0
        }
        if (keep) print
    }'
}
rescue_server_procs() { rescue_host_procs mysqld mariadbd | rescue_this_datadir; }
rescue_restarter_procs() { rescue_host_procs mysqld_safe mariadbd-safe mysqld_safe_helper | rescue_this_datadir; }
# rescue_folder_procs FOLDER: this host's processes with a file open in FOLDER
# (or working in it), where the system shows it (Linux, FreeBSD)
rescue_folder_procs() {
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
rescue_server_running() {
    [ -n "$(rescue_server_procs)" ]
}
# rescue_unit: Linux's systemd unit for the database server, as rescue_server
# finds it
rescue_unit() {
    for _s in mariadb mysql mysqld; do
        systemctl cat "$_s.service" >/dev/null 2>&1 && { echo "$_s.service"; return 0; }
    done
    return 1
}
# rescue_stop_server: the database server on this host stopped, whatever it
# takes: as the system stops it (for a minute and a half at most); then what
# restarts it (mysqld_safe, which ignores SIGTERM, and mariadbd-safe: killed);
# then the server, and any other MySQL or MariaDB program with a file open in
# its data folder: SIGTERM, a clean shutdown, again every 15 seconds; after a
# minute SIGKILL. A server in a jail or a container is not touched.
rescue_stop_server() {
    ( rescue_server stop >/dev/null 2>&1 ) &
    _sp=$!
    _n=0
    while kill -0 "$_sp" 2>/dev/null && [ "$_n" -lt 90 ]; do sleep 1; _n=$((_n + 1)); done
    kill "$_sp" 2>/dev/null
    wait "$_sp" 2>/dev/null
    [ "$OS" = linux ] && _u=$(rescue_unit) && systemctl reset-failed "$_u" >/dev/null 2>&1
    _r=$(rescue_restarter_procs)
    if [ -n "$_r" ]; then
        echo "$_r" | sed 's/^/  killed what restarts the server: /'
        kill -KILL $(echo "$_r" | awk '{ print $1 }') 2>/dev/null
    fi
    _kill_list() {
        { rescue_server_procs
          [ -d "$datadir" ] && rescue_folder_procs "$(rescue_real "$datadir")" | awk '{ p = $2; sub(/.*\//, "", p) } p ~ /^(mysql|mariadb)/'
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
# rescue_server_user: the account the database server runs as
rescue_server_user() {
    _us="mysql _mysql mariadb"
    [ "$OS" = netbsd ] && _us="mariadb mysql"   # (pkgsrc's MariaDB has its own)
    for _u in $_us; do
        id "$_u" >/dev/null 2>&1 && { echo "$_u"; return 0; }
    done
    return 1
}
# rescue_sockets: the database server's socket files, and MySQL 8's lock
# files beside them: its settings', and the systems' usual places
# The sockets the server's settings name, as its rc.d script or unit gives
# them to it (FreeBSD's rc.conf can add an option file: mysql_optfile).
# MariaDB's packages put the socket in a folder of its own, /var/run/mysql
# on FreeBSD, which their rc.d script makes; MySQL's, /tmp/mysql.sock.
rescue_socket_settings() {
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
rescue_socket_dirs() {
    rescue_socket_settings | while read -r _s; do
        [ -n "$_s" ] || continue
        _d=$(dirname "$_s")
        [ -d "$_d" ] && continue
        install -d -o "$1" -g "$(id -gn "$1")" -m 755 "$_d" \
            && ok "made $_d, the folder its settings put its socket ($_s) in"
    done
    return 0
}

rescue_sockets() {
    {
        rescue_socket_settings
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
# rescue_port_users: what listens on MySQL's port, 3306, on this host
rescue_port_users() {
    case "$OS" in
    linux) command -v ss >/dev/null 2>&1 && ss -H -ltnp 'sport = :3306' 2>/dev/null ;;
    freebsd) sockstat -46 -l -j 0 -p 3306 2>/dev/null | sed 1d ;;
    netbsd) sockstat -l -p 3306 2>/dev/null | sed 1d ;;
    openbsd) fstat 2>/dev/null | grep -E '[:.]3306$' ;;
    esac
    return 0
}
# rescue_ping: whether the database server answers (even one that refuses
# root's login)
rescue_ping() {
    db_admin ping >/dev/null 2>&1 || rescue_root db_admin ping >/dev/null 2>&1
}
# rescue_start_wait CHECK MAX AFTER LOG: starts the database server, its
# output in LOG, and waits until CHECK holds: for MAX seconds while the start
# itself runs (an rc.d script makes the system tables first, and systemd
# waits for a server that hangs: up to 15 minutes for MariaDB), and AFTER
# seconds more once it has returned
rescue_start_wait() {
    ( rescue_server start >"$4" 2>&1 ) &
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
# rescue_up: the database server of this data folder runs, and answers
rescue_up() { rescue_server_running && rescue_ping; }
# rescue_server_log: the end of the database server's log, to see why it did
# not start
rescue_server_log() {
    if [ "$OS" = linux ] && _u=$(rescue_unit); then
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
# rescue_default_datadir: the data folder the system's server uses without
# settings of its own
rescue_default_datadir() {
    case "$OS" in
    freebsd) _dd=$(sysrc -n mysql_dbdir 2>/dev/null); echo "${_dd:-/var/db/mysql}" ;;
    openbsd) echo /var/mysql ;;
    netbsd) _dd=$( . /etc/rc.conf 2>/dev/null; echo "${mariadb_datadir:-}" ); echo "${_dd:-/var/db/mariadb}" ;;
    *) sh linux/scripts/mariadb-datadir.sh --default "${server_bin:-}" ;;
    esac
}
# rescue_quote TEXT: TEXT as an SQL string, rescue_ident TEXT as a name
rescue_quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/''/g")"; }
rescue_ident() { printf '`%s`' "$(printf '%s' "$1" | sed 's/`/``/g')"; }

# ------------------------------------------------------- what Maia has here

stage "Rescue mode (--rescue): what is here"

if [ "$legacy" = 1 ]; then
    fail "Maia is installed here as before 1.05, laid out by hand: --rescue does not"
    fail "know all of its places. sh upgrade/maia-upgrade.sh --find shows them; move"
    fail "them away yourself, or upgrade it (the installer without --rescue). Nothing changed."
    exit 1
fi

# Maia's folders, each once (a folder inside one listed already goes with it)
: >"$tmp/rescue-move"
for _d in "$conf_dir" "$scripts_dir" "$templates_dir" "$web_dir"; do
    [ -e "$_d" ] || continue
    _in=0
    while read -r _m; do
        case "$_d/" in "$_m"/*) _in=1 ;; esac
    done <"$tmp/rescue-move"
    [ "$_in" = 1 ] || echo "$_d" >>"$tmp/rescue-move"
done
if [ "$old_layout" = 1 ] && [ -d /usr/local/etc/maia ]; then
    echo /usr/local/etc/maia >>"$tmp/rescue-move"
fi
if [ -s "$tmp/rescue-move" ]; then
    echo "Maia's folders:"
    sed 's/^/  /' "$tmp/rescue-move"
else
    echo "Maia's folders: none"
fi
# the TLS certificate and key that Postfix and Dovecot use (mailboxes on this
# host), and the web server, which would not start without them; perhaps a real
# one put there: they stay where they are
rescue_tls=0
[ -d "$conf_dir/tls" ] && grep -q -x -F "$conf_dir" "$tmp/rescue-move" && rescue_tls=1 \
    && echo "The TLS certificate and key in $conf_dir/tls stay where they are: Postfix, Dovecot and the web server can use them."
[ "$old_package" = 1 ] && echo "The maia package from before 1.05 ($(pkg query '%n-%v' maia 2>/dev/null))"
rescue_maiad=0
maiad_running && rescue_maiad=1 && echo "maiad runs"
if [ -n "$web_left" ] && [ "$web_left" != "$web_dir" ]; then
    echo "A web interface from before 1.05 in $web_left is left as it is."
fi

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
server_login=0; server_started=0; server_answers=0
if [ -n "$server_bin" ]; then
    if ! rescue_answers && ! rescue_server_running; then
        echo "Starting the database server, to see what it holds (3 minutes at most):"
        server_started=1
        rescue_start_wait rescue_answers 180 60 "$tmp/rescue-look.log" || sed 's/^/  /' "$tmp/rescue-look.log" | tail -n 5
    fi
    rescue_answers && server_answers=1
    rescue_login && server_login=1
fi

# Maia's database, as its configuration has it, and whether the login there
# works (rescue_db_find, in rescue-db.sh)
rescue_db_find
db_local=0
rescue_db_local && db_local=1
# Neither Maia's login nor root's: an administrator's is asked for, before
# anything is said of what can be done with the server
if [ "$db_driver" = mysql ] && [ "$db_local" = 1 ] && [ "$server_answers" = 1 ] \
        && [ "$server_login" = 0 ] && [ "$maia_login" = 0 ] && [ "$UNATTENDED" != 1 ]; then
    if [ -n "$db_from" ]; then
        _why="Maia's own login (the account $db_user, from $db_from) does not work, and root needs a password."
    else
        _why="No login for Maia was found in its configuration, and root needs a password."
    fi
    while :; do
        sh ./frontend/ask-login.sh "The database server's administrator" "The database server on this host runs. $_why

An administrator's login (often root's) lets rescue mode see what the server holds, and keep it. Without one, the server has to be started over empty for the new install to have its database here.

The administrator's account, or nothing to go on without one:" >"$tmp/rescue-admin" || break
        _au=$(sed -n 1p "$tmp/rescue-admin"); _ap=$(sed -n 2p "$tmp/rescue-admin")
        rm -f "$tmp/rescue-admin"
        rescue_cnf=$tmp/rescue-root.cnf
        rescue_cnf_write "$rescue_cnf" "$_au" "$_ap"
        admin_typed=1
        if rescue_login; then server_login=1; break; fi
        _why="The login of $_au does not work: $(rescue_root db_client -N -B -e 'SELECT 1' </dev/null 2>&1 | tail -n 1)"
        admin_typed=0
    done
    rm -f "$tmp/rescue-admin"
fi
# its size, and whether it is in order
db_size=; db_state=
if [ "$maia_login" = 1 ] && [ "$db_local" = 1 ]; then
    rescue_db_state
elif [ "$server_login" = 1 ] && [ "$db_driver" = mysql ] && [ "$db_local" = 1 ] \
        && [ "$(rescue_sql "SELECT COUNT(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME = $(rescue_quote "$db_db")")" = 1 ]; then
    db_size=$(rescue_sql "SELECT ROUND(COALESCE(SUM(DATA_LENGTH + INDEX_LENGTH), 0) / 1048576, 1)
        FROM information_schema.TABLES WHERE TABLE_SCHEMA = $(rescue_quote "$db_db")")
    db_state=nologin
fi
# its data folder: the server's own answer; else the one its service starts
# it with. FreeBSD's and NetBSD's rc.d scripts give it on the command line
# (rc.conf's, or their own), which the option files' does not change;
# elsewhere the option files'. Else the --datadir of a server that runs, or
# the system's default. (A running process comes after the service's: it
# may be another server's.)
datadir=
if [ "$server_login" = 1 ]; then
    datadir=$(rescue_sql 'SELECT @@datadir')
fi
if [ -z "$datadir" ]; then
    case "$OS" in freebsd|netbsd) datadir=$(rescue_default_datadir) ;; esac
fi
if [ -z "$datadir" ]; then
    for _t in my_print_defaults mariadb-print-defaults; do
        command -v "$_t" >/dev/null 2>&1 || continue
        datadir=$("$_t" mysqld mariadb server 2>/dev/null | sed -n 's/^--datadir=//p' | tail -n 1)
        [ -n "$datadir" ] && break
    done
fi
if [ -z "$datadir" ]; then
    datadir=$(rescue_server_procs | sed -n 's/.* --datadir=\([^ ]*\).*/\1/p' | head -n 1)
fi
if [ -z "$datadir" ]; then
    case "$OS" in
    freebsd) datadir=/var/db/mysql ;;
    openbsd) datadir=/var/mysql ;;
    netbsd) datadir=/var/db/mariadb ;;
    *) datadir=$(sh linux/scripts/mariadb-datadir.sh "${server_bin:-}") ;;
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
        # the third column, the number of tables, is not shown
        rescue_sql "SELECT s.SCHEMA_NAME, ROUND(COALESCE(SUM(t.DATA_LENGTH + t.INDEX_LENGTH), 0) / 1048576, 1), COUNT(t.TABLE_NAME)
            FROM information_schema.SCHEMATA s LEFT JOIN information_schema.TABLES t ON t.TABLE_SCHEMA = s.SCHEMA_NAME
            WHERE s.SCHEMA_NAME NOT IN ('information_schema', 'performance_schema', 'mysql', 'sys')
            GROUP BY s.SCHEMA_NAME ORDER BY s.SCHEMA_NAME" | awk '{ printf "    %-30s %s %s\n", $1, $2, $3 }' >"$tmp/rescue-dbs"
        [ -s "$tmp/rescue-dbs" ] && rescue_dbs_show <"$tmp/rescue-dbs" || echo "    (none)"
    elif [ "$server_answers" = 1 ]; then
        echo "  it runs; root does not log in to it as the installers do (without a"
        echo "  password, or with installer.tmpl's ROOTPASS)"
    else
        echo "  it does not start, or does not answer"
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
        printf '    %-30s %s %s\n' "$_n" "$(du -sk "$_d" 2>/dev/null | awk '{ printf "%.1f", $1 / 1024 }')" \
            "$(ls "$_d" 2>/dev/null | grep -c -v '^db\.opt$')"
    done >"$tmp/rescue-dbs"
    [ -s "$tmp/rescue-dbs" ] && rescue_dbs_show <"$tmp/rescue-dbs" || echo "    (none)"
fi
# Maia's database: where its login is from, and what was found
if [ "$db_driver" = pgsql ]; then _kind="PostgreSQL "; else _kind=; fi
if [ "$db_local" != 1 ]; then
    echo "Maia's ${_kind}database, $db_db, is on $db_host: it is left as it is."
elif [ "$maia_login" = 1 ]; then
    echo "Maia's ${_kind}database here, $db_db: its login works (the account $db_user, from $db_from)"
    case "$db_state" in
    current) echo "  $db_size MB, with this version's layout" ;;
    older)
        echo "  $db_size MB, with an earlier version's layout, which can be upgraded:"
        sed -n '/^To bring it/,$p' "$tmp/rescue-layout" | grep '^  - ' | sed 's/^/  /' | head -n 12
        ;;
    whole) echo "  $db_size MB, with all of Maia's tables (their layout could not be looked at)" ;;
    empty) echo "  it has none of Maia's tables" ;;
    *)
        echo "  $db_size MB, and it is not in order:"
        if [ -s "$tmp/rescue-layout" ]; then sed 's/^/    /' "$tmp/rescue-layout" | head -n 12; fi
        ;;
    esac
elif [ -n "$db_from" ]; then
    echo "Maia's ${_kind}database here, $db_db: its login does not work (the account $db_user, from $db_from)"
    if [ -s "$tmp/rescue-db-why" ]; then sed 's/^/  /' "$tmp/rescue-db-why" | head -n 2; fi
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

# ------------------------- the mail server, the scanner's programs, the rest

# Each of these has its settings in a place of this system's own, and
# packages that put theirs there when they are installed anew.
#
# rescue_fam: how packages are handled here: deb, rpm, arch, freebsd,
# openbsd, netbsd; none where --rescue does not know (settings are moved
# all the same, and nothing is installed again)
rescue_fam=none
case "$OS" in
freebsd|openbsd|netbsd) rescue_fam=$OS ;;
*)
    if command -v dpkg-query >/dev/null 2>&1 && command -v apt-get >/dev/null 2>&1; then
        rescue_fam=deb
    elif command -v rpm >/dev/null 2>&1 && { command -v dnf >/dev/null 2>&1 || command -v yum >/dev/null 2>&1; }; then
        rescue_fam=rpm
    elif command -v pacman >/dev/null 2>&1; then
        rescue_fam=arch
    fi
    ;;
esac
rescue_items="postfix dovecot clamav spamassassin apache"
# rescue_item_name ITEM: as it is called
rescue_item_name() {
    case "$1" in
    postfix) echo Postfix ;;
    dovecot) echo Dovecot ;;
    clamav) echo ClamAV ;;
    spamassassin) echo SpamAssassin ;;
    apache) if [ "$OS" = openbsd ]; then echo "The web server (httpd)"; else echo "The web server (Apache)"; fi ;;
    esac
}
# rescue_item_places ITEM: where its settings are on this system, one a line
rescue_item_places() {
    case "$1:$rescue_fam" in
    postfix:freebsd) echo /usr/local/etc/postfix ;;
    postfix:netbsd) echo /usr/pkg/etc/postfix ;;
    postfix:*) echo /etc/postfix ;;
    dovecot:*) dovecot_conf_dir ;;
    clamav:deb|clamav:arch) echo /etc/clamav ;;
    clamav:freebsd) echo /usr/local/etc/clamd.conf; echo /usr/local/etc/freshclam.conf ;;
    clamav:openbsd) echo /etc/clamd.conf; echo /etc/freshclam.conf ;;
    clamav:netbsd) echo /usr/pkg/etc/clamd.conf; echo /usr/pkg/etc/freshclam.conf ;;
    clamav:*) echo /etc/clamd.d; echo /etc/clamd.conf; echo /etc/freshclam.conf ;;
    spamassassin:deb) echo /etc/spamassassin; echo /etc/mail/spamassassin ;;
    spamassassin:freebsd) echo /usr/local/etc/mail/spamassassin ;;
    spamassassin:netbsd) echo /usr/pkg/etc/spamassassin ;;
    spamassassin:*) echo /etc/mail/spamassassin ;;
    apache:deb) echo /etc/apache2 ;;
    apache:freebsd) echo /usr/local/etc/apache24 ;;
    apache:openbsd) echo /etc/httpd.conf ;;
    apache:netbsd) echo /usr/pkg/etc/httpd ;;
    apache:*) echo /etc/httpd ;;
    esac
}
# rescue_item_settings ITEM: those of them that are here (a link to
# another of them is not one: Debian's /etc/mail/spamassassin)
rescue_item_settings() {
    rescue_item_places "$1" | while read -r _pl; do
        [ -e "$_pl" ] && [ ! -h "$_pl" ] && echo "$_pl"
    done
    return 0
}
# rescue_installed NAME...: the packages of these names that are installed,
# one a line (NAME may be a pattern, as the system's own tools take them:
# 'postfix-*'). OpenBSD's are given whole, with their version, which is how
# it installs one again.
rescue_installed() {
    case "$rescue_fam" in
    deb) dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' "$@" 2>/dev/null | awk '$1 ~ /^.i/ { print $2 }' ;;
    rpm) rpm -qa --qf '%{NAME}\n' "$@" 2>/dev/null ;;
    arch) for _n in "$@"; do pacman -Qq "$_n" 2>/dev/null; done ;;
    freebsd) pkg query -g '%n' "$@" 2>/dev/null ;;
    openbsd)
        pkg_info -q 2>/dev/null >"$tmp/rescue-pkg-all"
        for _n in "$@"; do grep -E "^$_n-[0-9]" "$tmp/rescue-pkg-all"; done
        ;;
    netbsd) for _n in "$@"; do pkg_info -e "$_n" >/dev/null 2>&1 && echo "$_n"; done ;;
    esac | sort -u
    return 0
}
# rescue_owners PATH...: the packages that have files in these places, where
# the system can say (others' settings in the web server's folder: PHP's)
rescue_owners() {
    case "$rescue_fam" in
    deb) dpkg -S "$@" 2>/dev/null | sed 's/: .*//' | tr ',' '\n' | tr -d ' ' ;;
    rpm) find "$@" -maxdepth 2 2>/dev/null | xargs rpm -qf --qf '%{NAME}\n' 2>/dev/null | grep -v ' ' ;;
    arch) find "$@" -maxdepth 2 -type f 2>/dev/null | xargs pacman -Qoq 2>/dev/null ;;
    freebsd)
        find "$@" -maxdepth 2 -type f 2>/dev/null | while read -r _f; do
            _o=$(pkg which -q "$_f" 2>/dev/null) && [ -n "$_o" ] && pkg query '%n' "$_o" 2>/dev/null
        done
        ;;
    esac | sort -u
    return 0
}
# rescue_item_pkgs ITEM: its packages that are installed here
rescue_item_pkgs() {
    {
        case "$1:$rescue_fam" in
        postfix:deb|postfix:rpm) rescue_installed postfix 'postfix-*' ;;
        postfix:arch) rescue_installed postfix postfix-mysql postfix-pgsql postfix-pcre postfix-lmdb postfix-ldap postfix-sqlite postfix-cdb ;;
        postfix:freebsd) rescue_installed 'postfix*' ;;
        postfix:openbsd) rescue_installed postfix ;;
        postfix:netbsd) rescue_installed postfix postfix-mysql postfix-pgsql ;;
        dovecot:deb) rescue_installed 'dovecot-*' ;;
        dovecot:rpm) rescue_installed dovecot 'dovecot-*' ;;
        dovecot:arch) rescue_installed dovecot pigeonhole ;;
        dovecot:freebsd) rescue_installed 'dovecot*' ;;
        dovecot:openbsd) rescue_installed dovecot dovecot-mysql dovecot-postgresql dovecot-pigeonhole ;;
        dovecot:netbsd) rescue_installed dovecot dovecot-mysql dovecot-pgsql ;;
        clamav:deb) rescue_installed clamav 'clamav-*' ;;
        clamav:rpm) rescue_installed clamav 'clamav-*' clamd ;;
        clamav:freebsd) rescue_installed 'clamav*' ;;
        clamav:*) rescue_installed clamav ;;
        spamassassin:deb) rescue_installed spamassassin sa-compile spamc spamd ;;
        spamassassin:openbsd) rescue_installed p5-Mail-SpamAssassin ;;
        spamassassin:*) rescue_installed spamassassin ;;
        apache:deb) rescue_installed apache2 ;;
        apache:rpm) rescue_installed httpd ;;
        apache:freebsd) rescue_installed apache24 ;;
        apache:openbsd) ;;
        apache:*) rescue_installed apache ;;
        esac
        # shellcheck disable=SC2046
        [ "$1" = apache ] && rescue_owners $(rescue_item_settings apache)
    } | sort -u
    return 0
}
# rescue_item_stop ITEM: its services, stopped where they run (the installer
# starts what this host is to have)
rescue_item_stop() {
    case "$1" in
    postfix) _sv="postfix" ;;
    dovecot) _sv="dovecot" ;;
    clamav) _sv="clamav-daemon clamav-freshclam clamd@scan clamd clamav_clamd clamav_freshclam freshclam freshclamd" ;;
    spamassassin) _sv="spamassassin spamd sa-spamd" ;;
    apache) _sv="apache2 httpd apache24 apache" ;;
    esac
    for _s in $_sv; do
        case "$OS" in
        freebsd) [ -x "/usr/local/etc/rc.d/$_s" ] && service "$_s" onestop >/dev/null 2>&1 ;;
        openbsd) rcctl check "$_s" >/dev/null 2>&1 && rcctl stop "$_s" >/dev/null 2>&1 ;;
        netbsd) [ -x "/etc/rc.d/$_s" ] && "/etc/rc.d/$_s" status >/dev/null 2>&1 && "/etc/rc.d/$_s" forcestop >/dev/null 2>&1 ;;
        *) systemctl is-active -q "$_s" 2>/dev/null && systemctl stop "$_s" >/dev/null 2>&1 ;;
        esac
    done
    return 0
}
# rescue_without PATTERN COMMAND...: runs the command, leaving out the lines
# of what it says that match (an extended regular expression), and returns
# its status
rescue_without() {
    _rw=$1; shift
    { "$@" 2>&1; echo $? >"$tmp/rescue-status"; } | grep -v -E -e "$_rw"
    [ "$(cat "$tmp/rescue-status" 2>/dev/null)" = 0 ]
}

# The packages of a line that is ticked are removed, and installed as on a
# new host, which puts their own settings where the old ones were moved
# from: rescue_fetch (before anything changes), rescue_remove,
# rescue_install. The package manager says what it does.
#
# rescue_unfinished: the packages a --rescue that stopped had removed and
# not installed again, as "ITEM PACKAGE..." lines: the next --rescue
# installs them, with what it finds installed.
rescue_unfinished=/var/backups/maia-rescue-unfinished
# rescue_item_data ITEM: the folders of what it has downloaded or written,
# which --rescue keeps and the removal of its packages does not, on some
# systems: Debian's packages delete ClamAV's signatures and SpamAssassin's
# rules as they are removed, and the purge of its Apache deletes the logs.
rescue_item_data() {
    case "$1:$rescue_fam" in
    clamav:freebsd|clamav:openbsd) echo /var/db/clamav ;;
    clamav:netbsd) echo /var/clamav ;;
    clamav:*) echo /var/lib/clamav ;;
    spamassassin:freebsd|spamassassin:openbsd) echo /var/db/spamassassin ;;
    spamassassin:netbsd) echo /var/spamassassin ;;
    spamassassin:*) echo /var/lib/spamassassin ;;
    apache:deb) echo /var/log/apache2 ;;
    esac
}
# rescue_data_aside ITEM: each of those folders is renamed, to
# FOLDER.maia-rescue beside it, with an empty one of the same owner and mode
# in its place for the packages' own scripts, while the packages are removed
# and installed. (One that is there already is from a --rescue that stopped
# at this line, and is the one to keep.)
rescue_data_aside() {
    rescue_item_data "$1" | while read -r _dd; do
        [ -n "$_dd" ] && [ -d "$_dd" ] && [ ! -h "$_dd" ] || continue
        [ -e "$_dd.maia-rescue" ] && continue
        [ -n "$(ls -A "$_dd" 2>/dev/null)" ] || continue
        _own=$(ls -ldn "$_dd" | awk '{ print $3 ":" $4 }')
        _mode=$(stat -c %a "$_dd" 2>/dev/null || stat -f %Lp "$_dd" 2>/dev/null || echo 755)
        if mv "$_dd" "$_dd.maia-rescue" 2>/dev/null; then
            mkdir "$_dd" && chown "$_own" "$_dd" && chmod "$_mode" "$_dd"
        else
            warn "$_dd could not be moved out of the way (a file system of its own?):"
            warn "the removal of the packages may delete what is in it"
        fi
    done
    return 0
}
# rescue_data_back ITEM: and renamed back, in place of the folder the new
# packages have there by then, which goes with what they put in it.
rescue_data_back() {
    rescue_item_data "$1" | while read -r _dd; do
        [ -n "$_dd" ] && [ -d "$_dd.maia-rescue" ] || continue
        if [ -e "$_dd" ] && ! mv "$_dd" "$_dd.maia-rescue-new"; then
            warn "what was in $_dd is kept in $_dd.maia-rescue: it could not be put back"
            continue
        fi
        if mv "$_dd.maia-rescue" "$_dd"; then
            [ -d "$_dd.maia-rescue-new" ] && rm -rf "$_dd.maia-rescue-new"
        else
            [ -e "$_dd.maia-rescue-new" ] && mv "$_dd.maia-rescue-new" "$_dd"
            warn "what was in $_dd is kept in $_dd.maia-rescue: it could not be put back"
        fi
    done
    return 0
}

# Packages that are locked (pkg lock on FreeBSD), or on hold (apt-mark hold
# on Debian and Ubuntu). pkg refuses to remove one that is locked, and
# apt-get to purge one on hold, and --rescue would then stop half way, with
# the settings moved aside. So they are found before anything changes, and
# "What --rescue does" names them: the word typed there covers unlocking
# them, and unattended a line UPGRADE_UNLOCK in installer.tmpl. Each is
# unlocked as its line of the list is done, and locked again once it is
# installed again (sa_packages_lock, sa_lock_called: frontend/sa-system.sh).
#
# rescue_locked PACKAGE...: those of them that are locked, one a line
rescue_locked() {
    [ "$#" -gt 0 ] || return 0
    case "$rescue_fam" in
    deb)
        apt-mark showhold 2>/dev/null >"$tmp/rescue-held"
        for _lp in "$@"; do grep -x -F -e "$_lp" "$tmp/rescue-held"; done
        ;;
    freebsd)
        for _lp in "$@"; do
            [ "$(pkg query '%k' "$_lp" 2>/dev/null)" = 1 ] && echo "$_lp"
        done
        ;;
    esac
    return 0
}
# rescue_with_needing PACKAGE...: FreeBSD: they, and all that needs them,
# which go with them (pkg delete -R), one a line. (pkg's own list of that,
# db_conflict_removal, names only the locked ones when there are any.)
rescue_with_needing() {
    _wn=" $* "
    _more=$*
    while [ -n "$_more" ]; do
        _next=
        for _x in $_more; do
            for _y in $(pkg query '%rn' "$_x" 2>/dev/null); do
                case "$_wn" in *" $_y "*) continue ;; esac
                _wn="$_wn$_y "
                _next="$_next $_y"
            done
        done
        _more=$_next
    done
    for _x in $_wn; do echo "$_x"; done
}
# rescue_unlock LINE: the locked packages of that line of the list (an item,
# or dbserver) are unlocked, to be removed. rescue_unlocked: those that are
# unlocked now and not locked again yet.
rescue_unlocked=
rescue_unlock() {
    [ -s "$tmp/rescue-lock-$1" ] || return 0
    for _lp in $(cat "$tmp/rescue-lock-$1"); do
        if sa_packages_lock off "$_lp"; then
            rescue_unlocked="$rescue_unlocked $_lp"
        else
            warn "$_lp could not be unlocked"
        fi
    done
    [ -z "$rescue_unlocked" ] || ok "$(sa_lock_called), and unlocked to be removed:$rescue_unlocked"
    return 0
}
# rescue_lock_again: they are locked again, those that are installed. (Also
# when --rescue stops: rescue_gave_up, and maia-upgrade.sh's on_exit.)
rescue_lock_again() {
    _la=
    for _lp in $rescue_unlocked; do
        sa_pkg_here "$_lp" && sa_packages_lock on "$_lp" && _la="$_la $_lp"
    done
    rescue_unlocked=
    [ -z "$_la" ] && return 0
    ok "$(sa_lock_called) again:$_la"
    rescue_note "Unlocked for this, and $(sa_lock_called) again:$_la"
    return 0
}
# rescue_install_locked: FreeBSD: the locked packages that the install after
# --rescue has in its way: named in its "pkg install" lines, or to be
# changed for them, by pkg's dry run (pkg_plan, upgrade/requirements.sh).
# One a line; nothing where none is locked at all.
rescue_install_locked() {
    [ "$OS" = freebsd ] && [ -n "$(pkg query -a '%k' 2>/dev/null | grep -x 1)" ] || return 0
    (
        . ./upgrade/requirements.sh
        packages_find
        # (the installer's other lines, by name: pkg_plan runs them with
        # nothing but pkg in PATH)
        _bls="git wget postfix-$(db_type) dovecot apache24 $(db_client_wanted | sed 's/-client$/-server/')"
        rescue_base_lines() {
            for _bl in $_bls; do pkg install -y "$_bl"; done
        }
        pkg_plan install_scanner_packages install_web_packages rescue_base_lines
        echo "$pkg_plan_locked"
    ) 2>/dev/null | grep -v -x -e maia -e ''
    return 0
}

# rescue_fetch PACKAGE...: the packages downloaded to where the install
# that follows their removal finds them, so that a mirror that cannot be
# reached is found out while the packages are still here. Status 1 when it
# could not. (Its caller keeps what the package manager says.)
#
# OpenBSD's pkg_add downloads only what it installs: it is asked what it
# would do to install each again, which reads the package from the mirror.
# NetBSD's pkgin downloads nothing for a package that is installed: the
# package is put in pkgin's cache from its repository, by name.
rescue_fetch() {
    [ "$#" -gt 0 ] || return 0
    case "$rescue_fam" in
    deb)
        DEBIAN_FRONTEND=noninteractive apt-get install -y -q --reinstall --download-only "$@" && return 0
        # (the lists are old, or the mirrors have a newer version than the
        # one installed, which is the one the install then gets)
        apt-get update -q || true
        DEBIAN_FRONTEND=noninteractive apt-get install -y -q --reinstall --download-only "$@" && return 0
        _dl=$(mktemp -d /tmp/maia-rescue-debs.XXXXXX) || return 1
        ( cd "$_dl" && apt-get download -q "$@" )
        _st=$?
        find "$_dl" -maxdepth 1 -name '*.deb' -type f -exec rm -f {} +
        rmdir "$_dl" 2>/dev/null
        return "$_st"
        ;;
    rpm)
        _dnf=dnf
        command -v dnf >/dev/null 2>&1 || _dnf=yum
        # (the version that is installed, where the mirrors still have it;
        # else the one they have now; and what is not installed)
        "$_dnf" reinstall -y --downloadonly "$@" || "$_dnf" upgrade -y --downloadonly "$@" \
            || "$_dnf" install -y --downloadonly "$@" || return 1
        ;;
    arch) pacman -Sw --noconfirm "$@" || return 1 ;;
    freebsd) pkg fetch -y "$@" || return 1 ;;
    openbsd)
        pkg_add -n -I -r -D installed "$@" >"$tmp/rescue-pkg-add-n" 2>&1
        _st=$?
        cat "$tmp/rescue-pkg-add-n"
        [ "$_st" = 0 ] || return 1
        grep -q -i -e "can't find" -e "can't install" "$tmp/rescue-pkg-add-n" && return 1
        ;;
    netbsd)
        . ./netbsd/scripts/packages-lib.sh
        pkgin_ready || return 1
        _url=$(sed -n '/^[a-z]*:\/\//{p;q;}' /usr/pkg/etc/pkgin/repositories.conf 2>/dev/null \
            | sed "s/\$arch/$(uname -p)/g; s/\$osrelease/$(uname -r | sed 's/_.*//')/g")
        [ -n "$_url" ] || { echo "no repository in /usr/pkg/etc/pkgin/repositories.conf"; return 1; }
        pkgin avail 2>/dev/null | awk '{ print $1 }' >"$tmp/rescue-avail"
        mkdir -p /var/db/pkgin/cache
        for _p in "$@"; do
            _full=$(grep -E "^$_p-[0-9][^-]*$" "$tmp/rescue-avail" | tail -n 1)
            [ -n "$_full" ] || { echo "$_p is not among the packages of $_url"; return 1; }
            ftp -o "/var/db/pkgin/cache/$_full.tgz" "$_url/$_full.tgz" || return 1
        done
        ;;
    *) return 1 ;;
    esac
    return 0
}
# rescue_remove ITEM PACKAGE...: the packages removed, and nothing else:
# below what works out dependencies, which would take what needs them too,
# or put another in their place (apt installs another mail server for a
# Postfix that is removed).
#
# Debian and Ubuntu: removed, not purged. A purge is what deletes the mail
# in Postfix's queue, and the accounts. Apache's own package alone is
# purged, as only a first install of it enables its modules.
# Arch: what was changed of a package's settings outside the folders that
# were moved is kept by pacman, as FILE.pacsave.
rescue_remove() {
    _ri=$1
    shift
    [ "$#" -gt 0 ] || return 0
    case "$rescue_fam" in
    deb)
        _purge=
        _rest=
        for _p in "$@"; do
            if [ "$_ri" = apache ] && [ "$_p" = apache2 ]; then _purge=apache2; else _rest="$_rest $_p"; fi
        done
        # (a package's script that looks into the settings that were moved:
        # postfix-mysql's takes its line out of Postfix's dynamicmaps.cf)
        # shellcheck disable=SC2086
        if [ -n "$_rest" ]; then
            rescue_without '^[a-z]+: /etc/.*: No such file or directory$' \
                dpkg --remove --force-depends $_rest || return 1
        fi
        if [ -n "$_purge" ]; then dpkg --purge --force-depends "$_purge" || return 1; fi
        ;;
    rpm)
        # rpm warns of each of the settings that were moved that it could
        # not remove the file
        rescue_without '^warning: file .*: remove failed: No such file or directory$' \
            rpm -e --nodeps "$@" || return 1
        ;;
    arch) pacman -Rdd --noconfirm "$@" || return 1 ;;
    freebsd)
        # pkg names each of the settings that were moved as a missing
        # file, and says which account to remove by hand: not for a package
        # that is put straight back
        rescue_without ': missing file /|^==> You should manually remove ' \
            pkg delete -f -y "$@" || return 1
        ;;
    openbsd)
        # pkg_delete says of each of the settings that were moved that the
        # file does not exist, and has the package's advice on what else to
        # delete with it (ClamAV's signatures, sa-update's keys), which is
        # not for a package that is put straight back
        rescue_without '^File .* does not exist$|^You should also run |^--- -.* -+$' \
            pkg_delete -I "$@" || return 1
        ;;
    netbsd)
        # (a package says as it goes which accounts, files and folders
        # are no longer used and can be removed, Postfix's queue among
        # them: not for one that is put straight back, and shown only if
        # the removal fails)
        if ! pkg_delete -f "$@" >"$tmp/rescue-pkg-delete" 2>&1; then
            cat "$tmp/rescue-pkg-delete"
            return 1
        fi
        ;;
    *) return 1 ;;
    esac
    return 0
}
# rescue_install ITEM PACKAGE...: the packages installed, as on a new host.
#
# Debian and Ubuntu: dpkg remembers the settings of a package that was
# removed, and does not put back a file that is gone unless told to
# (--force-confmiss; UCF_FORCE_CONFFMISS for the files ucf keeps). Postfix's
# answers to its package's questions are forgotten first, as it writes
# main.cf from them, the old mail domains among them. The services are not
# started (policy-rc.d): the installer starts what this host is to have.
# What only a first install does is done after it: Apache's PHP module is
# enabled again, and Dovecot gets its links to the system's certificate.
rescue_install() {
    _ri=$1
    shift
    [ "$#" -gt 0 ] || return 0
    case "$rescue_fam" in
    deb)
        if [ "$_ri" = postfix ] && command -v debconf-communicate >/dev/null 2>&1; then
            echo PURGE | debconf-communicate postfix >/dev/null 2>&1
        fi
        # (rescue_policy_rc: maia-upgrade.sh's on_exit removes it too, if
        # this is interrupted)
        if [ ! -e /usr/sbin/policy-rc.d ]; then
            rescue_policy_rc=1
            printf '#!/bin/sh\nexit 101\n' >/usr/sbin/policy-rc.d && chmod 755 /usr/sbin/policy-rc.d
        fi
        # (A package that stayed may need one that was removed. apt then
        # installs no newer version of the others, as that takes their
        # dependencies along: "Unmet dependencies". So what is needed is put
        # back first, and nothing removed for it.)
        if ! apt-get check -q >/dev/null 2>&1; then
            DEBIAN_FRONTEND=noninteractive UCF_FORCE_CONFFMISS=1 apt-get install -y -q -f --no-remove \
                -o Dpkg::Options::=--force-confmiss -o Dpkg::Options::=--force-confdef
        fi
        DEBIAN_FRONTEND=noninteractive UCF_FORCE_CONFFMISS=1 apt-get install -y -q \
            -o Dpkg::Options::=--force-confmiss -o Dpkg::Options::=--force-confdef "$@"
        _st=$?
        [ "$rescue_policy_rc" = 1 ] && rm -f /usr/sbin/policy-rc.d
        rescue_policy_rc=0
        [ "$_st" = 0 ] || return 1
        if [ "$_ri" = apache ]; then
            for _m in /etc/apache2/mods-available/php*.load; do
                [ -f "$_m" ] || continue
                # (PHP's module does not go with the one for many threads,
                # which a new Apache comes with)
                a2dismod -q mpm_event >/dev/null 2>&1
                a2enmod -q mpm_prefork "$(basename "$_m" .load)" >/dev/null 2>&1
            done
        fi
        if [ "$_ri" = dovecot ] && [ -d /etc/dovecot/private ] && [ ! -e /etc/dovecot/private/dovecot.pem ] \
                && [ ! -e /etc/dovecot/private/dovecot.key ] && [ -e /etc/ssl/certs/ssl-cert-snakeoil.pem ] \
                && [ -e /etc/ssl/private/ssl-cert-snakeoil.key ]; then
            ln -s /etc/ssl/certs/ssl-cert-snakeoil.pem /etc/dovecot/private/dovecot.pem
            ln -s /etc/ssl/private/ssl-cert-snakeoil.key /etc/dovecot/private/dovecot.key
        fi
        ;;
    rpm)
        _dnf=dnf
        command -v dnf >/dev/null 2>&1 || _dnf=yum
        "$_dnf" install -y "$@" || return 1
        ;;
    arch) pacman -S --noconfirm "$@" || return 1 ;;
    freebsd) pkg install -y "$@" || return 1 ;;
    openbsd) pkg_add -I "$@" || return 1 ;;
    netbsd)
        . ./netbsd/scripts/packages-lib.sh
        pkgin_all "$@" || return 1
        ;;
    *) return 1 ;;
    esac
    return 0
}
# rescue_mail_domains: the domains Postfix here takes mail for by its own
# settings, beside this host's names: those written in mydestination,
# virtual_mailbox_domains, virtual_alias_domains and relay_domains, and in
# the files those name. (Domains that Maia's database lists are found in
# none of them.) One a line; nothing where Postfix does not say.
rescue_mail_domains() {
    _pc=$(pf_postconf_path)
    [ -n "$_pc" ] || return 0
    _cd=$(rescue_item_settings postfix | head -n 1)
    [ -n "$_cd" ] && [ -f "$_cd/main.cf" ] || return 0
    # (this host's names: Postfix's, the system's, and Debian's /etc/mailname)
    _own=" localhost localhost.localdomain $("$_pc" -c "$_cd" -x -h myhostname 2>/dev/null) $("$_pc" -c "$_cd" -x -h mydomain 2>/dev/null) $("$_pc" -c "$_cd" -x -h myorigin 2>/dev/null) $(hostname 2>/dev/null) $(hostname -f 2>/dev/null) $(cat /etc/mailname 2>/dev/null) "
    _own=$(printf '%s' "$_own" | tr 'A-Z' 'a-z')
    for _par in mydestination virtual_mailbox_domains virtual_alias_domains relay_domains; do
        "$_pc" -c "$_cd" -x -h "$_par" 2>/dev/null
    done | tr ', \t' '\n\n\n' | while read -r _v; do
        _file=
        case "$_v" in
        "") continue ;;
        hash:/*|texthash:/*|lmdb:/*|btree:/*|cdb:/*) _file=${_v#*:} ;;
        /*) _file=$_v ;;
        *:*) continue ;;
        *) echo "$_v" ;;
        esac
        [ -n "$_file" ] && [ -f "$_file" ] && sed -e 's/#.*//' -e 's/^[[:space:]]*//' "$_file" | awk 'NF { print $1 }'
    done | tr 'A-Z' 'a-z' | sort -u | while read -r _d; do
        case "$_d" in *.*) ;; *) continue ;; esac
        case "$_d" in localhost.*|*[!a-z0-9.-]*) continue ;; esac
        case "$_own" in *" $_d "*) continue ;; esac
        echo "$_d"
    done
    return 0
}
# rescue_cron_accounts: the accounts whose crontab has the installer's jobs
# (between its marker lines), one a line
rescue_cron_accounts() {
    cron_values
    _du=$(setting "$conf_dir/maiad.conf" daemon_user 2>/dev/null) || _du=
    for _a in root "$cron_account" $_du; do
        id "$_a" >/dev/null 2>&1 || continue
        cron_lines "$_a" | grep -q '^# begin_maia_cron' && echo "$_a"
    done | sort -u
    return 0
}

# Maia's patched SpamAssassin, in place of the system's package
# (frontend/sa-source.sh)
#
# rescue_sa: release (it is removed, and the pinned release installed as on
# a new host), or keep (it is left, and rescue_sa_why says why), or nothing
# (the system's package, as any other). rescue_sa_has: its version, nothing
# where a --rescue that stopped had removed it.
rescue_sa=; rescue_sa_has=; rescue_sa_to=; rescue_sa_why=
. ./frontend/sa-source.sh
if [ -f "$sa_marker" ]; then
    # (its work folder goes with this script's own, however it ends)
    sa_tmp=$tmp
    rescue_sa_to=$(sa_full)
    if sa_source_here; then
        rescue_sa_has=$(sa_perl_version | cut -d ' ' -f 1)
        rescue_sa=release
        if sa_older "$rescue_sa_to" "$rescue_sa_has"; then
            rescue_sa=keep
            rescue_sa_why="it is newer than the $rescue_sa_to this version of Maia installs"
        fi
    elif ! sa_package_installed && sa_source_offered; then
        rescue_sa=release
    fi
fi

# What is here of each
for _it in $rescue_items; do
    rescue_item_settings "$_it" >"$tmp/rescue-set-$_it"
    rescue_item_pkgs "$_it" >"$tmp/rescue-pkg-$_it"
    # (rescue-add: what is to be installed: those, and what a --rescue that
    # stopped at this line had removed)
    {
        cat "$tmp/rescue-pkg-$_it"
        [ -f "$rescue_unfinished" ] \
            && awk -v it="$_it" '$1 == it { for (i = 2; i <= NF; i++) print $i }' "$rescue_unfinished"
    } | sort -u >"$tmp/rescue-add-$_it"
    # (said without the words the tests take for a warning)
    if [ -s "$tmp/rescue-pkg-$_it" ]; then
        _fi="installed"
    elif [ -s "$tmp/rescue-add-$_it" ]; then
        _fi="removed by a --rescue that stopped"
    else
        _fi="no package of it here"
    fi
    if [ "$_it" = apache ] && [ "$OS" = openbsd ]; then _fi="OpenBSD's own"; fi
    # (a release has no packages; one of the system's that is here beside it
    # goes too, unless another package needs it)
    if [ "$_it" = spamassassin ] && [ -n "$rescue_sa" ]; then
        : >"$tmp/rescue-add-$_it"
        if [ "$rescue_sa" = keep ]; then
            : >"$tmp/rescue-set-$_it"
            : >"$tmp/rescue-pkg-$_it"
            _fi="$(sa_ours_here), left as it is"
        else
            { sa_package_installed && [ -z "$(sa_package_needed_by)" ]; } || : >"$tmp/rescue-pkg-$_it"
            _fi="installed, $(sa_ours_here)"
            [ -n "$rescue_sa_has" ] || _fi="Maia's own, removed by a --rescue that stopped"
        fi
    fi
    if [ -s "$tmp/rescue-set-$_it" ]; then
        _fs="settings in $(tr '\n' ' ' <"$tmp/rescue-set-$_it" | sed 's/ $//')"
    else
        _fs="no settings found"
    fi
    if [ "$_it" = spamassassin ] && [ "$rescue_sa" = keep ]; then _fs="its settings stay too"; fi
    echo "$(rescue_item_name "$_it"): $_fi; $_fs"
    # the list's line: "installed, /etc/postfix". The path comes after a tab:
    # it is there only where the box has the room (ui_fit, in frontend/ui.sh)
    if [ "$_it" = apache ] && [ "$OS" = openbsd ]; then _fl="OpenBSD's own"
    elif [ "$_it" = spamassassin ] && [ -n "$rescue_sa" ]; then
        if [ -n "$rescue_sa_has" ]; then
            _fl="installed, $rescue_sa_has"
            # (one from before its version said so)
            case "$rescue_sa_has" in
            *-maia*) ;;
            *) grep -q '^PATCH=.' "$sa_marker" 2>/dev/null && _fl="$_fl, patched" ;;
            esac
        else
            _fl="removed by a rescue that stopped"
        fi
        [ "$rescue_sa" = keep ] && _fl="$_fl, stays"
    elif [ -s "$tmp/rescue-pkg-$_it" ]; then
        _fl="installed"
        [ "$_it" = spamassassin ] && _fl="installed, $(sa_perl_version | cut -d ' ' -f 1) (system package)"
    elif [ -s "$tmp/rescue-add-$_it" ]; then _fl="removed by a rescue that stopped"
    else _fl="not installed"; fi
    [ -s "$tmp/rescue-set-$_it" ] && _fl="$_fl$(printf '\t'), $(tr '\n' ' ' <"$tmp/rescue-set-$_it" | sed 's/ $//')"
    eval "rescue_found_$_it=\$_fl"
    if [ "$_it" = postfix ]; then
        : >"$tmp/rescue-domains"
        [ -s "$tmp/rescue-set-postfix" ] && rescue_mail_domains >"$tmp/rescue-domains" 2>/dev/null
        if [ -s "$tmp/rescue-domains" ]; then
            echo "  its settings name mail domains beside this host's own:"
            sed 's/^/    /' "$tmp/rescue-domains" | head -n 30
        fi
    fi
done
rescue_cron_accounts >"$tmp/rescue-cron"
if [ -s "$tmp/rescue-cron" ]; then
    _cl=$(tr '\n' ' ' <"$tmp/rescue-cron" | sed 's/ $//; s/ /, /g')
    rescue_found_cron="the installer's, of $_cl"
    echo "The installer's cron jobs: in the crontab of $_cl"
else
    rescue_found_cron="none of the installer's"
    echo "The installer's cron jobs: none found"
fi

# --------------------------------------------------------- what will be done

# The database, as found. can_drop: the server here lets its root in, or the
# administrator that was asked for: Maia's database can go with its account.
# can_wipe: Maia's own login works: its tables can go. can_erase: there is a
# server here to start over (or the data of one). needed: it cannot be used as
# it is, or its packages cannot stay. others: the databases there that are not
# Maia's.
can_drop=0; can_wipe=0; can_erase=0; needed=0; db_why=
if [ "$db_local" != 1 ]; then
    db_why="it is on $db_host, which --rescue leaves as it is"
elif [ "$maia_login" = 1 ]; then
    can_wipe=1
elif [ "$db_driver" != mysql ]; then
    db_why="it is a PostgreSQL one, and Maia's login to it does not work: --rescue leaves it as it is"
fi
if [ "$db_driver" = mysql ] && [ "$db_local" = 1 ]; then
    if [ -n "$server_bin" ] && [ "$server_login" = 1 ]; then
        can_drop=1
    elif [ "$maia_login" != 1 ] && { [ -n "$server_bin" ] || [ "$datadir_full" = 1 ]; }; then
        needed=1
    fi
fi
{ [ -n "$server_bin" ] || [ "$datadir_full" = 1 ]; } && can_erase=1
[ -n "$conflict" ] && { needed=1; can_erase=1; }
others=0
[ -s "$tmp/rescue-dbs" ] && others=$(rescue_dbs_others <"$tmp/rescue-dbs" | awk 'END { print NR + 0 }')

# The list, each line with what was found of it, and how it comes: ticked
# where something of it is here, but for the web server; the database server
# only where it cannot be used; and Maia's database only where it is there
# and not in order.
tick_maia=off
if [ -s "$tmp/rescue-move" ]; then
    found_maia="$(wc -l <"$tmp/rescue-move" | tr -d ' ') found"
    [ "$rescue_maiad" = 1 ] && found_maia="$found_maia, maiad runs"
    tick_maia=on
else
    found_maia="none found"
fi
[ "$old_package" = 1 ] && tick_maia=on
tick_dbserver=off
if [ "$can_erase" != 1 ]; then
    found_dbserver="none on this host"
elif [ -n "$conflict" ]; then
    found_dbserver="its packages are in the way"; tick_dbserver=on
elif [ "$needed" = 1 ] && [ "$server_answers" = 1 ]; then
    found_dbserver="runs, but no login to it works"; tick_dbserver=on
elif [ "$needed" = 1 ]; then
    found_dbserver="cannot be used as it is"; tick_dbserver=on
elif [ "$can_drop" != 1 ] && { [ "$db_driver" != mysql ] || [ "$db_local" != 1 ]; }; then
    found_dbserver="not Maia's: $(rescue_count "$others" database)"
elif [ -z "$db_state" ]; then
    found_dbserver="holds $(rescue_count "$others" database), not Maia's"
elif [ "$others" = 0 ]; then
    found_dbserver="works, holds Maia's database alone"
else
    found_dbserver="works, holds $(rescue_count "$others" "other database") too"
fi
tick_maiadb=off
_wipe="   Wipe Maia's database: "
if [ -n "$db_state" ]; then
    # (what is after the tab is there where the box has the room)
    _wipe="   Wipe Maia's database" _again=": reinstall Maia's schema$(printf '\t') ($db_db, $db_size MB)"
    case "$db_state" in
    empty) found_maiadb="$_wipe: reinstall Maia's schema$(printf '\t') ($db_db, empty already)" ;;
    damaged) found_maiadb="$_wipe, not in order$_again"; tick_maiadb=on ;;
    nologin) found_maiadb="$_wipe, login fails$_again"; tick_maiadb=on ;;
    *) found_maiadb="$_wipe$_again" ;;
    esac
elif [ "$can_drop" = 1 ]; then
    found_maiadb="${_wipe}there is no $db_db here"
elif [ "$db_local" != 1 ]; then
    found_maiadb="${_wipe}left as it is, on $db_host"
elif [ -n "$db_why" ]; then
    found_maiadb="${_wipe}left as it is, its login fails"
else
    found_maiadb="${_wipe}only with the server"
fi
# (the rest: ticked where a package of it or its settings are here)
for _it in $rescue_items; do
    _on=off
    if [ "$_it" != apache ] && { [ -s "$tmp/rescue-pkg-$_it" ] || [ -s "$tmp/rescue-add-$_it" ] || [ -s "$tmp/rescue-set-$_it" ]; }; then _on=on; fi
    if [ "$_it" = spamassassin ] && [ -n "$rescue_sa" ]; then _on=on; fi
    eval "tick_$_it=\$_on"
done
tick_cron=off
[ -s "$tmp/rescue-cron" ] && tick_cron=on

rescue_has() { case " $rescue_chosen " in *" $1 "*) return 0 ;; esac; return 1; }
if [ "$UNATTENDED" = 1 ]; then
    # as it comes; the database server only where it has to be cleared,
    # which is asked for by name below
    rescue_chosen=
    for _k in maia postfix dovecot clamav spamassassin cron; do
        eval "_on=\$tick_$_k"
        [ "$_on" = on ] && rescue_chosen="$rescue_chosen $_k"
    done
    if [ "$tick_maiadb" = on ] || [ "${MAIA_INSTALL_RESCUE_MAIADB:-}" = wipe ]; then rescue_chosen="$rescue_chosen maiadb"; fi
    [ "$needed" = 1 ] && rescue_chosen="$rescue_chosen dbserver"
    [ "${MAIA_INSTALL_RESCUE_APACHE:-0}" = 1 ] && rescue_chosen="$rescue_chosen apache"
    _kept=
    for _k in $rescue_chosen; do
        case " ${MAIA_INSTALL_RESCUE_KEEP:-} " in *" $_k "*) ;; *) _kept="$_kept $_k" ;; esac
    done
    rescue_chosen=$_kept
else
    rescue_chosen=$(sh ./frontend/choose.sh "Rescue mode: what to clear" \
"Tick what to clear. Settings are moved to a backup folder, not deleted; packages are removed, and installed as on a new host. The database server's data is moved aside whole, every database in it. Maia's database, left unticked, is kept for the new install. Mailboxes and queued mail are never touched." \
        maia "Maia's folders: $found_maia" "$tick_maia" \
        dbserver "Database server: $found_dbserver" "$tick_dbserver" \
        maiadb "$found_maiadb" "$tick_maiadb" \
        postfix "Postfix: $rescue_found_postfix" "$tick_postfix" \
        dovecot "Dovecot: $rescue_found_dovecot" "$tick_dovecot" \
        clamav "ClamAV: $rescue_found_clamav" "$tick_clamav" \
        spamassassin "SpamAssassin: $rescue_found_spamassassin" "$tick_spamassassin" \
        cron "Cron jobs: $rescue_found_cron" "$tick_cron" \
        apache "$(rescue_item_name apache | sed 's/^The web server/Web server/'): $rescue_found_apache" off) || {
        fail "left at the list: nothing changed"
        [ "$server_started" = 1 ] && rescue_server stop >/dev/null 2>&1
        exit 1
    }
    rescue_chosen=$(echo $rescue_chosen)
fi

do_maia=0
rescue_has maia && do_maia=1
# erase=1: the server here is started over, Maia's database with it. Else
# maia_db: what becomes of Maia's database: drop (with its account, from the
# server here), wipe (its tables alone, with Maia's own login), or none.
maia_db=none; erase=0
rescue_has dbserver && [ "$can_erase" = 1 ] && erase=1
if [ "$erase" = 0 ] && rescue_has maiadb && [ -n "$db_state" ] && [ "$db_state" != empty ]; then
    # (a Maia that stays here keeps its login: its tables are made anew)
    if [ "$can_wipe" = 1 ] && { [ "$do_maia" = 0 ] || [ "$can_drop" = 0 ]; }; then maia_db=wipe
    elif [ "$can_drop" = 1 ]; then maia_db=drop; fi
fi
# db_next: what the new install finds of its database, on this host:
#   make    nothing: it makes the database, on the server here
#   empty   the database, with none of Maia's tables, and its login
#   kept    the database as it was, and its login
#   none    nothing that this knows of
db_next=none
if [ "$do_maia" = 1 ]; then
    if [ "$erase" = 1 ]; then db_next=make
    elif [ "$maia_db" = drop ]; then
        # (an administrator's login that was typed is not the installer's)
        if [ "$admin_typed" = 1 ]; then db_next=empty; else db_next=make; fi
    elif [ "$maia_db" = wipe ] || { [ "$db_state" = empty ] && [ "$can_wipe" = 1 ]; }; then db_next=empty
    elif [ -n "$db_state" ]; then db_next=kept
    elif [ "$can_drop" = 1 ]; then
        if [ "$admin_typed" = 1 ]; then db_next=empty; else db_next=make; fi
    fi
fi

# the packages of each line that are locked, and of the database server's:
# those in the way, with what goes with them
for _it in $rescue_items; do
    : >"$tmp/rescue-lock-$_it"
    rescue_has "$_it" || continue
    # shellcheck disable=SC2046
    rescue_locked $(cat "$tmp/rescue-pkg-$_it") >"$tmp/rescue-lock-$_it"
done
: >"$tmp/rescue-lock-dbserver"
if [ "$erase" = 1 ] && [ -n "$conflict" ]; then
    # shellcheck disable=SC2046
    if [ "$OS" = freebsd ]; then
        rescue_locked $(rescue_with_needing $conflict) >"$tmp/rescue-lock-dbserver"
    else
        rescue_locked $(db_conflict_removal $conflict) >"$tmp/rescue-lock-dbserver"
    fi
fi
# rescue_say_locks LINE THEN: said under a line of what --rescue does
rescue_say_locks() {
    [ -s "$tmp/rescue-lock-$1" ] || return 0
    echo "  $(sa_lock_called): $(tr '\n' ' ' <"$tmp/rescue-lock-$1" | sed 's/ $//')"
    echo "  Unlocked for that$2."
}

stage "What --rescue does"
nothing=1
if [ "$do_maia" = 1 ]; then
    if [ -s "$tmp/rescue-move" ]; then
        nothing=0
        echo "- moves Maia's folders above to $rescue_dir"
    fi
    [ "$rescue_maiad" = 1 ] && { nothing=0; echo "- stops maiad"; }
    [ "$old_package" = 1 ] && { nothing=0; echo "- removes the maia package (its configuration is moved first)"; }
else
    echo "- Maia's folders stay as they are"
fi
if [ "$erase" = 1 ]; then
    nothing=0
    echo "- starts the database server here over, empty: its data folder, $datadir,"
    echo "  is renamed to $datadir.maia-rescue-${rescue_dir##*-rescue-},"
    if [ "$others" != 0 ]; then
        echo "  with EVERY database in it: Maia's, and"
        rescue_dbs_others <"$tmp/rescue-dbs" | rescue_dbs_show
    else
        echo "  with Maia's database in it"
    fi
    if [ -n "$conflict" ]; then
        echo "  and these packages are removed, with what depends on them:"
        if [ -s "$tmp/rescue-lock-dbserver" ] && [ "$OS" = freebsd ]; then
            rescue_with_needing $conflict | sed 's/^/    /'
        else
            db_conflict_removal $conflict | sed 's/^/    /'
        fi
        rescue_say_locks dbserver ""
        echo "  Then the installer installs $(db_conflict_wanted | sed 's/-client$/-server/') if a local server is asked for."
    elif [ "$datadir" = "$(rescue_default_datadir)" ]; then
        echo "  Its settings (option files) move aside too, and its packages' own are put"
        echo "  back. It is started once on the empty data folder, to see that it does."
    else
        echo "  It is started once on the empty data folder, to see that it does."
    fi
elif [ "$maia_db" = drop ]; then
    nothing=0
    echo "- drops the database $db_db ($db_size MB) and the account $db_user from the server here;"
    echo "  the other databases there stay, and so does the server"
    [ "$do_maia" = 0 ] && echo "  Both are made again, with Maia's tables, for the Maia that stays here"
    [ "$db_next" = empty ] && echo "  Both are made again, empty, for the new install"
elif [ "$maia_db" = wipe ]; then
    nothing=0
    echo "- drops Maia's tables from its database $db_db ($db_size MB), with Maia's own"
    echo "  login; the database and its account stay, and so does the server"
    [ "$do_maia" = 0 ] && echo "  The tables are made again, for the Maia that stays here"
elif [ "$db_next" = kept ]; then
    echo "- Maia's database $db_db ($db_size MB) stays, with its users, their settings and"
    echo "  the quarantine: the new install uses it, with the login it has"
    if [ "$db_state" = older ]; then
        nothing=0
        echo "  Its layout is upgraded to this version's, after a dump of it to $rescue_dir."
        echo "  Other hosts that use this database: stop their maiad and web interface first,"
        echo "  and upgrade them too."
    elif [ "$db_state" = damaged ]; then
        echo "  It is not in order (above), and the new install stops at that"
    elif [ "$db_state" = nologin ]; then
        nothing=0
        echo "  Maia's login does not work: the account $db_user gets a new password for it"
    fi
elif [ "$db_next" = empty ]; then
    if [ -z "$db_state" ]; then
        nothing=0
        echo "- makes an empty database $db_db and its account $db_user on the server here, for"
        echo "  the new install"
    else
        echo "- Maia's database $db_db, which is empty, stays: the new install uses it"
    fi
elif [ -n "$db_why" ]; then
    echo "- Maia's database stays: $db_why"
elif [ "$can_erase" = 1 ] || [ "$can_drop" = 1 ]; then
    echo "- the database server here, and Maia's database, stay as they are"
    if [ "$needed" = 1 ]; then
        echo "  (the server cannot be used as it is, above: an install that is to have its"
        echo "  database here stops at it)"
    fi
fi
for _it in $rescue_items; do
    rescue_has "$_it" || continue
    _nm=$(rescue_item_name "$_it")
    if [ "$_it" = spamassassin ] && [ "$rescue_sa" = keep ]; then
        echo "- $_nm: $(sa_ours_here) is left as it is, with its"
        echo "  settings: $rescue_sa_why."
        echo "  (sh frontend/sa-package-back.sh installs the system's package in its place.)"
    elif [ "$_it" = spamassassin ] && [ "$rescue_sa" = release ]; then
        nothing=0
        [ -s "$tmp/rescue-set-$_it" ] \
            && echo "- $_nm: moves $(tr '\n' ' ' <"$tmp/rescue-set-$_it" | sed 's/ $//') to $rescue_dir" \
            || echo "- $_nm: no settings of it are here"
        [ -n "$rescue_sa_has" ] && echo "  removes $(sa_ours_here)"
        [ -s "$tmp/rescue-pkg-$_it" ] \
            && echo "  removes the system's package, which is here beside it"
        rescue_say_locks "$_it" ""
        echo "  installs SpamAssassin $(sa_patched_fixes), as on a new host"
    elif [ -s "$tmp/rescue-set-$_it" ]; then
        nothing=0
        echo "- $_nm: moves $(tr '\n' ' ' <"$tmp/rescue-set-$_it" | sed 's/ $//') to $rescue_dir"
        if [ -s "$tmp/rescue-add-$_it" ]; then
            echo "  removes its packages, and installs them as on a new host:"
            echo "  $(tr '\n' ' ' <"$tmp/rescue-add-$_it" | sed 's/ $//')"
            rescue_say_locks "$_it" ", and locked again once installed again"
        fi
    elif [ -s "$tmp/rescue-pkg-$_it" ]; then
        nothing=0
        echo "- $_nm: no settings of it are here; removes its packages, and installs them"
        echo "  as on a new host: $(tr '\n' ' ' <"$tmp/rescue-add-$_it" | sed 's/ $//')"
        rescue_say_locks "$_it" ", and locked again once installed again"
    elif [ -s "$tmp/rescue-add-$_it" ]; then
        nothing=0
        echo "- $_nm: installs what a --rescue that stopped had removed:"
        echo "  $(tr '\n' ' ' <"$tmp/rescue-add-$_it" | sed 's/ $//')"
    else
        echo "- $_nm: nothing of it is here to move"
    fi
    if [ "$_it" = postfix ] && [ -s "$tmp/rescue-set-postfix" ]; then
        echo "  Mailboxes, and the mail in its queue, are not touched."
    fi
    if [ "$_it" = apache ] && [ -s "$tmp/rescue-set-apache" ]; then
        echo "  Every site this web server serves is in those settings: all of them stop"
        echo "  being served until their settings are put back."
    fi
done
if rescue_has postfix && [ -s "$tmp/rescue-domains" ]; then
    warn "Postfix here takes mail for domains of its own, beside this host's names:"
    sed 's/^/    /' "$tmp/rescue-domains" | head -n 30
    echo "  With its settings moved aside it takes mail for none of them. After the"
    echo "  install, add each in Maia's web interface, for this host to take its mail"
    echo "  again; and put back by hand what delivered it: a virtual table that maps"
    echo "  its addresses to accounts or mailboxes, or whatever delivery it had. The"
    echo "  settings are kept, in $rescue_dir/moved."
fi
if rescue_has cron; then
    if [ -s "$tmp/rescue-cron" ]; then
        nothing=0
        echo "- takes the installer's cron jobs out of the crontab of $(tr '\n' ' ' <"$tmp/rescue-cron" | sed 's/ $//; s/ /, /g')"
    else
        echo "- the installer's cron jobs: none are here"
    fi
fi
if [ "$nothing" = 1 ]; then
    ok "there is nothing here to move or drop: the install goes on as a new one"
    [ "$server_started" = 1 ] && rescue_server stop >/dev/null 2>&1
    rescue_pause
    exit 0
fi

# Unattended, locked packages take a line of their own: those that --rescue
# removes, and those the install after it has in its way, which would stop
# that one once everything here is moved aside
if [ "$UNATTENDED" = 1 ] && ! in_tmpl UPGRADE_UNLOCK; then
    _lk=$( { cat "$tmp"/rescue-lock-*; rescue_install_locked; } | sort -u | tr '\n' ' ' | sed 's/ $//')
    if [ -n "$_lk" ]; then
        fail "unattended: these packages are $(sa_lock_called), and --rescue, or the"
        fail "install after it, has to remove or change them:"
        echo "  $_lk" >&2
        fail "Nothing changed. A line UPGRADE_UNLOCK in installer.tmpl lets them be"
        fail "unlocked for it, and locked again."
        [ "$server_started" = 1 ] && rescue_server stop >/dev/null 2>&1
        exit 1
    fi
fi

# The first word
if [ "$UNATTENDED" = 1 ]; then
    ok "unattended, with --rescue: going on"
elif ! rescue_word rescue "Rescue mode moves all of that aside: the installer does not undo it."; then
    fail "nothing changed"
    [ "$server_started" = 1 ] && rescue_server stop >/dev/null 2>&1
    exit 1
fi

# The second, for a server to be cleared: unattended, always by name; at a
# terminal, when it holds other databases than Maia's
if [ "$erase" = 1 ]; then
    if [ "$UNATTENDED" = 1 ]; then
        if [ "${MAIA_INSTALL_RESCUE_DBSERVER:-}" != erase ]; then
            fail "unattended: clearing the database server needs MAIA_INSTALL_RESCUE_DBSERVER=erase."
            fail "Nothing changed. (Where only root's password is missing, it can go in"
            fail "/root/.my.cnf: then --rescue leaves the server and its databases.)"
            [ "$server_started" = 1 ] && rescue_server stop >/dev/null 2>&1
            exit 1
        fi
        ok "MAIA_INSTALL_RESCUE_DBSERVER=erase: going on"
    elif [ "$others" != 0 ] && ! rescue_word "erase all databases" "Every database listed above goes offline."; then
        fail "nothing changed. With the database server's line left unticked, --rescue"
        fail "leaves the other databases there alone."
        [ "$server_started" = 1 ] && rescue_server stop >/dev/null 2>&1
        exit 1
    fi
fi

# A dump of Maia's database first?
dump=0
if { [ "$server_login" = 1 ] || [ "$maia_login" = 1 ]; } && [ -n "$db_state" ] && [ "$db_state" != empty ] \
        && { [ "$maia_db" != none ] || [ "$erase" = 1 ]; }; then
    _free=$(df -k /var/backups 2>/dev/null | awk 'NR == 2 { printf "%.0f", $4 / 1024 }')
    [ -n "$_free" ] || _free=$(df -k /var 2>/dev/null | awk 'NR == 2 { printf "%.0f", $4 / 1024 }')
    if [ "$UNATTENDED" = 1 ]; then
        [ "${MAIA_INSTALL_RESCUE_DUMP:-0}" = 1 ] && dump=1
    elif confirm "Dump the database $db_db ($db_size MB) to $rescue_dir first? ${_free:-?} MB are free there. (y/N)"; then
        dump=1
    fi
fi

# rescue_settings_aside: with the data folder, the server's own settings (its
# option files) move aside too, and its packages' own are put back: a
# setting that stops the old server would stop the new one. Not where the
# data folder is not the system's own, which only the settings may give.
# FreeBSD: those of the files given that a package has. (A case stays out
# of $( ... ): OpenBSD's ksh reads its pattern's ")" as the end of it.)
rescue_pkg_files() {
    for _x in "$@"; do
        _o=$(pkg which -q "$_x" 2>/dev/null) || continue
        case "$_o" in ""|*" "*) ;; *) echo "$_x" ;; esac
    done
}

# Those of the folders read, one a line, that are there and in or under
# one of the folders given: each with its owner, group and mode.
rescue_dirs_under() {
    while read -r _d; do
        for _h in "$@"; do
            case "$_d" in "$_h"|"$_h"/*) [ -d "$_d" ] && echo "$_d $(stat -f '%Su %Sg %Lp' "$_d")" ;; esac
        done
    done
}

rescue_settings_aside() {
    if [ "$datadir" != "$(rescue_default_datadir)" ]; then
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
        _pfiles=$(rescue_pkg_files $(find $_have -type f 2>/dev/null))
        # (folders: those pkg has, where it still tracks them, and MySQL's
        # keyring folder, which its build puts in etc/mysql/keyring)
        _pdirs=$( { pkg query -a '%D' 2>/dev/null; for _h in $_have; do echo "$_h/keyring"; done; } \
            | sort -u | rescue_dirs_under $_have)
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
        mkdir -p "$rescue_dir/moved$(dirname "$_f")"
        mv "$_f" "$rescue_dir/moved$_f" || { fail "could not move $_f"; return 1; }
        ok "moved the server's settings, $_f, to $rescue_dir/moved$_f"
        rescue_note "moved$_f: was $_f, the database server's settings."
    done
    _back=0
    case "$OS" in
    freebsd)
        echo "$_pdirs" | while read -r _d _u _g _m; do
            [ -n "$_d" ] && install -d -o "$_u" -g "$_g" -m "$_m" "$_d"
        done
        for _x in $_pfiles; do
            install -d -m 755 "$(dirname "$_x")"
            cp -p "$rescue_dir/moved$_x" "$_x"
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
            # (rescue_policy_rc: maia-upgrade.sh's on_exit removes it too, if
            # this is interrupted: left there, it keeps every package's
            # service from starting)
            if [ ! -e /usr/sbin/policy-rc.d ]; then
                rescue_policy_rc=1
                printf '#!/bin/sh\nexit 101\n' >/usr/sbin/policy-rc.d && chmod 755 /usr/sbin/policy-rc.d
            fi
            DEBIAN_FRONTEND=noninteractive apt-get install --reinstall -y -q \
                -o Dpkg::Options::=--force-confmiss -o Dpkg::Options::=--force-confnew $_owners \
                >"$tmp/rescue-reinstall.log" 2>&1 && _back=1
            [ "$rescue_policy_rc" = 1 ] && rm -f /usr/sbin/policy-rc.d
            rescue_policy_rc=0
        elif command -v dnf >/dev/null 2>&1; then
            dnf -y -q reinstall $_owners >"$tmp/rescue-reinstall.log" 2>&1 && _back=1
        elif command -v yum >/dev/null 2>&1; then
            yum -y -q reinstall $_owners >"$tmp/rescue-reinstall.log" 2>&1 && _back=1
        elif command -v pacman >/dev/null 2>&1; then
            pacman -S --noconfirm $_owners >"$tmp/rescue-reinstall.log" 2>&1 && _back=1
        fi
        ;;
    esac
    if [ "$_back" = 1 ] && [ "$OS" = netbsd ]; then
        ok "the server's package has no settings of its own (pkgsrc's MariaDB): it starts with none"
        rescue_note "The server's package has no settings of its own: none were put back."
    elif [ "$_back" = 1 ]; then
        ok "the server's packages' own settings are back in their place"
        rescue_note "The packages' own settings were put back in their place."
    else
        # the old ones back, rather than none at all
        for _f in $_have; do
            rm -rf "$_f"
            mv "$rescue_dir/moved$_f" "$_f"
        done
        warn "the packages could not put their own settings back: the server's settings"
        warn "are as they were. $(tail -n 2 "$tmp/rescue-reinstall.log" 2>/dev/null | tr '\n' ' ')"
        rescue_note "(They were put back as they were: the packages could not put their own back.)"
    fi
}
# rescue_prove_server: the database server started on its new, empty data
# folder, as the installer will start it, to see now that it does; then
# stopped, and the folder emptied again for the installer
rescue_prove_server() {
    [ -n "$server_bin" ] || return 0
    if [ "$OS" = linux ]; then rescue_unit >/dev/null || return 0; fi
    _pu=$(rescue_port_users)
    if [ -n "$_pu" ]; then
        warn "something else listens on MySQL's port, 3306, which the new server needs:"
        echo "$_pu" | sed 's/^/  /'
    fi
    echo "Starting the database server on its new, empty data folder, to see that it does:"
    _su=$(rescue_server_user) || _su=mysql
    rescue_socket_dirs "$_su"
    _init=0
    # NetBSD: a server of another release than the client is replaced, now that
    # it has no databases: it could not make its first tables
    # (mariadb_unmixed, netbsd/scripts/packages-lib.sh)
    if [ "$OS" = netbsd ]; then
        . ./netbsd/scripts/packages-lib.sh
        pkgin_mariadb mariadb-server
    fi
    # The system tables first, but on FreeBSD, whose rc.d script makes them
    # when the server first starts. mariadb-install-db is run from the
    # folder its bin/ is in: pkgsrc builds it to look for its files from
    # the folder it is run in, where it cannot tell from its own path.
    #
    # It needs my_print_defaults beside it. Without it nothing can make the
    # system tables now: the check is left out, and said.
    _idb=$(command -v mariadb-install-db 2>/dev/null) || _idb=$(command -v mysql_install_db 2>/dev/null) || _idb=
    if [ "$OS" != freebsd ] && [ ! -d "$datadir/mysql" ] && [ -n "$_idb" ] \
        && [ ! -x "${_idb%/*}/my_print_defaults" ] && ! command -v my_print_defaults >/dev/null 2>&1; then
        warn "whether the server starts was not tried: $_idb, which makes its"
        warn "first tables, has no my_print_defaults beside it here"
        return 0
    fi
    case "$OS" in
    freebsd) ;;
    *)
        if [ -d "$datadir/mysql" ]; then
            :   # (made already: Debian's package scripts make them when reinstalled)
        elif [ -e /etc/apparmor.d/mariadbd ] && command -v mariadb-install-db >/dev/null 2>&1; then
            # (Ubuntu 26.04: AppArmor keeps root's server out of this folder)
            sh linux/scripts/mariadb-tables.sh "$datadir" "$_su" >"$tmp/rescue-init.log" 2>&1 || _init=1
        elif _idb=$(command -v mariadb-install-db 2>/dev/null) && [ -n "$_idb" ]; then
            ( cd "${_idb%/bin/*}/" 2>/dev/null
              "$_idb" --force --user="$_su" --datadir="$datadir" --skip-test-db ) >"$tmp/rescue-init.log" 2>&1 || _init=1
        elif _idb=$(command -v mysql_install_db 2>/dev/null) && [ -n "$_idb" ] && [ "${server_bin##*/}" = mariadbd ]; then
            ( cd "${_idb%/bin/*}/" 2>/dev/null
              "$_idb" --force --user="$_su" --datadir="$datadir" --skip-test-db ) >"$tmp/rescue-init.log" 2>&1 || _init=1
        else
            "$server_bin" --initialize-insecure --user="$_su" --datadir="$datadir" >"$tmp/rescue-init.log" 2>&1 || _init=1
        fi
        ;;
    esac
    _up=0
    : >"$tmp/rescue-start.log"
    if [ "$_init" = 0 ]; then
        rescue_start_wait rescue_up 300 90 "$tmp/rescue-start.log" && _up=1
    fi
    if ! rescue_stop_server >/dev/null 2>&1; then
        fail "the database server, started on its new data folder, did not stop again:"
        { rescue_server_procs; rescue_restarter_procs; } | sed 's/^/  /'
        fail "What --rescue moved is in $rescue_dir (README.txt)."
        return 1
    fi
    # (its log first, which may be in the data folder: hostname.err)
    [ "$_up" = 1 ] || rescue_server_log >"$tmp/rescue-server.log" 2>&1
    for _s in $(rescue_sockets 2>/dev/null); do rm -f "$_s"; done
    find "$datadir" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null
    if [ "$_up" = 1 ]; then
        ok "the database server starts on the new data folder (stopped again, the folder emptied for the installer)"
        return 0
    fi
    if [ "$_init" = 1 ]; then
        fail "the database server's system tables could not be made in $datadir:"
        grep -v '^[[:space:]]*$' "$tmp/rescue-init.log" | tail -n 20
    else
        fail "the database server does not start, even on an empty data folder: what stops"
        fail "it is not its data. Its log:"
        # (what starting it said: an rc.d script that makes the system
        # tables first says at the start why it could not)
        grep -v '^[[:space:]]*$' "$tmp/rescue-start.log" | sed -n '1,12p; 13s/.*/  .../p'
        grep -v '^[[:space:]]*$' "$tmp/rescue-start.log" | sed '1,13d' | tail -n 5
        cat "$tmp/rescue-server.log" 2>/dev/null
        if [ "$OS" = freebsd ] && [ -n "$(sysrc -a 2>/dev/null | grep '^mysql_')" ]; then
            fail "What /etc/rc.conf gives its rc.d script:"
            sysrc -a 2>/dev/null | grep '^mysql_' | sed 's/^/  /'
        fi
    fi
    fail "What --rescue moved is in $rescue_dir (README.txt). Once the server starts,"
    fail "run the installer again (without --rescue: there is nothing of Maia's left here)."
    rescue_note "The database server did not start on the new, empty data folder: the install stopped there."
    return 1
}

# ---------------------------------------------------------------- do it

stage "Rescue mode"
# The packages that are to be removed and installed, downloaded first: a
# mirror that cannot be reached is found out while nothing has changed
for _it in $rescue_items; do
    rescue_has "$_it" || continue
    if [ "$_it" = spamassassin ] && [ "$rescue_sa" = release ]; then
        if sa_source_prepare; then
            ok "SpamAssassin: $(sa_patched_fixes ,) is downloaded and built, to install after what is here is removed"
            continue
        fi
        fail "Nothing changed: without it, what --rescue removes could not be installed again."
        echo "  When it can be downloaded and built, run the installer with --rescue again;"
        echo "  or leave that line unticked (unattended: MAIA_INSTALL_RESCUE_KEEP=$_it)."
        [ "$server_started" = 1 ] && rescue_server stop >/dev/null 2>&1
        exit 1
    fi
    [ -s "$tmp/rescue-add-$_it" ] || continue
    _nm=$(rescue_item_name "$_it")
    _pk=$(tr '\n' ' ' <"$tmp/rescue-add-$_it" | sed 's/ $//')
    # shellcheck disable=SC2086
    rescue_fetch $_pk >"$tmp/rescue-fetch" 2>&1 </dev/null &
    if step_wait "Downloading the packages of $_nm" $!; then
        ok "$_nm: its packages are downloaded, to install after they are removed"
    else
        fail "$_nm: its packages could not be downloaded: $_pk"
        echo "  The last of what the package manager said:"
        tail -n 15 "$tmp/rescue-fetch" | sed 's/^/  | /'
        fail "Nothing changed: without them, what --rescue removes could not be installed again."
        echo "  When the packages can be downloaded, run the installer with --rescue again;"
        echo "  or leave that line unticked (unattended: MAIA_INSTALL_RESCUE_KEEP=$_it)."
        [ "$server_started" = 1 ] && rescue_server stop >/dev/null 2>&1
        exit 1
    fi
done
mkdir -p "$rescue_dir" && chmod 700 "$rescue_dir" || { fail "could not make $rescue_dir"; exit 1; }
{
    echo "What maia-upgrade.sh --rescue did on $(date), for a new install."
    echo
} >"$rescue_dir/README.txt"
rescue_note() { echo "$*" >>"$rescue_dir/README.txt"; }

# (a layout upgrade changes the database in place: a dump of it always)
_layout=0
[ "$db_next" = kept ] && [ "$db_state" = older ] && _layout=1
if [ "$_layout" = 1 ] && [ "$rescue_maiad" = 1 ]; then
    maiad_stop >/dev/null 2>&1 && ok "stopped maiad" || warn "maiad did not stop cleanly"
fi
if [ "$dump" = 1 ] || [ "$_layout" = 1 ]; then
    if rescue_dump "$rescue_dir/database.sql"; then
        ok "dumped the database $db_db to $rescue_dir/database.sql"
        rescue_note "database.sql: a dump of the database $db_db, before it was changed."
    else
        fail "the dump failed: nothing else has changed"
        rm -rf "${rescue_dir:?}"
        [ "$_layout" = 1 ] && [ "$rescue_maiad" = 1 ] && maiad_start >/dev/null 2>&1
        exit 1
    fi
fi
if [ "$_layout" = 1 ]; then
    if rescue_layout --upgrade-layout >"$tmp/rescue-layout" 2>&1; then
        ok "Maia's database has this version's layout now"
        rescue_note "The layout of the database $db_db was upgraded to this version's."
    else
        sed 's/^/  /' "$tmp/rescue-layout" | tail -n 12
        fail "the layout of Maia's database could not be upgraded: nothing else has changed."
        fail "A dump of the database as it was is in $rescue_dir."
        [ "$rescue_maiad" = 1 ] && maiad_start >/dev/null 2>&1
        exit 1
    fi
fi

if [ "$do_maia" = 1 ]; then
    if [ "$rescue_maiad" = 1 ] && [ "$_layout" = 0 ]; then
        maiad_stop >/dev/null 2>&1 && ok "stopped maiad" || warn "maiad did not stop cleanly"
    fi
    # (mail in the quarantine that is encrypted stays readable only with its key)
    if [ "$db_next" = kept ]; then
        _key=$(setting "$conf_dir/maia.conf" key_file 2>/dev/null) || _key=
        if [ -n "$_key" ] && [ "$_key" != undef ]; then
            warn "Mail in the quarantine was encrypted, with the key in $_key. The new"
            warn "install has no key set: to read that mail, set \$key_file again in maia.conf,"
            warn "maiad.conf and config.php, as in the old ones in $rescue_dir/moved."
            rescue_note "The quarantine's key was $_key (\$key_file): set it again in the new maia.conf, maiad.conf and config.php."
        fi
    fi
    while read -r _d; do
        mkdir -p "$rescue_dir/moved$(dirname "$_d")"
        if mv "$_d" "$rescue_dir/moved$_d"; then
            ok "moved $_d to $rescue_dir/moved$_d"
            rescue_note "moved$_d: was $_d"
        else
            fail "could not move $_d"
            exit 1
        fi
    done <"$tmp/rescue-move"
    if [ "$rescue_tls" = 1 ]; then
        if install -d -m 755 "$conf_dir" && mv "$rescue_dir/moved$conf_dir/tls" "$conf_dir/tls"; then
            ok "kept the TLS certificate and key in $conf_dir/tls"
            rescue_note "$conf_dir/tls, the TLS certificate and key, stayed where it was."
        else
            fail "could not put the TLS certificate and key back in $conf_dir/tls: they are in $rescue_dir/moved$conf_dir/tls"
            exit 1
        fi
    fi
    # (the record of a SpamAssassin that is a release of its own: without
    # it, the installer would take this host for one that has the package)
    if [ -n "$rescue_sa" ] && [ -f "$rescue_dir/moved$sa_marker" ]; then
        _d=$(dirname "$sa_marker")
        if install -d -m 755 "$_d" && cp -p "$rescue_dir/moved$sa_marker" "$_d/" \
                && { [ ! -f "$rescue_dir/moved$sa_list" ] || cp -p "$rescue_dir/moved$sa_list" "$_d/"; }; then
            rescue_note "$sa_marker, which says which SpamAssassin the installer installed, is there again, with the list of its files."
        else
            fail "could not put $sa_marker back: it is in $rescue_dir/moved$_d"
            exit 1
        fi
    fi
    if [ "$old_package" = 1 ]; then
        pkg unlock -y maia >/dev/null 2>&1
        if pkg delete -y maia >/dev/null; then
            ok "removed the maia package"
            rescue_note "The maia package (before 1.05) was removed; its configuration is in moved/."
        else
            warn "the maia package could not be removed"
        fi
    fi
fi

_shared=0
if [ "$maia_db" = wipe ]; then
    if rescue_wipe; then
        ok "dropped Maia's tables from the database $db_db"
        rescue_note "Maia's tables were dropped from the database $db_db$( [ "$dump" = 1 ] && echo ' (database.sql has them)')."
        [ -n "$wipe_left" ] && echo "    (other tables in it stay: $wipe_left)"
    else
        fail "could not drop Maia's tables from the database $db_db:"
        sed 's/^/  /' "$tmp/rescue-maia-said" | head -n 3
        exit 1
    fi
fi
if [ "$maia_db" = drop ]; then
    if [ -n "$db_size" ]; then
        if rescue_sql "DROP DATABASE IF EXISTS $(rescue_ident "$db_db")" >/dev/null || [ "$(rescue_sql "SELECT COUNT(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME = $(rescue_quote "$db_db")")" = 0 ]; then
            ok "dropped the database $db_db"
            rescue_note "The database $db_db was dropped$( [ "$dump" = 1 ] && echo ' (database.sql has it)')."
        else
            fail "could not drop the database $db_db"
            exit 1
        fi
    fi
    # its account, from every host, unless it has rights beyond Maia's
    # database: on another database that is there, or on all of them (another
    # application's account, or root's)
    _u=$(rescue_quote "$db_user")
    _other=$(rescue_sql "SELECT COUNT(*) FROM mysql.db WHERE User = $_u AND Db <> $(rescue_quote "$db_db")
        AND Db IN (SELECT SCHEMA_NAME FROM information_schema.SCHEMATA)")
    _global=$(rescue_sql "SELECT COUNT(*) FROM mysql.user WHERE User = $_u AND (Select_priv = 'Y' OR Insert_priv = 'Y' OR Super_priv = 'Y')")
    if [ "$db_user" = root ] || [ "${_other:-1}" != 0 ] || [ "${_global:-1}" != 0 ]; then
        warn "the account $db_user has rights on other databases here: it stays, and"
        warn "the installer cannot make it again with the new password. Drop it yourself"
        warn "if it is Maia's alone: DROP USER '$db_user'@'%'; (and @'localhost')"
        _shared=1
    else
        for _h in $(rescue_sql "SELECT Host FROM mysql.user WHERE User = $_u"); do
            rescue_sql "DROP USER $_u@$(rescue_quote "$_h")" >/dev/null
        done
        if [ "$(rescue_sql "SELECT COUNT(*) FROM mysql.user WHERE User = $_u")" = 0 ]; then
            ok "dropped the account $db_user"
            rescue_note "The database account $db_user was dropped."
        else
            fail "could not drop the account $db_user"
            exit 1
        fi
    fi
fi
# The database and its account made again, where the new install cannot, or
# for a Maia that stays here; and an account whose login does not work gets a
# password that does
_made=0
if { [ "$db_next" = empty ] && [ "$can_wipe" = 0 ]; } || { [ "$maia_db" = drop ] && [ "$do_maia" = 0 ]; }; then
    [ "$_shared" = 1 ] && [ -z "$db_pass" ] || _made=1
    if [ "$_made" = 1 ] && rescue_make; then
        ok "made the database $db_db and the account $db_user"
        rescue_note "An empty database $db_db and the account $db_user were made on the server here."
    else
        fail "could not make the database $db_db and the account $db_user"
        exit 1
    fi
elif [ "$db_next" = kept ] && [ "$db_state" = nologin ]; then
    if rescue_make account; then
        ok "the account $db_user logs in to the database $db_db again"
        rescue_note "The account $db_user got a password that works, for the new install."
    else
        fail "the account $db_user could not be given a password that works"
        exit 1
    fi
fi
if [ "$do_maia" = 0 ] && [ "$maia_db" != none ]; then
    if _err=$(rescue_load); then
        ok "Maia's tables are in the database $db_db again, new"
        rescue_note "Maia's tables were made again in the database $db_db."
    else
        fail "Maia's tables could not be made in the database $db_db:"
        echo "$_err" | head -n 5 | sed 's/^/  /'
        exit 1
    fi
fi
# what the new install uses
rm -f "$rescue_record"
case "$db_next" in
kept | empty)
    if rescue_record_write "$db_next"; then
        rescue_note "The new install uses the database $db_db with the login it has ($rescue_record, until then)."
    else
        warn "the login of Maia's database has a space in it, which the installer cannot"
        warn "take: give the account $db_user another password before the new install"
        db_next=none
    fi
    ;;
esac
if [ "$erase" = 1 ]; then
    _old=$datadir.maia-rescue-${rescue_dir##*-rescue-}
    # a server that does not work may still run, or keep being restarted
    # (mysqld_safe restarts one that crashes): stopped for good, whatever it
    # takes (rescue_stop_server)
    # (always, seen running or not: a service that keeps restarting it is
    # between two starts at times, and a server whose package is gone may
    # still run)
    _was=0
    { rescue_server_running || [ -n "$(rescue_restarter_procs)" ]; } && _was=1
    [ "$_was" = 1 ] && echo "Stopping the database server (a few minutes at most, for one that does not answer):"
    if rescue_stop_server; then
        [ "$_was" = 1 ] && ok "stopped the database server"
    else
        fail "the database server did not stop: its data folder is left as it is. Still running:"
        { rescue_server_procs; rescue_restarter_procs; [ -d "$datadir" ] && rescue_folder_procs "$(rescue_real "$datadir")"; } \
            | sort -u | sed 's/^/  /'
        fail "What --rescue moved so far is in $rescue_dir (README.txt)."
        exit 1
    fi
    [ "$OS" = linux ] && _u=$(rescue_unit) && systemctl reset-failed "$_u" >/dev/null 2>&1
    # what a server that stopped badly leaves, which would stop the next one:
    # its socket files, and MySQL 8's lock files beside them
    for _s in $(rescue_sockets); do
        rm -f "$_s" && ok "removed $_s, which the old server left"
    done
    if [ -d "$datadir" ]; then
        _owner=$(owner_of "$datadir"); _mode=$(mode_of "$datadir")
        if mv "$datadir" "$_old"; then
            ok "renamed the database server's data folder to $_old"
            rescue_note "The database server's data folder $datadir was renamed to $_old,"
            rescue_note "every database in it with it. To have it back: stop the server, move"
            rescue_note "the new $datadir away and rename $_old to $datadir."
        else
            fail "could not rename $datadir"
            exit 1
        fi
        # an empty one in its place, the server's own account's (not as the
        # old one was, which may be why it did not start); the server (or the
        # installer) makes its system tables there when it starts
        if _su=$(rescue_server_user); then
            _owner=$_su:$(id -gn "$_su")
            _mode=750
        fi
        mkdir "$datadir" && chown "$_owner" "$datadir" && chmod "$_mode" "$datadir"
        command -v restorecon >/dev/null 2>&1 && restorecon "$datadir" 2>/dev/null
    fi
    if [ -n "$conflict" ]; then
        rescue_unlock dbserver
        _rm=$(db_conflict_removal $conflict)
        # shellcheck disable=SC2086
        if db_conflict_remove $conflict; then
            ok "removed $(echo $_rm)"
            rescue_note "These packages were removed, for $(db_conflict_wanted): $(echo $_rm)"
            [ -n "$rescue_unlocked" ] && rescue_note "Of these, $(sa_lock_called) before:$rescue_unlocked"
            rescue_unlocked=
        else
            fail "could not remove $(echo $conflict)"
            exit 1
        fi
        # their settings that pkg left, as changed here: the server that
        # comes next has its own, and may not know their options
        if [ "$OS" = freebsd ] && [ -d /usr/local/etc/mysql ]; then
            mkdir -p "$rescue_dir/moved/usr/local/etc"
            mv /usr/local/etc/mysql "$rescue_dir/moved/usr/local/etc/mysql" \
                && ok "moved their settings left in /usr/local/etc/mysql to $rescue_dir/moved" \
                && rescue_note "moved/usr/local/etc/mysql: was /usr/local/etc/mysql, the removed server's settings"
        fi
    else
        # the same server again: without its settings, and seen to start
        rescue_settings_aside || exit 1
        rescue_prove_server || exit 1
    fi
fi
# (a server that was started to look at it is stopped again, unless the new
# install has its database there already)
if [ "$server_started" = 1 ] && [ "$erase" = 0 ]; then
    case "$db_next" in kept | empty) ;; *) rescue_server stop >/dev/null 2>&1 ;; esac
fi

# rescue_gave_up ITEM HOW: --rescue stops at this line, whose packages
# could not be removed or installed (HOW), and the installer does not go on.
# It says what was done and what was not reached, and what to do; what was
# removed and is not installed is kept for the next --rescue
# (rescue_unfinished).
rescue_gave_up() {
    _gn=$(rescue_item_name "$1")
    _gp=$(tr '\n' ' ' <"$tmp/rescue-add-$1" | sed 's/ $//')
    # (a release of SpamAssassin's own has no packages to install again: its
    # record, spamassassin-source, tells the next --rescue)
    if [ -n "$_gp" ]; then
        {
            [ -f "$rescue_unfinished" ] && awk -v it="$1" '$1 != it' "$rescue_unfinished"
            echo "$1 $_gp"
        } >"$tmp/rescue-unfinished"
        cat "$tmp/rescue-unfinished" >"$rescue_unfinished"
    fi
    _left=
    _seen=0
    for _g in $rescue_items; do
        if [ "$_g" = "$1" ]; then _seen=1; continue; fi
        [ "$_seen" = 1 ] && rescue_has "$_g" && _left="$_left, $(rescue_item_name "$_g")"
    done
    rescue_has cron && _left="$_left, the installer's cron jobs"
    echo
    if [ -n "$_gp" ]; then
        fail "--rescue stops at $_gn: its packages could not be $2."
        echo "  Its packages: $_gp"
    else
        fail "--rescue stops at $_gn: $(sa_ours) could not be $2."
    fi
    echo "  Its settings are in $rescue_dir/moved, and the lines before it are done."
    rescue_item_data "$1" | while read -r _dd; do
        [ -d "$_dd.maia-rescue" ] && echo "  What was in $_dd is kept in $_dd.maia-rescue."
    done
    [ -n "$_left" ] && echo "  Not reached: ${_left#, }."
    _was=
    for _lp in $rescue_unlocked; do sa_pkg_here "$_lp" || _was="$_was $_lp"; done
    if [ -n "$_was" ]; then
        echo "  $(sa_lock_called) before, for you to lock again once installed:$_was"
        rescue_note "$(sa_lock_called) before, for you to lock again once installed:$_was"
    fi
    rescue_lock_again
    if [ -n "$_gp" ]; then
        echo "  The installer does not go on. Once the package manager can install them,"
        echo "  run the installer with --rescue again: it installs these packages as on a"
        echo "  new host, and goes on with the lines that were not reached."
        rescue_note "--rescue STOPPED at $_gn: its packages could not be $2: $_gp"
        rescue_note "Run the installer with --rescue again; it installs them as on a new host."
    else
        echo "  The installer does not go on. Once what is said above is solved, run the"
        echo "  installer with --rescue again: it installs it as on a new host,"
        echo "  and goes on with the lines that were not reached."
        rescue_note "--rescue STOPPED at $_gn: $(sa_ours) could not be $2."
        rescue_note "Run the installer with --rescue again; it installs it as on a new host."
    fi
    [ -n "$_left" ] && rescue_note "Not reached: ${_left#, }."
    exit 1
}

# The mail server, the scanner's programs and the web server: each stopped,
# its settings moved to the backup folder, its packages removed, and
# installed as on a new host
for _it in $rescue_items; do
    rescue_has "$_it" || continue
    [ -s "$tmp/rescue-set-$_it" ] || [ -s "$tmp/rescue-add-$_it" ] \
        || { [ "$_it" = spamassassin ] && [ "$rescue_sa" = release ]; } || continue
    _nm=$(rescue_item_name "$_it")
    rescue_item_stop "$_it"
    if [ "$_it" = apache ] && [ -d /etc/apache2 ]; then
        # what was enabled, for whoever puts another site back
        { ls /etc/apache2/sites-enabled /etc/apache2/conf-enabled /etc/apache2/mods-enabled 2>/dev/null; } \
            >"$rescue_dir/apache2-enabled.txt"
        rescue_note "apache2-enabled.txt: the sites, settings and modules that were enabled in /etc/apache2."
    fi
    : >"$tmp/rescue-dirs-$_it"
    while read -r _d; do
        mkdir -p "$rescue_dir/moved$(dirname "$_d")"
        # a socket is no setting, and does not move to another file system:
        # gpg-agent leaves its own with sa-update's keys
        [ -d "$_d" ] && find "$_d" -type s -exec rm -f {} + 2>/dev/null
        # (a folder's owner and mode, for the empty one its packages find
        # in its place as they are removed)
        if [ -d "$_d" ]; then
            echo "$_d $(ls -ldn "$_d" | awk '{ print $3 ":" $4 }')" \
                "$(stat -c %a "$_d" 2>/dev/null || stat -f %Lp "$_d" 2>/dev/null || echo 755)" >>"$tmp/rescue-dirs-$_it"
        fi
        if mv "$_d" "$rescue_dir/moved$_d"; then
            ok "moved $_d to $rescue_dir/moved$_d"
            rescue_note "moved$_d: was $_d ($_nm)"
        else
            fail "could not move $_d"
            exit 1
        fi
    done <"$tmp/rescue-set-$_it"
    if [ "$_it" = spamassassin ] && [ "$rescue_sa" = release ]; then
        if [ -s "$tmp/rescue-pkg-$_it" ]; then
            # (Debian's package deletes the rules as it is removed)
            rescue_data_aside "$_it"
            rescue_unlock "$_it"
            # shellcheck disable=SC2046
            rescue_remove "$_it" $(cat "$tmp/rescue-pkg-$_it") \
                || rescue_gave_up "$_it" "put in place of the system's package, which could not be removed"
            rescue_data_back "$_it"
            rescue_unlocked=
            ok "$_nm: the system's package, which was here beside it, is removed"
        fi
        echo "Installing, as on a new host: SpamAssassin $(sa_patched_fixes)"
        sa_source_put || rescue_gave_up "$_it" "installed"
        rescue_item_stop "$_it"
        ok "$_nm: $(sa_patched_fixes ,) is installed as on a new host, with SpamAssassin's own settings"
        rescue_note "$_nm ${rescue_sa_has:+$rescue_sa_has }was removed, and $(sa_patched_fixes ,) installed as on a new host, with SpamAssassin's own settings."
    fi
    if [ -s "$tmp/rescue-add-$_it" ]; then
        _pk=$(tr '\n' ' ' <"$tmp/rescue-add-$_it" | sed 's/ $//')
        # (signatures, rules and logs: out of the way of the removal)
        rescue_data_aside "$_it"
        if [ -s "$tmp/rescue-pkg-$_it" ]; then
            # (an empty folder where each one of settings was, until the
            # packages are removed: a package takes its folder with it, and
            # complains of one that is not there. Not for the install: left
            # there, OpenBSD's Postfix takes it for settings to keep, and
            # puts none of its own in.)
            while read -r _d _own _mode; do
                [ -e "$_d" ] || { mkdir "$_d" && chown "$_own" "$_d" && chmod "$_mode" "$_d"; }
            done <"$tmp/rescue-dirs-$_it"
            _rm=$(tr '\n' ' ' <"$tmp/rescue-pkg-$_it" | sed 's/ $//')
            rescue_unlock "$_it"
            echo "Removing: $_rm"
            # shellcheck disable=SC2086
            rescue_remove "$_it" $_rm || rescue_gave_up "$_it" removed
            while read -r _d _own _mode; do
                [ -d "$_d" ] && rmdir "$_d" 2>/dev/null
            done <"$tmp/rescue-dirs-$_it"
            ok "$_nm: its packages are removed"
        fi
        echo "Installing, as on a new host: $_pk"
        # shellcheck disable=SC2086
        rescue_install "$_it" $_pk || rescue_gave_up "$_it" "installed again"
        # (what a package starts as it is installed stops again: the
        # installer starts what this host is to have)
        rescue_item_stop "$_it"
        rescue_data_back "$_it"
        rescue_lock_again
        if [ -f "$rescue_unfinished" ]; then
            awk -v it="$_it" '$1 != it' "$rescue_unfinished" >"$tmp/rescue-unfinished"
            if [ -s "$tmp/rescue-unfinished" ]; then
                cat "$tmp/rescue-unfinished" >"$rescue_unfinished"
            else
                rm -f "$rescue_unfinished"
            fi
        fi
        ok "$_nm: installed as on a new host, with its packages' own settings"
        rescue_note "$_nm was removed, and installed as on a new host, with its packages' own settings: $_pk"
        # (Dovecot's, as the package put them: not a mail setup of the
        # host's own, which the installer would ask to keep;
        # dovecot_own_conf, in installer-lib.sh)
        if [ "$_it" = dovecot ] && [ -f "$(dovecot_conf_dir)/dovecot.conf" ]; then
            cksum <"$(dovecot_conf_dir)/dovecot.conf" >"$(dovecot_conf_dir)/dovecot.conf.maia-rescue"
        fi
    fi
    # What Maia's installer put among SpamAssassin's settings is Maia's own:
    # the settings that keep Bayes and TxRep in Maia's database
    # (frontend/sa-sql.sh), and the rules files Maia brings (files/*.cf).
    # Where Maia itself stays, they stay too; else the install that follows
    # puts them there again.
    if [ "$_it" = spamassassin ] && ! rescue_has maia; then
        _back=
        for _f in 10_maia_bayes.cf 10_maia_txrep.cf 10_maia_txrep_counts.cf zz_maia.pre maia.pre \
                $(cd files && ls ./*.cf | sed 's|^\./||'); do
            [ -f "$rescue_dir/moved$sa_dir/$_f" ] || [ -f "$rescue_dir/moved/etc/spamassassin/$_f" ] || continue
            [ -e "$sa_dir/$_f" ] && continue
            _from=$rescue_dir/moved$sa_dir/$_f
            [ -f "$_from" ] || _from=$rescue_dir/moved/etc/spamassassin/$_f
            mkdir -p "$sa_dir" && cp -p "$_from" "$sa_dir/$_f" && _back="$_back $_f"
        done
        # (and the channels of rules that were added: frontend/sa-channels.sh)
        for _from in "$rescue_dir/moved$sa_dir/maia-channels" "$rescue_dir/moved/etc/spamassassin/maia-channels"; do
            [ -d "$_from" ] && [ ! -e "$sa_dir/maia-channels" ] && cp -Rp "$_from" "$sa_dir/" && _back="$_back maia-channels"
        done
        if [ -n "$_back" ]; then
            ok "SpamAssassin: Maia's own settings are there again, as Maia stays:$_back"
            rescue_note "Maia's own files among SpamAssassin's settings are in $sa_dir again:$_back"
        fi
    fi
done
if rescue_has postfix && [ -s "$tmp/rescue-domains" ]; then
    {
        echo "Postfix took mail for these domains by its own settings, which are in moved/:"
        sed 's/^/  /' "$tmp/rescue-domains"
        echo "Add each in Maia's web interface for this host to take its mail again, and"
        echo "put back what delivered it (a virtual table, or the delivery it had)."
    } >>"$rescue_dir/README.txt"
fi

# The installer's cron jobs: the lines between its markers, out of each
# crontab that has them; the crontab as it was is kept
if rescue_has cron; then
    while read -r _a; do
        cron_lines "$_a" >"$rescue_dir/crontab-$_a.txt"
        sed '/^# begin_maia_cron/,/^# end_maia_cron/d' "$rescue_dir/crontab-$_a.txt" >"$tmp/rescue-crontab"
        if crontab -u "$_a" "$tmp/rescue-crontab"; then
            ok "took the installer's cron jobs out of the crontab of $_a"
            rescue_note "crontab-$_a.txt: the crontab of $_a as it was; the installer's jobs were taken out of it."
        else
            warn "the crontab of $_a could not be written: the installer's cron jobs are still in it"
        fi
    done <"$tmp/rescue-cron"
fi

stage "Ready for a new install"
echo "What was moved or dropped is described in $rescue_dir/README.txt."
case "$db_next" in
kept | empty)
    if [ "$db_next" = kept ]; then echo "The new install uses Maia's database as it is, $db_db on this host, with its login."
    else echo "The new install loads Maia's tables into the database $db_db, with its login."; fi
    if [ "$UNATTENDED" = 1 ] && grep -q -x DB_INSTALL installer.tmpl; then
        if rescue_tmpl; then
            echo "installer.tmpl names it now, with its account and password, in place of DB_INSTALL"
            echo "(MAIA_INSTALL_RESCUE_MAIADB=wipe has the database dropped, and made anew)."
        else
            fail "installer.tmpl could not be written"
            exit 1
        fi
    fi
    ;;
make)
    echo "The new install makes Maia's database and its account on the server here, and"
    echo "installs the server if there is none, when it is to have the database on this"
    echo "host (DB_INSTALL in installer.tmpl, unattended)."
    ;;
esac
rescue_pause
exit 0
