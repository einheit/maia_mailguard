# upgrade/rescue-db.sh: the logins to the database that --rescue uses
# (upgrade/rescue.sh, which reads this file), in this order:
#
#   1. Maia's own, from its configuration: maia.conf, else the web
#      interface's config.php, else installer.tmpl (or what an earlier
#      rescue left for the new install). With it, --rescue sees
#      whether Maia's database is in order, and can empty it, with no
#      administrator's login at all. MySQL, MariaDB and PostgreSQL.
#   2. The database server's root, on this host, as the installers log in:
#      without a password (the Unix socket, or root's ~/.my.cnf), or with
#      installer.tmpl's ROOTPASS.
#   3. Where neither works, and someone is there to ask, an administrator's
#      account and password (frontend/ask-login.sh).
#
# Passwords go to the client programs in option files or the environment,
# not on the command line, where ps shows them.

rescue_record=/var/backups/maia-rescue-database

# ---------------------------------------------------------- the server's root

# rescue_cnf_write FILE USER PASSWORD [HOST PORT SOCKET]: an option file for
# MySQL's and MariaDB's client programs
rescue_cnf_write() {
    ( umask 077
      {
          echo '[client]'
          printf 'user="%s"\n' "$(printf '%s' "$2" | sed 's/\\/\\\\/g; s/"/\\"/g')"
          printf 'password="%s"\n' "$(printf '%s' "$3" | sed 's/\\/\\\\/g; s/"/\\"/g')"
          [ -z "${4:-}" ] || printf 'host="%s"\n' "$4"
          [ -z "${5:-}" ] || printf 'port=%s\n' "$5"
          [ -z "${6:-}" ] || printf 'socket="%s"\n' "$6"
      } >"$1" )
}

rescue_cnf=; admin_typed=0
_rp=$(sed -n 's/^ROOTPASS=//p' installer.tmpl 2>/dev/null | tail -n 1)
if [ -n "$_rp" ]; then
    rescue_cnf=$tmp/rescue-root.cnf
    rescue_cnf_write "$rescue_cnf" root "$_rp"
fi
# rescue_root PROGRAM ARG...: runs a client program as the server's root, or
# as the administrator whose login was typed (for that one, HOME is a folder
# with no .my.cnf, which would be read after the option file, and count)
rescue_root() {
    _p=$1
    shift
    if [ "$admin_typed" = 1 ]; then
        ( HOME=$tmp; export HOME; "$_p" --defaults-extra-file="$rescue_cnf" "$@" )
    elif [ -n "$rescue_cnf" ]; then
        "$_p" --defaults-extra-file="$rescue_cnf" "$@"
    else
        "$_p" -u root "$@"
    fi
}
rescue_sql() {
    rescue_root db_client -N -B -e "$1" </dev/null 2>/dev/null
}
rescue_login() {
    [ "$(rescue_sql 'SELECT 1')" = 1 ]
}
# rescue_answers: the server here answers, whether or not it lets root in
rescue_answers() {
    _ans=$(rescue_root db_client -N -B -e 'SELECT 1' </dev/null 2>&1) && return 0
    case "$_ans" in
    *"Access denied"* | *"is not allowed to connect"* | *"ERROR 1045"* | *"ERROR 1698"*) return 0 ;;
    esac
    return 1
}

# ----------------------------------------------------- Maia's own login

# rescue_db_from FILE: the database that FILE names, as db_driver, db_host,
# db_port, db_socket, db_db, db_user and db_pass. Status 1 where it names none.
# FILE is a maia.conf, a config.php, an installer.tmpl, or the login that an
# earlier rescue wrote down for the new install (rescue_record), in the same
# form.
rescue_db_from() {
    [ -f "$1" ] || return 1
    db_driver=; db_host=; db_port=; db_socket=; db_db=; db_user=; db_pass=
    perl -e '
        my ($file) = @ARGV;
        my %a;
        if ($file =~ /\.php$/) {
            open(my $f, "<", $file) or exit 1;
            my %v;
            while (<$f>) {
                next unless /^\s*\$(maia_sql_dsn|maia_dbuser|maia_dbuser_pass)\s*=\s*(["\x27])(.*)\2\s*;/;
                my ($n, $v) = ($1, $3);
                $v =~ s/\\([\\\x27"])/$1/g;
                $v{$n} = $v;
            }
            my $dsn = $v{maia_sql_dsn} // "";
            if ($dsn =~ m{^(\w+)://([^:/]*):(.*)@(?:tcp\()?([^:/()]*)(?::(\d+))?\)?/(\w+)}) {
                @a{qw(driver user pass host port db)} = ($1, $2, $3, $4, $5, $6);
            } elsif ($dsn =~ /^(\w+):(.*)$/) {
                $a{driver} = $1;
                my %p = map { /^([^=]+)=(.*)$/ ? (lc($1), $2) : () } split(/;/, $2);
                @a{qw(host port db socket)} = @p{qw(host port dbname unix_socket)};
                @a{qw(user pass)} = @v{qw(maia_dbuser maia_dbuser_pass)};
            } else { exit 1 }
        } elsif ($file =~ /(?:\.tmpl|maia-rescue-database)$/) {
            open(my $f, "<", $file) or exit 1;
            my %v;
            while (<$f>) { chomp; $v{$1} //= $2 if /^(\w+)=(.*)$/ }
            @a{qw(driver host port db user pass)} = ($v{DBTYPE} || "mysql", @v{qw(DBSERVER DBPORT DBNAME DBUSER MAIAPASS)});
        } else {
            our ($dsn, $username, $password);
            do $file;
            my ($driver, $rest) = ($dsn // "") =~ /^dbi:(\w+)(?:\([^)]*\))?:(.*)$/i or exit 1;
            $a{driver} = $driver;
            if ($rest =~ /=/) {
                my %p = map { /^([^=]+)=(.*)$/ ? (lc($1), $2) : () } split(/;/, $rest);
                $a{db} = $p{database} // $p{dbname} // $p{db};
                @a{qw(host port)} = @p{qw(host port)};
                $a{socket} = $p{mysql_socket} // $p{mariadb_socket};
            } else {
                @a{qw(db host port)} = split(/:/, $rest);
            }
            @a{qw(user pass)} = ($username, $password);
        }
        exit 1 if ($a{db} // "") eq "";
        $a{driver} = lc $a{driver};
        $a{driver} = "mysql" if $a{driver} =~ /^(?:mysqli|mariadb)$/;
        $a{driver} = "pgsql" if $a{driver} =~ /^(?:pg|postgres\w*)$/;
        for my $n (qw(driver host port socket db user pass)) {
            (my $v = $a{$n} // "") =~ s/\x27/\x27\\\x27\x27/g;
            print "db_$n=\x27$v\x27\n";
        }' "$1" >"$tmp/rescue-db" 2>/dev/null || return 1
    . "$tmp/rescue-db"
    return 0
}

# rescue_maia SQL: SQL with Maia's own login, in Maia's database: its rows,
# with a tab between the columns. (HOME: as in rescue_root.)
rescue_maia() {
    if [ "$db_driver" = pgsql ]; then
        ( PGPASSWORD=$db_pass; PGCONNECT_TIMEOUT=10; export PGPASSWORD PGCONNECT_TIMEOUT
          psql -X -A -t -q -F "$(printf '\t')" ${db_host:+-h "$db_host"} ${db_port:+-p "$db_port"} \
              -U "$db_user" -d "$db_db" -c "$1" </dev/null )
    else
        ( HOME=$tmp; export HOME
          db_client --defaults-extra-file="$tmp/rescue-maia.cnf" -N -B -e "$1" "$db_db" </dev/null )
    fi 2>"$tmp/rescue-maia-said"
}
# rescue_maia_login: whether Maia's login works, as rescue_db_from has it
rescue_maia_login() {
    [ -n "$db_db" ] && [ -n "$db_user" ] || return 1
    case "$db_driver" in
    mysql) rescue_cnf_write "$tmp/rescue-maia.cnf" "$db_user" "$db_pass" "$db_host" "$db_port" "$db_socket" ;;
    pgsql) command -v psql >/dev/null 2>&1 || return 1 ;;
    *) return 1 ;;
    esac
    [ "$(rescue_maia 'SELECT 1')" = 1 ]
}
# rescue_db_local: the database is on this host
rescue_db_local() {
    case "$db_host" in
    "" | localhost | 127.0.0.1 | ::1 | /* | "$(hostname)" | "$(hostname -s 2>/dev/null)") return 0 ;;
    esac
    return 1
}
# rescue_db_find: the database Maia uses, and whether its login works
# (maia_login), from the first file whose login does; where none does, the
# first that names one. db_from is that file.
rescue_db_find() {
    maia_login=0; db_from=
    for _c in "$conf_dir/maia.conf" /usr/local/etc/maia/maia.conf "$web_dir/config.php" "$rescue_record" installer.tmpl; do
        rescue_db_from "$_c" || continue
        _first=0
        [ -n "$db_from" ] || { _first=1; db_from=$_c; cp "$tmp/rescue-db" "$tmp/rescue-db-first"; }
        # (another host's is not looked at here: --rescue leaves it as it is)
        rescue_db_local || break
        if rescue_maia_login; then
            maia_login=1
            db_from=$_c
            break
        fi
        # (why, as the client says it)
        [ "$_first" = 0 ] || cp "$tmp/rescue-maia-said" "$tmp/rescue-db-why" 2>/dev/null
    done
    if [ "$maia_login" = 0 ]; then
        db_driver=mysql; db_host=; db_port=; db_socket=; db_db=; db_user=; db_pass=
        # shellcheck source=/dev/null
        [ -n "$db_from" ] && . "$tmp/rescue-db-first"
        : "${db_db:=maia}" "${db_user:=maia}"
    fi
    return 0
}

# ------------------------------------------------ what Maia's database holds

# rescue_tables: the tables that Maia's schema makes, for this database, and
# SpamAssassin's record of senders (TxRep), which the installers make there
rescue_schema() { if [ "$db_driver" = pgsql ]; then echo files/maia-pgsql.sql; else echo files/maia-mysql.sql; fi; }
rescue_tables() {
    sed -n 's/^[[:space:]]*[Cc][Rr][Ee][Aa][Tt][Ee][[:space:]][[:space:]]*[Tt][Aa][Bb][Ll][Ee][[:space:]][[:space:]]*\([A-Za-z0-9_]*\).*/\1/p' \
        "$(rescue_schema)" | tr 'A-Z' 'a-z'
}
# rescue_tables_there: the tables that are in the database, one a line
rescue_tables_there() {
    if [ "$db_driver" = pgsql ]; then
        rescue_maia "SELECT tablename FROM pg_tables WHERE schemaname = current_schema()"
    else
        rescue_maia "SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE()"
    fi
}
# rescue_db_state: with Maia's login: db_size, in MB, and db_state, which is
#   current    this version's layout
#   older      an earlier version's, which maiadbtool.pl can bring up to date
#   whole      every table of Maia's is there; the layout could not be looked
#              at (a Perl module that maiadbtool.pl needs is missing, say)
#   empty      none of Maia's tables is there
#   damaged    anything else: tables are missing, or cannot be brought up to
#              date. What maiadbtool.pl said is in $tmp/rescue-layout.
rescue_db_state() {
    if [ "$db_driver" = pgsql ]; then
        db_size=$(rescue_maia "SELECT round(COALESCE(sum(pg_total_relation_size(c.oid)), 0) / 1048576.0, 1)
            FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE c.relkind = 'r' AND n.nspname = current_schema()")
    else
        db_size=$(rescue_maia "SELECT ROUND(COALESCE(SUM(DATA_LENGTH + INDEX_LENGTH), 0) / 1048576, 1)
            FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE()")
    fi
    rescue_tables | sort -u >"$tmp/rescue-tables"
    rescue_tables_there | tr 'A-Z' 'a-z' | sort -u >"$tmp/rescue-tables-there"
    _all=$(wc -l <"$tmp/rescue-tables" | tr -d ' ')
    _has=$(comm -12 "$tmp/rescue-tables" "$tmp/rescue-tables-there" | wc -l | tr -d ' ')
    : >"$tmp/rescue-layout"
    if [ "$_has" = 0 ]; then db_state=empty; return 0; fi
    rescue_layout --check-layout >"$tmp/rescue-layout-said" 2>&1
    _ls=$?
    # (without the date and the program's name before each line)
    sed 's/^[0-9-]* [0-9:]* .*\[maiadbtool\] //' "$tmp/rescue-layout-said" >"$tmp/rescue-layout"
    case $_ls in
    0) db_state=current ;;
    2) if grep -q 'upgrade-layout would make these changes' "$tmp/rescue-layout"; then db_state=older; else db_state=damaged; fi ;;
    *) db_state=damaged ;;
    esac
    # (maiadbtool.pl did not come as far as the layout)
    if [ "$db_state" = damaged ] && [ "$_has" = "$_all" ] \
            && grep -q -e "Can't locate" -e "Can't connect to the Maia database" -e 'install_driver' "$tmp/rescue-layout"; then
        db_state=whole
    fi
    return 0
}
# rescue_layout OPTION: this version's maiadbtool.pl on Maia's database, with
# Maia's login. (It reads maia.conf, which may be gone, or another file's
# login may be the one that works: it gets one of its own.)
rescue_layout() {
    rescue_conf
    sed "s|$conf_dir/maia.conf|$tmp/rescue-maia.conf|g" "$scripts_src/maiadbtool.pl" >"$tmp/rescue-dbtool.pl"
    perl "$tmp/rescue-dbtool.pl" "$1"
}
rescue_conf() {
    ( umask 077
      DB_HOST=$db_host DB_PORT=$db_port DB_SOCKET=$db_socket DB_DB=$db_db DB_USER=$db_user DB_PASS=$db_pass DB_DRIVER=$db_driver \
      perl -e '
        my %e = map { lc($_) => $ENV{"DB_$_"} } qw(HOST PORT SOCKET DB USER PASS DRIVER);
        my @p = $e{driver} eq "pgsql" ? ("dbname=$e{db}") : ("database=$e{db}");
        push @p, "host=$e{host}" if $e{host} ne "";
        push @p, "port=$e{port}" if $e{port} ne "";
        push @p, "mysql_socket=$e{socket}" if $e{socket} ne "" && $e{driver} eq "mysql";
        my %c = (dsn => "DBI:" . ($e{driver} eq "pgsql" ? "Pg" : "mysql") . ":" . join(";", @p),
                 username => $e{user}, password => $e{pass});
        for (sort keys %c) { (my $v = $c{$_}) =~ s/([\\\x27])/\\$1/g; print "\$$_ = \x27$v\x27;\n" }
        print "1;\n"' >"$tmp/rescue-maia.conf" )
}
# rescue_load: Maia's tables, loaded into its database, which has none, for a
# Maia that stays on this host (a new install loads them itself)
rescue_load() {
    rescue_conf
    printf '$template_dir = "%s/";\n1;\n' "$templates_dir" >>"$tmp/rescue-maia.conf"
    if [ "$db_driver" = pgsql ]; then _ls=files/maia-pgsql.sql
    elif [ "$OS" = freebsd ]; then _ls=files/maia-mysql-freebsd.sql
    else _ls=files/maia-mysql-linux.sql; fi
    [ -f "$_ls" ] || _ls=files/maia-mysql.sql
    db_load_tables "$tmp/rescue-maia.conf" "$_ls"
}
# rescue_dump FILE: a dump of Maia's database, with Maia's login or, where
# that does not work, the server's root. Status 1 when there is none.
rescue_dump() {
    if [ "$db_driver" = pgsql ]; then
        command -v pg_dump >/dev/null 2>&1 || { fail "pg_dump is not on this host"; return 1; }
        PGPASSWORD=$db_pass pg_dump ${db_host:+-h "$db_host"} ${db_port:+-p "$db_port"} -U "$db_user" "$db_db" >"$1" || return 1
    else
        _tool=
        for _t in mariadb-dump mysqldump; do command -v "$_t" >/dev/null 2>&1 && { _tool=$_t; break; }; done
        [ -n "$_tool" ] || { fail "neither mariadb-dump nor mysqldump is on this host"; return 1; }
        if [ "$server_login" = 1 ]; then
            rescue_root "$_tool" --single-transaction --routines "$db_db" >"$1" || return 1
        else
            # (--no-tablespaces: those take a right that Maia's account has not)
            ( HOME=$tmp; export HOME
              "$_tool" --defaults-extra-file="$tmp/rescue-maia.cnf" --single-transaction --no-tablespaces "$db_db" ) >"$1" || return 1
        fi
    fi
    chmod 600 "$1"
}

# ------------------------------------------------ Maia's database, made anew

# rescue_wipe: Maia's tables, and SpamAssassin's among them, dropped with
# Maia's own login: its database and its account stay. Other tables there
# stay too, and are named. Status 1 when one of Maia's is still there.
rescue_wipe() {
    { cat "$tmp/rescue-tables"; echo txrep; } | sort -u >"$tmp/rescue-wipe"
    rescue_tables_there | sort -u >"$tmp/rescue-tables-there"
    _drop=$(while read -r _t; do
        _l=$(printf '%s' "$_t" | tr 'A-Z' 'a-z')
        grep -q -x -F "$_l" "$tmp/rescue-wipe" && echo "$_t"
    done <"$tmp/rescue-tables-there")
    if [ "$db_driver" = pgsql ]; then
        _q=$(for _t in $_drop; do printf 'DROP TABLE IF EXISTS "%s" CASCADE; ' "$_t"; done
            sed -n 's/^CREATE \(OR REPLACE \)*FUNCTION[[:space:]][[:space:]]*\([a-z_]*\).*/DROP FUNCTION IF EXISTS \2 CASCADE;/p' files/maia-pgsql.sql)
        rescue_maia "SET client_min_messages TO warning; $_q" >/dev/null || return 1
    else
        _q=$(for _t in $_drop; do printf 'DROP TABLE IF EXISTS `%s`; ' "$_t"; done)
        rescue_maia "SET FOREIGN_KEY_CHECKS = 0; $_q" >/dev/null || return 1
    fi
    rescue_tables_there | tr 'A-Z' 'a-z' | sort -u >"$tmp/rescue-tables-there"
    [ -z "$(comm -12 "$tmp/rescue-wipe" "$tmp/rescue-tables-there")" ] || return 1
    wipe_left=$(tr '\n' ' ' <"$tmp/rescue-tables-there" | sed 's/ $//')
    return 0
}

# rescue_make: Maia's database and its account made on the server here with
# the administrator's login that was typed, which the installer that follows
# has not: it finds an empty database, and loads Maia's tables. The account
# keeps the password it had, where that is known, else it gets a new one. With
# "account" the database is there, and only the account is set right.
# Status 1 when Maia's login does not work after it.
rescue_make() {
    if [ -z "$db_pass" ]; then
        db_pass=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
    fi
    db_host=localhost; db_port=; db_socket=
    _mu=$(rescue_quote "$db_user"); _md=$(rescue_ident "$db_db")
    _mp=$(rescue_quote "$(printf '%s' "$db_pass" | sed 's/\\/\\\\/g')")
    [ "${1:-}" = account ] \
        || rescue_sql "CREATE DATABASE IF NOT EXISTS $_md CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci" >/dev/null || return 1
    # (from this host: a server with accounts for no host has an entry for
    # localhost that would come before one for every host)
    for _mh in localhost %; do
        rescue_sql "CREATE USER IF NOT EXISTS $_mu@'$_mh' IDENTIFIED BY $_mp; ALTER USER $_mu@'$_mh' IDENTIFIED BY $_mp;
            GRANT CREATE, DROP, ALTER, SELECT, INSERT, UPDATE, DELETE ON $_md.* TO $_mu@'$_mh'" >/dev/null || return 1
    done
    rescue_maia_login
}

# ------------------------------------- what the new install is told of it

# The login that the new install uses, where Maia's database was kept, or is
# there and empty: frontend/questions.sh reads it, and asks for none; an
# unattended install's installer.tmpl gets it in place of DB_INSTALL. For
# root alone, as it has the password. It goes once an install has used it
# (db_reachable, in installer-lib.sh).
# rescue_record_write STATE: kept, or empty. Status 1 when the installer could
# not use it: installer.tmpl takes no password with a space in it.
rescue_record_write() {
    case "$db_pass$db_user$db_db" in *[[:space:]]*) return 1 ;; esac
    ( umask 077
      {
          echo "# Maia's database on this host, which rescue mode left for the new install"
          echo "STATE=$1"
          echo "DBSERVER=${db_host:-localhost}"
          echo "DBTYPE=$db_driver"
          [ -z "$db_port" ] || echo "DBPORT=$db_port"
          echo "DBNAME=$db_db"
          echo "DBUSER=$db_user"
          # (not echo, which reads a backslash in some shells)
          printf 'MAIAPASS=%s\n' "$db_pass"
      } >"$rescue_record" )
}
# rescue_tmpl: unattended: installer.tmpl, with DB_INSTALL in it, uses that
# database, and the new install makes none
rescue_tmpl() {
    grep -q -x DB_INSTALL installer.tmpl || return 0
    ( umask 077
      {
          sed -e '/^DB_INSTALL$/d' -e '/^DBSERVER=/d' -e '/^DBTYPE=/d' -e '/^DBPORT=/d' -e '/^DBNAME=/d' \
              -e '/^DBUSER=/d' -e '/^MAIAPASS=/d' -e '/^DB_LOAD_TABLES=/d' -e '/^DB_KEPT=/d' \
              -e '/^PARTS=/s/database//' installer.tmpl
          grep -e '^DB' -e '^MAIAPASS=' "$rescue_record"
          echo "DB_KEPT=yes"
          grep -q '^STATE=empty' "$rescue_record" && echo "DB_LOAD_TABLES=yes"
          :
      } >installer.tmpl.new ) && cat installer.tmpl.new >installer.tmpl
    _st=$?
    rm -f installer.tmpl.new
    return "$_st"
}
