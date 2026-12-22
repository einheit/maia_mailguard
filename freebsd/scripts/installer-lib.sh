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
UNATTENDED=${MAIA_INSTALL_UNATTENDED:-0}

# Colours, on a terminal only: not when the output goes to a file or a pipe,
# not in an unattended install, and not with NO_COLOR set (https://no-color.org)
# or TERM=dumb. ./install sets MAIA_COLOR=1 when it shows the output on a
# terminal while it also keeps it in install.log (with the colours taken out).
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

# stage TEXT: a heading for the next part of the install
stage() {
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

# pause: wait for Enter, unless the install is unattended
pause() {
  if [ "$UNATTENDED" = "1" ]; then
    echo
  else
    read junk
  fi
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

# tmpl_check: the settings in installer.tmpl that take one of a few values
# have one, and go together (with delivery_check, for where mail goes). What
# is wrong is said, and it returns 1.
tmpl_check() {
  _bad=0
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
  _l=$(tmpl DB_LOAD_TABLES)
  case "$_l" in
  ""|yes) ;;
  *) fail "installer.tmpl: DB_LOAD_TABLES=$_l, where it can only be yes"; _bad=1 ;;
  esac
  _dbbad=$_bad
  delivery_check || _dbbad=1
  return $_dbbad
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
# names the e-mail templates without their folder, so they get the one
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
  if [ "$UNATTENDED" = 1 ]; then
    if [ "$(tmpl DB_LOAD_TABLES)" != yes ]; then
      fail "unattended install: with a line DB_LOAD_TABLES=yes in installer.tmpl,"
      fail "the installer loads Maia's tables into it; or load them by hand from"
      fail "$_schema. Nothing was changed in the database."
      exit 1
    fi
    echo "installer.tmpl has DB_LOAD_TABLES=yes: loading them"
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
        echo "password = $(tmpl MAIAPASS)"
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
  # a lookup as Postfix makes it: anything said is an error (a domain that
  # is not there is no answer)
  _err=$("$($_pc -h command_directory)/postmap" -q maia.invalid "$_lt:$_dir/maia-transport.cf" 2>&1)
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

# maia_domain_route TOOL: the mail domain (mail_domain) is in Maia's
# maia_domains table, with the transport for DELIVERY: local: for mailboxes
# on this host, smtp:[NEXTHOP] for another mail server. A domain that is
# not there is added with TOOL (maiadbtool.pl --add-domain, which adds it as
# the web interface does: with its policy and its domain default user) and
# given that transport. One that is there is left exactly as it is.
maia_domain_route() {
  _tool=$1
  _dl=$(delivery)
  [ "$_dl" = none ] && return 0
  _dom=$(mail_domain)
  case "$_dl" in
  local) _tr=local: ;;
  *) _tr=$(next_hop_transport) ;;
  esac
  if [ "$_dl" = local ] && ! grep -q -x DB_INSTALL installer.tmpl; then
    warn "Maia's database is on another server, and the domain's transport, local:,"
    warn "is kept there: every Maia host that uses this database delivers $_dom to"
    warn "mailboxes of its own."
  fi
  _have=$(perl -MDBI -e '
    our ($dsn, $username, $password);
    do($ARGV[0] =~ m{^\.?/} ? $ARGV[0] : "./$ARGV[0]");
    my $dbh = DBI->connect($dsn, $username, $password, {PrintError => 0, RaiseError => 0})
      or do { print STDERR "$DBI::errstr\n"; exit 1 };
    my $row = $dbh->selectrow_arrayref("SELECT transport FROM maia_domains WHERE domain = ?", undef, "\@$ARGV[1]");
    defined $row or do { print STDERR ($dbh->errstr // ""), "\n"; exit 2 if !$dbh->err; exit 1 };
    print "=", ($row->[0] // ""), "\n";' maia.conf "$_dom" 2>&1)
  case "$?:$_have" in
  0:=*)
    _have=${_have#=}
    case "$_have" in
    ""|:)
      warn "the domain $_dom is in Maia's table already, with no transport. It is left as"
      warn "it is: Postfix takes no mail for it until one is set, on the domain's page in"
      warn "the web interface (Administration, Domains: $_tr)."
      ;;
    *) ok "the domain $_dom is in Maia's table already, with the transport $_have: left as it is" ;;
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
  if _err=$(perl -MDBI -e '
      our ($dsn, $username, $password);
      do($ARGV[0] =~ m{^\.?/} ? $ARGV[0] : "./$ARGV[0]");
      my $dbh = DBI->connect($dsn, $username, $password, {PrintError => 0, RaiseError => 0})
        or do { print "$DBI::errstr\n"; exit 1 };
      my $n = $dbh->do("UPDATE maia_domains SET transport = ? WHERE domain = ?", undef, $ARGV[2], "\@$ARGV[1]");
      defined $n && $n == 1 or do { print(($dbh->errstr // "no such domain"), "\n"); exit 1 };' maia.conf "$_dom" "$_tr" 2>&1); then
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
  echo "mailbox's address and password. The first administrator registers at its"
  echo "login.php?super=register, once logged in."
  echo
}

# maia_routing_summary: where filtered mail goes, for the end of the install
maia_routing_summary() {
  case "$(delivery)" in
  server)
    echo "Mail for $(mail_domain) is filtered here and sent on to $(tmpl NEXTHOP)"
    echo "(its transport in Maia's database: $(next_hop_transport))."
    ;;
  local)
    echo "Mail for $(mail_domain) is filtered here and delivered to mailboxes on this host:"
    echo "each system account's ~/Maildir. Mail programs read it over IMAP (ports 143"
    echo "and 993) or POP3 (110 and 995), and send mail through port 587, logged in"
    echo "with the account's name and password. Port 25 takes mail from other servers."
    echo
    mailboxes_summary
    ;;
  *) return 0 ;;
  esac
  echo "Postfix reads the domains it takes mail for, and where each one's mail goes,"
  echo "from Maia's database. Another domain is added, or a domain's transport changed,"
  echo "on its page in the web interface (Administration, Domains), with nothing to"
  echo "change in Postfix. A transport of local: delivers to this host's mailboxes;"
  echo "smtp:[mail.example.com]:25 sends the mail on to that server."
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

# tls_setup: the certificate and key are there. Those that installer.tmpl
# names (TLS_CERT, TLS_KEY) are used as they are. Otherwise a certificate
# for this host's full name, signed by itself, is made, unless there is one
# already: one that is there is never replaced. The key is root's, mode
# 600.
tls_setup() {
  _crt=$(tls_cert)
  _key=$(tls_key)
  if [ -n "${maia_tls_cert:-}" ]; then
    if [ -r "$_crt" ] && [ -r "$_key" ]; then
      ok "the certificate is Postfix's own, $_crt, its key $_key: kept"
      return 0
    fi
    fail "Postfix's own certificate and key are not there: $_crt, $_key"
    return 1
  fi
  if [ -n "$(tmpl TLS_CERT)" ]; then
    if [ -r "$_crt" ] && [ -r "$_key" ]; then
      ok "the certificate is $_crt, its key $_key (installer.tmpl)"
      return 0
    fi
    fail "installer.tmpl names a certificate and key that are not there: $_crt, $_key"
    return 1
  fi
  if [ -s "$_crt" ] && [ -s "$_key" ]; then
    ok "the certificate $_crt is there already: kept"
    return 0
  fi
  _fqdn=$(tmpl FQDN)
  install -d -m 755 "$(dirname "$_crt")" || return 1
  rm -f "$_crt" "$_key"
  # openssl's own configuration file is not on every system (NetBSD has
  # none), and LibreSSL's openssl has no -addext: this one has all it needs
  _cnf=$(mktemp) || return 1
  cat >"$_cnf" <<CNF
[req]
prompt = no
distinguished_name = dn
x509_extensions = ext
[dn]
CN = $_fqdn
[ext]
subjectAltName = DNS:$_fqdn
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
    echo "# submission port (587). The certificate and key are those of"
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
        # for every login (IMAP, POP3, and Postfix's on port 587)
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
# mail from mail programs on port 587 (submission): TLS first, then a login
# (checked by Dovecot), with no mail taken without one. The submission
# service is added to master.cf once, between "begin maia submission" and
# "end maia submission".
# ------------------------------------------- a mail setup this host has already
#
# Mailboxes on this host (DELIVERY=local) set up Postfix's delivery, its TLS
# certificate and port 587, and Dovecot. A host may have its own setup of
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
# Maia's installer did not write
dovecot_own_conf() {
  _oc="$(dovecot_conf_dir)/dovecot.conf"
  if [ -f "$_oc" ] && ! grep -q "^# Written by Maia's installer" "$_oc"; then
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
# pf_own_submission MASTERCF: whether master.cf has a submission service
# (port 587) of its own, outside Maia's
pf_own_submission() {
  [ -f "$1" ] || return 1
  awk '/^# begin maia submission/ { m = 1 }
       /^# end maia submission/ { m = 0; next }
       !m && $1 !~ /^#/ && $2 == "inet" && $1 ~ /(^|:)(submission|587)$/ { f = 1 }
       END { exit !f }' "$1"
}
# pf_comment_submission MASTERCF: the host's own submission service in
# master.cf commented out, with its -o lines
pf_comment_submission() {
  awk '/^# begin maia submission/ { m = 1 }
       /^# end maia submission/ { m = 0; print; next }
       !m && $1 !~ /^#/ && $2 == "inet" && $1 ~ /(^|:)(submission|587)$/ { c = 1; print "#" $0; next }
       c && /^[ \t]/ { print "#" $0; next }
       { c = 0; print }' "$1" >"$1.maia-new" && cat "$1.maia-new" >"$1" && rm -f "$1.maia-new"
}
# mail_setup_found POSTCONF: the host's own mail setup, one item a line,
# nothing when it has none (POSTCONF empty: no Postfix yet)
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
  pf_own_submission "$_mcf" && echo "a submission service (port 587) in $_mcf"
  return 0
}
# mail_setup_replace: whether the host's own mail setup is moved aside for
# Maia's (MAIL_SETUP=replace), rather than kept
mail_setup_replace() {
  [ "$(tmpl MAIL_SETUP)" = replace ]
}
# mail_setup_question: for the interactive install, with mailboxes on this
# host: what this host has of its own, and whether to keep it; sets
# mail_setup to keep or replace, or to nothing when there is nothing to ask
mail_setup_question() {
  mail_setup=
  _found=$(mail_setup_found "$(pf_postconf_path)")
  [ -n "$_found" ] || return 0
  warn "This host has a mail setup of its own, which mailboxes here would change:"
  echo "$_found" | sed 's/^/  /'
  echo "  k  keep them as they are: Maia sets up only what they leave to it"
  echo "  m  move them aside (each one kept beside itself as -save-<number>,"
  echo "     a service in master.cf commented out), and set up Maia's"
  ask "keep them (K), or move them aside (m)?"
  read -r _ans || _ans=
  case "$_ans" in
  [mM]*) mail_setup=replace ;;
  *) mail_setup=keep ;;
  esac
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
  if [ "${pf_keep_submission:-0}" != 1 ] && ! grep -q '^# begin maia submission' "$_mcf"; then
    cp -p "$_mcf" "$_mcf-save-$$"
    cat >>"$_mcf" <<'SUBMISSION'
#
# begin maia submission
#
submission inet n       -       n       -       -       smtpd
    -o syslog_name=postfix/submission
    -o smtpd_tls_security_level=encrypt
    -o smtpd_sasl_auth_enable=yes
    -o smtpd_sasl_type=dovecot
    -o smtpd_sasl_path=private/auth
    -o smtpd_tls_auth_only=yes
    -o smtpd_client_restrictions=permit_sasl_authenticated,reject
    -o smtpd_relay_restrictions=permit_sasl_authenticated,reject
#
# end maia submission
#
SUBMISSION
  fi
  if [ "${pf_keep_delivery:-0}" != 1 ]; then
    ok "Postfix delivers to ~/Maildir"
  fi
  if [ "${pf_keep_submission:-0}" != 1 ]; then
    ok "Postfix takes mail from mail programs on port 587, with a login"
  fi
}

# maia_auth_imap FILE: the web interface's logins (config.php, FILE) checked
# by Dovecot on this host, over IMAP: a mailbox's address and password log
# in to Maia, which makes its account on the first login
maia_auth_imap() {
  perl -i -p -e '
    s/^(\s*\$auth_method\s*=\s*)"internal";/$1"imap";/;
    s/^(\s*\$auth_imap_host\s*=\s*)"localhost";/$1"127.0.0.1";/;' "$1"
  grep -q '^[[:space:]]*\$auth_method[[:space:]]*=[[:space:]]*"imap";' "$1"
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
    # port 587 checks its logins with Dovecot, by a socket in Postfix's
    # queue folder
    _qa="$($1 -h queue_directory)/private/auth"
    if ! doveconf -n 2>/dev/null | grep -q "unix_listener $_qa "; then
      warn "Dovecot's configuration has no login service for Postfix, which port 587"
      warn "checks logins with: to have one, add this to $_own_dc, and restart Dovecot:"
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
  # firewalld, where it runs (the RHEL family): the mail programs' ports
  if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    for _s in submission imap imaps pop3 pop3s; do
      firewall-cmd --permanent --add-service "$_s" >/dev/null
    done
    firewall-cmd --reload >/dev/null
    ok "firewalld lets the mail programs' ports through (submission, imap, imaps, pop3, pop3s)"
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
  grep -q '^DB_INSTALL' installer.tmpl 2>/dev/null && return 0
  [ -f maia.conf ] || return 0
  while :; do
    stage "Checking the connection to the database on $(sed -n 's/^DBSERVER=//p' installer.tmpl)"
    if _err=$(db_try maia.conf); then
      ok "the database details reach the database"
      db_tables_ready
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

# db_details_again: the database server, name, user and password asked for
# again (Enter keeps each as it is), written to installer.tmpl, and the
# working copies of the configuration made again from it (process-changes.sh)
db_details_again() {
  for _k in DBSERVER DBNAME DBUSER; do
    _v=$(sed -n "s/^$_k=//p" installer.tmpl)
    case "$_k" in
    DBSERVER) _q="the database server (name or address)" ;;
    DBNAME) _q="the database's name" ;;
    DBUSER) _q="the database user" ;;
    esac
    ask "Enter $_q [$_v]:"
    read -r _new || _new=
    [ -n "$_new" ] && _v=$_new
    grep -v "^$_k=" installer.tmpl >installer.tmpl.new
    echo "$_k=$_v" >>installer.tmpl.new
    cat installer.tmpl.new >installer.tmpl
  done
  stty -echo 2>/dev/null
  ask "Enter the database user's password [as it was]:"
  read -r _new || _new=
  stty echo 2>/dev/null
  echo
  if [ -n "$_new" ]; then
    grep -v '^MAIAPASS=' installer.tmpl >installer.tmpl.new
    echo "MAIAPASS=$_new" >>installer.tmpl.new
    cat installer.tmpl.new >installer.tmpl
  fi
  rm -f installer.tmpl.new
  process-changes.sh >/dev/null 2>&1 || warn "process-changes.sh could not make the configuration again"
}

# upgrade_if_installed "$@": when Maia is installed on this host already, it
# is upgraded instead of installed over (upgrade/maia-upgrade.sh, see
# docs/upgrade.txt), and the installer ends there. The upgrade installs what
# is missing with this installer's package lines (MAIA_INSTALLER).
#
# The installer's one option, --fresh (or MAIA_INSTALL_FRESH=1), starts over
# instead: what Maia has here is moved aside and its database cleared, once
# that is confirmed (maia-upgrade.sh --fresh, upgrade/fresh.sh), and the
# installer goes on as on a new host.
upgrade_if_installed() {
  _fresh=${MAIA_INSTALL_FRESH:-0}
  for _a in "$@"; do
    case "$_a" in
    --fresh) _fresh=1 ;;
    *)
      fail "unknown option: $_a (the installer's only option is --fresh, see docs/upgrade.txt)"
      exit 2
      ;;
    esac
  done
  if [ "$_fresh" = 1 ]; then
    sh ./upgrade/maia-upgrade.sh --fresh || exit 1
    return 0
  fi
  if sh ./upgrade/maia-upgrade.sh --installed; then
    echo "(To start over instead, as on a new host, run this installer with --fresh:"
    echo "see \"Starting over\" in docs/upgrade.txt.)"
    MAIA_INSTALLER=$(basename "$0" .sh) sh ./upgrade/maia-upgrade.sh
    exit $?
  fi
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
# such a package is installed (without --fresh, which clears them once
# confirmed). FreeBSD's installers ask first; Debian's and Ubuntu's once
# installer.tmpl is written.
db_conflict_check() {
  if [ "$(uname)" != FreeBSD ]; then
    grep -q -x DB_INSTALL installer.tmpl 2>/dev/null || return 0
  fi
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
    echo "  - run this installer again with --fresh: it lists the databases there and,"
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
  if ! fetch_url "https://github.com/composer/composer/releases/download/$composer_version/composer.phar" \
      "$_work/composer.phar"; then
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
  if ! ( cd "$_work/project" && COMPOSER_ALLOW_SUPERUSER=1 COMPOSER_NO_INTERACTION=1 \
           COMPOSER_NO_AUDIT=1 COMPOSER_HOME="$_work/home" COMPOSER_CACHE_DIR="$_work/cache" \
           "$_php" ../composer.phar --no-plugins install --no-dev --prefer-source \
             --no-scripts --no-progress ) >"$_work/log" 2>&1; then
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
