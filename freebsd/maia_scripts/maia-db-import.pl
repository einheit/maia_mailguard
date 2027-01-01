#!/usr/local/bin/perl
# maia-db-import.pl: copies what an old Maia database holds into the one that
# maia.conf names here. ./install --import and --import-db run it; by itself,
# it also moves a Maia from MySQL or MariaDB to PostgreSQL, or back.
#
#   maia-db-import.pl --report [--dump FILE] [--source-only]
#       Looks at both, and changes nothing: "report NAME=VALUE" lines. With
#       --source-only at the old one alone: maia.conf is not needed then.
#   maia-db-import.pl --copy [--dump FILE] [--replace] [--sa-user NAME]
#                     [--keep-routes]
#       Copies everything. A new database, with nothing in it but what Maia's
#       tables came with, is filled; one with accounts or mail of its own only
#       with --replace, which drops them.
#   --config FILE
#       maia.conf is there, and not at /usr/local/etc/maia-mailguard/maia.conf.
#
# The old database is a server that answers, MySQL 5.0 or later (or MariaDB) or
# PostgreSQL 8.1 or later, or a dump of maia-export's (--dump). How to reach the
# server is read from standard input, a line each, as maia-export writes it: a
# name, a tab, and the value, of type (mysql or pgsql), host, port, name, user
# and password. It is only read from.
#
# The new one may be of the other kind. It has to have Maia's tables already, in
# the current layout. Rows are copied, not a dump loaded: today's clients cannot
# make one of a server that old, and what they load would have the old layout.
# The old one may have any layout from that of Maia 1.0.2a (schema version 9)
# on. Mail and addresses that are text there and bytes here are converted the
# way maiadbtool.pl --upgrade-layout does it (docs/database-layout.txt).
#
# Kept from the new database: its languages and themes; the settings that say
# where things are here (the template files, the web interface's address, the
# mail server that rescued mail goes back through, the key file); and the names
# of SpamAssassin rules that the old one does not know.
#
# --sa-user NAME: SpamAssassin's Bayes data and its record of senders (TxRep)
# are filed under the account that maiad ran as, vscan, amavis or maia. The one
# with the most in it goes by NAME then, for a SpamAssassin that looks for that
# (bayes_sql_override_username).
#
# --keep-routes: a domain that has a transport of its own in the new database
# keeps it. Domains that only the new one had go, and are named.
#
# All of it happens in one transaction: it is done completely, or not at all. A
# new database with tables that have none (MyISAM) is refused therefore.
# Nothing else may use the new database meanwhile: stop maiad, the web
# interface and the jobs of cron.
#
# Exit status: 0 done; 2 done, but rows were left out, each kind named; 1
# failed, nothing changed; 3 a database could not be reached.
use strict;
use warnings;
use DBI;
use Encode ();
use Getopt::Long ();

$| = 1;

my %opt;
my $config_file = "/usr/local/etc/maia-mailguard/maia.conf";
Getopt::Long::GetOptions(\%opt, 'report', 'copy', 'replace', 'dump=s', 'sa-user=s', 'config=s', 'source-only', 'keep-routes', 'help|h') or usage(1);
usage(0) if $opt{help};
usage(1) if @ARGV || !($opt{report} xor $opt{copy}) || (($opt{replace} || $opt{'keep-routes'} || defined $opt{'sa-user'}) && !$opt{copy})
    || ($opt{'source-only'} && !$opt{report});
$config_file = $opt{config} if defined $opt{config};

sub usage {
    my ($status) = @_;
    my $text = "usage: maia-db-import.pl --report [--dump FILE] [--source-only] [--config FILE]\n"
             . "       maia-db-import.pl --copy [--dump FILE] [--replace] [--sa-user NAME] [--keep-routes] [--config FILE]\n"
             . "       (how to reach the old server is read from standard input)\n";
    if ($status) { print STDERR $text; } else { print $text; }
    exit $status;
}
sub say_log { print STDERR "maia-db-import: @_\n"; }
sub report  { my ($name, $value) = @_; $value = '' unless defined $value; $value =~ s/\s*\n\s*/ /g; print "report $name=$value\n" if $opt{report}; }
sub grouped { my ($n) = @_; 1 while $n =~ s/^(\d+)(\d{3})/$1,$2/; return $n; }
# stop STATUS WORD TEXT: what is in the way
sub stop {
    my ($status, $word, $text) = @_;
    $text =~ s/\s+\z//;
    if ($opt{report}) { report('status', $word); report('error', $text); } else { say_log($text); }
    exit $status;
}

# Maia's tables, as files/maia-mysql-linux.sql, maia-mysql-freebsd.sql and
# maia-pgsql.sql make them
my @maia_tables = qw(users mailaddr wblist policy maia_config maia_languages maia_users maia_domains
    maia_domain_admins maia_stats maia_mail maia_mail_recipients maia_viruses maia_virus_aliases
    maia_viruses_detected maia_sa_rules maia_sa_rules_triggered maia_banned_attachments_found
    maia_stats_history maia_themes maia_tokens schema_info awl bayes_expire bayes_global_vars
    bayes_seen bayes_token bayes_vars);

# What an old Maia has to have: see layout_too_old() in maiadbtool.pl.
my @old_enough = (['maia_users', 'theme_id'], ['maia_mail_recipients', 'token'], ['maia_config', 'id']);
# Tables that are not copied row by row
my %own = map { $_ => 1 } qw(schema_info maia_languages maia_themes maia_config);
# The settings that say where things are here
my @kept_settings = qw(id key_file reminder_template_file newuser_template_file reminder_login_url smtp_server smtp_port);

# --- the values ---------------------------------------------------------------------
# One character for each byte, as MySQL's latin1 has it: Windows' cp1252, with
# the five codes it leaves open as they are.
my @cp1252 = map { my $c = Encode::decode('cp1252', chr($_)); $c eq "\x{fffd}" ? chr($_) : $c } 0 .. 255;
my %byte_of;
$byte_of{ $cp1252[$_] } = chr($_) for 0 .. 255;

# bytes_of VALUE ENCODING: the bytes that maiad once sent, from what a text
# column holds. A utf8 column holds either one character for each of them or,
# where it has a character that latin1 lacks, UTF-8 as it was.
sub bytes_of {
    my ($value, $encoding) = @_;
    return $value if $encoding !~ /^utf8/ || $value !~ /[\x80-\xff]/;
    my $copy = $value;
    my $text = eval { Encode::decode('UTF-8', $copy, Encode::FB_CROAK()) };
    return $value unless defined $text;
    if ($encoding eq 'utf8pg') {
        # (PostgreSQL has no cp1252 in between.)
        return $value if $text =~ /[^\x00-\xff]/;
        return Encode::encode('iso-8859-1', $text);
    }
    my $bytes = '';
    for my $c (split //, $text) {
        return $value unless exists $byte_of{$c};
        $bytes .= $byte_of{$c};
    }
    return $bytes;
}
# text_of BYTES: as characters: UTF-8 where they are that, and otherwise one
# character for each.
sub text_of {
    my ($bytes) = @_;
    return $bytes unless $bytes =~ /[\x80-\xff]/;
    my $copy = $bytes;
    my $text = eval { Encode::decode('UTF-8', $copy, Encode::FB_CROAK()) };
    return defined $text ? $text : join('', map { $cp1252[ord $_] } split //, $bytes);
}

my %notes;    # what had to be changed on the way: text => how often
# fitted VALUE FROM TO: a value of the old column FROM, for the new column TO
sub fitted {
    my ($value, $from, $to) = @_;
    $value =~ s/ +\z// if defined $value && $from->{padded};
    if (!defined $value) {
        return undef if $to->{null};
        return defined $to->{default} ? $to->{default}
             : $to->{kind} eq 'number' ? 0
             : $to->{kind} eq 'date'   ? '1970-01-01 00:00:01'
             :                           '';
    }
    if ($to->{kind} eq 'bytes') {
        my $bytes = bytes_of($value, $from->{encoding});
        if ($to->{length} && length($bytes) > $to->{length}) {
            $notes{"$to->{label}: cut to $to->{length} bytes"}++;
            $bytes = substr($bytes, 0, $to->{length});
        }
        return $bytes;
    }
    if ($to->{kind} eq 'text') {
        my $text = text_of(bytes_of($value, $from->{encoding}));
        $text =~ tr/\0//d;
        if ($to->{length} && length($text) > $to->{length}) {
            $notes{"$to->{label}: cut to $to->{length} characters"}++;
            $text = substr($text, 0, $to->{length});
        }
        return $to->{narrow} ? join('', map { exists $byte_of{$_} ? $byte_of{$_} : '?' } split //, $text) : Encode::encode('UTF-8', $text);
    }
    if ($to->{kind} eq 'number') {
        return $value if $value =~ /^[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?\z/;
        $notes{"$to->{label}: not a number, taken as 0"}++;
        return $to->{null} ? undef : 0;
    }
    # a date, or a date and time; without fractions and a time zone's name
    if ($value =~ /^(\d{4})-(\d\d)-(\d\d)(?:[ T](\d\d:\d\d:\d\d))?/ && $1 > 0 && $2 > 0 && $3 > 0) {
        return defined $4 ? "$1-$2-$3 $4" : "$1-$2-$3";
    }
    # (MySQL's 0000-00-00)
    return $to->{null} ? undef : '1970-01-01 00:00:01';
}

# --- the old database: a server ----------------------------------------------------------
# A source has: about(NAME) the server's version and the like, tables() what is
# there, {NAME}{COLUMN} = {encoding, padded}, and each(\&HANDLER), which calls
# HANDLER->(TABLE, \@COLUMNS, \@ROW) for every row, a table after the other.
my %wanted_facts;
sub read_facts {
    while (my $line = <STDIN>) {
        $line =~ s/\r?\n\z//;
        my ($name, $value) = split /\t/, $line, 2;
        $wanted_facts{$name} = $value if defined $value;
    }
    for my $name (qw(type host name user)) {
        stop(1, 'no-source', "how to reach the old database is not known: $name is missing") unless defined $wanted_facts{$name} && $wanted_facts{$name} ne '';
    }
    stop(1, 'no-source', "the old database is of the kind '$wanted_facts{type}': only MySQL (or MariaDB) and PostgreSQL can be read")
        unless $wanted_facts{type} =~ /^(?:mysql|pgsql)\z/;
}

package Source::Server;
sub open_it {
    my ($class, $f) = @_;
    my $mysql = $f->{type} eq 'mysql';
    my $port = $f->{port} || ($mysql ? 3306 : 5432);
    my $password = defined $f->{password} ? $f->{password} : '';
    my $dbh;
    if ($mysql) {
        # Encrypted first, where both can: MySQL 8 lets nobody in otherwise who
        # was not there before. Old servers have no encryption that a client of
        # today takes: so without it then, and as the client has it by itself.
        for my $how (';mysql_ssl=1;mysql_ssl_optional=1', ';mysql_ssl=0', '') {
            $dbh = DBI->connect("DBI:mysql:database=$f->{name};host=$f->{host};port=$port;mysql_connect_timeout=20$how",
                                $f->{user}, $password, { PrintError => 0, RaiseError => 0, AutoCommit => 1, mysql_enable_utf8 => 0 });
            # (nothing answers there, or it answers and says no)
            last if $dbh || $DBI::err =~ /^(?:2002|2003|2005|1044|1045|1049|1130)\z/;
        }
    } else {
        local $ENV{PGCONNECT_TIMEOUT} = 20;
        $dbh = DBI->connect("DBI:Pg:dbname=$f->{name};host=$f->{host};port=$port", $f->{user}, $password,
                            { PrintError => 0, RaiseError => 0, AutoCommit => 1, pg_enable_utf8 => 0, pg_server_prepare => 0 });
    }
    my $where = "$f->{user}\@$f->{host}:$port/$f->{name}";
    main::report('source', $where);
    main::stop(3, 'unreachable', "the old database $where does not answer: $DBI::errstr") unless $dbh;
    $dbh->{RaiseError} = 1;
    my $self = bless { dbh => $dbh, mysql => $mysql ? 1 : 0, where => $where }, $class;
    if ($mysql) {
        # Every value as the bytes that are stored; times that are not the same
        # everywhere (a timestamp's) in one time zone for both.
        $dbh->do('SET SESSION character_set_results = NULL');
        eval { $dbh->do("SET SESSION time_zone = '+00:00'") };
        eval { $dbh->do('SET SESSION net_write_timeout = 3600') };
        eval { $dbh->do('SET SESSION TRANSACTION ISOLATION LEVEL REPEATABLE READ'); $dbh->do('START TRANSACTION WITH CONSISTENT SNAPSHOT') };
        ($self->{version}) = $dbh->selectrow_array('SELECT VERSION()');
        $self->{version} = 'MySQL ' . $self->{version} unless $self->{version} =~ /mariadb/i;
    } else {
        $dbh->do("SET client_encoding = 'SQL_ASCII'");
        $dbh->do('SET DateStyle = ISO');
        eval { $dbh->do("SET TimeZone = 'UTC'") };
        ($self->{encoding}) = $dbh->selectrow_array('SHOW server_encoding');
        ($self->{version}) = $dbh->selectrow_array('SHOW server_version');
        $self->{version} = 'PostgreSQL ' . $self->{version};
        $dbh->do('BEGIN');
        $dbh->do('SET TRANSACTION ISOLATION LEVEL SERIALIZABLE');
    }
    return $self;
}
sub quoted { my ($self, $name) = @_; return $self->{mysql} ? "`$name`" : "\"$name\""; }
sub tables {
    my ($self) = @_;
    return $self->{tables} if $self->{tables};
    my ($dbh, %t) = ($self->{dbh});
    if ($self->{mysql}) {
        for my $table (map { $_->[0] } @{ $dbh->selectall_arrayref('SHOW TABLES') }) {
            next unless $table =~ /^\w+\z/;
            for my $c (@{ $dbh->selectall_arrayref("SHOW FULL COLUMNS FROM `$table`", { Slice => {} }) }) {
                my ($charset) = ($c->{Collation} || '') =~ /^([a-z0-9]+)/;
                my $bytes = $c->{Type} =~ /binary|blob/i || ($charset || 'binary') eq 'binary';
                $t{$table}{ $c->{Field} } = { encoding => $bytes ? 'bytes' : $charset =~ /^utf8/ ? 'utf8' : 'bytes' };
                push @{ $self->{order}{$table} }, $c->{Field};
            }
        }
    } else {
        my $rows = $dbh->selectall_arrayref(
            'SELECT c.relname, a.attname, format_type(a.atttypid, NULL) FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid '
          . "WHERE c.relkind = 'r' AND pg_table_is_visible(c.oid) AND a.attnum > 0 AND NOT a.attisdropped "
          . "AND c.relnamespace NOT IN (SELECT oid FROM pg_namespace WHERE nspname IN ('pg_catalog', 'information_schema')) "
          . 'ORDER BY c.relname, a.attnum');
        for my $r (@$rows) {
            my ($table, $column, $type) = @$r;
            my $utf8 = $type =~ /^(?:text|character)/ && $self->{encoding} =~ /^(?:UTF8|UNICODE)\z/i;
            $t{$table}{$column} = { encoding => $utf8 ? 'utf8pg' : 'bytes', padded => $type eq 'character' ? 1 : 0 };
            push @{ $self->{order}{$table} }, $column;
        }
    }
    return $self->{tables} = \%t;
}
sub count {
    my ($self, $table, $where) = @_;
    return undef unless $self->tables->{$table};
    my ($n) = $self->{dbh}->selectrow_array('SELECT COUNT(*) FROM ' . $self->quoted($table) . ($where ? " WHERE $where" : ''));
    return $n;
}
sub megabytes {
    my ($self) = @_;
    my ($n) = eval {
        $self->{dbh}->selectrow_array($self->{mysql}
            ? 'SELECT CEILING(SUM(data_length + index_length) / 1048576) FROM information_schema.tables WHERE table_schema = DATABASE()'
            : 'SELECT CEILING(pg_database_size(current_database()) / 1048576.0)');
    };
    return $n;
}
sub schema { my ($self) = @_; my ($n) = eval { $self->{dbh}->selectrow_array('SELECT MAX(version) FROM schema_info') }; return $n; }
sub each {
    my ($self, $handler, @tables) = @_;
    for my $table (@tables) {
        my @columns = @{ $self->{order}{$table} };
        my $select = 'SELECT ' . join(', ', map { $self->quoted($_) } @columns) . ' FROM ' . $self->quoted($table);
        if ($self->{mysql}) {
            my $sth = $self->{dbh}->prepare($select, { mysql_use_result => 1 });
            $sth->execute;
            while (my $row = $sth->fetchrow_arrayref) { $handler->($table, \@columns, [@$row]); }
            die "reading $table: " . $sth->errstr . "\n" if $sth->err;
        } else {
            $self->{dbh}->do("DECLARE maia_import CURSOR FOR $select");
            my $some = $table eq 'maia_mail' ? 20 : 2000;
            while (1) {
                my $rows = $self->{dbh}->selectall_arrayref("FETCH $some FROM maia_import");
                last unless @$rows;
                $handler->($table, \@columns, $_) for @$rows;
            }
            $self->{dbh}->do('CLOSE maia_import');
        }
    }
}

# --- the old database: a dump of maia-export's ---------------------------------------------
# mysqldump --hex-blob --complete-insert --default-character-set=binary, or
# pg_dump, compressed. What the tables look like stands before their rows.
package Source::Dump;
sub open_it {
    my ($class, $file) = @_;
    main::stop(1, 'no-source', "there is no file $file") unless -r $file;
    main::report('source', $file);
    my $self = bless { file => $file, where => $file, tables => {}, rows => {}, version => 'a dump' }, $class;
    # Once through, to see what is there
    $self->walk(sub { $self->{rows}{ $_[0] }++ });
    main::stop(1, 'no-source', "$file is not a complete dump of a database (it has no end)") unless $self->{complete};
    return $self;
}
sub tables    { return $_[0]{tables}; }
sub megabytes { my ($self) = @_; return int((-s $self->{file}) / 1048576) + 1; }
sub schema    { return $_[0]{schema}; }
sub count {
    my ($self, $table, $where) = @_;
    return undef unless $self->{tables}{$table};
    return $self->{accounts} if $where;
    return $self->{rows}{$table} || 0;
}
sub each {
    my ($self, $handler, @tables) = @_;
    my %want = map { $_ => 1 } @tables;
    $self->walk(sub { $handler->(@_) if $want{ $_[0] } });
}
sub walk {
    my ($self, $handler) = @_;
    open(my $in, '-|', 'gzip', '-dc', $self->{file}) or die "gzip: $!\n";
    binmode($in);
    my ($table, $encoding);
    $self->{complete} = 0;
    $self->{accounts} = 0;
    my $count = sub {
        my ($name, $columns, $row) = @_;
        if ($name eq 'schema_info' && defined $row->[0] && $row->[0] =~ /^\d+\z/) { $self->{schema} = $row->[0] if !defined $self->{schema} || $row->[0] > $self->{schema}; }
        if ($name eq 'maia_users') {
            my ($at) = grep { $columns->[$_] eq 'user_name' } 0 .. $#$columns;
            $self->{accounts}++ if defined $at && defined $row->[$at] && $row->[$at] !~ /^\@/;
        }
        $handler->($name, $columns, $row);
    };
    while (my $line = <$in>) {
        if ($line =~ /^-- (?:Dump completed|PostgreSQL database dump complete)/) { $self->{complete} = 1; next; }
        if ($line =~ /^-- Server version\s+(\S+)/) { $self->{version} = "MySQL $1 (a dump)"; next; }
        if ($line =~ /^-- Dumped from database version (\S+)/) { $self->{version} = "PostgreSQL $1 (a dump)"; next; }
        if ($line =~ /^SET client_encoding = '([^']+)'/) { $encoding = $1; next; }
        if ($line =~ /^CREATE TABLE (?:`(\w+)`|(?:\w+\.)?"?(\w+)"?) \(/) {
            $table = defined $1 ? $1 : $2;
            my $mysql = defined $1;
            my (%c, $default);
            while ($line = <$in>) {
                last if $line =~ /^\)/;
                if ($mysql && $line =~ /^\s+`(\w+)`\s+(\S+)(.*)/) {
                    my ($name, $type, $rest) = ($1, $2, $3);
                    my ($charset) = $rest =~ /(?:character set|charset) (\w+)/i;
                    ($charset) = $rest =~ /collate ([a-z0-9]+)/i unless defined $charset;
                    $c{$name} = [$type, $charset];
                } elsif (!$mysql && $line =~ /^\s+"?(\w+)"?\s+(\w.*?),?\s*$/ && $1 ne 'CONSTRAINT') {
                    my ($name, $type) = ($1, $2);
                    my $utf8 = $type =~ /^(?:text|character)/ && ($encoding || '') =~ /^(?:UTF8|UNICODE)\z/i;
                    $c{$name} = { encoding => $type =~ /^bytea/ ? 'bytea' : $utf8 ? 'utf8pg' : 'bytes', padded => $type =~ /^character\(/ ? 1 : 0 };
                }
            }
            if ($mysql) {
                ($default) = ($line || '') =~ /CHARSET=(\w+)/i;
                for my $name (keys %c) {
                    my ($type, $charset) = @{ $c{$name} };
                    $charset = $default || 'latin1' unless defined $charset;
                    my $text = $type =~ /char|text|enum|set/i && $type !~ /binary/i;
                    $c{$name} = { encoding => $text && $charset =~ /^utf8/i ? 'utf8' : 'bytes' };
                }
            }
            $self->{tables}{$table} = \%c;
            next;
        }
        if ($line =~ /^INSERT INTO `(\w+)` \(([^)]*)\) VALUES\s*/gc) {
            my $name = $1;
            # (Newer ones begin a line with each row.)
            my $go_on = sub {
                while ($line =~ /\G\s*\z/gc) {
                    $line = <$in>;
                    die "$self->{file}: the rows of $name have no end\n" unless defined $line;
                    pos($line) = 0;
                }
            };
            my @columns = map { s/[` ]//g; $_ } split /,/, (my $list = $2);
            while (1) {
                $go_on->();
                $line =~ /\G\(/gc or die "$self->{file}: a row of $name cannot be read\n";
                my @row;
                while (1) {
                    if ($line =~ /\GNULL/gc) { push @row, undef; }
                    elsif ($line =~ /\G0x([0-9A-Fa-f]*)/gc) { push @row, pack('H*', $1); }
                    elsif ($line =~ /\G(?:_binary )?'/gc) {
                        my $s = '';
                        while (1) {
                            $s .= $1 if $line =~ /\G([^'\\]+)/gc;
                            if ($line =~ /\G''/gc) { $s .= "'"; }
                            elsif ($line =~ /\G'/gc) { last; }
                            elsif ($line =~ /\G\\(.)/gcs) { my $e = $1; $s .= $e eq '0' ? "\0" : $e eq 'n' ? "\n" : $e eq 'r' ? "\r" : $e eq 't' ? "\t" : $e eq 'Z' ? "\x1a" : $e eq 'b' ? "\b" : $e; }
                            else { # (a line break within a text, as it is)
                                my $more = <$in>;
                                die "$self->{file}: a text of $name has no end\n" unless defined $more;
                                $line = $more;
                                pos($line) = 0;
                            }
                        }
                        push @row, $s;
                    }
                    elsif ($line =~ /\G([-+0-9.eE]+)/gc) { push @row, $1; }
                    else { die "$self->{file}: a value of $name cannot be read\n"; }
                    next if $line =~ /\G,/gc;
                    last if $line =~ /\G\)/gc;
                    die "$self->{file}: a row of $name cannot be read\n";
                }
                $count->($name, \@columns, \@row);
                last unless $line =~ /\G,/gc;
            }
            next;
        }
        if ($line =~ /^COPY (?:\w+\.)?"?(\w+)"? \(([^)]*)\) FROM stdin;/) {
            my $name = $1;
            my @columns = map { s/[" ]//g; $_ } split /,/, (my $list = $2);
            my @bytea = map { (($self->{tables}{$name} || {})->{$_} || {})->{encoding} || '' } @columns;
            my %plain = (b => "\b", f => "\f", n => "\n", r => "\r", t => "\t", v => "\x0b");
            while (my $data = <$in>) {
                last if $data =~ /^\\\.\r?\n?\z/;
                chomp $data;
                my @row = split /\t/, $data, -1;
                for my $i (0 .. $#row) {
                    if ($row[$i] eq '\\N') { $row[$i] = undef; next; }
                    $row[$i] =~ s/\\([0-7]{1,3}|x[0-9A-Fa-f]{1,2}|.)/my $e = $1; $e =~ m{^[0-7]} ? chr(oct $e) : $e =~ m{^x[0-9A-Fa-f]} ? chr(hex substr $e, 1) : exists $plain{$e} ? $plain{$e} : $e/ges;
                    if (($bytea[$i] || '') eq 'bytea') {
                        if ($row[$i] =~ s/^\\x//) { $row[$i] = pack('H*', $row[$i]); }
                        else { $row[$i] =~ s/\\([0-7]{3}|\\)/$1 eq "\\" ? "\\" : chr(oct $1)/ge; }
                    }
                }
                $count->($name, \@columns, \@row);
            }
        }
    }
    close($in) or die "$self->{file} could not be unpacked\n";
}

package main;

# --- the new database -------------------------------------------------------------------------
my ($db, $mysql);
my $dbh;
my %to;    # {TABLE}{COLUMN}
our ($dsn, $username, $password);
# read_config: the new database, as maia.conf has it
sub read_config {
    my $file = $config_file =~ m{^/} ? $config_file : "./$config_file";
    unless (my $rv = do $file) {
        stop(1, 'no-config', "$config_file could not be read: $@") if $@;
        stop(1, 'no-config', "$config_file could not be opened: $!");
    }
    stop(1, 'no-config', "$config_file does not say which database Maia uses (\$dsn)") unless defined $dsn && $dsn =~ /^dbi:(\w+):(.*)\z/is;
    my ($driver, $rest) = (lc $1, $2);
    my %v = map { my ($k, $v) = split /=/, $_, 2; (lc $k, $v) } split /;/, $rest;
    ($v{name}) = grep { defined } @v{qw(dbname database db)};
    ($v{name}) = $rest =~ /^([^:;=]+)/ unless defined $v{name};
    $db = { dsn => $dsn, type => $driver eq 'pg' ? 'pgsql' : 'mysql', user => defined $username ? $username : '', password => defined $password ? $password : '',
            host => $v{host} || 'localhost', port => $v{port}, name => defined $v{name} ? $v{name} : '' };
    $mysql = $db->{type} eq 'mysql';
}
# present_tables: the tables the new database holds, as name => 1. On
# PostgreSQL, those in the schemas on the search path, where Maia finds them.
sub present_tables {
    my $rows = $dbh->selectcol_arrayref($mysql ? 'SELECT table_name FROM information_schema.tables WHERE table_schema = DATABASE()'
                                               : 'SELECT tablename FROM pg_catalog.pg_tables WHERE schemaname = ANY (current_schemas(false))');
    return map { lc($_) => 1 } @$rows;
}
# the_very DBH MYSQL: which database this is, by what its server says of itself,
# whatever name or address leads there
sub the_very {
    my ($h, $is_mysql) = @_;
    my @r = eval {
        local $h->{RaiseError} = 1;
        local $h->{PrintError} = 0;
        $is_mysql ? $h->selectrow_array('SELECT @@hostname, @@port, @@datadir, DATABASE()')
                  : $h->selectrow_array('SELECT EXTRACT(EPOCH FROM pg_postmaster_start_time()), current_database(), (SELECT oid FROM pg_database WHERE datname = current_database())');
    };
    # (a server that will not say)
    return @r && !grep({ !defined } @r) ? join("\t", $is_mysql ? 'mysql' : 'pgsql', @r) : undef;
}
sub open_target {
    my $where = "$db->{user}\@$db->{host}" . ($db->{port} ? ":$db->{port}" : '') . "/$db->{name}";
    # (MAIA_DB_WAIT: seconds, for a server that is only starting)
    my $deadline = time + (($ENV{MAIA_DB_WAIT} || '') =~ /^(\d+)\z/ ? $1 : 0);
    while (1) {
        $dbh = DBI->connect($db->{dsn}, $db->{user}, $db->{password}, { PrintError => 0, RaiseError => 0, AutoCommit => 1 });
        last if $dbh;
        stop(3, 'target-unreachable', "the new database $where does not answer: $DBI::errstr") if time >= $deadline;
        sleep 2;
    }
    $dbh->{RaiseError} = 1;
    my %present = present_tables();
    my @missing = grep { !$present{$_} } @maia_tables;
    stop(1, 'target-empty', "the new database $where does not have Maia's tables yet (missing: @missing)") if @missing;
    my $rows;
    if ($mysql) {
        $rows = $dbh->selectall_arrayref('SELECT table_name, column_name, data_type, character_maximum_length, is_nullable, column_default, character_set_name '
            . 'FROM information_schema.columns WHERE table_schema = DATABASE()');
    } else {
        $rows = $dbh->selectall_arrayref('SELECT table_name, column_name, data_type, character_maximum_length, is_nullable, column_default, NULL '
            . 'FROM information_schema.columns WHERE table_schema = ANY (current_schemas(false))');
    }
    for my $r (@$rows) {
        my ($table, $column, $type, $length, $null, $default, $charset) = @$r;
        next unless $present{$table} || $table eq 'txrep';
        my $kind = $type =~ /binary|blob|bytea/i ? 'bytes' : $type =~ /char|text|enum/i ? 'text' : $type =~ /date|time/i ? 'date' : 'number';
        if (defined $default) {
            $default =~ s/::[a-z ]+(?:\(\d+\))?\z//;
            $default = undef unless $default =~ s/^'(.*)'\z/$1/s || $default =~ /^-?[0-9.]+\z/;
            $default =~ s/''/'/g if defined $default;
        }
        # (A text's length in bytes is no limit of characters.)
        $length = undef if $kind eq 'text' && defined $length && $length > 65535;
        $to{$table}{$column} = { kind => $kind, length => $length, null => $null eq 'YES' ? 1 : 0, default => $default, label => "$table.$column",
                                 narrow => $kind eq 'text' && defined $charset && $charset !~ /^utf8/ ? 1 : 0 };
    }
}
sub qt { my ($name) = @_; return $mysql ? "`$name`" : "\"$name\""; }
sub target_count { my ($table, $where) = @_; my ($n) = $dbh->selectrow_array("SELECT COUNT(*) FROM $table" . ($where ? " WHERE $where" : '')); return $n; }

# Rows go in by the dozen; a large one, and any that the many fail with, by
# itself.
my $most = 4 * 1024 * 1024;
my (%copied, %refused, %renamed, @only_new, @stays, @waiting, $waiting_bytes, $waiting_for);
$waiting_bytes = 0;
sub insert_rows {
    my ($table, $columns, $rows) = @_;
    my $marks = '(' . join(', ', ('?') x @$columns) . ')';
    my $sql = "INSERT INTO $table (" . join(', ', map { qt($_) } @$columns) . ') VALUES ' . join(', ', ($marks) x @$rows);
    # A large message as itself, not as a text with every other byte escaped:
    # that one would not fit into the server's max_allowed_packet.
    my $sth = $dbh->prepare($sql, $mysql ? { mysql_server_prepare => @$rows == 1 && $rows->[0][-1] > 1048576 ? 1 : 0 } : {});
    my $n = 0;
    for my $row (@$rows) {
        for my $i (0 .. $#$columns) {
            $n++;
            my $bytes = $to{$table}{ $columns->[$i] }{kind} eq 'bytes';
            if ($bytes && !$mysql) { $sth->bind_param($n, $row->[$i], { pg_type => DBD::Pg::PG_BYTEA() }); }
            elsif ($bytes) { $sth->bind_param($n, $row->[$i], DBI::SQL_BINARY()); }
            else { $sth->bind_param($n, $row->[$i]); }
        }
    }
    $sth->execute;
}
sub flush_rows {
    return unless @waiting;
    my ($table, $columns) = @$waiting_for;
    my @rows = @waiting;
    @waiting = ();
    $waiting_bytes = 0;
    $dbh->do('SAVEPOINT maia_import');
    if (eval { insert_rows($table, $columns, \@rows); 1 }) {
        $copied{$table} += @rows;
    } else {
        $dbh->do('ROLLBACK TO SAVEPOINT maia_import');
        for my $row (@rows) {
            if (eval { insert_rows($table, $columns, [$row]); 1 }) { $copied{$table}++; $dbh->do('SAVEPOINT maia_import') if !$mysql; next; }
            my $why = $@;
            $dbh->do('ROLLBACK TO SAVEPOINT maia_import') unless $mysql;
            $why =~ s/^DBD::\w+::\w+ \w+ failed: //;
            $why =~ s/ at \S+ line \d+.*//s;
            $why =~ s/\s*\n\s*/ /g;
            $refused{$table}{n}++;
            push @{ $refused{$table}{why} }, $why if @{ $refused{$table}{why} || [] } < 3;
        }
    }
    $dbh->do('RELEASE SAVEPOINT maia_import');
}

# --- looking ----------------------------------------------------------------------------------------
sub look {
    my ($source) = @_;
    my $there = $source->tables;
    report('source_version', $source->{version});
    my @missing = grep { !$there->{$_} } grep { $_ ne 'maia_config' } @maia_tables;
    push @missing, map { "$_->[0].$_->[1]" } grep { $there->{ $_->[0] } && !$there->{ $_->[0] }{ $_->[1] } } @old_enough;
    stop(1, 'source-unfit', "the old database $source->{where} does not have what a Maia of 1.0.2a or later has: @missing. An older one has to be brought to 1.0.2a first, with the upgrade.php of that release") if @missing;
    report('source_schema',   $source->schema);
    report('source_mb',       $source->megabytes);
    report('source_mails',    $source->count('maia_mail'));
    report('source_accounts', $source->count('maia_users', "user_name NOT LIKE '\@%'"));
    report('source_domains',  $source->count('maia_domains') - 1);
    return (0, 0) if $opt{'source-only'};
    my $mails    = target_count('maia_mail');
    my $accounts = target_count('maia_users', "user_name NOT LIKE '\@%'");
    report('target_mails',    $mails);
    report('target_accounts', $accounts);
    report('target_domains',  target_count('maia_domains', "domain <> '\@.'"));
    if (my @fixed = fixed_tables()) {
        stop(1, 'target-unfit', "the new database has tables whose rows could not be brought back if the copy stopped half-way ($fixed[0][1]): "
             . join(', ', map { $_->[0] } @fixed) . '. In that database, this changes them: '
             . join(' ', map { "ALTER TABLE $_->[0] ENGINE=InnoDB;" } @fixed));
    }
    return ($mails, $accounts);
}
# fixed_tables: those of Maia's tables in the new database, with their kind, that
# no transaction covers: what is deleted there stays deleted
sub fixed_tables {
    return () unless $mysql;
    my %maia = map { $_ => 1 } @maia_tables, 'txrep';
    my $rows = $dbh->selectall_arrayref('SELECT t.table_name, t.engine FROM information_schema.tables t '
        . 'JOIN information_schema.engines e ON e.engine = t.engine '
        . "WHERE t.table_schema = DATABASE() AND COALESCE(e.transactions, 'NO') <> 'YES' ORDER BY t.table_name");
    return grep { $maia{ $_->[0] } } @$rows;
}

# --- copying ------------------------------------------------------------------------------------------
sub copy_all {
    my ($source) = @_;
    my $there  = $source->tables;
    my @tables = grep { !$own{$_} && $there->{$_} } (@maia_tables, $to{txrep} ? 'txrep' : ());

    if ($mysql) {
        $dbh->do("SET SESSION sql_mode = 'STRICT_ALL_TABLES,NO_AUTO_VALUE_ON_ZERO'");
        $dbh->do("SET SESSION time_zone = '+00:00'");
        $dbh->do('SET SESSION foreign_key_checks = 0');
        # The values are bytes already, in what each column holds.
        $dbh->do('SET NAMES binary');
    } else {
        $dbh->do("SET client_encoding = 'UTF8'");
        $dbh->do("SET TimeZone = 'UTC'");
        $dbh->{pg_enable_utf8} = 0;
    }

    # What stays from the new one, to be put back in (as bytes, like all the rest)
    my $rules  = $dbh->selectall_arrayref('SELECT * FROM maia_sa_rules', { Slice => {} });
    my %theme  = map { $_->[1] => $_->[0] } @{ $dbh->selectall_arrayref('SELECT id, path FROM maia_themes') };
    my ($plain_theme) = sort { $a <=> $b } values %theme;
    my (%old_theme, %old_config);
    my $routes = $dbh->selectall_arrayref("SELECT domain, transport FROM maia_domains WHERE domain <> '\@.'");

    $dbh->begin_work;
    $dbh->do("DELETE FROM $_") for @tables;

    my %plan;    # {TABLE} = [indexes of the old columns, new column names, from, to]
    my $handler = sub {
        my ($table, $columns, $row) = @_;
        if ($table eq 'maia_themes' || $table eq 'maia_config') {
            my %r;
            @r{@$columns} = @$row;
            if ($table eq 'maia_themes') { $old_theme{ $r{id} } = $r{path}; } else { %old_config = %r; }
            return;
        }
        my $p = $plan{$table};
        if (!$p) {
            my @use = grep { $to{$table}{ $columns->[$_] } } 0 .. $#$columns;
            my %have = map { $columns->[$_] => $_ } @use;
            my @names = map { $columns->[$_] } @use;
            my $fill;
            if ($table eq 'maia_domains' && !defined $have{routing_domain}) { push @names, 'routing_domain'; $fill = $have{domain}; }
            $p = $plan{$table} = { use => \@use, names => \@names, fill => $fill,
                                   from => [map { $there->{$table}{ $columns->[$_] } || { encoding => 'bytes' } } @use],
                                   to   => [map { $to{$table}{ $columns->[$_] } } @use] };
        }
        my @new = map { fitted($row->[ $p->{use}[$_] ], $p->{from}[$_], $p->{to}[$_]) } 0 .. $#{ $p->{use} };
        if (defined $p->{fill}) { my $d = $row->[ $p->{fill} ]; $d =~ s/^\@//; push @new, $d eq '.' ? '*' : $d; }
        my $size = 0;
        $size += defined $_ ? length : 4 for @new;
        flush_rows() if @waiting && ($waiting_for->[0] ne $table || $waiting_bytes + $size > $most || @waiting >= 200);
        # (The size goes along behind the values.)
        $waiting_for = [$table, $p->{names}];
        push @waiting, [@new, $size];
        $waiting_bytes += $size;
    };
    for my $table (@tables, 'maia_themes', 'maia_config') { say_log("copying $table") if $table eq 'maia_mail' || $table eq 'bayes_token'; }
    $source->each($handler, @tables, grep { $there->{$_} } qw(maia_themes maia_config));
    flush_rows();

    # The settings, but for those that say where things are here
    my %keep = map { $_ => 1 } @kept_settings;
    # (a logo's link to a site of Maia's that is no more)
    if (defined $old_config{logo_url} && $old_config{logo_url} =~ /renaissoft|maiamailguard\.(?:com|org)|sourceforge/) { $keep{$_} = 1 for qw(logo_url); }
    # (the largest mail that is scanned: 1 MB until 1.0.6, which nobody chose.
    # Postfix takes 25 MB here, and what is between the two would be bounced.)
    if (defined $old_config{size_limit} && $old_config{size_limit} eq '1000000') { $keep{$_} = 1 for qw(size_limit); }
    my @settings = grep { !$keep{$_} && $to{maia_config}{$_} } sort keys %old_config;
    if (@settings) {
        $dbh->do('UPDATE maia_config SET ' . join(', ', map { qt($_) . ' = ?' } @settings) . ' WHERE id = 0', undef,
                 map { fitted($old_config{$_}, $there->{maia_config}{$_}, $to{maia_config}{$_}) } @settings);
    }
    if (my @own = grep { $_ ne 'id' && $keep{$_} && defined $old_config{$_} && $old_config{$_} ne '' && $to{maia_config}{$_} } sort keys %old_config) {
        my $here = $dbh->selectrow_hashref('SELECT * FROM maia_config WHERE id = 0') || {};
        @stays = map { [$_, $old_config{$_}] } grep { !defined $here->{$_} || $here->{$_} ne $old_config{$_} } @own;
    }
    # Themes go by their folder; one that is no more becomes the first there is.
    for my $id (sort { $a <=> $b } keys %old_theme) {
        my $now = $theme{ defined $old_theme{$id} ? $old_theme{$id} : '' };
        $now = $plain_theme unless defined $now;
        # (in two steps, as one number can be another's)
        $dbh->do('UPDATE maia_users SET theme_id = ? WHERE theme_id = ?', undef, 1000000 + $now, $id);
    }
    $dbh->do('UPDATE maia_users SET theme_id = theme_id - 1000000 WHERE theme_id >= 1000000');
    # Rules of today's SpamAssassin that the old one did not have, and today's
    # description and score of the others
    if ($to{maia_sa_rules}{rule_name}) {
        my %known = map { $_->[0] => 1 } @{ $dbh->selectall_arrayref('SELECT rule_name FROM maia_sa_rules') };
        my ($next) = $dbh->selectrow_array('SELECT COALESCE(MAX(id), 0) FROM maia_sa_rules');
        my @now = grep { !/^(?:id|rule_name|rule_count)\z/ } sort keys %{ $to{maia_sa_rules} };
        my @all = ('id', 'rule_name', 'rule_count', @now);
        my $add = $dbh->prepare('INSERT INTO maia_sa_rules (' . join(', ', map { qt($_) } @all) . ') VALUES (' . join(', ', ('?') x @all) . ')');
        my $set = @now ? $dbh->prepare('UPDATE maia_sa_rules SET ' . join(', ', map { qt($_) . ' = ?' } @now) . ' WHERE rule_name = ?') : undef;
        for my $r (@$rules) {
            if ($known{ $r->{rule_name} }) { $set->execute((map { $r->{$_} } @now), $r->{rule_name}) if $set; }
            else { $add->execute(++$next, $r->{rule_name}, 0, map { $r->{$_} } @now); }
        }
    }
    # The new one's routes, and its domains that are not there any more
    for my $r (@$routes) {
        my ($domain, $route) = @$r;
        my ($there_too) = $dbh->selectrow_array('SELECT COUNT(*) FROM maia_domains WHERE domain = ?', undef, $domain);
        if (!$there_too) { push @only_new, $r; next; }
        next if !$opt{'keep-routes'} || !defined $route || $route eq '' || $route eq ':';
        $dbh->do('UPDATE maia_domains SET transport = ? WHERE domain = ?', undef, $route, $domain);
    }
    # SpamAssassin's data, under the name that is looked for here
    if (defined $opt{'sa-user'}) {
        my $name = $opt{'sa-user'};
        for my $part (['bayes_vars', 'spam_count + ham_count', 'Bayes'], ['txrep', 'COUNT(*)', 'TxRep'], ['awl', 'COUNT(*)', 'AWL']) {
            my ($table, $most_of, $called) = @$part;
            next unless $copied{$table};
            my $rows = $dbh->selectall_arrayref("SELECT username, " . ($most_of =~ /COUNT/ ? $most_of : "MAX($most_of)") . " FROM $table GROUP BY username ORDER BY 2 DESC, 1");
            next if !@$rows || $rows->[0][0] eq $name;
            # (what is there under NAME with less in it makes room)
            $dbh->do("UPDATE $table SET username = ? WHERE username = ?", undef, "$name-before", $name) if grep { $_->[0] eq $name } @$rows;
            $dbh->do("UPDATE $table SET username = ? WHERE username = ?", undef, $name, $rows->[0][0]);
            $renamed{$called} = $rows->[0][0];
        }
    }
    # PostgreSQL: the next number of each table comes after the highest copied.
    if (!$mysql) {
        for my $table (sort keys %to) {
            for my $column (sort keys %{ $to{$table} }) {
                my ($sequence) = $dbh->selectrow_array('SELECT pg_get_serial_sequence(?, ?)', undef, $table, $column);
                next unless defined $sequence;
                $dbh->do("SELECT setval(?, (SELECT COALESCE(MAX($column), 0) + 1 FROM $table), false)", undef, $sequence);
            }
        }
    }

    # Is it all there?
    my @short;
    for my $table (@tables) {
        my $now = target_count($table);
        my $had = ($copied{$table} || 0);
        push @short, "$table ($now of $had)" if $table ne 'maia_sa_rules' && $now != $had;
    }
    die "not every row arrived: @short\n" if @short;
    die "the old database has no accounts, not even the default one: it cannot be a Maia that worked\n" unless $copied{maia_users};
    $dbh->commit;
    return @tables;
}

# --- what was asked ---------------------------------------------------------------------------------------
read_config() unless $opt{'source-only'};
if (!defined $opt{dump}) { read_facts(); }
open_target() unless $opt{'source-only'};
my $source = eval { defined $opt{dump} ? Source::Dump->open_it($opt{dump}) : Source::Server->open_it(\%wanted_facts) };
stop(1, 'no-source', $@ || 'the old database could not be opened') unless $source;
if ($dbh && $source->{dbh} && $source->{mysql} == $mysql) {
    my ($old, $new) = (the_very($source->{dbh}, $mysql), the_very($dbh, $mysql));
    stop(1, 'same', "the old database $source->{where} is the one that $config_file names already: there is nothing to copy") if defined $old && defined $new && $old eq $new;
}
my ($mails, $accounts) = eval { look($source) };
stop(1, 'source-unfit', $@) if $@;
if ($opt{report}) {
    report('status', 'ok');
    exit 0;
}
stop(1, 'target-used', "the new database holds " . grouped($accounts) . ' accounts and ' . grouped($mails)
     . ' messages of its own already, which would go: --replace does that') if ($mails || $accounts) && !$opt{replace};

my @tables = eval { copy_all($source) };
if (my $why = $@) {
    eval { $dbh->rollback };
    $why =~ s/ at \S+ line \d+\.?$//m;
    stop(1, 'failed', "the copy stopped, and nothing was changed: $why");
}
printf "Copied from %s, %s:\n", $source->{where}, $source->{version};
for my $table (@tables) {
    next unless $copied{$table} || $refused{$table};
    printf "  %-32s %12s rows%s\n", $table, grouped($copied{$table} || 0), $refused{$table} ? ', and ' . grouped($refused{$table}{n}) . ' left out' : '';
}
printf "SpamAssassin's %s data, which was filed under %s, is now under %s.\n", $_, $renamed{$_}, $opt{'sa-user'} for sort keys %renamed;
printf "Only the new database had the domain %s (transport %s).\n", substr($_->[0], 1), defined $_->[1] && $_->[1] ne '' ? $_->[1] : ':' for @only_new;
print "Settings that stay as they are here, and what the old one had:\n" if @stays;
printf "  %s: %s\n", @$_ for @stays;
print "Changed on the way:\n" if %notes;
printf "  %s, in %s rows\n", $_, grouped($notes{$_}) for sort keys %notes;
if (%refused) {
    print "Left out, as the new database refused them:\n";
    for my $table (sort keys %refused) { printf "  %s, %s rows: %s\n", $table, grouped($refused{$table}{n}), join('; ', @{ $refused{$table}{why} }); }
}
my @more = grep { !$to{$_} && !$own{$_} } sort keys %{ $source->tables };
print "Not Maia's, so not copied: @more\n" if @more;
exit(%refused ? 2 : 0);
