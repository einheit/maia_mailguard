# installer-lib.sh: what the installers share. Each installer reads it first,
# from the top of the source tree:
#
#   . ./linux/scripts/installer-lib.sh        (FreeBSD: ./freebsd/scripts/,
#                                              OpenBSD: ./openbsd/scripts/,
#                                              NetBSD: ./netbsd/scripts/)
#
# The Linux, FreeBSD, OpenBSD and NetBSD copies are the same file: a change
# to one goes in the others. It is plain sh, for the /bin/sh of the BSD
# installers.
#
# Unattended install: with MAIA_INSTALL_UNATTENDED=1 in the environment and
# the parameters in installer.tmpl, nothing is asked, and a step that needs
# attention stops the install instead of waiting for Enter (see
# docs/linux-unattended-install.txt, docs/freebsd-unattended-install.txt,
# docs/README-openbsd.txt and docs/README-netbsd.txt).
#
# installer_modes: the unattended mode and the colours, from the
# environment: here, and again once the options are read, which may set
# either (installer_options, below).
#
# Colours, on a terminal only: not when the output goes to a file or a pipe,
# not in an unattended install, and not with NO_COLOR set (https://no-color.org)
# or TERM=dumb. ./install sets MAIA_COLOR=1 when it shows the output on a
# terminal while it also keeps it in install.log (with the colours taken out).
installer_modes() {
  UNATTENDED=${MAIA_INSTALL_UNATTENDED:-0}
  if { [ -t 1 ] || [ "${MAIA_COLOR:-}" = 1 ]; } && [ "$UNATTENDED" != "1" ] \
     && [ -z "${NO_COLOR:-}" ] && [ -n "${TERM:-}" ] && [ "${TERM:-}" != "dumb" ]; then
    c_bold=$(printf '\033[1m')
    c_stage=$(printf '\033[1;36m')
    c_ok=$(printf '\033[1;32m')
    c_warn=$(printf '\033[1;33m')
    c_fail=$(printf '\033[1;31m')
    c_off=$(printf '\033[0m')
  else
    c_bold=''
    c_stage=''
    c_ok=''
    c_warn=''
    c_fail=''
    c_off=''
  fi
}
installer_modes

# installer_options ARGS: an installer's options, which are ./install's
# (frontend/options.sh; ./install --help lists them): read first, before
# anything is shown. The settings among them are in the environment from
# here on. --help, --show-roles, --check and --cron are done here, and the installer
# ends, and so are --sa-add-channel and --sa-remove-channel on a host that has
# Maia; -n is ./install's alone. --rescue is upgrade_if_installed's.
options_done=0
installer_options() {
  . ./frontend/options.sh
  options_read "$@" || exit 2
  options_done=1
  installer_modes
  case "$opt_do" in
  help) options_help; exit 0 ;;
  which)
    echo "-n is ./install's, which says which installer a system gets: this is $0" >&2
    exit 2
    ;;
  show-roles | check | cron | import-save | import-db) options_do; exit $? ;;
  sa-channels)
    # (on a host that has no Maia yet: an install, with them)
    options_do
    _done=$?
    [ "$opt_do" = install ] || exit "$_done"
    ;;
  esac
}

# stage TEXT: a heading for the next part of the install
stage() {
  # (an install that goes on writes down how far it came: frontend/unfinished.sh)
  if [ "${MAIA_INSTALL_GOING:-0}" = 1 ] && [ -f "${MAIA_INSTALL_RECORD:-}" ]; then
    printf 'STAGE=%s\n' "$*" >>"$MAIA_INSTALL_RECORD"
  fi
  printf '\n%s==> %s%s\n' "$c_stage" "$*" "$c_off"
}

# ok TEXT: a part of the install that went as it should
ok() {
  printf '%sok:%s %s\n' "$c_ok" "$c_off" "$*"
}

# warn TEXT: something to look at afterwards; the install goes on
warn() {
  printf '%swarning:%s %s\n' "$c_warn" "$c_off" "$*" >&2
}

# fail TEXT: something that went wrong
fail() {
  printf '%serror:%s %s\n' "$c_fail" "$c_off" "$*" >&2
}

# ask TEXT: a question or a prompt, with the answer typed on the same line
ask() {
  printf '%s%s%s ' "$c_bold" "$*" "$c_off"
}

# needs_attention: a step failed. Someone at the terminal can look into it
# and press Enter to go on; an unattended install stops here.
needs_attention() {
  if [ "$UNATTENDED" = "1" ]; then
    fail "unattended install: stopping here"
    exit 1
  fi
  ask "Press Enter to go on anyway, or Ctrl-C to stop:"
  read junk
}

# The size of message a new install takes: maiad's limit
# (maia_config.size_limit, in the database's layout, files/maia-*.sql) and
# Postfix's (pf_message_size), 25 MB. Postfix's own default, 10 MB, is below
# what most mail servers take now.
maia_message_size=26214400

# pf_message_size POSTCONF...: Postfix takes messages of up to 25 MB, as
# maiad does, where main.cf sets no message_size_limit of its own. POSTCONF
# is the postconf to run (NetBSD: pkgsrc's, for /usr/pkg/etc/postfix). Not
# where main.cf limits mailbox_size_limit or virtual_mailbox_limit below
# that: Postfix's delivery agents do not start with a message size limit
# above theirs.
pf_message_size() {
  _set=$("$@" -n message_size_limit 2>/dev/null)
  if [ -n "$_set" ]; then
    ok "Postfix keeps the message size limit main.cf sets: ${_set#*= } bytes"
    return 0
  fi
  for _p in mailbox_size_limit virtual_mailbox_limit; do
    _v=$("$@" -h "$_p" 2>/dev/null)
    case "$_v" in ''|*[!0-9]*) continue ;; esac
    if [ "$_v" -ne 0 ] && [ "$_v" -lt "$maia_message_size" ]; then
      warn "Postfix keeps its message size limit, $("$@" -h message_size_limit) bytes: $_p is $_v, below the $maia_message_size bytes maiad takes"
      return 0
    fi
  done
  if "$@" -e "message_size_limit=$maia_message_size"; then
    ok "Postfix takes messages of up to 25 MB (message_size_limit $maia_message_size), as maiad does"
  else
    warn "Postfix's message_size_limit could not be set to $maia_message_size"
  fi
}

# db_packet_conf FILE: max_allowed_packet = 64M for the MariaDB or MySQL
# server the installer installs here, before it starts or is restarted.
# maiad keeps a quarantined message whole, in one row, and takes no message
# larger than the server's max_allowed_packet, less 1024 bytes: MariaDB's
# default, 16 MB, would cut the 25 MB it takes down to that. 64 MB is MySQL
# 8's own default. FILE is a file of Maia's own in the folder the server
# reads its settings from, or, where it has none, the server's settings
# file, at whose end the block goes: what is read last counts.
db_packet_conf() {
  grep -q '^# begin_maia_config' "$1" 2>/dev/null && return 0
  [ -f "$1" ] && cp -p "$1" "$1-save-$$"
  {
    [ -s "$1" ] && echo
    echo "# begin_maia_config"
    echo "# maiad keeps a quarantined message whole, in one row, and takes none"
    echo "# larger than max_allowed_packet (less 1024 bytes); it takes 25 MB"
    echo "[mysqld]"
    echo "max_allowed_packet = 64M"
    echo "# end_maia_config"
  } >>"$1"
}

# db_client ARGS, db_admin ARGS: the database server's client and its admin
# program, by MariaDB's own names (mariadb, mariadb-admin) where they are,
# else MySQL's: from MariaDB 11, the mysql and mysqladmin names say they are
# deprecated each time they run
db_client() {
  if command -v mariadb >/dev/null 2>&1; then mariadb "$@"; else mysql "$@"; fi
}
db_admin() {
  if command -v mariadb-admin >/dev/null 2>&1; then mariadb-admin "$@"; else mysqladmin "$@"; fi
}

# clamav_signatures: waits until ClamAV's signatures are here, which freshclam's
# service fetches once it was started: clamd does not start without them, and
# systemd does not try it again when they have come (Debian's and Ubuntu's
# unit has them as a condition). For five minutes at most.
clamav_signatures() {
  ls /var/lib/clamav/main.c?d /var/lib/clamav/daily.c?d >/dev/null 2>&1 && return 0
  echo "waiting for freshclam, which fetches ClamAV's signatures: clamd starts with them"
  quietly "ClamAV's signatures (freshclam)" sh -c 'n=0
    until ls /var/lib/clamav/main.c?d /var/lib/clamav/daily.c?d >/dev/null 2>&1; do
      [ "$n" -lt 150 ] || exit 1
      sleep 2
      n=$((n + 1))
    done' && return 0
  warn "ClamAV has no signatures yet, and clamd does not start without them. Once"
  warn "freshclam has fetched them (its log says why it could not): systemctl start clamav-daemon"
  return 0
}

# clamd_socket_folder CONF: the folder clamd makes its socket in (LocalSocket
# in CONF, clamd.conf) is its own account's (User there) again, where it is
# another's: clamd then says "Socket file ... could not be bound: Permission
# denied" and does not start, and no package's script or rc.d script puts
# that right. A socket left there by a clamd that no longer runs goes too.
# (A folder that is not clamd's alone, such as /tmp or /var/run, is left.)
clamd_socket_folder() {
  [ -f "$1" ] || return 0
  _cu=$(awk '$1 == "User" { print $2 }' "$1" | tail -n 1)
  _cs=$(awk '$1 == "LocalSocket" { print $2 }' "$1" | tail -n 1)
  [ -n "$_cu" ] && [ -n "$_cs" ] && id "$_cu" >/dev/null 2>&1 || return 0
  _cd=$(dirname "$_cs")
  case "$_cd" in /|/tmp|/var/tmp|/var/run|/run|.) return 0 ;; esac
  if [ ! -d "$_cd" ]; then
    install -d -o "$_cu" -g "$(id -gn "$_cu")" -m 755 "$_cd" && ok "made $_cd, for clamd's socket"
    return 0
  fi
  _co=$(ls -ld "$_cd" | awk '{ print $3 }')
  if [ "$_co" != "$_cu" ]; then
    chown "$_cu" "$_cd" && chmod u+rwx "$_cd" \
      && ok "$_cd, for clamd's socket, is $_cu's again (it was $_co's, and clamd could not start)"
  fi
  if [ -e "$_cs" ] && ! pgrep -x clamd >/dev/null 2>&1; then
    rm -f "$_cs"
  fi
  return 0
}

# db_packet_check CLIENT...: says whether the database server installed here
# takes rows as large as the messages maiad takes; CLIENT is its client, run
# as root
db_packet_check() {
  _b=$("$@" -N -e 'SELECT @@max_allowed_packet' 2>/dev/null | tr -d '[:space:]')
  case "$_b" in
  ''|*[!0-9]*) warn "the database server's max_allowed_packet could not be read" ;;
  *)
    if [ "$_b" -ge $((maia_message_size + 1024)) ]; then
      ok "the database server takes rows of up to $((_b / 1048576)) MB (max_allowed_packet), room for the 25 MB maiad takes"
    else
      warn "the database server takes rows of up to $_b bytes (max_allowed_packet): maiad takes no message larger than $((_b - 1024)) bytes"
      warn "set max_allowed_packet = 64M in its settings, under [mysqld], and restart it"
    fi
    ;;
  esac
}

# db_try CONF: whether the database details in CONF (a maia.conf: $dsn,
# $username, $password) reach the database; when they do not, the error
# goes to stdout
db_try() {
  perl -MDBI -e '
    our ($dsn, $username, $password);
    my $f = $ARGV[0] =~ m{^\.?/} ? $ARGV[0] : "./$ARGV[0]";
    do $f;
    defined $dsn or do { print "no \$dsn in $ARGV[0]\n"; exit 1 };
    my $dbh = DBI->connect($dsn, $username, $password, {PrintError => 0, RaiseError => 0});
    if ($dbh) { $dbh->disconnect; exit 0 }
    print "$DBI::errstr\n";
    exit 1;' "$1" 2>&1
}

# db_why CONF ERROR: what the database error ERROR, from the details in CONF
# (a maia.conf), most likely means, and where those details are
db_why() {
  _dsn=$(perl -e 'our $dsn; do($ARGV[0] =~ m{^\.?/} ? $ARGV[0] : "./$ARGV[0]"); print $dsn // ""' "$1" 2>/dev/null)
  _drv=$(echo "$_dsn" | sed -n 's/^[Dd][Bb][Ii]:\([A-Za-z]*\):.*/\1/p' | tr '[:upper:]' '[:lower:]')
  # the host: host=NAME, or the DBI:mysql:DB:HOST:PORT form
  _host=$(echo "$_dsn" | sed -n 's/.*host=\([^;]*\).*/\1/p')
  [ -n "$_host" ] || _host=$(echo "$_dsn" | awk -F: '{ print $4 }')
  [ -n "$_host" ] || _host=localhost
  case "$OS" in
  freebsd) _svc="service mysql-server status (or service postgresql status)" ;;
  openbsd) _svc="rcctl check mysqld (or rcctl check postgresql)" ;;
  netbsd) _svc="/etc/rc.d/mariadb status (or /etc/rc.d/pgsql status)" ;;
  *) _svc="systemctl status mariadb (or mysql, or postgresql)" ;;
  esac
  warn "the database can not be reached with the details in $1 ($_dsn):"
  echo "  $2" | head -n 3
  case "$2" in
  *"through socket"*|*"Can't connect to local"*|*"No such file or directory"*)
    echo "Nothing answers on this host's local socket. With $_drv and the host"
    echo "\"localhost\", the driver does not use the network but the server's socket"
    echo "here: is the database server installed and running on this host?"
    echo "  $_svc"
    echo "If the database is on another server, its address goes in place of"
    echo "localhost (127.0.0.1 to reach this host's server over TCP)."
    ;;
  *"Connection refused"*|*"Can't connect to MySQL server on"*|*"Can't connect to server on"*|*"could not connect"*|*"timed out"*|*"No route"*)
    echo "Nothing answers at $_host. Is the database server running there, does it"
    echo "listen on the network (bind-address, listen_addresses) and not only on its"
    echo "own host, and does a firewall let this host through?"
    ;;
  *"Unknown MySQL server host"*|*"Unknown server host"*|*"could not translate host name"*|*"Name or service not known"*)
    echo "The host name $_host is not known here: is it spelled right, and does this"
    echo "host resolve it (or use its address)?"
    ;;
  *"Access denied"*|*"password authentication failed"*|*"no pg_hba.conf entry"*|*"role \""*"does not exist"*)
    echo "The server answers but refuses the user name and password: are they right,"
    echo "and has that user been granted the database from this host (MySQL and"
    echo "MariaDB grant to user@host; PostgreSQL's pg_hba.conf names the hosts)?"
    ;;
  *"Unknown database"*|*"does not exist"*)
    echo "The server answers, but has no such database: create it and load Maia's"
    echo "tables into it (files/maia-mysql.sql or files/maia-pgsql.sql), or correct"
    echo "its name."
    ;;
  *"install_driver"*|*"Can't locate DBD"*)
    echo "Perl's driver for this database is not installed: configtest.pl lists it."
    ;;
  esac
  echo "The details are in maia.conf (\$dsn, \$username, \$password), and the same in"
  echo "maiad.conf (@lookup_sql_dsn) and the web interface's config.php (\$maia_sql_dsn)."
}

# tmpl KEY: KEY's value in installer.tmpl (its line KEY=VALUE), or nothing.
# The line is matched from its start, so that a line MAILDOMAIN= is never
# read for DOMAIN=.
tmpl() {
  sed -n "s/^$1=//p" installer.tmpl 2>/dev/null | head -n 1
}

# tmpl_show: installer.tmpl, without the passwords in it
tmpl_show() {
  sed -e 's/^MAIAPASS=.*/MAIAPASS=(not shown)/' -e 's/^ROOTPASS=.*/ROOTPASS=(not shown)/' installer.tmpl
}

# db_type: the database's type, from DBTYPE in installer.tmpl: mysql (MySQL
# or MariaDB; also when there is no DBTYPE) or pgsql (PostgreSQL)
db_type() {
  case "$(tmpl DBTYPE)" in
  pgsql) echo pgsql ;;
  *) echo mysql ;;
  esac
}

# db_port: the database server's port: DBPORT in installer.tmpl, or the
# type's own (3306, 5432)
db_port() {
  _p=$(tmpl DBPORT)
  if [ -n "$_p" ]; then
    echo "$_p"
  elif [ "$(db_type)" = pgsql ]; then
    echo 5432
  else
    echo 3306
  fi
}

# db_schema: the file of Maia's tables for this database and system
db_schema() {
  if [ "$(db_type)" = pgsql ]; then
    echo files/maia-pgsql.sql
  elif [ "$(uname -s)" = FreeBSD ]; then
    echo files/maia-mysql-freebsd.sql
  else
    echo files/maia-mysql-linux.sql
  fi
}

# has_part NAME: whether this host gets that part of Maia: database, mx,
# scan, web or cron (PARTS in installer.tmpl, which the installer's
# questions write: frontend/questions.sh, docs/installer-questions.txt). An
# installer.tmpl without the line, written by hand, is for the host the
# installers always set up: the mail server, the scanner and the web
# interface, with the database, and the maintenance jobs, when it has
# DB_INSTALL.
has_part() {
  if grep -q '^PARTS=' installer.tmpl 2>/dev/null; then
    case " $(tmpl PARTS) " in
    *" $1 "*) return 0 ;;
    esac
    return 1
  fi
  case "$1" in
  mx|scan|web) return 0 ;;
  # (the maintenance jobs: where everything is on this host, the database
  # too; one that shares a database server may be one of several)
  database|cron) grep -q -x -e DB_INSTALL -e 'DB_KEPT=yes' installer.tmpl 2>/dev/null ;;
  *) return 1 ;;
  esac
}

# tmpl_check: the settings in installer.tmpl that take one of a few values
# have one, and go together (with delivery_check, for where mail goes). What
# is wrong is said, and it returns 1.
tmpl_check() {
  _bad=0
  # PARTS: the parts on this host, as the installer's questions write them:
  # database, mx, scan, web, cron. The mail server and the scanner go
  # together; a host has them, the web interface, or both. The database is
  # made here (DB_INSTALL) only on a host that has all the parts: one made
  # for other hosts to reach is a database server's own business.
  if grep -q '^PARTS=' installer.tmpl 2>/dev/null; then
    _pt=" $(tmpl PARTS) "
    for _w in $_pt; do
      case "$_w" in
      database|mx|scan|web|cron) ;;
      *) fail "installer.tmpl: PARTS has $_w, which is not a part: database, mx, scan, web, cron"; _bad=1 ;;
      esac
    done
    _pm=0; _ps=0; _pw=0
    case "$_pt" in *" mx "*) _pm=1 ;; esac
    case "$_pt" in *" scan "*) _ps=1 ;; esac
    case "$_pt" in *" web "*) _pw=1 ;; esac
    if [ "$_pm" != "$_ps" ]; then
      fail "installer.tmpl: PARTS=$(tmpl PARTS) has mx or scan without the other: the installers"
      fail "set up the mail server (mx) and the scanner (scan) together"
      _bad=1
    elif [ "$_ps$_pw" = 00 ]; then
      fail "installer.tmpl: PARTS=$(tmpl PARTS) names neither the mail server with its scanner (mx scan)"
      fail "nor the web interface (web): the installers set up one of them, or both"
      _bad=1
    fi
    case "$_pt" in
    *" database "*)
      grep -q -x DB_INSTALL installer.tmpl || {
        fail "installer.tmpl: PARTS has database, and there is no line DB_INSTALL"; _bad=1; }
      for _w in mx scan web; do
        case "$_pt" in
        *" $_w "*) ;;
        *)
          fail "installer.tmpl: PARTS has database without $_w: the installers make the database"
          fail "on a host that has every part, and use a database server otherwise"
          _bad=1
          ;;
        esac
      done
      ;;
    *)
      grep -q -x DB_INSTALL installer.tmpl && {
        fail "installer.tmpl: a line DB_INSTALL, and PARTS has no database"; _bad=1; }
      ;;
    esac
  fi
  _t=$(tmpl WEB_HTTPS)
  case "$_t" in
  ""|yes|no) ;;
  *) fail "installer.tmpl: WEB_HTTPS=$_t, where it can be yes or no"; _bad=1 ;;
  esac
  _t=$(tmpl FILTER_LEVEL)
  case "$_t" in
  ""|off|low|medium|high) ;;
  *) fail "installer.tmpl: FILTER_LEVEL=$_t, where it can be off, low, medium or high"; _bad=1 ;;
  esac
  _t=$(tmpl DBTYPE)
  case "$_t" in
  ""|mysql|pgsql) ;;
  *) fail "installer.tmpl: DBTYPE=$_t, where it can be mysql or pgsql"; _bad=1 ;;
  esac
  _p=$(tmpl DBPORT)
  case "$_p" in
  "") ;;
  *[!0-9]*) fail "installer.tmpl: DBPORT=$_p is not a port number"; _bad=1 ;;
  *)
    if [ "$_p" -lt 1 ] || [ "$_p" -gt 65535 ]; then
      fail "installer.tmpl: DBPORT=$_p is not a port number"
      _bad=1
    fi
    ;;
  esac
  if grep -q -x DB_INSTALL installer.tmpl 2>/dev/null; then
    # (the database and its account are made here: names that can be made, and
    # not the server's own)
    for _w in DBNAME DBUSER; do
      _v=$(tmpl "$_w")
      case "$_w:$_v" in
      *:*[!A-Za-z0-9_.-]*) fail "installer.tmpl: $_w=$_v: letters, digits, '_', '-' and '.' alone"; _bad=1 ;;
      DBNAME:mysql | DBNAME:sys | DBNAME:information_schema | DBNAME:performance_schema)
        fail "installer.tmpl: DBNAME=$_v is the database server's own database"; _bad=1 ;;
      DBUSER:root | DBUSER:mysql | DBUSER:mysql.* | DBUSER:mariadb.sys)
        fail "installer.tmpl: DBUSER=$_v is the database server's own account: Maia gets one of its own"; _bad=1 ;;
      esac
    done
    if [ "$_t" = pgsql ]; then
      fail "installer.tmpl: DB_INSTALL with DBTYPE=pgsql. The installer installs a"
      fail "MariaDB server only: a PostgreSQL database has to be on another server."
      _bad=1
    fi
    if [ -n "$_p" ]; then
      fail "installer.tmpl: DB_INSTALL with DBPORT. DBPORT is for a database server"
      fail "elsewhere; the one installed here listens on 3306."
      _bad=1
    fi
  fi
  # DB_KEPT: the database is on this host, and rescue mode kept it, or left it
  # empty, for this install (upgrade/rescue-db.sh)
  _l=$(tmpl DB_KEPT)
  case "$_l" in
  ""|yes) ;;
  *) fail "installer.tmpl: DB_KEPT=$_l, where it can only be yes"; _bad=1 ;;
  esac
  if [ "$_l" = yes ] && grep -q -x DB_INSTALL installer.tmpl; then
    fail "installer.tmpl: DB_INSTALL with DB_KEPT: the database is there already"
    _bad=1
  fi
  _l=$(tmpl DB_LOAD_TABLES)
  case "$_l" in
  ""|yes) ;;
  *) fail "installer.tmpl: DB_LOAD_TABLES=$_l, where it can only be yes"; _bad=1 ;;
  esac
  # SA_CHANNELS: rules from channels that others publish (docs/sa-channels.txt)
  for _c in $(tmpl SA_CHANNELS); do
    case "$_c" in
    */*) [ -f "$_c" ] && continue ;;
    *) [ -f "files/sa-channels/$_c.conf" ] && continue ;;
    esac
    fail "installer.tmpl: SA_CHANNELS has $_c, which is neither a channel this version knows"
    fail "($(ls files/sa-channels | sed -n 's/\.conf$//p' | tr '\n' ' ' | sed 's/ $//')) nor a channel file that is there, by its full path"
    _bad=1
  done
  # IMPORT: an earlier Maia's settings (frontend/import.sh, docs/import.txt)
  _l=$(tmpl IMPORT)
  if [ -n "$_l" ] && [ ! -e "$_l" ]; then
    fail "installer.tmpl: IMPORT=$_l is not there"
    _bad=1
  fi
  _l=$(tmpl IMPORT_DB)
  case "$_l" in
  ""|copy|keep|later|done) ;;
  *) fail "installer.tmpl: IMPORT_DB=$_l, where it can be copy, keep or later"; _bad=1 ;;
  esac
  # (docs/README-openbsd.txt)
  if [ "$(uname -s)" = OpenBSD ] && [ "$_t" = pgsql ] && has_part mx && ! postfix_pgsql_ok; then
    warn "OpenBSD's Postfix package, up to 3.11.8v0, crashes when it logs in to a PostgreSQL server"
    warn "with a password: a mail server here cannot look up Maia's domains there, and puts all"
    warn "mail off. A newer package mends it, and this host did not find one."
  fi
  _dbbad=$_bad
  delivery_check || _dbbad=1
  return $_dbbad
}

# postfix_pgsql_ok: OpenBSD's Postfix package can log in to a PostgreSQL server
# with a password, as the one that pkg_add installs here is, or the one that is
# here. It has OpenSSL built in, and up to postfix-3.11.8v0 it gave OpenSSL's
# functions to PostgreSQL's library too, which uses LibreSSL, and crashed. Its
# port keeps them to itself from 3.11.8p0 on (the port's own change, with
# "p0" for it; its maintainer's word, December 2026). Status 1 as well where it
# cannot be told: no answer from the server that has the packages.
postfix_pgsql_ok() {
  _pp=/usr/local/libexec/postfix/proxymap
  if [ -n "$(pkg_info -e 'postfix-*-pgsql' 2>/dev/null)" ] && [ -f "$_pp" ]; then
    # (the name of a function that the program gives to the libraries)
    ! nm -D "$_pp" 2>/dev/null | grep -q ' T EVP_DigestInit_ex$'
    return
  fi
  pkg_info -Q postfix 2>/dev/null | sed -n 's/^postfix-\([0-9][0-9.]*\(p[0-9][0-9]*\)*\)v*[0-9]*-pgsql.*$/\1/p' | awk '
    function key(v,   a, p) {
      p = 0
      if (match(v, /p[0-9]+$/)) { p = substr(v, RSTART + 1) + 1; v = substr(v, 1, RSTART - 1) }
      split(v, a, ".")
      return sprintf("%05d%05d%05d%05d", a[1], a[2], a[3], p)
    }
    key($0) > newest { newest = key($0) }
    END { exit !(newest >= key("3.11.8p0")) }'
}

# db_dsn_set FILE...: the database connection in the working copies of
# maia.conf, maiad.conf and config.php made for the type and port in
# installer.tmpl. The templates connect to MySQL on 3306, so for that
# nothing changes. Lines that are comments are left as they are.
db_dsn_set() {
  _t=$(db_type)
  [ "$_t" = mysql ] && [ -z "$(tmpl DBPORT)" ] && return 0
  MAIA_DBTYPE=$_t MAIA_DBPORT=$(db_port) perl -i -p -e '
    next if /^\s*(#|\/\/)/;
    my $p = $ENV{MAIA_DBPORT};
    if ($ENV{MAIA_DBTYPE} eq "pgsql") {
      s{DBI:mysql:([^:\x27"]+):([^:\x27"]+):\d+}{DBI:Pg:dbname=$1;host=$2;port=$p};
      s{mysql:host=([^;\x27"]+);dbname=([^;\x27"]+)(?:;charset=utf8mb4)?}{pgsql:host=$1;port=$p;dbname=$2}
        if /\$maia_sql_dsn\s*=/;
    } else {
      s{DBI:mysql:([^:\x27"]+):([^:\x27"]+):\d+}{DBI:mysql:$1:$2:$p};
      s{mysql:host=([^;\x27"]+);dbname=}{mysql:host=$1;port=$p;dbname=}
        if /\$maia_sql_dsn\s*=/;
    }' "$@"
}

# db_maia_tables CONF SCHEMA: how many of the tables that SCHEMA makes the
# database in CONF (a maia.conf) has: "FOUND ALL OTHER", OTHER being its
# tables that are not Maia's; or why that is not known
db_maia_tables() {
  perl -MDBI -e '
    our ($dsn, $username, $password);
    my ($conf, $schema) = @ARGV;
    do($conf =~ m{^\.?/} ? $conf : "./$conf");
    open(my $s, "<", $schema) or do { print "can not read $schema\n"; exit 1 };
    my %maia;
    while (<$s>) { $maia{lc $1} = 1 if /^\s*CREATE\s+TABLE\s+(\w+)/i }
    close $s;
    my $dbh = DBI->connect($dsn, $username, $password, {PrintError => 0, RaiseError => 0})
      or do { print "$DBI::errstr\n"; exit 1 };
    my $q = $dbh->{Driver}{Name} eq "Pg"
      ? "SELECT table_name FROM information_schema.tables WHERE table_schema = current_schema()"
      : "SELECT table_name FROM information_schema.tables WHERE table_schema = DATABASE()";
    my $have = $dbh->selectcol_arrayref($q) or do { print $dbh->errstr, "\n"; exit 1 };
    my $found = grep { $maia{lc $_} } @$have;
    printf "%d %d %d\n", $found, scalar(keys %maia), @$have - $found;
    $dbh->disconnect;' "$1" "$2" 2>&1
}

# db_load_tables CONF SCHEMA: Maia's tables, from SCHEMA, loaded into the
# database in CONF (a maia.conf), with the account Maia uses. PostgreSQL's
# are loaded in one transaction, so that a failure leaves nothing; its file
# names the e-mail templates in Linux's folder, so they get the one that
# maia.conf has ($template_dir). MySQL's are loaded a statement at a time.
# The files are UTF-8: their bytes are sent as they are, and the server is
# told so, whatever the driver's or the client library's own default.
db_load_tables() {
  perl -MDBI -e '
    our ($dsn, $username, $password, $template_dir);
    my ($conf, $schema) = @ARGV;
    do($conf =~ m{^\.?/} ? $conf : "./$conf");
    open(my $s, "<", $schema) or do { print "can not read $schema\n"; exit 1 };
    my $sql = do { local $/; <$s> };
    close $s;
    my $dbh = DBI->connect($dsn, $username, $password,
                           {PrintError => 0, RaiseError => 0, AutoCommit => 1, pg_enable_utf8 => 0})
      or do { print "$DBI::errstr\n"; exit 1 };
    if ($dbh->{Driver}{Name} eq "Pg") {
      $dbh->do("SET client_encoding TO \x27UTF8\x27") or do { print $dbh->errstr, "\n"; exit 1 };
      $dbh->do($sql) or do { print $dbh->errstr, "\n"; exit 1 };
      if (defined $template_dir && $template_dir ne "") {
        $dbh->do("UPDATE maia_config SET reminder_template_file = ?, newuser_template_file = ? WHERE id = 0",
                 undef, $template_dir . "reminder.tpl", $template_dir . "newuser.tpl")
          or do { print $dbh->errstr, "\n"; exit 1 };
      }
    } else {
      $dbh->do("SET NAMES utf8mb4") or do { print $dbh->errstr, "\n"; exit 1 };
      my $stmt = "";
      for my $line (split /\n/, $sql) {
        next if $line =~ /^\s*--/ || ($stmt eq "" && $line =~ /^\s*$/);
        $stmt .= "$line\n";
        next unless $line =~ /;\s*$/;
        # (CREATE INDEX takes a right of its own, which the account that the
        # installers make for Maia does not have; adding the same index with
        # ALTER TABLE does not)
        $stmt =~ s/^\s*CREATE\s+(UNIQUE\s+)?INDEX\s+(\S+)\s+ON\s+(\w+)\s*(\(.*)$/"ALTER TABLE $3 ADD " . ($1 || "") . "INDEX $2 $4"/ise;
        $dbh->do($stmt) or do {
          print $dbh->errstr, "\n";
          print "in: ", substr($stmt, 0, 300), "\n";
          exit 1;
        };
        $stmt = "";
      }
    }
    $dbh->disconnect;' "$1" "$2" 2>&1
}

# db_root ARG...: the client of the database server on this host, as the
# server's root: as root of this host logs in there (by the socket, or
# ~/.my.cnf), or with ROOTPASS in installer.tmpl. That password goes in a file
# of root's own, not on the command line, where ps shows it.
db_root() {
  _rp=$(tmpl ROOTPASS)
  if [ -z "$_rp" ]; then
    db_client "$@"
    return
  fi
  _rf=$(mktemp /tmp/maia-db-root.XXXXXX) || return 1
  {
    echo '[client]'
    echo 'user=root'
    printf 'password="%s"\n' "$(printf '%s' "$_rp" | sed 's/\\/\\\\/g; s/"/\\"/g')"
  } >"$_rf"
  db_client --defaults-extra-file="$_rf" "$@"
  _rs=$?
  rm -f "$_rf"
  return "$_rs"
}
# db_text TEXT, db_name TEXT: TEXT as a string and as a name in SQL
db_text() { printf "'%s'" "$(printf '%s' "$1" | sed "s/\\\\/\\\\\\\\/g; s/'/''/g")"; }
db_name() { printf '`%s`' "$(printf '%s' "$1" | sed 's/`/``/g')"; }

# db_make: Maia's database on the server on this host (DB_INSTALL), as
# installer.tmpl names it: the database DBNAME, the account DBUSER with the
# password MAIAPASS, and Maia's tables. Then the login that Maia has, the one
# in the working copy of maia.conf, is tried. What is there already stays as
# it is: an account keeps its password, and a database that has Maia's tables
# keeps them. Status 1, having said why, when Maia cannot use the database.
db_make() {
  _dn=$(tmpl DBNAME)
  _du=$(tmpl DBUSER)
  if ! command -v mariadb-admin >/dev/null 2>&1 && ! command -v mysqladmin >/dev/null 2>&1; then
    fail "there is no database server on this host: its package was not installed (above)"
    return 1
  fi
  # (it may take a while to start the first time: an answer that refuses the
  # login is one)
  _n=0
  until db_admin ping >/dev/null 2>&1; do
    if [ "$_n" -ge 90 ]; then
      fail "the database server on this host does not answer"
      return 1
    fi
    sleep 1
    _n=$((_n + 1))
  done
  if ! _had=$(db_root -N -B -e "SELECT COUNT(*) FROM mysql.user WHERE User = $(db_text "$_du")" 2>&1); then
    fail "the database server on this host does not let the installer in, as its root:"
    echo "  $_had" | head -n 3
    echo "Where its root has a password, that goes in root's own ~/.my.cnf, or in a line"
    echo "ROOTPASS=password in installer.tmpl."
    return 1
  fi
  # an account that an install which did not finish made here
  # (frontend/unfinished.sh) gets this install's password
  _anew=0
  if command -v record_has >/dev/null 2>&1; then
    record_has DBUSER_MADE "$_du" && _anew=1
  else
    record_has() { return 1; }
    install_note() { :; }
  fi
  _hadb=$(db_root -N -B -e "SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name = $(db_text "$_dn")" 2>/dev/null)
  # (the password's characters as they are, whatever the server's settings)
  if ! _err=$(
    {
      echo "SET NAMES utf8mb4;"
      echo "SET SESSION sql_mode = '';"
      echo "CREATE DATABASE IF NOT EXISTS $(db_name "$_dn") CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
      for _h in localhost %; do
        printf "CREATE USER IF NOT EXISTS %s@'%s' IDENTIFIED BY %s;\n" "$(db_text "$_du")" "$_h" "$(db_text "$(tmpl MAIAPASS)")"
        [ "$_anew" = 0 ] || printf "ALTER USER %s@'%s' IDENTIFIED BY %s;\n" "$(db_text "$_du")" "$_h" "$(db_text "$(tmpl MAIAPASS)")"
        printf "GRANT CREATE, DROP, ALTER, SELECT, INSERT, UPDATE, DELETE ON %s.* TO %s@'%s';\n" "$(db_name "$_dn")" "$(db_text "$_du")" "$_h"
      done
    } | db_root 2>&1
  ); then
    fail "the database $_dn, or its account $_du, could not be made:"
    echo "$_err" | head -n 5 | sed 's/^/  /'
    return 1
  fi
  [ "$_had" != 0 ] || install_note DBUSER_MADE "$_du"
  [ "$_hadb" != 0 ] || install_note DB_MADE "$_dn"
  if ! _err=$(db_try maia.conf); then
    case "$_had:$_err" in
    0:*) _was=0 ;;
    *"Access denied"*) _was=1 ;;
    *) _was=0 ;;
    esac
    if [ "$_was" = 1 ]; then
      fail "the account $_du was on the database server already, with another password than the"
      fail "one given, and keeps it. Run the installer again with that password, or with another"
      fail "account's name; or, where nothing else uses the account, drop it first:"
      echo "  DROP USER '$_du'@'localhost', '$_du'@'%';"
    else
      fail "Maia cannot log in to the database $_dn with the account $_du:"
    fi
    echo "  $_err" | head -n 3
    return 1
  fi
  _schema=$(db_schema)
  if ! _r=$(db_maia_tables maia.conf "$_schema"); then
    fail "the tables of the database $_dn could not be listed:"
    echo "  $_r" | head -n 3
    return 1
  fi
  # shellcheck disable=SC2086
  set -- $_r
  if [ "$1" != 0 ] && [ "$1" != "$2" ] && [ "$3" = 0 ] && record_has DB_MADE "$_dn" && ! record_has DB_LOADED "$_dn"; then
    # (made by an install that stopped while it loaded the tables: made anew)
    if { echo "DROP DATABASE $(db_name "$_dn");"
         echo "CREATE DATABASE $(db_name "$_dn") CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"; } | db_root; then
      echo "The install that did not finish left $1 of Maia's $2 tables: the database $_dn is made anew."
      set -- 0 "$2" 0
    fi
  fi
  if [ "$1" = "$2" ] && record_has DB_LOADED "$_dn"; then
    ok "the database $_dn has Maia's tables, from the install that did not finish, and Maia logs in to it as $_du"
    return 0
  elif [ "$1" = "$2" ]; then
    warn "the database $_dn was on this host already, with Maia's tables: they are kept as they are"
    echo "(Where they are an earlier version's, or for a new and empty database, run the"
    echo "installer again with --rescue.)"
    return 0
  elif [ "$1" != 0 ]; then
    fail "the database $_dn was on this host already, and has $1 of Maia's $2 tables, not all"
    fail "of them. Nothing is loaded over them: use another database's name, or run the"
    fail "installer again with --rescue, which can make it anew"
    return 1
  fi
  [ "$3" = 0 ] || warn "the database $_dn has other tables than Maia's ($3), which stay"
  if ! _err=$(db_root "$_dn" <"$_schema" 2>&1); then
    fail "Maia's tables could not be loaded into the database $_dn, from $_schema:"
    echo "$_err" | head -n 5 | sed 's/^/  /'
    return 1
  fi
  install_note DB_LOADED "$_dn"
  ok "the database $_dn is there with Maia's tables, and Maia logs in to it as $_du"
}

# db_tables_ready: the database on another server has Maia's tables, or
# gets them. When it has none of them, the installer asks whether to load
# them (an unattended install loads them only with a line DB_LOAD_TABLES=yes
# in installer.tmpl), and stops if not. When it has some of them but not
# all, it stops: nothing is loaded over them.
db_tables_ready() {
  _schema=$(db_schema)
  if ! _r=$(db_maia_tables maia.conf "$_schema"); then
    fail "the database's tables could not be listed:"
    echo "  $_r" | head -n 3
    fail "stopped: nothing of Maia's configuration is installed yet"
    exit 1
  fi
  set -- $_r
  _found=$1
  _all=$2
  _other=$3
  if [ "$_found" -eq "$_all" ]; then
    ok "the database has Maia's tables"
    return 0
  fi
  _where="$(tmpl DBNAME) on $(tmpl DBSERVER)"
  if [ "$_found" -gt 0 ]; then
    fail "the database $_where has $_found of Maia's $_all tables, not all of"
    fail "them. Nothing is loaded over them. Load the rest by hand from $_schema,"
    fail "or start from an empty database, and run the installer again."
    exit 1
  fi
  warn "the database $_where has none of Maia's tables"
  [ "$_other" -gt 0 ] && warn "(it has $_other other tables, which are left as they are)"
  if [ "$(tmpl DB_LOAD_TABLES)" = yes ]; then
    # (unattended, or the installer's questions: a new Maia Mailguard on a
    # database server that is there already)
    echo "installer.tmpl has DB_LOAD_TABLES=yes: loading them"
  elif [ "$UNATTENDED" = 1 ]; then
    fail "unattended install: with a line DB_LOAD_TABLES=yes in installer.tmpl,"
    fail "the installer loads Maia's tables into it; or load them by hand from"
    fail "$_schema. Nothing was changed in the database."
    exit 1
  else
    ask "Load Maia's tables into it now, from $_schema? (y/N)"
    read -r _a || _a=
    case "$_a" in
    [yY]*) ;;
    *)
      fail "stopped: nothing was changed in the database, and nothing of Maia's"
      fail "configuration is installed yet. Load the tables by hand from"
      fail "$_schema, then run the installer again."
      exit 1
      ;;
    esac
  fi
  stage "Loading Maia's tables into the database"
  if _err=$(db_load_tables maia.conf "$_schema"); then
    ok "Maia's tables are loaded"
  else
    fail "Maia's tables could not be loaded:"
    echo "$_err" | head -n 5 | sed 's/^/  /'
    fail "stopped: nothing of Maia's configuration is installed yet"
    exit 1
  fi
}

# delivery: where filtered mail goes, from DELIVERY in installer.tmpl:
# server (another mail server), local (mailboxes on this host), or none
# (Postfix's routing is left as it is; also when there is no DELIVERY)
delivery() {
  case "$(tmpl DELIVERY)" in
  server) echo server ;;
  local) echo local ;;
  *) echo none ;;
  esac
}

# mail_domain: the domain this server takes mail for: MAILDOMAIN in
# installer.tmpl, or else DOMAIN; in lower case
mail_domain() {
  _md=$(tmpl MAILDOMAIN)
  [ -n "$_md" ] || _md=$(tmpl DOMAIN)
  echo "$_md" | tr '[:upper:]' '[:lower:]'
}

# next_hop_transport: the transport to the mail server that filtered mail
# goes on to (NEXTHOP in installer.tmpl, a name or address, with :PORT when
# not 25), as Postfix writes one: smtp:[mail.example.com]:25. The brackets
# stop Postfix from looking up an MX for the name.
next_hop_transport() {
  _nh=$(tmpl NEXTHOP)
  case "$_nh" in
  *:*) echo "smtp:[${_nh%:*}]:${_nh##*:}" ;;
  *) echo "smtp:[$_nh]:25" ;;
  esac
}

# delivery_check: DELIVERY, MAILDOMAIN, NEXTHOP, TLS_CERT and TLS_KEY in installer.tmpl have
# values they can have, and go together. What is wrong is said, and it
# returns 1. (tmpl_check calls it.)
delivery_check() {
  _bad=0
  _dl=$(tmpl DELIVERY)
  case "$_dl" in
  ""|none|server|local) ;;
  *) fail "installer.tmpl: DELIVERY=$_dl, where it can be local, server or none"; _bad=1 ;;
  esac
  _md=$(tmpl MAILDOMAIN)
  case "$_md" in
  "") ;;
  *[!A-Za-z0-9.-]*|.*|*.|*..*) fail "installer.tmpl: MAILDOMAIN=$_md is not a domain name"; _bad=1 ;;
  *.*) ;;
  *) fail "installer.tmpl: MAILDOMAIN=$_md is not a domain name"; _bad=1 ;;
  esac
  _ms=$(tmpl MAIL_SETUP)
  case "$_ms" in
  ""|keep|replace) ;;
  *) fail "installer.tmpl: MAIL_SETUP=$_ms, where it can be keep or replace"; _bad=1 ;;
  esac
  _tc=$(tmpl TLS_CERT)
  _tk=$(tmpl TLS_KEY)
  if { [ -n "$_tc" ] && [ -z "$_tk" ]; } || { [ -z "$_tc" ] && [ -n "$_tk" ]; }; then
    fail "installer.tmpl: TLS_CERT and TLS_KEY go together: the certificate and its key"
    _bad=1
  fi
  _nh=$(tmpl NEXTHOP)
  if [ "$_dl" = server ] && [ -z "$_nh" ]; then
    fail "installer.tmpl: DELIVERY=server needs NEXTHOP, the mail server that"
    fail "filtered mail goes on to (a name or address, with :PORT when not 25)"
    _bad=1
  fi
  case "$_nh" in
  "") ;;
  *[!A-Za-z0-9.:-]*|:*|*:|*:*:*)
    fail "installer.tmpl: NEXTHOP=$_nh is not a name or address with an optional :PORT"
    _bad=1
    ;;
  *:*)
    _np=${_nh##*:}
    case "$_np" in
    *[!0-9]*) fail "installer.tmpl: NEXTHOP=$_nh: $_np is not a port number"; _bad=1 ;;
    *)
      if [ "$_np" -lt 1 ] || [ "$_np" -gt 65535 ]; then
        fail "installer.tmpl: NEXTHOP=$_nh: $_np is not a port number"
        _bad=1
      fi
      ;;
    esac
    ;;
  esac
  return $_bad
}

# pf_db_hosts: Maia's database server as Postfix's lookups name it: a
# MariaDB or MySQL server on this host by its socket (the one maiad uses,
# from the server itself), any other by inet:HOST:PORT
pf_db_hosts() {
  _host=$(tmpl DBSERVER)
  if [ "$(db_type)" = mysql ] && [ "$_host" = localhost ]; then
    _sock=$(perl -MDBI -e '
      our ($dsn, $username, $password);
      do($ARGV[0] =~ m{^\.?/} ? $ARGV[0] : "./$ARGV[0]");
      my $dbh = DBI->connect($dsn, $username, $password, {PrintError => 0, RaiseError => 0}) or exit 1;
      my ($s) = $dbh->selectrow_array("SELECT \@\@socket");
      print $s if defined $s;' maia.conf 2>/dev/null)
    if [ -n "$_sock" ]; then
      echo "unix:$_sock"
      return 0
    fi
    _host=127.0.0.1
  fi
  echo "inet:$_host:$(db_port)"
}

# pf_maia_routing POSTCONF DIR: Postfix (its postconf command, and its
# configuration folder) takes the domains it receives mail for, and where
# each one's filtered mail goes, from Maia's maia_domains table, by its
# transport column:
#
#   local:                   mailboxes on this host: added to mydestination
#   smtp:[mail.example.com]  any other: the domain is in relay_domains
#   :                        (the default) none: not in either
#
# and transport_maps gives each domain's transport. The three lookup files,
# maia-local-domains.cf, maia-relay-domains.cf and maia-transport.cf in DIR,
# hold the database password: root's, in Postfix's group, mode 640. The
# lookups go through proxymap (proxy:), which also serves Postfix's
# chrooted processes. relay_domains is taken out of
# parent_domain_matches_subdomains, so that a domain's subdomains are not
# relayed with it. Running it again changes nothing.
pf_maia_routing() {
  _pc=$1
  _dir=$2
  _lt=$(db_type)
  _types=$($_pc -m 2>/dev/null)
  for _need in "$_lt" proxy; do
    if ! echo "$_types" | grep -q -x "$_need"; then
      fail "Postfix has no $_need lookups (postconf -m): it can not read Maia's domains"
      return 1
    fi
  done
  _grp=$(id -gn "$($_pc -h mail_owner)" 2>/dev/null)
  [ -n "$_grp" ] || _grp=postfix
  _hosts=$(pf_db_hosts)
  for _f in local-domains relay-domains transport; do
    case "$_f" in
    local-domains) _q="SELECT 1 FROM maia_domains WHERE domain = '@%s' AND transport = 'local:'" ;;
    relay-domains) _q="SELECT 1 FROM maia_domains WHERE domain = '@%s' AND transport NOT IN (':', '', 'local:')" ;;
    transport) _q="SELECT transport FROM maia_domains WHERE domain = '@%s' AND transport NOT IN (':', '')" ;;
    esac
    _new="$_dir/maia-$_f.cf.maia-new"
    (
      umask 077
      {
        echo "# Maia's domains, from its database: written by Maia's installer"
        echo "# (pf_maia_routing, installer-lib.sh)"
        echo "hosts = $_hosts"
        echo "user = $(tmpl DBUSER)"
        # (not echo, which reads a backslash in some shells)
        printf 'password = %s\n' "$(tmpl MAIAPASS)"
        echo "dbname = $(tmpl DBNAME)"
        echo "query = $_q"
      } >"$_new"
    )
    chown "root:$_grp" "$_new" && chmod 640 "$_new" && mv -f "$_new" "$_dir/maia-$_f.cf" \
      || { fail "could not write $_dir/maia-$_f.cf"; rm -f "$_new"; return 1; }
  done
  _map="proxy:$_lt:$_dir/maia"
  pf_append "$_pc" mydestination "$_map-local-domains.cf" default
  pf_append "$_pc" relay_domains "$_map-relay-domains.cf"
  pf_append "$_pc" transport_maps "$_map-transport.cf"
  _pm=$($_pc -h parent_domain_matches_subdomains | awk '{
    gsub(/[ ,]+/, " "); n = split($0, a, " "); s = ""
    for (i = 1; i <= n; i++) if (a[i] != "relay_domains") s = s (s == "" ? "" : ",") a[i]
    print s }')
  $_pc -e "parent_domain_matches_subdomains = $_pm"
  # a lookup as Postfix makes it: anything said is an error (a domain
  # that is not there is no answer, and status 1)
  _st=0
  _err=$("$($_pc -h command_directory)/postmap" -q maia.invalid "$_lt:$_dir/maia-transport.cf" 2>&1) || _st=$?
  if [ "$_st" -gt 1 ]; then
    fail "Postfix cannot look up Maia's domains in its database: its lookup crashes (status $_st), and Postfix puts all mail off"
    return 0
  fi
  [ -n "$_err" ] && warn "a lookup in Maia's database, as Postfix makes it, failed: $_err"
  ok "Postfix takes Maia's domains from its database ($_lt, $_hosts)"
}

# pf_append POSTCONF PARAMETER VALUE [default]: VALUE added to the end of
# PARAMETER's value in main.cf, once. With "default", a PARAMETER that
# main.cf does not set keeps Postfix's default before VALUE (mydestination's
# $myhostname, localhost.$mydomain, localhost); without it, VALUE alone is
# set (relay_domains' default is an expression of compatibility_level).
pf_append() {
  _cur=$($1 -n -h "$2")
  [ -z "$_cur" ] && [ "${4:-}" = default ] && _cur=$($1 -h "$2")
  case "$_cur" in
  *"$3"*) ;;
  "") $1 -e "$2 = $3" ;;
  *) $1 -e "$2 = $_cur, $3" ;;
  esac
}

# maia_domain_has CONF DOMAIN: DOMAIN's transport in Maia's maia_domains
# table, as "=local:", with the login in CONF, a maia.conf. Status 2 where the
# domain is not in the table; 1, with the reason, where it cannot be read.
maia_domain_has() {
  perl -MDBI -e '
    our ($dsn, $username, $password);
    do($ARGV[0] =~ m{^\.?/} ? $ARGV[0] : "./$ARGV[0]");
    my $dbh = DBI->connect($dsn, $username, $password, {PrintError => 0, RaiseError => 0})
      or do { print STDERR "$DBI::errstr\n"; exit 1 };
    my $row = $dbh->selectrow_arrayref("SELECT transport FROM maia_domains WHERE domain = ?", undef, "\@$ARGV[1]");
    defined $row or do { print STDERR ($dbh->errstr // ""), "\n"; exit 2 if !$dbh->err; exit 1 };
    print "=", ($row->[0] // ""), "\n";' "$1" "$2" 2>&1
}
# maia_domain_set CONF DOMAIN TRANSPORT: gives it that one; what went wrong is
# printed, with status 1
maia_domain_set() {
  perl -MDBI -e '
      our ($dsn, $username, $password);
      do($ARGV[0] =~ m{^\.?/} ? $ARGV[0] : "./$ARGV[0]");
      my $dbh = DBI->connect($dsn, $username, $password, {PrintError => 0, RaiseError => 0})
        or do { print "$DBI::errstr\n"; exit 1 };
      my $n = $dbh->do("UPDATE maia_domains SET transport = ? WHERE domain = ?", undef, $ARGV[2], "\@$ARGV[1]");
      defined $n && $n == 1 or do { print(($dbh->errstr // "no such domain"), "\n"); exit 1 };' "$1" "$2" "$3" 2>&1
}
# maia_lets_through CONF DOMAIN: spam and viruses go to DOMAIN's users as any
# mail does, by the settings that Maia has for the domain, or else for all: so
# it is with a new database, until an administrator sets a protection level.
# Status 1 where one of the two is stopped, or it cannot be read.
maia_lets_through() {
  perl -MDBI -e '
    our ($dsn, $username, $password);
    do($ARGV[0] =~ m{^\.?/} ? $ARGV[0] : "./$ARGV[0]");
    my $dbh = DBI->connect($dsn, $username, $password, {PrintError => 0, RaiseError => 0}) or exit 1;
    for my $who ("\@$ARGV[1]", "\@.") {
      my $p = $dbh->selectrow_arrayref("SELECT policy.virus_lover, policy.bypass_virus_checks, policy.spam_lover, policy.bypass_spam_checks " .
                                       "FROM users, policy WHERE policy.id = users.policy_id AND users.email = ?", undef, $who);
      defined $p or next;
      exit((($p->[0] // "") eq "Y" || ($p->[1] // "") eq "Y") && (($p->[2] // "") eq "Y" || ($p->[3] // "") eq "Y") ? 0 : 1);
    }
    exit 1;' "$1" "$2" 2>/dev/null
}
# filter_level: how mail is filtered for a domain that this install adds to
# Maia's database: FILTER_LEVEL in installer.tmpl, one of the web interface's
# protection levels. Without that line, medium in a new database. Nothing is
# printed otherwise: such a domain has what Maia has for all then.
filter_level() {
  _fl=$(tmpl FILTER_LEVEL)
  if [ -z "$_fl" ] && grep -q -x -e DB_INSTALL -e 'DB_LOAD_TABLES=yes' installer.tmpl \
    && ! grep -q -x -e 'IMPORT_DB=copy' -e 'IMPORT_DB=keep' installer.tmpl; then
    _fl=medium
  fi
  echo "$_fl"
}
# filter_words LEVEL: what it stops
filter_words() {
  case "$1" in
  off) echo "nothing (protection level off)" ;;
  low) echo "viruses, and not spam (protection level low)" ;;
  medium) echo "viruses, and spam from a score of 7 (protection level medium)" ;;
  high) echo "viruses, spam from a score of 5, banned attachments and bad headers (protection level high)" ;;
  esac
}
# maia_filter CONF DOMAIN [LEVEL]: gives the domain that protection level, as
# the web interface does, and every address that Maia adds to the domain later
# has it too. Without LEVEL, prints which one the domain has: other, where it is
# none of them. Status 1, with what went wrong printed.
#
# It is the domain's, and never the system default's (@.): maiad goes by that
# one for mail to other people's domains, which goes out through it too. Nobody
# here would hear of a message to them that it stopped.
maia_filter() {
  perl -MDBI -e '
    our ($dsn, $username, $password);
    do($ARGV[0] =~ m{^\.?/} ? $ARGV[0] : "./$ARGV[0]");
    # (as in $protection, config.php)
    my %level = (off    => [qw(Y Y Y Y Y Y Y Y N N N N N 999 999 999)],
                 low    => [qw(N Y Y Y N Y Y Y N N N N N 999 999 999)],
                 medium => [qw(N N Y Y N N Y Y N N N N N -999 7 7)],
                 high   => [qw(N N N N N N N N N N N N N -999 5 5)]);
    my @set = qw(virus_lover spam_lover banned_files_lover bad_header_lover
                 bypass_virus_checks bypass_spam_checks bypass_banned_checks bypass_header_checks
                 discard_viruses discard_spam discard_banned_files discard_bad_headers
                 spam_modifies_subj spam_tag_level spam_tag2_level spam_kill_level);
    my $dbh = DBI->connect($dsn, $username, $password, {PrintError => 0, RaiseError => 0})
      or do { print "$DBI::errstr\n"; exit 1 };
    my ($id) = $dbh->selectrow_array("SELECT policy_id FROM users WHERE email = ?", undef, "\@$ARGV[1]");
    $id or do { print(($dbh->errstr // "the domain has no settings of its own"), "\n"); exit 1 };
    if (my $l = $ARGV[2]) {
      my $n = $dbh->do("UPDATE policy SET " . join(", ", map { "$_ = ?" } @set) . " WHERE id = ?", undef, @{$level{$l}}, $id);
      defined $n or do { print $dbh->errstr, "\n"; exit 1 };
      exit 0;
    }
    my @has = $dbh->selectrow_array("SELECT " . join(", ", @set) . " FROM policy WHERE id = ?", undef, $id);
    @has or do { print(($dbh->errstr // "the domain has no settings of its own"), "\n"); exit 1 };
    for my $l (qw(off low medium high)) {
      next if grep { $_ < 13 ? $has[$_] ne $level{$l}[$_] : $has[$_] != $level{$l}[$_] } 0 .. $#set;
      print "$l\n";
      exit 0;
    }
    print "other\n";' "$@" 2>&1
}
# maia_domain_filter CONF DOMAIN: a domain that was added now gets its level
maia_domain_filter() {
  _fl=$(filter_level)
  [ -n "$_fl" ] || return 0
  # (without an answer, nothing that Maia has for all is made less)
  [ -n "$(tmpl FILTER_LEVEL)" ] || maia_lets_through "$1" "$2" || return 0
  if _err=$(maia_filter "$1" "$2" "$_fl"); then
    ok "stopped in mail for $2: $(filter_words "$_fl")"
  else
    fail "how mail for $2 is filtered could not be set: $_err"
    return 1
  fi
}
# route_same A B: two transports to the same place, whether with the port that
# smtp has anyway, and with the brackets, or without
route_same() { [ "$(route_plain "$1")" = "$(route_plain "$2")" ]; }
route_plain() { echo "$1" | sed -e 's/[][]//g' -e 's/:25$//' | tr '[:upper:]' '[:lower:]'; }

# maia_domain_route TOOL: the mail domain (mail_domain) is in Maia's
# maia_domains table, with the transport for DELIVERY: local: for mailboxes
# on this host, smtp:[NEXTHOP] for another mail server. A domain that is
# not there is added with TOOL (maiadbtool.pl --add-domain, which adds it as
# the web interface does: with its policy and its domain default user) and
# given that transport. One that is there gets it too where the database is
# this install's own, or one that rescue mode kept for it (the answer was asked
# for with the one that is there shown). In a database that other hosts use it
# is left exactly as it is, and said: they go by it as well.
maia_domain_route() {
  _tool=$1
  _dl=$(delivery)
  [ "$_dl" = none ] && return 0
  _dom=$(mail_domain)
  case "$_dl" in
  local) _tr=local: ;;
  *) _tr=$(next_hop_transport) ;;
  esac
  if [ "$_dl" = local ] && ! grep -q -x -e DB_INSTALL -e 'DB_KEPT=yes' installer.tmpl; then
    warn "Maia's database is on another server, and the domain's transport, local:,"
    warn "is kept there: every Maia host that uses this database delivers $_dom to"
    warn "mailboxes of its own."
  fi
  _have=$(maia_domain_has maia.conf "$_dom")
  case "$?:$_have" in
  0:=*)
    _have=${_have#=}
    # (an install that stopped is done once more, and can have another answer now)
    if grep -q -x DB_INSTALL installer.tmpl && ! grep -q -x 'DB_KEPT=yes' installer.tmpl && [ -n "$(tmpl FILTER_LEVEL)" ]; then maia_domain_filter maia.conf "$_dom" || return 1; fi
    if route_same "$_have" "$_tr"; then
      ok "the domain $_dom is in Maia's table already, with the transport $_have"
      return 0
    fi
    # (this Maia's own database, made here or copied by this host from an
    # earlier Maia's; and one of an earlier Maia's own that it goes on with,
    # where that says nothing: older layouts have no transports)
    if { grep -q -x -e DB_INSTALL -e 'DB_KEPT=yes' -e 'IMPORT_DB=copy' installer.tmpl && ! grep -q -x 'DB_ROUTE=keep' installer.tmpl; } \
      || { grep -q -x 'IMPORT_DB=keep' installer.tmpl && [ -z "${_have#:}" ]; }; then
      if ! _err=$(maia_domain_set maia.conf "$_dom" "$_tr"); then
        fail "the transport of $_dom could not be set: $_err"
        return 1
      fi
      ok "the domain $_dom was in Maia's table already, with the transport ${_have:-(none)}: it is $_tr now"
      return 0
    fi
    case "$_have" in
    ""|:)
      warn "the domain $_dom is in Maia's table already, with no transport. It is left as"
      warn "it is: Postfix takes no mail for it until one is set, on the domain's page in"
      warn "the web interface (Administration, Domains: $_tr)."
      ;;
    *)
      warn "the domain $_dom is in Maia's table already, with the transport $_have. It is"
      warn "left as it is, as every host that uses this database goes by it: mail for"
      warn "$_dom goes there, and not by $_tr, as was answered here. It is"
      warn "changed on the domain's page in the web interface (Administration, Domains)."
      ;;
    esac
    return 0
    ;;
  2:*) ;;
  *)
    fail "Maia's table of domains could not be read: $_have"
    return 1
    ;;
  esac
  if ! _out=$("$_tool" --add-domain "$_dom" 2>&1); then
    fail "$_tool --add-domain $_dom: $_out"
    return 1
  fi
  maia_domain_filter maia.conf "$_dom" || return 1
  if _err=$(maia_domain_set maia.conf "$_dom" "$_tr"); then
    ok "the domain $_dom is in Maia's table, with the transport $_tr"
  else
    fail "the transport of $_dom could not be set: $_err"
    return 1
  fi
}

# mailboxes_summary: for the end of an install with mailboxes on this host:
# the certificate, which to replace when it signs itself, and where; how a
# mailbox is added; and the web interface's logins
mailboxes_summary() {
  _ver=$(dovecot --version 2>/dev/null | sed 's/^\([0-9]*\.[0-9]*\).*/\1/')
  case "$_ver" in
  2.3|2.2) _dvs="ssl_cert and ssl_key" ;;
  *) _dvs="ssl_server_cert_file and ssl_server_key_file" ;;
  esac
  _pp=$(pf_postconf_path)
  # what was kept of the host's own mail setup (mailboxes_setup): its
  # certificate is the one used
  _kept=$(mail_setup_found "$_pp")
  if [ -n "$_pp" ]; then
    _own_cert=$(pf_own_cert "$_pp")
    case "$_own_cert" in
    ""|chain\ *) ;;
    *)
      maia_tls_cert=$(echo "$_own_cert" | sed -n 1p)
      maia_tls_key=$(echo "$_own_cert" | sed -n 2p)
      ;;
    esac
  fi
  if [ -n "$_kept" ]; then
    stage "This host's own mail setup, kept as it was"
    echo "$_kept" | sed 's/^/  /'
    echo "Maia set up only what these leave to it. To have the installer set up"
    echo "Maia's in their place, see \"An existing mail setup\" in docs/mail-routing.txt."
  fi
  stage "The TLS certificate for mail programs and other mail servers"
  if tls_self_signed; then
    warn "The certificate is signed by itself: mail programs warn about it, and ask"
    warn "whether to trust it. Arrange a certificate for $(tmpl FQDN) from a"
    warn "certificate authority (Let's Encrypt, for one), and put it and its key here:"
  else
    echo "The certificate and its key:"
  fi
  echo "  certificate: $(tls_cert)"
  echo "  key:         $(tls_key)"
  echo "Postfix and Dovecot read them at these paths. To keep them elsewhere instead,"
  echo "change the paths: smtpd_tls_cert_file and smtpd_tls_key_file in"
  echo "$($_pp -h config_directory)/main.cf, and $_dvs in"
  echo "$(dovecot_conf_dir)/dovecot.conf. Restart Postfix and Dovecot afterwards."
  [ "${https_is:-}" != maia ] || echo "The web server reads them too, by $https_file."
  echo
  echo "A mailbox is a system account. To add one, with its password:"
  if [ "$(uname -s)" = FreeBSD ]; then
    echo "  pw useradd NAME -m -s /usr/sbin/nologin && passwd NAME"
  else
    echo "  useradd -m -s /sbin/nologin NAME && passwd NAME"
  fi
  echo "Its address is NAME@$(mail_domain). Mail programs log in with NAME, or"
  echo "with the address: NAME@$(mail_domain)."
  echo
  echo "Maia's web interface takes the same logins, checked by Dovecot: the"
  # (one that took over an earlier Maia has its administrators)
  if [ -n "${import_admin_names:-}" ]; then
    echo "mailbox's address and password."
  else
    echo "mailbox's address and password. The first administrator registers at its"
    echo "login.php?super=register, once logged in."
  fi
  echo
}

# The cron jobs that keep Maia up to date, which the installers set up
# (docs/cronjob.txt), by the parts a host has (has_part):
#
# - The maintenance jobs, on the one host that has the part cron, in the
#   crontab of Maia's own account: each hour process-quarantine.pl (what
#   users have confirmed: Bayes training, spam reports) and
#   stats-snapshot.pl; each night expire-quarantine-cache.pl and
#   load-sa-rules.pl; twice a day send-quarantine-digests.pl; and the weekly
#   send-quarantine-reminders.pl, commented out. They work on the database,
#   which every host shares: on two hosts they would do everything twice,
#   and mail every digest twice.
# - sa-update, each night, in root's crontab, on every host that has
#   SpamAssassin's rules: one that scans, where maiad is restarted when it
#   fetched new rules (maiad reads them when it starts), and the one with
#   the maintenance jobs, whose load-sa-rules.pl reads them.
#
# They go between two marker lines at the crontab's end, with the lines
# that are there kept. A crontab that runs Maia's scripts already (root's:
# sa-update) is left as it is.

# wants_scripts: whether this host gets Maia's account, its scripts and what
# they need (Perl's modules, SpamAssassin): one with the scanner, or with
# the maintenance jobs
wants_scripts() {
  has_part scan || has_part cron
}
# scripts_lock_folder DIR ACCOUNT: on a host that has Maia's scripts and no
# maiad, the scripts' lock files go in DIR, a folder of ACCOUNT's own, set
# as $pid_dir in the maia.conf the installer is about to install. Their
# usual place, /var/run/maia, is made by maiad's start, each time: with no
# maiad nothing makes it, /var/run is emptied at boot, and every job would
# stop with "Can't write lock file". (A lock left by a job that died is
# found stale and removed by the next.)
scripts_lock_folder() {
  has_part scan && return 0
  mkdir -p "$1" && chown "$2" "$1" && chmod 755 "$1" || return 1
  perl -e '
    my ($dir) = @ARGV;
    local $/;
    open(my $in, "<", "maia.conf") or die "maia.conf: $!\n";
    my $text = <$in>;
    close $in;
    my $line = "\$pid_dir = \x27$dir/\x27;";
    $text =~ s/^\$pid_dir\s*=.*$/$line/m
      or $text =~ s/^(1;\s*)\z/$line\n$1/m
      or $text .= "$line\n";
    open(my $out, ">", "maia.conf") or die "maia.conf: $!\n";
    print $out $text;
    close $out or die "maia.conf: $!\n";' "$1"
}

# cron_install: for the installers: the jobs this host's parts call for
cron_install() {
  cron_values
  cron_state=elsewhere
  if has_part cron; then
    cron_jobs_setup
    # (a host that takes over an earlier Maia: the mail that people get from
    # the jobs is as it was there, and waits until the old hosts are stopped)
    if [ -n "$(tmpl IMPORT)" ]; then
      . ./frontend/import.sh
      import_cron
    fi
  else
    ok "no maintenance jobs are set up here: one host only runs them, and it is not this one"
  fi
  if has_part scan; then
    cron_rules_setup restart
  elif has_part cron; then
    cron_rules_setup
  fi
  return 0
}

# cron_values: Maia's account, its scripts and the PATH its jobs need on this
# system, and what restarts a maiad that runs: cron_account, cron_scripts,
# cron_path, cron_restart; and cron_sa, SpamAssassin's settings folder
cron_values() {
  cron_path=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
  cron_sa=/etc/mail/spamassassin
  case "$(uname -s)" in
  FreeBSD)
    cron_account=vscan; cron_scripts=/usr/local/share/maia-mailguard/scripts
    cron_sa=/usr/local/etc/mail/spamassassin
    cron_restart="/usr/sbin/service maiad status > /dev/null 2>&1 && /usr/sbin/service maiad restart > /dev/null"
    ;;
  OpenBSD)
    cron_account=_maia; cron_scripts=/var/lib/maia/scripts
    cron_restart="/usr/sbin/rcctl check maiad > /dev/null 2>&1 && /usr/sbin/rcctl restart maiad > /dev/null"
    ;;
  NetBSD)
    cron_account=_maia; cron_scripts=/var/lib/maia/scripts
    cron_path=/usr/pkg/sbin:/usr/pkg/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
    cron_sa=/usr/pkg/etc/spamassassin
    cron_restart="/etc/rc.d/maiad status > /dev/null 2>&1 && /etc/rc.d/maiad restart > /dev/null"
    ;;
  *)
    cron_account=maia; cron_scripts=/var/lib/maia/scripts
    # (Arch keeps the programs of its Perl packages there)
    [ -d /usr/bin/vendor_perl ] && cron_path=$cron_path:/usr/bin/site_perl:/usr/bin/vendor_perl
    cron_restart="$(command -v systemctl 2>/dev/null || echo /usr/bin/systemctl) try-restart maiad"
    ;;
  esac
}
# cron_program: cron is here, installed where a Linux system comes without
# it (a container image, Arch), and set to run
cron_program() {
  if ! command -v crontab >/dev/null 2>&1 && [ "$(uname -s)" = Linux ]; then
    if command -v apt-get >/dev/null 2>&1; then
      DEBIAN_FRONTEND=noninteractive apt-get install -y -q cron >/tmp/maia-cron-install.log 2>&1
    elif command -v dnf >/dev/null 2>&1; then
      dnf install -y -q cronie >/tmp/maia-cron-install.log 2>&1
    elif command -v yum >/dev/null 2>&1; then
      yum install -y -q cronie >/tmp/maia-cron-install.log 2>&1
    elif command -v pacman >/dev/null 2>&1; then
      pacman -S --noconfirm --needed cronie >/tmp/maia-cron-install.log 2>&1
    fi
  fi
  command -v crontab >/dev/null 2>&1 || return 1
  if [ "$(uname -s)" = Linux ] && command -v systemctl >/dev/null 2>&1; then
    for _s in cron crond cronie; do
      if systemctl cat "$_s.service" >/dev/null 2>&1; then
        systemctl enable --now "$_s.service" >/dev/null 2>&1 \
          || warn "cron ($_s.service) could not be set to run: systemctl enable --now $_s"
        break
      fi
    done
  fi
  return 0
}
# cron_lines ACCOUNT: the lines of ACCOUNT's crontab, without the header
# some systems' crontab -l shows; nothing where it has none
cron_lines() {
  crontab -u "$1" -l 2>/dev/null \
    | sed -e '/^# DO NOT EDIT THIS FILE/d' -e '/^# (.* installed on /d' -e '/^# (Cron version/d'
  return 0
}
# cron_block_sql: the job for a host that keeps SpamAssassin's Bayes data and
# TxRep in Maia's database (frontend/sa-sql.sh): Bayes data that is too old
# goes, and the senders not seen for 120 days. SpamAssassin does the first
# itself only where its settings leave it to (theirs do not), and never the
# second.
cron_block_sql() {
  if [ -f "$cron_sa/10_maia_bayes.cf" ] || [ -f "$cron_sa/10_maia_txrep.cf" ]; then
    echo "# SpamAssassin's Bayes data and TxRep, in Maia's database: what is old goes"
    echo "13 4 * * *	$cron_scripts/maiadbtool.pl --expire-bayes --expire-txrep 120 > /dev/null"
  fi
}
# cron_block: the lines for the crontab of Maia's account
cron_block() {
  cat <<CRON | sed '/^$/d'
# begin_maia_cron
# Maia Mailguard's jobs, set up by its installer (docs/cronjob.txt). The
# PATH is for them: lines of your own go above this block.
PATH=$cron_path
3 * * * *	$cron_scripts/process-quarantine.pl > /dev/null
2 * * * *	$cron_scripts/stats-snapshot.pl > /dev/null
7 23 * * *	$cron_scripts/expire-quarantine-cache.pl > /dev/null
33 3 * * *	$cron_scripts/load-sa-rules.pl > /dev/null
$(cron_block_sql)
5 11,17 * * *	$cron_scripts/send-quarantine-digests.pl > /dev/null
# the weekly reminder of what waits in a user's quarantine: without the #
# in front, it is sent
#9 21 * * 1	$cron_scripts/send-quarantine-reminders.pl > /dev/null
# end_maia_cron
CRON
}
# cron_jobs_setup [ACCOUNT SCRIPTS]: the maintenance jobs, in the crontab of
# this system's account for Maia, for its scripts folder, or of those given
# (the upgrade's, from the host's own configuration). cron_state says what
# it did, for cron_summary: added, kept (they were there), or none (it
# could not)
cron_jobs_setup() {
  [ -n "${cron_account:-}" ] || cron_values
  [ -n "${1:-}" ] && cron_account=$1
  [ -n "${2:-}" ] && cron_scripts=$2
  cron_state=none
  if ! cron_program; then
    warn "cron is not installed here: Maia's maintenance jobs are not set up. docs/cronjob.txt"
    warn "has them, for the crontab of the account $cron_account"
    return 1
  fi
  _ct=/tmp/maia-crontab.$$
  cron_lines "$cron_account" >"$_ct.old"
  if grep -q -e "^[^#]*$cron_scripts/" -e '^# begin_maia_cron' "$_ct.old"; then
    ok "cron runs Maia's scripts already, from the crontab of $cron_account: left as it is"
    cron_state=kept
  else
    { cat "$_ct.old"; cron_block; } >"$_ct"
    if crontab -u "$cron_account" "$_ct"; then
      ok "cron runs Maia's maintenance jobs, from the crontab of $cron_account (crontab -u $cron_account -l)"
      cron_state=added
    else
      warn "the crontab of $cron_account could not be written: Maia's maintenance jobs are"
      warn "not set up. docs/cronjob.txt has them"
    fi
  fi
  rm -f "$_ct" "$_ct.old"
  [ "$cron_state" != none ]
}
# cron_rules_setup [restart]: sa-update each night, in root's crontab; with
# restart, on a host that scans, a maiad that runs is restarted when it
# fetched new rules. cron_rules says what it did: added, kept, or none
cron_rules_setup() {
  [ -n "${cron_account:-}" ] || cron_values
  cron_rules=none
  if ! cron_program; then
    warn "cron is not installed here: no cron job updates SpamAssassin's rules (sa-update)"
    return 1
  fi
  _ct=/tmp/maia-crontab.$$
  _sau=$(PATH=$cron_path:$PATH command -v sa-update 2>/dev/null)
  # (Fedora's sbin folders are links to bin: it is named where it is)
  case "$_sau" in
  */sbin/sa-update) if [ -x "${_sau%/sbin/sa-update}/bin/sa-update" ]; then _sau=${_sau%/sbin/sa-update}/bin/sa-update; fi ;;
  esac
  cron_lines root >"$_ct.old"
  if [ -z "$_sau" ]; then
    warn "sa-update was not found: no cron job updates SpamAssassin's rules"
  elif grep -q '^[^#]*sa-update' "$_ct.old"; then
    ok "cron runs sa-update already, from root's crontab: left as it is"
    cron_rules=kept
  else
    {
      cat "$_ct.old"
      echo "# begin_maia_cron"
      echo "# SpamAssassin's rules, updated each night: set up by Maia Mailguard's"
      echo "# installer (docs/cronjob.txt)"
      if [ "${1:-}" = restart ]; then
        echo "# (sa-update's status is 0 when it fetched new rules: maiad, which"
        echo "# reads them when it starts, is restarted then, if it runs)"
        echo "3 3 * * *	$_sau > /dev/null && $cron_restart"
      else
        echo "3 3 * * *	$_sau > /dev/null"
      fi
      echo "# end_maia_cron"
    } >"$_ct"
    if crontab -u root "$_ct"; then
      ok "cron runs sa-update each night, from root's crontab"
      cron_rules=added
    else
      warn "root's crontab could not be written: no cron job updates SpamAssassin's rules"
    fi
  fi
  rm -f "$_ct" "$_ct.old"
  [ "$cron_rules" != none ]
}
# cron_summary: for the installers' closing text, what cron_install did
cron_summary() {
  case "${cron_state:-none}" in
  added)
    if cron_lines "$cron_account" | grep '^#held: ' >/dev/null; then
      echo "The maintenance jobs keep the quarantine, the rules and the statistics up to"
      echo "date. This host runs them: the installer put them in the crontab of"
      echo "$cron_account (crontab -u $cron_account -l). What they mail to users waits there until this"
      echo "host takes the old ones' place. No other host of this Maia Mailguard may run"
      echo "them as well. See docs/cronjob.txt."
    elif cron_lines "$cron_account" | grep '^#.*send-quarantine-digests\.pl' >/dev/null; then
      # (an earlier Maia that this host took over sent none)
      echo "The maintenance jobs keep the quarantine, the rules and the statistics up to"
      echo "date. This host runs them: the installer put them in the crontab of"
      echo "$cron_account (crontab -u $cron_account -l). The digest of a user's quarantine is there"
      echo "too, commented out, as the old hosts sent none. No other host of this Maia"
      echo "Mailguard may run them as well. See docs/cronjob.txt."
    else
      echo "The maintenance jobs keep the quarantine, the rules and the statistics up to"
      echo "date, and send users the digest of their quarantine. This host runs them: the"
      echo "installer put them in the crontab of $cron_account (crontab -u $cron_account -l)."
      echo "The weekly reminder mail is there too, commented out. No other host of this"
      echo "Maia Mailguard may run them as well. See docs/cronjob.txt."
    fi
    ;;
  kept)
    echo "The maintenance jobs keep the quarantine, the rules and the statistics up to"
    echo "date. This host runs them: the crontab of $cron_account ran Maia's scripts"
    echo "already, and is as it was (crontab -u $cron_account -l). See docs/cronjob.txt."
    ;;
  elsewhere)
    echo "The maintenance jobs, which keep the quarantine, the rules and the statistics"
    echo "up to date, run on one host of a Maia Mailguard only, and not on this one:"
    echo "none were set up here. To move them here later, see docs/cronjob.txt."
    ;;
  *)
    echo "The maintenance jobs keep the quarantine, the rules and the statistics up to"
    echo "date: they could not be set up here. docs/cronjob.txt has them."
    ;;
  esac
  case "${cron_rules:-}" in
  added) echo "sa-update runs each night, from root's crontab, for SpamAssassin's rules." ;;
  kept) echo "sa-update ran from root's crontab already, which is as it was." ;;
  esac
  case "${cron_rules:-}" in
  added|kept)
    # (channels that others publish: frontend/sa-channels.sh)
    if ls "$cron_sa"/maia-channels/*.conf >/dev/null 2>&1; then
      echo "It brings the rules of the channels that were added too (docs/sa-channels.txt)."
    else
      echo "The KAM rules can be added to them: ./install --sa-add-channel=kam (see"
      echo "docs/sa-channels.txt)."
    fi
    ;;
  esac
  echo
  echo "./install --check looks over all of this install, now or at any time, and"
  echo "changes nothing (docs/check.txt)."
  if has_part mx; then
    echo "It can send three test messages through this host too, and say what becomes"
    echo "of them:"
    echo "  ./install --check --mail=you@$(mail_domain)"
  fi
}

# maia_routing_summary: where filtered mail goes, for the end of the install
maia_routing_summary() {
  # (as the database has it, which can be another than was answered here)
  _tr=
  case "$(delivery)" in local) _tr=local: ;; server) _tr=$(next_hop_transport) ;; esac
  if [ -n "$_tr" ] && _have=$(maia_domain_has "$(maia_conf_dir)/maia.conf" "$(mail_domain)") && ! route_same "${_have#=}" "$_tr"; then
    _have=${_have#=}
    warn "Mail for $(mail_domain) goes where Maia's database had it go already: its"
    warn "transport there is ${_have:-not set}, not $_tr, as was answered here."
    echo
    _tr=other
  fi
  case "$(delivery):$_tr" in
  server:other) ;;
  local:other) mailboxes_summary ;;
  server:*)
    echo "Mail for $(mail_domain) comes through this host, and is sent on to $(tmpl NEXTHOP)"
    echo "(its transport in Maia's database: $(next_hop_transport))."
    ;;
  local:*)
    echo "Mail for $(mail_domain) comes through this host, and is delivered to mailboxes here:"
    echo "each system account's ~/Maildir. Mail programs read it over IMAP (ports 143"
    echo "and 993) or POP3 (110 and 995), and send it through port 587 or 465, logged in"
    echo "with the account's name and password. Port 25 takes mail from other servers."
    echo
    mailboxes_summary
    ;;
  *) return 0 ;;
  esac
  if maia_lets_through "$(maia_conf_dir)/maia.conf" "$(mail_domain)"; then
    warn "Nothing is filtered in mail for $(mail_domain): spam and viruses go through,"
    warn "until an administrator sets a protection level in the web interface."
    echo
  else
    _fl=$(maia_filter "$(maia_conf_dir)/maia.conf" "$(mail_domain)") || _fl=
    _fw=$(filter_words "$_fl")
    if [ -n "$_fw" ]; then
      echo "Stopped in mail for $(mail_domain), and kept in the quarantine:"
      echo "$_fw."
      echo "Everyone can change that for their own mail in the web interface. A domain that"
      echo "is added there later begins with nothing filtered: set its level as well."
      echo
    fi
  fi
  echo "Postfix reads the domains it takes mail for, and where each one's mail goes,"
  echo "from Maia's database. Another domain is added, or a domain's transport changed,"
  echo "on its page in the web interface (Administration, Domains), with nothing to"
  echo "change in Postfix. A transport of local: delivers to this host's mailboxes;"
  echo "smtp:[mail.example.com]:25 sends the mail on to that server."
  echo
}

# acct_or ACCOUNT OTHER: ACCOUNT where this host has it, OTHER where it has
# not. The web interface's compiled templates and its cache are shared with
# Maia's own account (maia, vscan, _maia) on a host that has the scanner or
# the scripts, and are the web server's alone on one that has neither.
acct_or() {
  if id "$1" >/dev/null 2>&1; then echo "$1"; else echo "$2"; fi
}

# next_steps_subset CONFIGTEST: what to do next on a host that has the mail
# server and its scanner without the web interface, or the web interface
# alone; the installers' own closing text is for a host with both.
# CONFIGTEST: how configtest.pl is run on this system.
next_steps_subset() {
  _web=$(tmpl WEBSRV)
  if has_part scan; then
    maia_routing_summary
    echo "This host has the mail server and its scanner. The web interface is another"
    echo "host's, at http://$_web/maia/: this installer, run there, sets it up."
    echo
    echo "A good check now:"
    echo "  $1"
  else
    echo "This host has the web interface alone. The mail servers and their scanners"
    echo "are other hosts, which use the same database."
    echo
    echo "Check its configuration at"
    echo "  ${web_scheme:-http}://$_web/maia/admin/configtest.php"
    echo
    echo "Postfix here only sends the web interface's mail, and listens on this host"
    echo "alone."
    echo
    echo "In a database that has no Maia user yet, make the first one at"
    echo "  ${web_scheme:-http}://$_web/maia/internal-init.php"
    echo "then log in, with what it mails you, at"
    echo "  ${web_scheme:-http}://$_web/maia/login.php?super=register"
    if command -v https_summary >/dev/null 2>&1; then echo; https_summary; fi
  fi
  echo
  cron_summary
  echo
}

# maia_conf_dir: the folder of Maia's configuration on this system
maia_conf_dir() {
  if [ "$(uname -s)" = FreeBSD ]; then
    echo /usr/local/etc/maia-mailguard
  else
    echo /etc/maia
  fi
}

# tls_cert, tls_key: the certificate and key that Postfix and Dovecot use
# for mailboxes on this host (DELIVERY=local): TLS_CERT and TLS_KEY in
# installer.tmpl, or else tls/mail.crt and tls/mail.key in Maia's
# configuration folder, which tls_setup makes
tls_cert() {
  # Postfix's own certificate, where it is kept (mailboxes_setup)
  [ -n "${maia_tls_cert:-}" ] && { echo "$maia_tls_cert"; return 0; }
  _tc=$(tmpl TLS_CERT)
  [ -n "$_tc" ] || _tc=$(maia_conf_dir)/tls/mail.crt
  echo "$_tc"
}
tls_key() {
  [ -n "${maia_tls_key:-}" ] && { echo "$maia_tls_key"; return 0; }
  _tk=$(tmpl TLS_KEY)
  [ -n "$_tk" ] || _tk=$(maia_conf_dir)/tls/mail.key
  echo "$_tk"
}

# tls_self_signed: whether the certificate is one that signs itself
tls_self_signed() {
  [ "$(openssl x509 -noout -subject -in "$(tls_cert)" 2>/dev/null | sed 's/^subject= *//')" = \
    "$(openssl x509 -noout -issuer -in "$(tls_cert)" 2>/dev/null | sed 's/^issuer= *//')" ]
}

# tls_wrong CERT KEY: what is wrong with a certificate and key that are there,
# or nothing: servers that are given the wrong key do not start. (Where the
# key's public half is written another way than the certificate has it, a
# signature tells.)
tls_wrong() {
  command -v openssl >/dev/null 2>&1 || return 0
  _tw=$(mktemp -d /tmp/maia-tls.XXXXXX) || return 0
  openssl x509 -noout -pubkey -in "$1" >"$_tw/cert" 2>/dev/null </dev/null
  openssl pkey -pubout -passin pass: -in "$2" >"$_tw/key" 2>/dev/null </dev/null
  if [ ! -s "$_tw/cert" ]; then echo "$1 is not a certificate that can be read (openssl x509)"
  elif [ ! -s "$_tw/key" ]; then echo "$2 is not a key that can be read without a passphrase (openssl pkey)"
  elif ! cmp -s "$_tw/cert" "$_tw/key"; then
    openssl dgst -sha256 -passin pass: -sign "$2" -out "$_tw/signature" "$1" >/dev/null 2>&1 </dev/null
    openssl dgst -sha256 -verify "$_tw/cert" -signature "$_tw/signature" "$1" >/dev/null 2>&1 </dev/null \
      || echo "the key $2 is not the one of the certificate $1"
  fi
  rm -rf "${_tw:?}"
}

# tls_setup: the certificate and key are there, and go together. Those that
# installer.tmpl names (TLS_CERT, TLS_KEY) are used as they are. Otherwise a
# certificate for this host's full name, signed by itself, is made, unless
# there is one already: one that is there is never replaced. The key is
# root's, mode 600.
tls_setup() {
  _crt=$(tls_cert)
  _key=$(tls_key)
  if [ -n "${maia_tls_cert:-}" ]; then
    if [ -r "$_crt" ] && [ -r "$_key" ]; then
      _wr=$(tls_wrong "$_crt" "$_key")
      [ -z "$_wr" ] || { fail "Postfix's own certificate and key: $_wr"; return 1; }
      ok "the certificate is Postfix's own, $_crt, its key $_key: kept"
      return 0
    fi
    fail "Postfix's own certificate and key are not there: $_crt, $_key"
    return 1
  fi
  if [ -n "$(tmpl TLS_CERT)" ]; then
    if [ -r "$_crt" ] && [ -r "$_key" ]; then
      _wr=$(tls_wrong "$_crt" "$_key")
      [ -z "$_wr" ] || { fail "TLS_CERT and TLS_KEY in installer.tmpl: $_wr"; return 1; }
      ok "the certificate is $_crt, its key $_key (installer.tmpl)"
      return 0
    fi
    fail "installer.tmpl names a certificate and key that are not there: $_crt, $_key"
    return 1
  fi
  if [ -s "$_crt" ] && [ -s "$_key" ]; then
    _wr=$(tls_wrong "$_crt" "$_key")
    if [ -n "$_wr" ]; then
      fail "$_wr"
      echo "Put both right; or move both away, and a new certificate is made, signed by itself."
      return 1
    fi
    ok "the certificate $_crt is there already: kept"
    return 0
  fi
  _fqdn=$(tmpl FQDN)
  install -d -m 755 "$(dirname "$_crt")" || return 1
  rm -f "$_crt" "$_key"
  # openssl's own configuration file is not on every system (NetBSD has
  # none), and LibreSSL's openssl has no -addext: this one has all it needs
  _cnf=$(mktemp) || return 1
  # (the web interface's name too, where this host has it, by another name)
  _names="DNS:$_fqdn"
  _wn=$(tmpl WEBSRV)
  if has_part web && [ "$_wn" != "$_fqdn" ]; then
    case "$_wn" in
    '' | *[!A-Za-z0-9.-]*) ;;
    *[!0-9.]*) _names="$_names, DNS:$_wn" ;;
    *) _names="$_names, IP:$_wn" ;;
    esac
  fi
  cat >"$_cnf" <<CNF
[req]
prompt = no
distinguished_name = dn
x509_extensions = ext
[dn]
CN = $_fqdn
[ext]
subjectAltName = $_names
CNF
  (
    umask 077
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$_cnf" \
      -keyout "$_key" -out "$_crt" >"$_cnf.log" 2>&1
  ) || { fail "the certificate could not be made: $(tail -n 3 "$_cnf.log")"; rm -f "$_cnf" "$_cnf.log"; return 1; }
  rm -f "$_cnf" "$_cnf.log"
  chmod 600 "$_key"
  chmod 644 "$_crt"
  ok "a certificate for $_fqdn, signed by itself, is in $_crt"
}

# dovecot_conf_dir: the folder of Dovecot's configuration on this system
dovecot_conf_dir() {
  case "$(uname -s)" in
  FreeBSD) echo /usr/local/etc/dovecot ;;
  NetBSD) echo /usr/pkg/etc/dovecot ;;
  *) echo /etc/dovecot ;;
  esac
}

# ipv6_here: whether this host has IPv6 (some containers and jails do not,
# and a server that listens on :: then does not start)
ipv6_here() {
  if [ -e /proc/net/if_inet6 ]; then
    [ -s /proc/net/if_inet6 ]
  elif [ "$(uname -s)" = Linux ]; then
    return 1
  else
    ifconfig -a 2>/dev/null | grep -q 'inet6 '
  fi
}

# dovecot_install: Dovecot, for IMAP and POP3, from the system's packages
dovecot_install() {
  case "$(uname -s)" in
  FreeBSD) pkg install -y dovecot ;;
  OpenBSD) pkg_add -I dovecot-- ;;
  NetBSD) pkgin_all dovecot ;;
  *)
    if command -v apt-get >/dev/null 2>&1; then
      apt-get install -y dovecot-imapd dovecot-pop3d
    elif command -v dnf >/dev/null 2>&1; then
      dnf install -y dovecot
    elif command -v yum >/dev/null 2>&1; then
      yum install -y dovecot
    elif command -v pacman >/dev/null 2>&1; then
      pacman -S --noconfirm --needed dovecot
    fi
    ;;
  esac
  command -v dovecot >/dev/null 2>&1 || { fail "Dovecot could not be installed"; return 1; }
}

# dovecot_setup POSTCONF: Dovecot's configuration, written whole: IMAP and
# POP3 for this host's system accounts, their mail in ~/Maildir, logins
# checked as the system checks them (PAM; BSD authentication on OpenBSD),
# TLS with tls_cert and tls_key, and a login service for Postfix's
# submission port, in Postfix's queue folder (private/auth). Dovecot 2.3
# and 2.4 write their settings differently: the one installed is asked. The
# package's own dovecot.conf is kept beside it, as
# dovecot.conf-save-<number>; its conf.d is no longer read.
dovecot_setup() {
  _pc=$1
  _dir=$(dovecot_conf_dir)
  _ver=$(dovecot --version 2>/dev/null | sed 's/^\([0-9]*\.[0-9]*\).*/\1/')
  _owner=$($_pc -h mail_owner)
  _grp=$(id -gn "$_owner" 2>/dev/null)
  _sock="$($_pc -h queue_directory)/private/auth"
  _os=$(uname -s)
  install -d -m 755 "$_dir" || return 1
  if [ -f "$_dir/dovecot.conf" ] && ! grep -q "^# Written by Maia's installer" "$_dir/dovecot.conf"; then
    cp -p "$_dir/dovecot.conf" "$_dir/dovecot.conf-save-$$"
  fi
  {
    echo "# Written by Maia's installer (dovecot_setup, installer-lib.sh): IMAP"
    echo "# and POP3 for this host's system accounts, their mail in ~/Maildir,"
    echo "# where Postfix delivers it, and the login service for Postfix's"
    echo "# submission ports (587, 465). The certificate and key are those of"
    echo "# Postfix: put the host's own at those paths, or change the paths."
    case "$_ver" in
    2.3|2.2) ;;
    *)
      # Dovecot 2.4 takes these two first, before any other setting
      echo "dovecot_config_version = 2.4.0"
      echo "dovecot_storage_version = 2.4.0"
      ;;
    esac
    if ipv6_here; then
      echo "listen = *, ::"
    else
      echo "listen = *"
    fi
    case "$_ver" in
    2.3|2.2)
      echo "protocols = imap pop3"
      echo "mail_location = maildir:~/Maildir"
      case "$_os" in
      OpenBSD)
        echo "mmap_disable = yes"
        echo "passdb {"
        echo "  driver = bsdauth"
        echo "}"
        ;;
      Linux)
        echo "passdb {"
        echo "  driver = pam"
        echo "}"
        ;;
      *)
        # FreeBSD and NetBSD have no PAM service named dovecot: imap's,
        # for every login (IMAP, POP3, and Postfix's)
        echo "passdb {"
        echo "  driver = pam"
        echo "  args = imap"
        echo "}"
        ;;
      esac
      echo "userdb {"
      echo "  driver = passwd"
      echo "}"
      echo "ssl = yes"
      echo "ssl_cert = <$(tls_cert)"
      echo "ssl_key = <$(tls_key)"
      echo "disable_plaintext_auth = yes"
      ;;
    *)
      echo "protocols = imap pop3"
      echo "mail_driver = maildir"
      echo "mail_path = ~/Maildir"
      echo "passdb pam {"
      echo "}"
      echo "userdb passwd {"
      echo "}"
      echo "ssl = yes"
      echo "ssl_server_cert_file = $(tls_cert)"
      echo "ssl_server_key_file = $(tls_key)"
      echo "auth_allow_cleartext = no"
      ;;
    esac
    echo "auth_mechanisms = plain login"
    # logins as the account's name, or its address at the mail domain, in
    # any case: Dovecot drops the domain only when it is the mail domain
    _md=$(mail_domain | tr 'A-Z' 'a-z')
    _re=$(printf '%s' "$_md" | sed 's/[.]/[.]/g')
    echo "# Logins: an account's name, or its address at $_md, in any case"
    echo "# (NAME or NAME@$_md). An address at any other domain is refused."
    case "$_ver" in
    2.3|2.2)
      echo "# For more domains: %{if;%Ld;~;^($_re|other[.]example)\$;%Ln;%Lu}"
      echo "auth_username_format = %{if;%Ld;eq;$_md;%Ln;%Lu}"
      ;;
    *)
      echo "# For more domains: ^(.*)@($_re|other[.]example)\$ in the expression"
      echo "auth_username_format = %{user | lower | regexp(\"^(.*)@$_re\$\", \"\\\\1\")}"
      ;;
    esac
    echo "service auth {"
    echo "  unix_listener $_sock {"
    echo "    mode = 0660"
    echo "    user = $_owner"
    echo "    group = $_grp"
    echo "  }"
    echo "}"
  } >"$_dir/dovecot.conf.maia-new" || return 1
  mv -f "$_dir/dovecot.conf.maia-new" "$_dir/dovecot.conf"
  if ! _err=$(doveconf -n 2>&1 >/dev/null) || [ -n "$_err" ]; then
    fail "Dovecot's configuration, $_dir/dovecot.conf, is not right: $_err"
    return 1
  fi
  ok "Dovecot $_ver: IMAP and POP3 for this host's accounts, their mail in ~/Maildir"
}

# dovecot_start: Dovecot set to start at boot, and started (or restarted).
# What starting it says goes through a file: started by an rc script,
# Dovecot keeps the output it was started with open (NetBSD's), and a pipe
# that the installer's output goes into (./install | tee) would never end.
dovecot_start() {
  _log=$(mktemp) || return 1
  case "$(uname -s)" in
  FreeBSD)
    sysrc dovecot_enable=YES >/dev/null
    if service dovecot status >/dev/null 2>&1; then
      service dovecot restart </dev/null >"$_log" 2>&1
    else
      service dovecot start </dev/null >"$_log" 2>&1
    fi
    ;;
  OpenBSD)
    rcctl enable dovecot
    rcctl restart dovecot </dev/null >"$_log" 2>&1 || rcctl start dovecot </dev/null >"$_log" 2>&1
    ;;
  NetBSD)
    if [ ! -f /etc/rc.d/dovecot ]; then
      install -o root -g wheel -m 555 /usr/pkg/share/examples/rc.d/dovecot /etc/rc.d/dovecot || { rm -f "$_log"; return 1; }
    fi
    grep -v '^dovecot=' /etc/rc.conf >/etc/rc.conf.maia-new
    echo "dovecot=YES" >>/etc/rc.conf.maia-new
    cat /etc/rc.conf.maia-new >/etc/rc.conf
    rm -f /etc/rc.conf.maia-new
    if /etc/rc.d/dovecot status >/dev/null 2>&1; then
      /etc/rc.d/dovecot restart </dev/null >"$_log" 2>&1
    else
      /etc/rc.d/dovecot start </dev/null >"$_log" 2>&1
    fi
    ;;
  *)
    systemctl enable dovecot >/dev/null 2>&1
    systemctl restart dovecot </dev/null >"$_log" 2>&1
    ;;
  esac
  _st=$?
  cat "$_log"
  rm -f "$_log"
  return $_st
}

# pf_mailboxes POSTCONF MASTERCF: Postfix delivers the local domains' mail
# to ~/Maildir, offers TLS with tls_cert and tls_key on port 25, and takes
# mail from mail programs on port 587 (submission) and port 465 (TLS from the
# start, which many of them try first): TLS, then a login (checked by Dovecot),
# with no mail taken without one. Both services are added to master.cf once,
# between "begin maia submission" and "end maia submission".
# ------------------------------------------- a mail setup this host has already
#
# Mailboxes on this host (DELIVERY=local) set up Postfix's delivery, its TLS
# certificate and ports 587 and 465, and Dovecot. A host may have its own setup of
# these already: the installer asks before it changes them, and keeps them
# unless it is told otherwise (MAIL_SETUP in installer.tmpl: keep, the
# default, or replace, which moves them aside and sets up Maia's).
# What Maia's installer wrote itself, and what a package comes with, are not
# the host's own.

# pf_postconf_path: the postconf of the Postfix that the installer sets up,
# or nothing where it is not installed (yet)
pf_postconf_path() {
  case "$(uname -s)" in
  FreeBSD|OpenBSD) _pp=/usr/local/sbin/postconf ;;
  NetBSD) _pp=/usr/pkg/sbin/postconf ;;
  *) _pp=$(command -v postconf 2>/dev/null) ;;
  esac
  [ -n "$_pp" ] && [ -x "$_pp" ] && echo "$_pp"
  return 0
}
# dovecot_own_conf: Dovecot's configuration file, where the host has one that
# Maia's installer did not write. Not the package's own as --rescue left it
# when it installed Dovecot again (upgrade/rescue.sh, which keeps the file's
# checksum beside it): that is no setup of the host's, unless it was changed
# since.
dovecot_own_conf() {
  _oc="$(dovecot_conf_dir)/dovecot.conf"
  if [ -f "$_oc" ] && ! grep -q "^# Written by Maia's installer" "$_oc"; then
    if [ -f "$_oc.maia-rescue" ] && [ "$(cksum <"$_oc")" = "$(cat "$_oc.maia-rescue")" ]; then
      return 0
    fi
    echo "$_oc"
  fi
  return 0
}
# pf_own_cert POSTCONF: Postfix's own TLS certificate and key, as two lines,
# where they are neither Maia's (tls_cert) nor a package's own (Debian's
# snakeoil, the RHEL family's postfix.pem); or "chain FILES" for
# smtpd_tls_chain_files
pf_own_cert() {
  _ch=$($1 -n -h smtpd_tls_chain_files 2>/dev/null)
  if [ -n "$_ch" ]; then
    echo "chain $_ch"
    return 0
  fi
  _cf=$($1 -n -h smtpd_tls_cert_file 2>/dev/null)
  case "$_cf" in
  ""|"$(maia_conf_dir)/tls/mail.crt"|"$(tmpl TLS_CERT)"|/etc/ssl/certs/ssl-cert-snakeoil.pem|/etc/pki/tls/certs/postfix.pem) ;;
  *)
    echo "$_cf"
    $1 -n -h smtpd_tls_key_file 2>/dev/null
    ;;
  esac
  return 0
}
# pf_own_delivery POSTCONF: Postfix's own settings for delivery to the
# system accounts, one "name = value" a line
pf_own_delivery() {
  for _s in mailbox_command mailbox_transport home_mailbox; do
    _v=$($1 -n -h "$_s" 2>/dev/null)
    [ -n "$_v" ] || continue
    [ "$_s" = home_mailbox ] && [ "$_v" = Maildir/ ] && continue
    echo "$_s = $_v"
  done
  return 0
}
# pf_own_submission MASTERCF [587]: whether master.cf has a submission service
# (port 587 or 465; or port 587) of its own, outside Maia's
pf_own_submission() {
  [ -f "$1" ] || return 1
  awk '/^# begin maia submission/ { m = 1 }
       /^# end maia submission/ { m = 0; next }
       !m && $1 !~ /^#/ && $2 == "inet" && $1 ~ /(^|:)(submission|587)$/ { f = 1 }
       !m && $1 !~ /^#/ && $2 == "inet" && $1 ~ /(^|:)(submissions|smtps|urd|465)$/ && only != 587 { f = 1 }
       END { exit !f }' only="${2:-}" "$1"
}
# pf_comment_submission MASTERCF: the host's own submission service in
# master.cf commented out, with its -o lines
pf_comment_submission() {
  awk '/^# begin maia submission/ { m = 1 }
       /^# end maia submission/ { m = 0; print; next }
       !m && $1 !~ /^#/ && $2 == "inet" && $1 ~ /(^|:)(submission|587|submissions|smtps|urd|465)$/ { c = 1; print "#" $0; next }
       c && /^[ \t]/ { print "#" $0; next }
       { c = 0; print }' "$1" >"$1.maia-new" && cat "$1.maia-new" >"$1" && rm -f "$1.maia-new"
}
# mail_setup_found POSTCONF: the host's own mail setup, one item a line,
# nothing when it has none (POSTCONF empty: no Postfix yet). The installer's
# questions ask whether it is kept, with mailboxes on this host
# (frontend/questions.sh; MAIL_SETUP)
mail_setup_found() {
  _dc=$(dovecot_own_conf)
  [ -n "$_dc" ] && echo "Dovecot's configuration, $_dc"
  [ -n "$1" ] || return 0
  _cert=$(pf_own_cert "$1" | head -n 1)
  case "$_cert" in
  "") ;;
  chain\ *) echo "Postfix's TLS certificate: smtpd_tls_chain_files = ${_cert#chain }" ;;
  *) echo "Postfix's TLS certificate, $_cert (smtpd_tls_cert_file)" ;;
  esac
  pf_own_delivery "$1" | sed "s/^/Postfix's delivery to the accounts: /"
  _mcf="$($1 -h config_directory 2>/dev/null)/master.cf"
  pf_own_submission "$_mcf" && echo "a submission service (port 587 or 465) in $_mcf"
  return 0
}
# mail_setup_replace: whether the host's own mail setup is moved aside for
# Maia's (MAIL_SETUP=replace), rather than kept
mail_setup_replace() {
  [ "$(tmpl MAIL_SETUP)" = replace ]
}
pf_mailboxes() {
  _pc=$1
  _mcf=$2
  # (pf_keep_delivery, pf_keep_tls, pf_keep_submission: the host's own,
  # which mailboxes_setup keeps)
  if [ "${pf_keep_delivery:-0}" != 1 ]; then
    $_pc -e "home_mailbox = Maildir/"
    $_pc -e "mailbox_command ="
    [ -n "$($_pc -n -h mailbox_transport)" ] && $_pc -X mailbox_transport
  fi
  if [ "${pf_keep_tls:-0}" != 1 ]; then
    [ -n "$($_pc -n -h smtpd_tls_chain_files)" ] && $_pc -X smtpd_tls_chain_files
    $_pc -e "smtpd_tls_cert_file = $(tls_cert)"
    $_pc -e "smtpd_tls_key_file = $(tls_key)"
    $_pc -e "smtpd_tls_security_level = may"
  fi
  # port 587, and port 465 with TLS from the start. Of a host that has some of
  # its own, which it keeps: neither where it has port 587; else what it has
  # not
  _do587=1; _do465=1
  if [ "${pf_keep_submission:-0}" = 1 ]; then
    _do465=0
    pf_own_submission "$_mcf" 587 && _do587=0
  fi
  # (and what Maia's own block, of an earlier install, has already)
  _in587=$_do587; _in465=$_do465
  awk '/^# begin maia submission/ { m = 1 } m && $1 == "submission" { f = 1 } END { exit !f }' "$_mcf" && _in587=0
  awk '/^# begin maia submission/ { m = 1 } m && $1 == "465" { f = 1 } END { exit !f }' "$_mcf" && _in465=0
  if [ "$_in587$_in465" != 00 ]; then
    cp -p "$_mcf" "$_mcf-save-$$"
    {
      echo "#"
      echo "# begin maia submission"
      echo "#"
      [ "$_in587" = 0 ] || pf_submission_service submission submission
      [ "$_in465" = 0 ] || pf_submission_service 465 submissions
      echo "#"
      echo "# end maia submission"
      echo "#"
    } >>"$_mcf"
  fi
  if [ "${pf_keep_delivery:-0}" != 1 ]; then
    ok "Postfix delivers to ~/Maildir"
  fi
  if [ "$_do587$_do465" = 11 ]; then
    ok "Postfix takes mail from mail programs on ports 587 and 465, with a login"
  elif [ "$_do587" = 1 ]; then
    ok "Postfix takes mail from mail programs on port 587, with a login"
  fi
}
# pf_submission_service NAME LOG: a service of master.cf for mail programs, on
# the port NAME, called postfix/LOG in the mail log. 465 has TLS from the
# start, 587 (submission) after STARTTLS.
pf_submission_service() {
  printf '%-10s inet n       -       n       -       -       smtpd\n' "$1"
  echo "    -o syslog_name=postfix/$2"
  [ "$1" != 465 ] || echo "    -o smtpd_tls_wrappermode=yes"
  cat <<'SERVICE'
    -o smtpd_tls_security_level=encrypt
    -o smtpd_sasl_auth_enable=yes
    -o smtpd_sasl_type=dovecot
    -o smtpd_sasl_path=private/auth
    -o smtpd_tls_auth_only=yes
    -o smtpd_client_restrictions=permit_sasl_authenticated,reject
    -o smtpd_relay_restrictions=permit_sasl_authenticated,reject
SERVICE
}

# maia_auth_imap FILE: the web interface's logins checked by Dovecot on this
# host, over IMAP, in config.php or maia.conf (FILE): a mailbox's address and
# password log in to Maia, which makes its account on the first login. The
# account is named with the whole address ($address_rewriting_type 4), so that
# people of the same name in two domains have one each
maia_auth_imap() {
  perl -i -p -e '
    s/^(\s*\$auth_method\s*=\s*)(["\x27])internal\2;/$1$2imap$2;/;
    s/^(\s*\$auth_imap_host\s*=\s*)"localhost";/$1"127.0.0.1";/;' "$1"
  grep -q '^[[:space:]]*\$auth_method[[:space:]]*=[[:space:]]*["'\'']imap["'\''];' "$1" && maia_names_type 4 "$1"
}
# maia_names_type TYPE FILE: $address_rewriting_type in it, 0 or 4
maia_names_type() {
  _nt=$1 perl -i -p -e 's/^(\s*\$address_rewriting_type\s*=\s*)\d;/$1$ENV{_nt};/' "$2"
  grep -q "^[[:space:]]*\\\$address_rewriting_type[[:space:]]*=[[:space:]]*$1;" "$2"
}
# maia_short_names CONF: how many accounts in Maia's database are named after
# the part of the address before the @, with the login in CONF, a maia.conf.
# Status 1 where it cannot be read
maia_short_names() {
  perl -MDBI -e '
    our ($dsn, $username, $password);
    do($ARGV[0] =~ m{^\.?/} ? $ARGV[0] : "./$ARGV[0]");
    my $dbh = DBI->connect($dsn, $username, $password, {PrintError => 0, RaiseError => 0}) or exit 1;
    my ($n) = $dbh->selectrow_array("SELECT COUNT(*) FROM maia_users WHERE user_name NOT LIKE ?", undef, "%\@%");
    defined $n or exit 1;
    print "$n\n";' "$1" 2>/dev/null
}
# names_as_database: a host with mailboxes that joins a Maia Mailguard whose
# accounts have short names goes by those, as the hosts do that made them: the
# working copies of config.php and maia.conf get $address_rewriting_type 0
names_as_database() {
  [ "$(delivery)" = local ] && [ -f config.php ] || return 0
  _sn=$(maia_short_names maia.conf) || return 0
  [ "$_sn" != 0 ] || return 0
  if maia_names_type 0 config.php && maia_names_type 0 maia.conf; then
    echo "Accounts in this database are named after the part of the address before the @"
    echo "($_sn of them), and so they are here (\$address_rewriting_type 0). ./install, run"
    echo "again later, offers to name them with the whole address (docs/account-names.txt)."
  fi
  return 0
}

# mailboxes_setup POSTCONF MASTERCF: mailboxes on this host (DELIVERY=local):
# the certificate, Postfix's delivery and submission port, and Dovecot
mailboxes_setup() {
  stage "Mailboxes on this host: Postfix delivers, Dovecot serves IMAP and POP3"
  _mcf=$2
  _cfd=$($1 -h config_directory)
  # the host's own mail setup, found before anything is installed or changed:
  # kept (MAIL_SETUP=keep, the default), or moved aside (replace)
  _own_dc=$(dovecot_own_conf)
  _own_cert=$(pf_own_cert "$1")
  _own_dl=$(pf_own_delivery "$1")
  _own_sub=0
  pf_own_submission "$_mcf" && _own_sub=1
  pf_keep_tls=0
  pf_keep_delivery=0
  pf_keep_submission=0
  _keep_dc=0
  if [ -n "$_own_dc$_own_cert$_own_dl" ] || [ $_own_sub = 1 ]; then
    if mail_setup_replace; then
      warn "This host's own mail setup is moved aside (MAIL_SETUP=replace):"
      mail_setup_found "$1" | sed 's/^/  /'
      if [ -n "$_own_cert$_own_dl" ] || [ $_own_sub = 1 ]; then
        cp -p "$_cfd/main.cf" "$_cfd/main.cf-save-$$"
        cp -p "$_mcf" "$_mcf-save-$$"
        ok "Postfix's settings as they were: $_cfd/main.cf-save-$$ and master.cf-save-$$"
      fi
      if [ $_own_sub = 1 ]; then
        pf_comment_submission "$_mcf" && ok "its own submission service in master.cf is commented out"
      fi
      [ -n "$_own_dc" ] && ok "Dovecot's configuration as it was: $_own_dc-save-$$"
    else
      warn "This host's own mail setup is kept (MAIL_SETUP=keep, the default):"
      mail_setup_found "$1" | sed 's/^/  /'
      [ -n "$_own_cert" ] && pf_keep_tls=1
      [ -n "$_own_dl" ] && pf_keep_delivery=1
      [ $_own_sub = 1 ] && pf_keep_submission=1
      [ -n "$_own_dc" ] && _keep_dc=1
    fi
  fi
  # Postfix's own certificate, kept: Dovecot uses it too (but for
  # smtpd_tls_chain_files, which Dovecot does not read: Maia's own then)
  if [ $pf_keep_tls = 1 ]; then
    case "$_own_cert" in
    chain\ *) ;;
    *)
      maia_tls_cert=$(echo "$_own_cert" | sed -n 1p)
      maia_tls_key=$(echo "$_own_cert" | sed -n 2p)
      ;;
    esac
  fi
  tls_setup || return 1
  pf_mailboxes "$1" "$_mcf" || return 1
  if [ $_keep_dc = 1 ]; then
    ok "Dovecot's own configuration is kept as it is: $_own_dc"
    # ports 587 and 465 check their logins with Dovecot, by a socket in Postfix's
    # queue folder
    _qa="$($1 -h queue_directory)/private/auth"
    if ! doveconf -n 2>/dev/null | grep -q "unix_listener $_qa "; then
      warn "Dovecot's configuration has no login service for Postfix, which ports 587 and"
      warn "465 check logins with: to have one, add this to $_own_dc, and restart Dovecot:"
      echo "  service auth {"
      echo "    unix_listener $_qa {"
      echo "      mode = 0660"
      echo "      user = $($1 -h mail_owner)"
      echo "      group = $(id -gn "$($1 -h mail_owner)" 2>/dev/null)"
      echo "    }"
      echo "  }"
    fi
  else
    dovecot_install || return 1
    dovecot_setup "$1" || return 1
    # Dovecot's login service for Postfix is a socket in Postfix's queue
    # folder, in private/: Postfix makes that folder when it first starts or is
    # checked, and some of its packages leave it to then (Debian 13's)
    if [ ! -d "$($1 -h queue_directory)/private" ]; then
      "$($1 -h command_directory)/postfix" check || return 1
    fi
    dovecot_start || { fail "Dovecot did not start"; return 1; }
    if [ $pf_keep_delivery = 1 ]; then
      warn "Postfix's own delivery is kept, while Dovecot, as set up here, reads the"
      warn "mail in ~/Maildir:"
      echo "$_own_dl" | sed 's/^/  /'
    fi
  fi
}

# db_reachable: an install whose database is on another server (no
# DB_INSTALL in installer.tmpl) checks that its details reach it, with the
# working copy of maia.conf that process-changes.sh made from installer.tmpl,
# before the configuration is installed. When they do not, it says why, and
# asks for the details again, or to try again, or to go on and set the
# database up later. An unattended install stops then, unless installer.tmpl
# has a line DB_LATER (the database is set up after the install).
# Once they reach it, db_tables_ready checks that it has Maia's tables.
db_reachable() {
  . ./frontend/import.sh
  . ./frontend/import-db.sh
  if grep -q '^DB_INSTALL' installer.tmpl 2>/dev/null; then
    # (an earlier Maia's database, to be copied into the one made here)
    import_db_look
    return 0
  fi
  [ -f maia.conf ] || return 0
  while :; do
    stage "Checking the connection to the database on $(sed -n 's/^DBSERVER=//p' installer.tmpl)"
    if _err=$(db_try maia.conf); then
      ok "the database details reach the database"
      db_tables_ready
      db_layout_ready
      names_as_database
      import_db_look
      # (what rescue mode left for this install, with the password: used now)
      rm -f /var/backups/maia-rescue-database
      return 0
    fi
    db_why maia.conf "$_err"
    if [ "$UNATTENDED" = 1 ]; then
      if grep -q '^DB_LATER' installer.tmpl; then
        warn "installer.tmpl has a line DB_LATER: going on; configtest.pl checks the"
        warn "database once it is set up"
        return 0
      fi
      fail "unattended install: correct the details in installer.tmpl or the database"
      fail "server, or add a line DB_LATER to installer.tmpl to set it up after the install"
      exit 1
    fi
    ask "Enter the database details again (e), try again (t), go on and set the database up later (l), or stop (s)? [e]"
    read -r _a || _a=s
    case "$_a" in
    t|T) ;;
    l|L)
      warn "going on: configtest.pl checks the database once it is set up"
      return 0
      ;;
    s|S)
      fail "stopped: nothing of Maia's configuration is installed yet"
      exit 1
      ;;
    *) db_details_again ;;
    esac
  done
}

# tmpl_set KEY VALUE: KEY's line in installer.tmpl, which has the database's
# password: in place of the one there; with no VALUE, there is none
tmpl_set() {
  (
    umask 077
    {
      grep -v "^$1=" installer.tmpl
      # (not echo, which reads a backslash in some shells)
      [ -z "$2" ] || printf '%s=%s\n' "$1" "$2"
    } >installer.tmpl.new
  )
  cat installer.tmpl.new >installer.tmpl
  rm -f installer.tmpl.new
}

# db_details_again: the database server, its kind and port, and the database's
# name, user and password asked for again (Enter keeps each as it is), written
# to installer.tmpl, and the working copies of the configuration made again
# from it (process-changes.sh)
db_details_again() {
  for _k in DBSERVER DBTYPE DBPORT DBNAME DBUSER; do
    _v=$(tmpl "$_k")
    case "$_k" in
    DBSERVER) _q="the database server (name or address)" ;;
    DBTYPE) _q="its kind (mysql, for MariaDB too, or pgsql)"; _v=$(db_type); _own=$(tmpl DBPORT) ;;
    # (a port that is its kind's own has no line)
    DBPORT) _q="its port"; _v=${_own:-$(db_port)} ;;
    DBNAME) _q="the database's name" ;;
    DBUSER) _q="the database user" ;;
    esac
    while :; do
      ask "Enter $_q [$_v]:"
      read -r _new || _new=
      [ -n "$_new" ] || _new=$_v
      case "$_k:$_new" in
      DBTYPE:mysql | DBTYPE:pgsql) break ;;
      DBTYPE:*) warn "it can be mysql or pgsql" ;;
      DBPORT:*[!0-9]* | DBPORT:??????*) warn "'$_new' is not a port number" ;;
      DBSERVER:*[!A-Za-z0-9.:_-]*) warn "'$_new' is not a name or address" ;;
      DB[NU]*:*[!A-Za-z0-9_.-]*) warn "letters, digits, '_', '-' and '.' alone" ;;
      *:) warn "it cannot be empty" ;;
      *) break ;;
      esac
      # (at the end of the answers, what was there stays)
      [ -t 0 ] || [ "$_new" != "$_v" ] || break
    done
    if [ "$_k" = DBPORT ]; then
      case "$(db_type):$_new" in mysql:3306 | pgsql:5432) _new= ;; esac
    fi
    tmpl_set "$_k" "$_new"
  done
  stty -echo 2>/dev/null
  ask "Enter the database user's password [as it was]:"
  read -r _new || _new=
  stty echo 2>/dev/null
  echo
  [ -z "$_new" ] || tmpl_set MAIAPASS "$_new"
  process-changes.sh >/dev/null 2>&1 || warn "process-changes.sh could not make the configuration again"
}

# menus_offer: before an installer asks anything: on a terminal that could
# show menus, with no program for them here, frontend/menus.sh says so and
# offers to install the package that brings one. What it answers holds for
# the questions that follow: menus, with the package's name kept for the
# word about it if the installer is left; or plain text, with nothing more
# said about menus.
menus_offer() {
  [ "$UNATTENDED" = 1 ] && return 0
  _added=$(sh ./frontend/menus.sh)
  case $? in
  0) ;;
  4)
    MAIA_INSTALL_MENUS_ADDED=$_added; export MAIA_INSTALL_MENUS_ADDED
    # (MAIA_INSTALL_MENUS=none, which shows the offer on a system that has
    # menus, has done so: the questions use the program that is here now)
    [ "${MAIA_INSTALL_MENUS:-}" = none ] && unset MAIA_INSTALL_MENUS
    ;;
  3) MAIA_INSTALL_PLAIN=1; export MAIA_INSTALL_PLAIN ;;
  *) exit 1 ;;
  esac
}

# release_check WHEN: this host's release (frontend/releases.sh). One whose
# support has ended is too old for a new install, and for --rescue, which is
# one: the installer stops, before anything is changed. The Maia Mailguard
# that is on such a host already can be upgraded still, with a warning
# (frontend/release-note.sh). WHEN is start (nothing is asked yet), install or
# upgrade.
release_check() {
  . ./frontend/releases.sh
  release_here
  [ -n "$rel_state" ] || return 0
  if [ "$1" != upgrade ]; then
    if [ "$1" = start ] && [ "$_rescue" != 1 ] && sh ./upgrade/maia-upgrade.sh --installed; then
      return 0
    fi
    echo
    release_say install >&2
    echo
    fail "nothing was installed, and nothing changed"
    exit 1
  fi
  if [ "$UNATTENDED" = 1 ]; then
    echo
    release_say upgrade >&2
    warn "$rel_name has reached the end of its support${rel_ended:+ ($rel_ended)}"
  else
    sh ./frontend/release-note.sh || exit 1
  fi
}

# upgrade_if_installed "$@": when Maia is installed on this host already, it
# is upgraded instead of installed over (upgrade/maia-upgrade.sh, see
# docs/upgrade.txt), and the installer ends there. The upgrade installs what
# is missing with this installer's package lines (MAIA_INSTALLER).
#
# With --rescue (or MAIA_INSTALL_RESCUE=1), it is rescue mode instead: what is
# ticked of --rescue's list is moved aside, Maia's own folders and its
# database first among it, once that is confirmed (maia-upgrade.sh --rescue,
# upgrade/rescue.sh), and the installer goes on as on a new host. The options are read by installer_options, which
# an installer calls first.
# after_rescue: --rescue is done. Where Maia's own folders were left as they
# are (their line of its list not ticked), what is here is upgraded, as
# without --rescue, and the installer ends there; else it goes on as on a
# new host.
after_rescue() {
  if sh ./upgrade/maia-upgrade.sh --installed; then
    echo
    echo "Maia Mailguard itself was left as it is here: it is upgraded now, as"
    echo "without --rescue."
    MAIA_INSTALLER=$(basename "$0" .sh) sh ./upgrade/maia-upgrade.sh
    exit $?
  fi
  return 0
}
upgrade_if_installed() {
  # (an install that did not finish)
  . ./frontend/unfinished.sh
  # (an installer that did not read its options first: now)
  [ "$options_done" = 1 ] || installer_options "$@"
  _rescue=${MAIA_INSTALL_RESCUE:-0}
  # (a release that is too old: said before anything else is asked)
  release_check start
  menus_offer
  if [ "$_rescue" = 1 ]; then
    release_check install
    sh ./upgrade/maia-upgrade.sh --rescue || exit 1
    rm -f "$install_record"
    after_rescue
    return 0
  fi
  echo "Looking at what is on this host already: a moment..."
  if sh ./upgrade/maia-upgrade.sh --installed; then
    if [ -n "${MAIA_INSTALL_IMPORT:-}" ] && [ ! -f "$install_record" ]; then
      fail "There is a Maia Mailguard on this host already, and --import is for a new one:"
      fail "it sets a host up with an old one's settings. Nothing was changed."
      echo "To upgrade what is here: ./install. To start over with the old one's settings,"
      echo "what is here moved aside: ./install --rescue --import ..."
      exit 1
    fi
    release_check upgrade
    _left=0
    if install_left; then
      # an install that did not finish: started again, as a rule
      _left=1
      MAIA_UNFINISHED=$(install_left_says)
      if install_left_lately; then MAIA_UNFINISHED_FIRST=again; else MAIA_UNFINISHED_FIRST=upgrade; fi
      export MAIA_UNFINISHED MAIA_UNFINISHED_FIRST
    fi
    if [ "$_left$UNATTENDED" = 11 ]; then
      warn "$MAIA_UNFINISHED"
      if [ "$MAIA_UNFINISHED_FIRST" = again ]; then
        echo "It is started again, over what is here."
        release_check install
        install_again
        return 0
      fi
      echo "That was more than a week ago: what is here is upgraded. (To start the install"
      echo "again instead: touch $install_record, and run this once more.)"
    elif [ "$UNATTENDED" = 1 ]; then
      echo "(Rescue mode moves it all aside and installs as if new instead:"
      echo "run this installer with --rescue, see \"Rescue mode\" in docs/upgrade.txt.)"
    else
      # what was found here, and what the installer is here for: upgrade it,
      # check it, rescue mode, or leave (frontend/found.sh)
      _do=$(sh ./frontend/found.sh) || exit 1
      if [ "$_do" = check ]; then
        sh ./upgrade/maia-upgrade.sh --check
        exit $?
      fi
      if [ "$_do" = again ]; then
        release_check install
        install_again
        return 0
      fi
      if [ "$_do" = rescue ]; then
        release_check install
        sh ./upgrade/maia-upgrade.sh --rescue || exit 1
        rm -f "$install_record"
        after_rescue
        return 0
      fi
    fi
    MAIA_INSTALLER=$(basename "$0" .sh) sh ./upgrade/maia-upgrade.sh
    _st=$?
    [ "$_st" != 0 ] || rm -f "$install_record"
    exit "$_st"
  fi
  if [ -f "$install_record" ]; then
    # (it did not come to anything of Maia's)
    warn "$(install_left_says)"
    echo "This one starts from the beginning."
    MAIA_INSTALL_AGAIN=1; export MAIA_INSTALL_AGAIN
  fi
  release_check install
}

# banner: the lines read, between lines of stars, for what is not to be missed
banner() {
  _stars="************************************************************************"
  printf '\n%s%s%s\n' "$c_warn" "$_stars" "$c_off"
  while IFS= read -r _l; do printf '%s***%s  %s\n' "$c_warn" "$c_off" "$_l"; done | sed 's/ *$//'
  printf '%s%s%s\n' "$c_warn" "$_stars" "$c_off"
}

# locale_en_us: en_US.UTF-8 is among this host's languages, beside those it has
# (Debian, Ubuntu, Arch): programs say what they say in English to the
# installer, and in UTF-8
locale_en_us() {
  locale -a 2>/dev/null | grep -q -i -x 'en_US\.utf-\{0,1\}8' && return 0
  grep -q '^en_US\.UTF-8 UTF-8' /etc/locale.gen 2>/dev/null || echo "en_US.UTF-8 UTF-8" >>/etc/locale.gen
  # (locale-gen by itself removes what /etc/locale.gen does not name)
  PATH=$PATH:/usr/sbin locale-gen --keep-existing || PATH=$PATH:/usr/sbin locale-gen
}

# slow: said under a stage that takes a while, so that a quiet terminal is
# not taken for one that hangs
slow() {
  echo "(this can take several minutes)"
}

# Long steps that say a lot (building Perl modules from CPAN, fetching
# SpamAssassin's rules and ClamAV's signatures, Composer) show one line in
# place of what they say, when someone runs ./install at a terminal:
#
#   Perl modules from CPAN: 3 of 9 (GeoIP2)  /  1:42
#
# with what is done of what there is to do, where that can be counted, a
# mark that turns, and the time the step has taken. What the step says goes
# to install.log, under a line that names it; when it fails, its last lines
# are shown too. A package manager is left as it is: it shows its own
# progress.
#
# ./install sets this up: MAIA_INSTALL_TTY=1 when it shows the installer on
# a terminal, and MAIA_INSTALL_LOG, the file it keeps for install.log. An
# installer run by itself has no install.log, and shows every step whole,
# as an unattended install does, and one run with --verbose
# (MAIA_INSTALL_VERBOSE=1).
#
# progress_on: whether steps show that line
progress_on() {
  [ "${MAIA_INSTALL_TTY:-0}" = 1 ] && [ -n "${MAIA_INSTALL_LOG:-}" ] && [ -f "${MAIA_INSTALL_LOG:-}" ] \
    && [ "$UNATTENDED" != 1 ] && [ "${MAIA_INSTALL_VERBOSE:-0}" != 1 ] \
    && [ -n "${TERM:-}" ] && [ "${TERM:-}" != dumb ] && ( : >/dev/tty ) 2>/dev/null
}
# step_time SECONDS: as 1:42
step_time() {
  printf '%d:%02d' $(($1 / 60)) $(($1 % 60))
}
# step_wait LABEL PID: waits for a step that runs behind this shell (started
# with &, its output wherever its caller sent it), with that line while it
# runs (progress_on). Its status is the step's; step_secs, how long it took.
# Ctrl-C reaches this shell and not the step: the step is stopped with it.
# (What the shell did on these signals before is kept in a file, and put
# back after the step.)
step_wait() {
  _s_label=$1 _s_pid=$2
  _s_start=$(date +%s)
  _s_traps=
  # (not in a shell of its own, "( ... )": in bash "trap" says there what the
  # shell above it does when it ends, such as removing its folder, and put back
  # here it would be done while that one goes on)
  if [ "$(exec sh -c 'echo "$PPID"')" = "$$" ]; then _s_traps=$(mktemp /tmp/maia-step.XXXXXX) || _s_traps=; fi
  [ -n "$_s_traps" ] && trap >"$_s_traps"
  trap 'kill "$_s_pid" 2>/dev/null; progress_on && printf "\r\033[K" >/dev/tty; rm -f "$_s_traps"; exit 130' INT TERM HUP
  if progress_on; then
    _s_n=0 _s_secs=0
    while kill -0 "$_s_pid" 2>/dev/null; do
      sleep 0.25 2>/dev/null || sleep 1
      _s_n=$((_s_n + 1))
      # (not in the first half second: a short step shows nothing, and what
      # was said before it is on the terminal by then)
      [ "$_s_n" -ge 2 ] || continue
      case $((_s_n % 4)) in
      0) _s_mark='|'; _s_secs=$(($(date +%s) - _s_start)) ;;
      1) _s_mark='/' ;;
      2) _s_mark='-' ;;
      *) _s_mark='\' ;;
      esac
      printf '\r  %.60s  %s  %s \033[K' "$_s_label" "$_s_mark" "$(step_time "$_s_secs")" >/dev/tty
    done
    printf '\r\033[K' >/dev/tty
  fi
  wait "$_s_pid"
  _s_status=$?
  trap - INT TERM HUP
  if [ -n "$_s_traps" ]; then
    . "$_s_traps"
    rm -f "$_s_traps"
  fi
  step_secs=$(($(date +%s) - _s_start))
  return "$_s_status"
}
# behind LABEL COMMAND [ARG...]: a command that says nothing while it runs (a
# check whose answer the caller reads from where it sent it), with that line
# meanwhile; without the line (progress_on), the command as it is. Its status
# is the command's. It may be run in a shell of its own: what it sets is gone
# with it, and there is nothing for it to read.
behind() {
  _b_label=$1
  shift
  if ! progress_on; then
    "$@" </dev/null
    return
  fi
  "$@" </dev/null &
  step_wait "$_b_label" $!
}
# quietly LABEL COMMAND [ARG...]: the command, as a step with that line, and
# what it says kept for install.log; without the line (progress_on), the
# command as it is, saying what it says. Its status is the command's.
#
# On success it says "ok: LABEL (time)"; on failure, the last of what the
# command said. For the next quietly alone:
#   quietly_ok=0      it says nothing on success (a step that is one of
#                     several: its caller says how they went)
#   quietly_fine=...  the statuses that are no failure, when 0 is not the
#                     only one ("0 1": sa-update ends with 1 when it found
#                     no newer rules)
quietly_ok=1
quietly_fine=0
quietly() {
  _q_label=$1
  shift
  _q_ok=$quietly_ok _q_fine=$quietly_fine
  quietly_ok=1 quietly_fine=0
  # (also when the command is not here: the upgrade reads the package
  # lists with nothing but its own pkg in PATH, to see what they would do)
  if ! progress_on || ! command -v "$1" >/dev/null 2>&1; then
    "$@"
    return
  fi
  _q_out=$(mktemp /tmp/maia-step.XXXXXX) || { "$@"; return; }
  # (nothing to answer: a step that asks would wait unseen)
  "$@" >"$_q_out" 2>&1 </dev/null &
  step_wait "$_q_label" $!
  _q_status=$?
  {
    echo "--- $_q_label: what it said ---"
    cat "$_q_out"
    echo "--- (status $_q_status, $(step_time "$step_secs")) ---"
  } >>"$MAIA_INSTALL_LOG"
  case " $_q_fine " in
  *" $_q_status "*)
    [ "$_q_ok" = 1 ] && ok "$_q_label ($(step_time "$step_secs"))"
    ;;
  *)
    {
      echo "  $_q_label: status $_q_status."
      echo "  The last of what it said (all of it is in install.log):"
      tail -n 15 "$_q_out" | sed 's/^/  | /'
    } >/dev/tty
    ;;
  esac
  rm -f "$_q_out"
  return "$_q_status"
}
# cpan_modules NAME...: the Perl modules, built from CPAN with cpanm, one
# after the other as the installers always did, and counted on that line.
# One that cannot be built is said, and the others go on: configtest.pl
# lists what is missing at the end of the install.
cpan_modules() {
  if ! progress_on || ! command -v cpanm >/dev/null 2>&1; then
    for _c_m in "$@"; do cpanm "$_c_m"; done
    return 0
  fi
  _c_n=$# _c_i=0 _c_failed= _c_start=$(date +%s)
  for _c_m in "$@"; do
    _c_i=$((_c_i + 1))
    quietly_ok=0
    quietly "Perl modules from CPAN: $_c_i of $_c_n ($_c_m)" cpanm "$_c_m" || _c_failed="$_c_failed $_c_m"
  done
  if [ -z "$_c_failed" ]; then
    ok "Perl modules from CPAN: $_c_n of $_c_n ($(step_time $(($(date +%s) - _c_start))))"
  else
    warn "Perl modules from CPAN: cpanm could not build$_c_failed"
  fi
  return 0
}

# A database server or client package that the installer would have to
# remove to install what it needs, unasked: pkg install -y and apt-get
# install -y take the other package away, with what needs it.
#
# FreeBSD: Maia's Perl database driver from the packages, p5-DBD-mysql, is
# built against one MySQL client package (MySQL 8.4's, mysql84-client, as
# FreeBSD's default MySQL is 8.4), and that client cannot be installed beside
# another MySQL's, MariaDB's or Percona's: pkg removes the other, and the
# database server that needs it.
#
# Debian and Ubuntu: a local database is MariaDB's (mariadb-server), which
# cannot be installed beside MySQL's or Percona's server: apt-get removes it.
# That counts only when the installer is to install the database here
# (DB_INSTALL in installer.tmpl).
#
# db_client_wanted: the client package p5-DBD-mysql needs (FreeBSD; the one
# it has, when it is installed already)
db_client_wanted() {
  if pkg info -e p5-DBD-mysql 2>/dev/null; then
    _w=$(pkg query '%dn' p5-DBD-mysql 2>/dev/null)
  else
    _w=$(pkg rquery '%dn' p5-DBD-mysql 2>/dev/null)
  fi
  _w=$(printf '%s\n' "$_w" | grep -E '^(mysql|mariadb|percona)[0-9]+-client$' | head -n 1)
  echo "${_w:-mysql84-client}"
}
# db_conflict: the packages installed that are in the way, one a line
db_conflict() {
  if [ "$(uname)" = FreeBSD ]; then
    pkg -N >/dev/null 2>&1 || return 0
    pkg query -g '%n' 'mysql*-client' 'mariadb*-client' 'percona*-client' 2>/dev/null \
      | grep -v -x "$(db_client_wanted)"
  elif command -v dpkg-query >/dev/null 2>&1; then
    dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' 'mysql-server*' 'mysql-community-server*' \
        'percona-server-server*' 2>/dev/null | awk '$1 ~ /^.i/ { print $2 }'
  fi
}
# db_conflict_wanted: what they are in the way of
db_conflict_wanted() {
  if [ "$(uname)" = FreeBSD ]; then db_client_wanted; else echo mariadb-server; fi
}
# db_conflict_removal PACKAGE...: what goes when they are removed
db_conflict_removal() {
  if [ "$(uname)" = FreeBSD ]; then
    pkg delete -n -R "$@" 2>/dev/null | awk '/^\t/ { sub(/^\t/, ""); sub(/[: ].*/, ""); print }'
  else
    apt-get -s purge "$@" 2>/dev/null | sed -n 's/^Purg \([^ ]*\).*/\1/p'
  fi
}
# db_conflict_remove PACKAGE...: removes them, with what needs them (what
# pkg or apt-get says is shown only if it fails)
db_conflict_remove() {
  if [ "$(uname)" = FreeBSD ]; then
    pkg delete -y -R "$@" >/tmp/maia-db-conflict.log 2>&1
  else
    DEBIAN_FRONTEND=noninteractive apt-get purge -y -q "$@" >/tmp/maia-db-conflict.log 2>&1
  fi || { cat /tmp/maia-db-conflict.log; return 1; }
}
# db_conflict_check: the installer stops, before it changes anything, when
# such a package is installed (without --rescue, which clears them once
# confirmed). FreeBSD's installers ask first; Debian's and Ubuntu's once
# installer.tmpl is written.
db_conflict_check() {
  if [ "$(uname)" != FreeBSD ]; then
    grep -q -x DB_INSTALL installer.tmpl 2>/dev/null || return 0
  fi
  echo "Looking at the database packages on this host: the package manager may take a moment..."
  _c=$(db_conflict)
  [ -n "$_c" ] || return 0
  _w=$(db_conflict_wanted)
  fail "this host has $(echo $_c), which cannot be installed beside $_w."
  {
    if [ "$(uname)" = FreeBSD ]; then
      echo "Maia's Perl database driver from FreeBSD's packages (p5-DBD-mysql) is built"
      echo "against $_w, and to install it pkg would remove these packages:"
      _server=" and installs ${_w%-client}-server"
    else
      echo "The database the installer makes here is MariaDB's, and to install"
      echo "$_w apt-get would remove these packages:"
      _server=" and installs $_w"
    fi
    db_conflict_removal $_c | sed 's/^/    /'
    echo "Nothing has been changed. To go on:"
    echo "  - run this installer again with --rescue: it lists the databases there and,"
    echo "    once you type \"erase all databases\", moves the server's data aside,"
    echo "    removes these packages$_server;"
    echo "  - or dump what you need, remove them yourself, and run this installer again;"
    [ "$(uname)" = FreeBSD ] || echo "  - or answer n to \"install a local maia db server?\", for a database elsewhere."
  } >&2
  exit 1
}

# pear_shipped [-c PEAR] MODULE...: installs PEAR modules from the copies
# in files/pear, without the network. PEAR is discontinued, and since
# December 2026 pear.php.net is a static archive whose package lists and
# uncompressed downloads fail; it is to close after 2027. A module given
# with a version (Log-1.13.3) is the one shipped there. Modules installed
# already are left as they are; those a module needs (Mail_mimeDecode
# needs Mail_Mime, Numbers_Words Math_BigInteger, Net_SMTP and Net_POP3
# Net_Socket) are added. The files are unpacked here first, so that PEAR
# needs no zlib in PHP (pkgsrc's PHP has none unless php83-zlib is added).
# PEAR is the pear command, or the one -c names.
pear_shipped() {
  _pear=pear
  if [ "$1" = -c ]; then _pear=$2; shift 2; fi
  _want=
  for _m in "$@"; do
    _m=${_m%%-[0-9]*}
    case "$_m" in
    Mail_mimeDecode) _want="$_want Mail_Mime" ;;
    Numbers_Words) _want="$_want Math_BigInteger" ;;
    Net_SMTP|Net_POP3) _want="$_want Net_Socket" ;;
    esac
    _want="$_want $_m"
  done
  _tmp=$(mktemp -d /tmp/maia-pear.XXXXXX) || return 1
  _files= _done= _rc=0
  for _m in $_want; do
    case " $_done " in *" $_m "*) continue ;; esac
    _done="$_done $_m"
    "$_pear" shell-test "$_m" >/dev/null 2>&1 && continue
    _f=$(ls files/pear/"$_m"-[0-9]*.tgz 2>/dev/null | tail -n 1)
    if [ -z "$_f" ]; then
      warn "the PEAR module $_m is not in files/pear"
      _rc=1
      continue
    fi
    _t="$_tmp/$(basename "$_f" .tgz).tar"
    gzip -dc "$_f" >"$_t" && _files="$_files $_t"
  done
  if [ -n "$_files" ]; then
    "$_pear" install --offline $_files || _rc=1
  fi
  rm -rf "$_tmp"
  return $_rc
}

# maia_vendor: where Composer puts the PEAR modules the web interface loads,
# outside the web interface's folder; php/autoload.php looks for them in the
# same places. OpenBSD's is inside the chroot httpd and php-fpm run in,
# where it is /maia-php/vendor.
case $(uname -s) in
FreeBSD) maia_vendor=/usr/local/share/maia-mailguard/vendor ;;
OpenBSD) maia_vendor=/var/www/maia-php/vendor ;;
NetBSD)  maia_vendor=/var/lib/maia/vendor ;;
*)       maia_vendor=/usr/share/maia/vendor ;;
esac

# Composer, which installs them from files/composer/composer.lock: this
# release, fetched from GitHub, and its SHA-256 (the same on GitHub and on
# getcomposer.org)
composer_version=2.11.4
composer_sha256=564e8ef1c09f08d3e3244b652e61379ee5153a8ea014debce0490ac9f81ec8de

# fetch_url URL FILE: downloads URL into FILE, with curl, wget, fetch
# (FreeBSD) or ftp (OpenBSD, NetBSD), whichever is here
fetch_url() {
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL -o "$2" "$1"
  elif command -v wget >/dev/null 2>&1; then
    wget -q -O "$2" "$1"
  elif command -v fetch >/dev/null 2>&1; then
    fetch -q -o "$2" "$1"
  else
    ftp -V -o "$2" "$1"
  fi
}

# once_more SECONDS WHAT: says that WHAT did not work, and waits before it is
# tried again; not (it returns non-zero) when more than a minute has passed
# since $once_began: what takes so long to fail finds no way to github.com from
# here (a connection that nothing answers fails after 75 seconds on the BSDs,
# and after more than two minutes on Linux), and another try does not help it
once_more() {
  [ $(($(date +%s) - once_began)) -lt 60 ] || return 1
  echo "$2: trying again in $1 seconds"
  sleep "$1"
}

# composer_fetch FILE: Composer, the release above, downloaded to FILE. GitHub
# has moments when it answers with an error: four tries, in less than a minute
composer_fetch() {
  once_began=$(date +%s)
  for _wait in 5 15 30 0; do
    fetch_url "https://github.com/composer/composer/releases/download/$composer_version/composer.phar" "$1" && return 0
    [ "$_wait" != 0 ] && once_more "$_wait" "github.com did not hand over Composer" || return 1
  done
}

# composer_run PHP FOLDER: has Composer install what FOLDER/project's lock file
# names; what it says is in FOLDER/log. It clones the modules from GitHub: tried
# again once, when it failed soon. What it has by then is kept.
composer_run() {
  once_began=$(date +%s)
  for _wait in 15 0; do
    ( cd "$2/project" && COMPOSER_ALLOW_SUPERUSER=1 COMPOSER_NO_INTERACTION=1 \
        COMPOSER_NO_AUDIT=1 COMPOSER_HOME="$2/home" COMPOSER_CACHE_DIR="$2/cache" \
        "$1" ../composer.phar --no-plugins install --no-dev --prefer-source \
          --no-scripts --no-progress ) >"$2/log" 2>&1 </dev/null &
    step_wait "The PEAR modules, with Composer" $! && return 0
    [ "$_wait" != 0 ] && once_more "$_wait" "Composer could not install the PEAR modules" || return 1
  done
}

# composer_tools_here: whether what Composer needs besides PHP's command line
# is here: git, which it clones the PEAR modules with, and PHP's phar and
# filter extensions (packages of their own on FreeBSD, php83-phar and
# php83-filter; the other systems' PHP has them)
composer_tools_here() {
  command -v git >/dev/null 2>&1 || return 1
  [ "$(uname -s)" = FreeBSD ] && command -v php >/dev/null 2>&1 || return 0
  [ -z "$(composer_php_missing)" ]
}

# composer_php_missing: the FreeBSD packages of PHP's extensions Composer
# needs that are not installed
composer_php_missing() {
  _have=$(php -m 2>/dev/null | tr 'A-Z' 'a-z')
  _pv=$(php -r 'echo PHP_MAJOR_VERSION, PHP_MINOR_VERSION;' 2>/dev/null)
  for _e in phar filter; do
    echo "$_have" | grep -q -x "$_e" || echo "php$_pv-$_e"
  done
}

# composer_tools: installs what composer_tools_here looks for with this
# system's packages, when it is not here
composer_tools() {
  composer_tools_here && return 0
  if ! command -v git >/dev/null 2>&1; then
    case $(uname -s) in
    FreeBSD) pkg install -y git-lite ;;
    OpenBSD) pkg_add -I git ;;
    NetBSD)  pkgin -y install git-base ;;
    *)
      if command -v apt-get >/dev/null 2>&1; then
        apt-get install -y git
      elif command -v dnf >/dev/null 2>&1; then
        dnf install -y git
      elif command -v pacman >/dev/null 2>&1; then
        pacman -S --noconfirm --needed git
      fi ;;
    esac >/dev/null 2>&1
  fi
  if [ "$(uname -s)" = FreeBSD ] && command -v php >/dev/null 2>&1; then
    _missing=$(composer_php_missing)
    # shellcheck disable=SC2086
    [ -z "$_missing" ] || pkg install -y $_missing >/dev/null 2>&1
  fi
  composer_tools_here
}

# composer_current: whether $maia_vendor has the PEAR modules as
# files/composer/composer.lock names them (composer_modules leaves a copy of
# the lock file it installed from beside $maia_vendor)
composer_current() {
  [ -f "$maia_vendor/autoload.php" ] \
    && cmp -s files/composer/composer.lock "$(dirname "$maia_vendor")/composer.lock"
}

# composer_modules [PHP]: installs the PEAR modules the web interface loads
# with Composer, from files/composer/composer.lock, into $maia_vendor, with
# PHP's command line (PHP, or else the first of php, php-8.3 and php83 that
# is here). Each module is the Git commit the lock file names, cloned from
# GitHub with git (installed when it is missing, composer_tools): github.com
# is the one site it needs, not Packagist, nor pear.php.net. Composer, the
# release above, comes from GitHub too, checked against its SHA-256. The
# modules are put together in a folder of their own, and replace what is in
# $maia_vendor only once they are complete. When it can not be done, it says
# why and returns non-zero, and $maia_vendor is as it was. When they are
# there as the lock file names them already (composer_current), nothing is
# done.
composer_modules() {
  if composer_current; then
    ok "the PEAR modules in $maia_vendor are as files/composer/composer.lock names them"
    composer_done=1
    return 0
  fi
  if ! composer_tools; then
    warn "Composer needs git, and PHP's phar and filter extensions, which could not be installed"
    return 1
  fi
  _php=${1:-}
  if [ -z "$_php" ]; then
    for _p in php php-8.3 php83; do
      if command -v "$_p" >/dev/null 2>&1; then _php=$_p; break; fi
    done
  fi
  if [ -z "$_php" ] || ! command -v "$_php" >/dev/null 2>&1; then
    warn "Composer needs PHP's command line, which is not installed"
    return 1
  fi
  _work=$(mktemp -d /tmp/maia-composer.XXXXXX) || return 1
  if ! composer_fetch "$_work/composer.phar"; then
    warn "Composer $composer_version could not be fetched from github.com"
    rm -rf "$_work"
    return 1
  fi
  _sum=$("$_php" -r 'echo hash_file("sha256", $argv[1]);' "$_work/composer.phar" 2>/dev/null)
  if [ "$_sum" != "$composer_sha256" ]; then
    warn "what was fetched from github.com is not Composer $composer_version (its SHA-256 is ${_sum:-unknown})"
    rm -rf "$_work"
    return 1
  fi
  cp -R files/composer "$_work/project"
  # no questions, no plugins or scripts of the packages, nothing asked of
  # Packagist: its lists of packages to block are for making the lock file
  # (policy, in Composer's own settings, here only); by Git (--prefer-source),
  # as GitHub limits the archives an address may download through its API in
  # an hour
  mkdir "$_work/home"
  echo '{"config": {"policy": false}}' >"$_work/home/config.json"
  if ! composer_run "$_php" "$_work"; then
    tail -n 15 "$_work/log" >&2
    warn "Composer could not install the PEAR modules (above)"
    rm -rf "$_work"
    return 1
  fi
  if grep -q 'lock file is not up to date' "$_work/log"; then
    warn "files/composer/composer.lock is not up to date with composer.json: what it names is installed"
  fi
  _v=$_work/project/vendor
  # Git's own data, and what no page loads
  find "$_v" -name .git -prune -exec rm -rf {} +
  rm -rf "$_v"/pear/*/tests "$_v"/pear/*/docs "$_v"/pear/*/examples
  # each file Maia loads from them is found there
  if ! "$_php" -r '
      require $argv[1] . "/autoload.php";
      $v = realpath($argv[1]) . "/";
      foreach (array("PEAR.php", "Log.php", "Mail/mimeDecode.php", "Pager/Pager.php",
               "Net/Socket.php", "Net/SMTP.php", "Auth/SASL.php", "Net/POP3.php",
               "Net/IMAP.php") as $f) {
          $p = stream_resolve_include_path($f);
          if ($p === false || strpos(realpath($p), $v) !== 0) {
              echo "$f ";
          }
      }' "$_v" >"$_work/check" 2>&1 || [ -s "$_work/check" ]; then
    warn "Composer's modules do not have: $(cat "$_work/check")"
    rm -rf "$_work"
    return 1
  fi
  _dir=$(dirname "$maia_vendor")
  rm -rf "$maia_vendor.new" "$maia_vendor.old"
  if ! mkdir -p "$_dir" || ! cp -R "$_v" "$maia_vendor.new"; then
    warn "the PEAR modules could not be copied to $maia_vendor"
    rm -rf "$maia_vendor.new" "$_work"
    return 1
  fi
  chmod -R u=rwX,go=rX "$maia_vendor.new"
  if [ -d "$maia_vendor" ]; then mv "$maia_vendor" "$maia_vendor.old"; fi
  mv "$maia_vendor.new" "$maia_vendor"
  rm -rf "$maia_vendor.old"
  cp "$_work/project/composer.json" "$_work/project/composer.lock" "$_dir/"
  rm -rf "$_work"
  ok "the PEAR modules are installed with Composer, in $maia_vendor"
  composer_done=1
}

# composer_fallback TEXT: after composer_modules could not install the PEAR
# modules, says (TEXT) what is done instead. With MAIA_COMPOSER_REQUIRED=1,
# for tests that show where Composer does not work, that is a failure: it
# returns non-zero, and nothing is done instead.
composer_fallback() {
  if [ "${MAIA_COMPOSER_REQUIRED:-0}" = 1 ]; then
    fail "Composer did not install the PEAR modules, and MAIA_COMPOSER_REQUIRED=1"
    return 1
  fi
  warn "$1"
}

# maia_copies DIR: Maia's own copies of two modules, in the folder DIR of
# the PEAR modules: Mail_mimeDecode as PHP 8 needs it
# (files/composer/mail-mimedecode), which replaces the file PEAR's installer
# or the system's package put there (kept as Mail/mimeDecode.php-orig), and
# Maia's IMAP client (files/composer/net-imap), as Net/IMAP.php, in place of
# PEAR's Net_IMAP (one there is kept as Net/IMAP.php-orig)
maia_copies() {
  if [ -z "$1" ] || [ ! -d "$1" ]; then
    warn "PEAR's folder ${1:-(none)} is not there: Maia's copies of Mail_mimeDecode and Net_IMAP are not installed"
    return 1
  fi
  _rc=0
  _m=$1/Mail/mimeDecode.php
  if [ -f "$_m" ]; then
    [ -f "$_m-orig" ] || cp -p "$_m" "$_m-orig"
    cp files/composer/mail-mimedecode/Mail/mimeDecode.php "$_m" \
      && ok "Mail_mimeDecode has its fix for PHP 8, in $1" || _rc=1
  else
    warn "Mail_mimeDecode is not installed: $_m is not there"
    _rc=1
  fi
  _m=$1/Net/IMAP.php
  if [ -f "$_m" ] && [ ! -f "$_m-orig" ] && ! grep -q 'Maia Mailguard' "$_m"; then
    cp -p "$_m" "$_m-orig"
  fi
  if mkdir -p "$1/Net" && cp files/composer/net-imap/Net/IMAP.php "$_m"; then
    ok "Maia's IMAP client is in $1, as Net/IMAP.php"
  else
    _rc=1
  fi
  return $_rc
}

# pear_modules [-c PEAR] MODULE...: the PEAR modules the web interface loads,
# with Composer (composer_modules); when that can not be done, from
# files/pear with PEAR's installer instead (pear_shipped, which takes the
# same arguments), with Maia's copies of Mail_mimeDecode and Net_IMAP
# (maia_copies)
pear_modules() {
  composer_modules && return 0
  composer_fallback "the PEAR modules are installed from files/pear instead, with PEAR's installer" \
    || return 1
  _pear=pear
  if [ "$1" = -c ]; then _pear=$2; fi
  pear_shipped "$@"
  _prc=$?
  "$_pear" list
  maia_copies "$("$_pear" config-get php_dir 2>/dev/null)" || _prc=1
  return $_prc
}
