#!/usr/bin/env perl
# check.pl: the parts of ./install --check (upgrade/check.sh) that are easier
# in Perl. Run from the top of the source tree. It changes nothing.
#
#   greet HOST PORT SECONDS REGEXP     something answers there, and its first
#                                      line matches: status 0, and prints it;
#                                      else 1, and prints why
#   settings TEMPLATE FILE             the settings that the configuration
#                                      template has and FILE does not name,
#                                      in a comment either: one a line
#   conf-db KIND FILE                  the databases a configuration names
#                                      (KIND: maia.conf or maiad.conf), and
#                                      whether each login works
#   db MAIA_CONF ROLE_CRON             what Maia's database says of the
#                                      maintenance jobs, and whether it has an
#                                      administrator
#   templates MAIA_CONF                the mail templates that Maia's settings
#                                      name: "reminder FILE", and, where Maia
#                                      has logins of its own, "newuser FILE"
#   mail-out MAIA_CONF                 where the web interface and the jobs
#                                      send their mail (smtp HOST PORT), and
#                                      the web interface's address, as the
#                                      reminder mail has it (url ADDRESS)
#   clamd MAIAD_CONF                   clamd, asked as maiad asks it
#   dns VERSION RULES_FOLDER SKIP_RBL  the blocklists that SpamAssassin asks,
#                                      and the newest rules there are
#   web URL...                         the login page, at the first of these
#                                      addresses that has it, and what
#                                      admin/configtest.php there says
#   log [FILE...]                      what maiad logged in the last day: from
#                                      systemd's journal, or else the files;
#                                      or, with - for a file, from standard
#                                      input alone
#   mail ADDRESS [HOST:]PORT SECONDS MAIA_CONF [FILE...]
#                                      a clean message, SpamAssassin's sample
#                                      of spam (GTUBE) and the virus
#                                      scanners' sample (EICAR), sent to
#                                      ADDRESS through that port of this host,
#                                      or of HOST, and what became of each:
#                                      from the log (as for log, but not from
#                                      standard input), and Maia's database
#   filters ADDRESS MAIA_CONF          whether Maia has the address's domain,
#                                      or the address: prints yes or no
#   days                               the days until the date that openssl
#                                      gives on standard input (notAfter=...)
#
# But for greet, settings, templates, mail-out, filters and days, each prints
# lines of a word and a text, for check.sh to show: ok, warn, bad, note, and do
# (what helps with the line before). conf-db also prints where, and the database
# in short; web prints url, and the folder the web interface is at.
use strict;
use warnings;

$| = 1;
my %month;
@month{qw(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)} = (0 .. 11);

# line KIND TEXT...: one of those lines
sub line {
    my ($kind, @text) = @_;
    my $text = join('', map { defined $_ ? $_ : '' } @text);
    $text =~ s/[\x00-\x1f\x7f]+/ /g;
    print "$kind $text\n";
}

sub greet {
    my ($host, $port, $seconds, $like) = @_;
    require IO::Socket::INET;
    my $class = 'IO::Socket::INET';
    $class = 'IO::Socket::INET6' if $host =~ /:/ && eval { require IO::Socket::INET6; 1 };
    my $s = $class->new(PeerAddr => $host, PeerPort => $port, Proto => 'tcp', Timeout => 10);
    if (!$s) {
        # (NetBSD says "Invalid argument" of a port that nothing listens on,
        # when IO::Socket asks a second time what became of its connection)
        my $why = $!;
        print $why =~ /refused|invalid argument/i ? "nothing listens there" : "it cannot be reached: $why", "\n";
        return 1;
    }
    my $greeting;
    eval {
        local $SIG{ALRM} = sub { die "late\n" };
        alarm($seconds);
        # (a read that is broken off leaves its variable empty, not undefined)
        my $first = <$s>;
        alarm(0);
        $greeting = $first;
    };
    if (!defined $greeting) {
        print "it takes the connection, and says nothing within $seconds seconds\n";
        return 1;
    }
    $greeting =~ s/[\r\n]+$//;
    print $s "QUIT\r\n";
    print "$greeting\n";
    return $greeting =~ /$like/ ? 0 : 1;
}

sub slurp {
    my ($file) = @_;
    open(my $fh, '<', $file) or return '';
    local $/;
    my $text = <$fh>;
    return defined $text ? $text : '';
}

sub settings {
    my ($template, $file) = @_;
    my %here = map { $_ => 1 } slurp($file) =~ /([\$\@%]\w+)/g;
    my %said;
    for (split /\n/, slurp($template)) {
        next unless /^\s*([\$\@%][a-zA-Z]\w*)\s*=/;
        print "$1\n" if !$here{$1} && !$said{$1}++;
    }
    return 0;
}

# maia_conf FILE: $dsn, $username, $password and $mail_types of a maia.conf
sub maia_conf {
    my ($file) = @_;
    our ($dsn, $username, $password, $mail_types);
    ($dsn, $username, $password, $mail_types) = ();
    { no strict; no warnings; do($file =~ m{^\.?/} ? $file : "./$file"); }
    return ($dsn, $username, $password, $mail_types);
}

# maiad_dsns FILE: each [ dsn, user, password ] of maiad.conf's
# @lookup_sql_dsn, read without running the file, which needs maiad's own
# functions
sub maiad_dsns {
    my ($file) = @_;
    my $text = join("\n", grep { !/^\s*#/ } split(/\n/, slurp($file)));
    my ($list) = $text =~ /^\s*\@lookup_sql_dsn\s*=\s*(\(.*?\)\s*;)/ms or return ();
    my @found;
    while ($list =~ /\[(.*?)\]\s*(?=[,)])/gs) {
        my ($in, @v) = ($1);
        while ($in =~ /'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)"/gs) {
            my $v = defined $1 ? $1 : $2;
            if (defined $1) { $v =~ s/\\([\\'])/$1/g } else { $v =~ s/\\(.)/$1/gs }
            push @v, $v;
        }
        push @found, [@v[0 .. 2]] if @v >= 1;
    }
    return @found;
}

# where_is DSN: the database it names, as "maia on localhost (MySQL)"
sub where_is {
    my ($dsn) = @_;
    my ($driver, $rest) = $dsn =~ /^dbi:(\w+)(?:\([^)]*\))?:(.*)$/i or return $dsn;
    my ($db, $host);
    if ($rest =~ /=/) {
        my %p = map { /^([^=]+)=(.*)$/ ? (lc($1), $2) : () } split(/;/, $rest);
        $db = $p{database} || $p{dbname} || $p{db};
        $host = $p{host};
    } else {
        ($db, $host) = split(/:/, $rest);
    }
    $host = 'localhost' if !defined $host || $host eq '';
    return ($db || '?') . " on $host (" . ($driver =~ /^pg/i ? 'PostgreSQL' : 'MySQL or MariaDB') . ")";
}

# dbh DSN USER PASSWORD: a connection, or the reason why not
sub dbh {
    my ($dsn, $user, $password) = @_;
    return (undef, "Perl's DBI is not installed") if !eval { require DBI; 1 };
    my ($dbh, $why);
    eval {
        local $SIG{ALRM} = sub { die "it does not answer within 20 seconds\n" };
        alarm(20);
        $dbh = DBI->connect($dsn, $user, $password, { PrintError => 0, RaiseError => 0 });
        { no warnings 'once'; $why = $DBI::errstr if !$dbh; }
        alarm(0);
    };
    if (!$dbh) {
        $why = $@ if !defined $why || $why eq '';
        $why =~ s/\s+at \S+ line \d+.*//s;
        $why =~ s/\(you may need to install.*//s if $why !~ /^DBI connect/;
        $why =~ s/\s+/ /g;
    }
    return ($dbh, $why);
}

# db_help WHY: what most likely helps, by the driver's words
sub db_help {
    my ($why) = @_;
    return "the server answers, and refuses the user or the password: see that they are right, and granted from this host"
        if $why =~ /access denied|authentication failed|no pg_hba|role "/i;
    return "the server answers, and has no such database" if $why =~ /unknown database|does not exist/i;
    return "the server's name is not known here: see that it is spelled right, or use its address" if $why =~ /unknown .*server host|translate host name|not known/i;
    return "install Perl's module for this database: ./install does" if $why =~ /DBI is not|install_driver|can't locate/i;
    return "see that the database server runs, listens there, and lets this host through its firewall";
}

sub conf_db {
    my ($kind, $file) = @_;
    my @dsns = $kind eq 'maia.conf' ? [ (maia_conf($file))[0 .. 2] ] : maiad_dsns($file);
    @dsns = grep { defined $_->[0] } @dsns;
    if (!@dsns) {
        line('bad', "$file names no database");
        line('do', $kind eq 'maia.conf' ? 'set $dsn, $username and $password there' : 'set @lookup_sql_dsn there');
        return 0;
    }
    for my $d (@dsns) {
        my ($dbh, $why) = dbh(@$d);
        (my $where = lc(where_is($d->[0]))) =~ s/ on (?:127\.0\.0\.1|::1|localhost) / on localhost /;
        print "where $where\n";
        if ($dbh) {
            line('ok', "$file: ", where_is($d->[0]), ", and its login works");
            $dbh->disconnect;
        } else {
            line('bad', "$file: ", where_is($d->[0]), ": it cannot be used: $why");
            line('do', db_help($why), ". The login is in $file");
        }
    }
    return 0;
}

sub db {
    my ($file, $role_cron) = @_;
    my ($dsn, $user, $password, $mail_types) = maia_conf($file);
    my ($dbh) = dbh($dsn, $user, $password);
    return 0 if !$dbh;
    $dbh->{RaiseError} = 1;
    my $pg = $dsn =~ /^dbi:pg/i;
    # (the seconds since a date in a column, by the database's own clock)
    my $age = sub { $pg ? "EXTRACT(EPOCH FROM (NOW() - $_[0]))" : "TIMESTAMPDIFF(SECOND, $_[0], NOW())" };
    my $one = sub { my ($sql) = @_; my ($v) = $dbh->selectrow_array($sql); return $v };
    my $jobs = $role_cron ? "Maia's maintenance jobs do not run as they should" : "no host of this Maia Mailguard runs the maintenance jobs, it seems";
    my $help = $role_cron ? "see the jobs, below, and try the one named here by hand, as Maia's account"
                          : "one host runs them, the web interface's as a rule: ./install --cron there (docs/cronjob.txt)";
    # A database that has just been set up has none of what the jobs make yet:
    # its first mail, if it has any, is less than a day and a half old, and
    # so is maia.conf
    my $first = $one->("SELECT " . $age->('received_date') . " FROM maia_mail ORDER BY id LIMIT 1");
    my $young = (defined $first ? $first : 0) < 1.5 * 86400 && (-M $file) < 1.5;

    # 1. mail that expire-quarantine-cache.pl should have removed. (By the
    # first message of each kind: they are kept in the order they came.)
    # Two days more than the limits: the job runs once a day.
    my ($keep, $ham) = $dbh->selectrow_array("SELECT expiry_period, ham_cache_expiry_period FROM maia_config WHERE id = 0");
    my %bit = (H => 1, S => 2, P => 2, V => 4, B => 8, F => 16);
    my $old = 0;
    for my $k ([ $keep, qw(S P V B F) ], [ $ham, 'H' ]) {
        my ($days, @types) = @$k;
        next if !$days;
        @types = grep { !defined $mail_types || $mail_types & $bit{$_} } @types or next;
        my $id = $one->("SELECT MIN(mail_id) FROM maia_mail_recipients WHERE type IN (" . join(', ', map { "'$_'" } @types) . ")");
        next if !defined $id;
        my $a = $one->("SELECT " . $age->('received_date') . " FROM maia_mail WHERE id = " . int($id));
        next if !defined $a || $a < ($days + 2) * 86400;
        $old++;
        line('warn', sprintf("the %s has mail of %d days, and is kept for %d: %s (expire-quarantine-cache.pl)",
                             $types[0] eq 'H' ? 'cache of ham' : 'quarantine', $a / 86400, $days, $jobs));
        line('do', $help);
    }
    line('ok', "the quarantine has nothing that is past its $keep days", $ham ? ", the cache of ham nothing past its $ham" : '')
        if !$old && $keep;

    # 2. the statistics, which stats-snapshot.pl takes each hour
    my $snap = $one->("SELECT " . $age->('MAX(taken_at)') . " FROM maia_stats_history");
    if (!defined $snap) {
        if ($young) {
            line('note', "there are no statistics yet: stats-snapshot.pl takes the first within the hour");
        } else {
            line('warn', "there are no statistics: $jobs (stats-snapshot.pl)");
            line('do', $help);
        }
    } elsif ($snap > 3 * 3600) {
        line('warn', sprintf("the last statistics are of %s ago: %s (stats-snapshot.pl)", span($snap), $jobs));
        line('do', $help);
    } else {
        line('ok', "the statistics are of the last hours");
    }

    # 3. SpamAssassin's rules in Maia's tables, for the web interface
    my $rules = $one->("SELECT COUNT(*) FROM maia_sa_rules");
    if ($rules) {
        line('ok', "it has $rules of SpamAssassin's rules, for the web interface to explain scores with");
    } elsif ($young) {
        line('note', "it has none of SpamAssassin's rules yet: load-sa-rules.pl brings them, each night");
    } else {
        line('warn', "it has none of SpamAssassin's rules: $jobs (load-sa-rules.pl)");
        line('do', $help);
    }

    # 4. someone who can change Maia's settings
    if (!$one->("SELECT COUNT(*) FROM maia_users WHERE user_level = 'S'")) {
        line('warn', "Maia has no administrator yet");
        line('do', "log in to the web interface at login.php?super=register, once, as the one who is to be");
    }
    $dbh->disconnect;
    return 0;
}

# templates FILE: the mail templates that the settings in the database name
sub templates {
    my ($file) = @_;
    my ($dsn, $user, $password) = maia_conf($file);
    my ($dbh) = dbh($dsn, $user, $password);
    return 1 if !$dbh;
    my ($reminder, $newuser, $own) = $dbh->selectrow_array("SELECT reminder_template_file, newuser_template_file, internal_auth FROM maia_config WHERE id = 0");
    line('reminder', $reminder);
    line('newuser', $newuser) if defined $own && $own eq 'Y';
    $dbh->disconnect;
    return 0;
}

# span SECONDS: in words
sub span {
    my ($s) = @_;
    return int($s / 86400) . " days" if $s >= 2 * 86400;
    return int($s / 3600) . " hours" if $s >= 2 * 3600;
    return int($s / 60) . " minutes";
}

sub mail_out {
    my ($file) = @_;
    my ($dbh) = dbh((maia_conf($file))[0 .. 2]);
    return 0 if !$dbh;
    my ($url, $host, $port) = $dbh->selectrow_array("SELECT reminder_login_url, smtp_server, smtp_port FROM maia_config WHERE id = 0");
    $dbh->disconnect;
    print "smtp $host $port\n" if defined $host && $host =~ /^[A-Za-z0-9.:_-]+$/ && defined $port && $port =~ /^\d+$/;
    print "url $url\n" if defined $url && $url =~ m{^https?://[^\s"'<>]+$}i;
    return 0;
}

# clamd: maiad connects to it as its own account, in the groups that
# $daemon_group names and no others: so does this. The version it answers
# with has the date of its signatures.
sub clamd {
    my ($file) = @_;
    my $text = join("\n", grep { !/^\s*#/ } split(/\n/, slurp($file)));
    my ($at) = $text =~ /\\&ask_daemon\s*,\s*\[\s*["'][^"']*CONTSCAN[^"']*["']\s*,\s*["']([^"']+)["']/;
    my $backup = $text =~ /\@av_scanners_backup\s*=.*?clamscan/s;
    if (!defined $at) {
        line('note', "maiad.conf names no clamd in \@av_scanners: how else it scans for viruses is not checked");
        return 0;
    }
    my ($user) = $text =~ /^\s*\$daemon_user\s*=\s*["']([^"']+)["']/m;
    my ($groups) = $text =~ /^\s*\$daemon_group\s*=\s*["']([^"']+)["']/m;
    my @said;
    pipe(my $r, my $w) or return 1;
    my $pid = fork();
    return 1 if !defined $pid;
    if (!$pid) {
        close($r);
        my $uid = defined $user ? getpwnam($user) : undef;
        my @gids = grep { defined } map { /^\d+$/ ? $_ : scalar(getgrnam($_)) } split(/[\s,]+/, defined $groups ? $groups : '');
        if ($> == 0 && defined $uid && @gids) {
            $( = $gids[0]; $) = join(' ', $gids[0], @gids);
            $< = $uid; $> = $uid;
        }
        my $s;
        if ($at =~ m{^/}) {
            require IO::Socket::UNIX;
            $s = IO::Socket::UNIX->new(Peer => $at, Timeout => 10);
        } else {
            require IO::Socket::INET;
            $s = IO::Socket::INET->new(PeerAddr => $at, Timeout => 10);
        }
        if (!$s) {
            my $why = "$!";
            $why = "there is no such socket: it does not run, or has another one" if $why =~ /no such file/i;
            $why = "nothing listens there: it does not run" if $why =~ /refused|invalid argument/i;
            $why = "maiad's account may not use the socket: it is another group's" if $why =~ /permission/i;
            print $w "fail $why\n";
        } else {
            $SIG{ALRM} = sub { print $w "fail it does not answer within 20 seconds\n"; close($w); POSIX::_exit(0) };
            require POSIX;
            alarm(20);
            print $s "nVERSION\n";
            my $answer = <$s>;
            $answer = '' if !defined $answer;
            $answer =~ s/\s+$//;
            # (Ubuntu's does not say its version: that is an answer, too)
            print $w $answer =~ /clam/i ? "is $answer\n" : $answer =~ /UNAVAILABLE/ ? "is ClamAV\n" : "fail it answers \"$answer\"\n";
        }
        close($w);
        require POSIX;
        POSIX::_exit(0);
    }
    close($w);
    my $got = <$r>;
    waitpid($pid, 0);
    $got = "fail it could not be asked" if !defined $got;
    chomp($got);
    if ($got =~ s/^fail //) {
        line($backup ? 'warn' : 'bad', "maiad cannot reach clamd at $at: $got. ",
             $backup ? "Every message is scanned by the backup scanner, clamscan, which is much slower"
                     : "Mail is not scanned for viruses");
        line('do', "start clamd, or see that \@av_scanners in $file has its socket (LocalSocket in clamd.conf), and \$daemon_group its group");
        return 0;
    }
    my ($version, $number, $date) = split(m{/}, substr($got, 3), 3);
    # where it does not say, the file of its signatures does
    my ($here, $here_date) = signatures_here();
    ($number, $date) = ($here, $here_date) if !defined $date;
    if (!defined $date) {
        line('warn', "clamd ($version, at $at) answers maiad's account, and says nothing of its signatures");
        return 0;
    }
    my $days = days_since($date);
    if (defined $days && $days > 2) {
        line('warn', "clamd ($version, at $at) has signatures of $days days ago ($number). ClamAV brings out new ones nearly every day");
        if (defined $here && $number =~ /^\d+$/ && $here > $number) {
            line('do', "newer ones ($here) are on this host already: clamd reads them by itself, within 10 minutes as it comes (SelfCheck in clamd.conf), or when it is started again");
        } else {
            line('do', "freshclam brings new ones: see that its service or job runs, and what it says (",
                 $^O eq 'linux' ? "journalctl -u clamav-freshclam -n 30" : "in its log, which UpdateLogFile in freshclam.conf names", ")");
        }
    } else {
        line('ok', "clamd ($version) answers maiad's account at $at, with signatures of ",
             !defined $days ? $date : $days < 1 ? "today" : $days < 2 ? "yesterday" : "$days days ago");
    }
    return 0;
}

# signatures_here: the number and the date of the newest signatures in ClamAV's
# folder, from the first line of the file:
# "ClamAV-VDB:26 Dec 2026 09-47 +0000:27866:..."
# (MAIA_CHECK_CLAMDB: another folder, for tests)
sub signatures_here {
    my ($number, $date);
    for my $f (map { glob("$_/daily.c?d") } $ENV{MAIA_CHECK_CLAMDB} // qw(/var/lib/clamav /var/db/clamav /var/clamav)) {
        open(my $fh, '<', $f) or next;
        read($fh, my $head, 200);
        if ($head =~ /^ClamAV-VDB:(\d+) ([A-Z][a-z]{2}) (\d{4}) (\d+)-(\d+)[^:]*:(\d+):/ && (!defined $number || $6 > $number)) {
            ($number, $date) = ($6, "$2 $1 $4:$5:00 $3");
        }
    }
    return ($number, $date);
}

# days_since "Fri Dec 26 09:47:13 2026"
sub days_since {
    my ($mon, $day, $h, $m, $s, $year) = $_[0] =~ /([A-Z][a-z]{2})\s+(\d+)\s+(\d+):(\d+):(\d+)\s+(\d{4})/ or return undef;
    require Time::Local;
    my $t = eval { Time::Local::timelocal($s, $m, $h, $day, $month{$mon}, $year) };
    return defined $t ? int((time() - $t) / 86400 + 0.0001) : undef;
}

sub days {
    my $line = <STDIN>;
    defined $line or return 1;
    my ($mon, $day, $h, $m, $s, $year) = $line =~ /([A-Z][a-z]{2})\s+(\d+)\s+(\d+):(\d+):(\d+)\s+(\d{4})/ or return 1;
    require Time::Local;
    my $t = eval { Time::Local::timegm($s, $m, $h, $day, $month{$mon}, $year) };
    defined $t or return 1;
    my $left = ($t - time()) / 86400;
    print int($left < 0 ? $left - 1 : $left), "\n";
    return 0;
}

# dns: 1. the blocklists have an address of their own for a test, and answers
# of their own for who asks through a resolver they do not serve. 2. The
# newest rules: sa-update asks the same.
sub dns {
    my ($version, $folder, $skip) = @_;
    if (!eval { require Net::DNS; 1 }) {
        line('note', "Perl's Net::DNS is not installed: the blocklists are not tried");
        return 0;
    }
    my $res = Net::DNS::Resolver->new(udp_timeout => 5, tcp_timeout => 5, retry => 2, retrans => 3);
    my $ask = sub {
        my ($name, $type) = @_;
        my $reply = eval { $res->send($name, $type) };
        return ('none') if !$reply || !eval { $reply->header };
        my $rcode = $reply->header->rcode;
        return ($rcode, map { $_->type eq 'A' ? $_->address : $_->type eq 'TXT' ? join('', $_->txtdata) : () } $reply->answer);
    };
    my ($rcode, @got) = $ask->('spamassassin.org', 'NS');
    if ($rcode eq 'none' || $rcode eq 'SERVFAIL' || $rcode eq 'REFUSED') {
        line('bad', "names are not looked up on this host: its resolver (/etc/resolv.conf) ",
             $rcode eq 'none' ? 'does not answer' : "answers $rcode");
        line('do', "SpamAssassin's network tests, and sending mail, need one that works");
        return 0;
    }
    if ($skip) {
        line('note', "SpamAssassin is set not to ask the DNS blocklists (skip_rbl_checks)");
    } else {
        my (@ok, @refused, @silent);
        for my $l ([ 'Spamhaus', '2.0.0.127.zen.spamhaus.org', '^127\.0\.', '^127\.255\.255\.' ],
                   [ 'URIBL', 'test.uribl.com.multi.uribl.com', '^127\.0\.0\.(?!1$)', '^127\.0\.0\.1$' ],
                   [ 'SURBL', 'test.surbl.org.multi.surbl.org', '^127\.0\.0\.(?!1$)', '^127\.0\.0\.1$' ],
                   [ 'DNSWL', '2.0.0.127.list.dnswl.org', '^127\.0\.(?!0\.255$)', '^127\.0\.0\.255$' ]) {
            my ($name, $query, $like, $no) = @$l;
            my ($rc, @a) = $ask->($query, 'A');
            if (grep { /$no/ } @a) { push @refused, $name }
            elsif (grep { /$like/ } @a) { push @ok, $name }
            else { push @silent, "$name (" . ($rc eq 'none' ? 'no answer' : @a ? join(' ', @a) : $rc) . ")" }
        }
        line('ok', "blocklists that answer this host: ", join(', ', @ok)) if @ok;
        if (@refused) {
            line('warn', "blocklists that refuse this host's questions: ", join(', ', @refused),
                 ". They do so for a resolver that many share, such as a provider's or 8.8.8.8");
            line('do', "have this host ask the names itself: a resolver of its own (unbound), named in /etc/resolv.conf");
        }
        if (@silent) {
            line('warn', "blocklists that do not answer as they should: ", join(', ', @silent));
            line('do', "try one: host -t A 2.0.0.127.zen.spamhaus.org");
        }
    }
    # (4.0.3 asks for 3.0.4.updates.spamassassin.org)
    my @v = $version =~ /^(\d+)\.(\d+)\.(\d+)/ or return 0;
    my ($rc, $new) = $ask->("$v[2].$v[1].$v[0].updates.spamassassin.org", 'TXT');
    my $cf = "$folder/updates_spamassassin_org.cf";
    my ($have) = slurp($cf) =~ /^#\s*UPDATE version (\d+)/m;
    if (!defined $have) {
        # (never updated: check.sh has said so)
    } elsif (defined $new && $new =~ /^(\d+)$/) {
        my $days = int(-M $cf);
        if ($new <= $have) {
            line('ok', "SpamAssassin's rules here are the newest there are ($have)");
        } elsif ($days >= 3) {
            line('warn', "SpamAssassin's rules here are of $days days ago ($have), and there are newer ones ($new)");
            line('do', "see that the nightly job runs, and what sa-update says: sa-update -v");
        } else {
            line('ok', "SpamAssassin's rules here are of the last days ($have; the newest are $new)");
        }
    } elsif (-M $cf > 14) {
        line('warn', sprintf("SpamAssassin's rules here are of %d days ago (%s)", -M $cf, $have));
        line('do', "see that the nightly job runs, and what sa-update says: sa-update -v");
    }
    return 0;
}

sub web {
    my (@urls) = @_;
    if (!eval { require HTTP::Tiny; 1 }) {
        line('note', "Perl's HTTP::Tiny is not installed: the login page is not fetched");
        return 0;
    }
    # (a certificate that localhost has none for is no reason to stop)
    my $http = HTTP::Tiny->new(timeout => 30, verify_SSL => 0, max_redirect => 5, agent => 'maia-check ');
    my $get = sub {
        my ($url) = @_;
        return { status => 599, content => "Perl's IO::Socket::SSL is not installed", url => $url, headers => {} }
            if $url =~ /^https/i && !eval { require IO::Socket::SSL; require Net::SSLeay; 1 };
        return $http->get($url);
    };
    my @said;
    for my $url (@urls) {
        my $r = $get->($url);
        my $page = defined $r->{content} ? $r->{content} : '';
        my $at = defined $r->{url} ? $r->{url} : $url;
        if ($r->{status} == 200 && $page =~ /id="loginform"|action="xlogin\.php"/) {
            line('ok', "$at shows Maia's login page");
            if ($page =~ /<b>(Warning|Notice|Deprecated|Fatal error)<\/b>:\s*(.{1,200})/s) {
                (my $t = $2) =~ s/<[^>]*>//g;
                line('warn', "PHP writes into that page: $1: $t");
                line('do', "set display_errors = Off in php.ini, and look into what it says");
            }
            (my $base = $at) =~ s/[^\/]*(?:\?.*)?$//;
            print "url $base\n";
            configtest($get->($base . 'admin/configtest.php'));
            return 0;
        }
        if ($r->{status} == 401) {
            line('note', "$at asks for a login of the web server's own first: Maia's page behind it is not looked at");
            return 0;
        }
        (my $t = $page) =~ s/<[^>]*>/ /g;
        $t =~ s/\s+/ /g;
        $t =~ s/^\s+|\s+$//g;
        push @said, [ $r->{status}, $url, $r->{status} == 599 ? $t : "HTTP $r->{status}" . ($r->{status} >= 500 || $r->{status} == 200 ? ($t ne '' ? ": " . substr($t, 0, 160) : ', and an empty page') : '') ];
    }
    # what is most telling: an error of the page's own, before a page that is
    # not there, before no connection
    my $rank = sub { my $s = $_[0][0]; $s == 599 ? 0 : $s == 200 ? 2 : $s >= 500 ? 3 : 1 };
    my ($best) = sort { $rank->($b) <=> $rank->($a) } @said;
    if (!$best) {
        line('note', "the web interface's address is not known: ./install --check --url=ADDRESS names it");
    } elsif ($best->[0] == 599) {
        line('bad', "no web server answers at ", join(' or ', map { $_->[1] } @said), ": $best->[2]");
        line('do', "start it; or, where the web interface has another address: ./install --check --url=ADDRESS");
    } elsif ($best->[0] >= 500) {
        line('bad', "$best->[1] does not work: $best->[2]");
        line('do', "the web server's error log, or PHP's, says why");
    } elsif ($best->[0] == 200) {
        line('bad', "$best->[1] does not show Maia's login page: $best->[2]");
        line('do', "see that the web server runs PHP there; where the web interface has another address: ./install --check --url=ADDRESS");
    } else {
        line('warn', "Maia's login page is not at ", join(' or ', map { $_->[1] } @said), ": $best->[2]");
        line('do', "where the web interface has another address: ./install --check --url=ADDRESS");
    }
    return 0;
}

# configtest RESPONSE: the rows of admin/configtest.php that failed
sub configtest {
    my ($r) = @_;
    if ($r->{status} != 200 || $r->{content} !~ /configtest|<b>(?:OK|FAILED|SKIPPED)<\/b>/i) {
        print "configtest none\n";
        return;
    }
    my $page = $r->{content};
    $page =~ s/\s+/ /g;
    my $n = 0;
    for my $row (split(/<\/tr>/i, $page)) {
        next unless $row =~ /<b>\s*FAILED/i;
        my ($name) = $row =~ /<td[^>]*>(.*?)<\/td>/i;
        (my $t = $row) =~ s/^.*?<\/td>//i;
        for ($name, $t) { $_ = '' if !defined; s/<[^>]*>/ /g; s/&nbsp;/ /g; s/\s+/ /g; s/^ | $//g; s/^FAILED[\s:]*//; }
        line('bad', "the web interface needs $name: $t");
        $n++;
    }
    line('ok', "admin/configtest.php there has nothing to complain about") if !$n;
}

# mail: --mail=ADDRESS. The sender is no one: the messages come from
# addresses at maia-check.invalid, a domain that cannot exist, with an empty
# envelope sender, so that nothing is ever sent back, and so that what
# SpamAssassin remembers of a sender (TxRep), who scored 1000 with the sample
# of spam, is no one's record. That record is removed afterwards.
my $check_domain = 'maia-check.invalid';
sub mail {
    my ($to, $port, $seconds, $conf, @files) = @_;
    my $server = '127.0.0.1';
    if ($port =~ /^\[?([^\[\]]+?)\]?:(\d+)$/) { ($server, $port) = ($1, $2) }
    require Net::SMTP;
    require POSIX;
    my $dbh = $conf ne '' && -f $conf ? (dbh((maia_conf($conf))[0 .. 2]))[0] : undef;
    my $id = POSIX::strftime('%Y%m%d-%H%M%S', localtime) . "-$$";
    my $begun = time();
    # (in halves: this file is no sample of either itself)
    my $gtube = 'XJS*C4JDBQADN1.NSBN3*2IDNEN*' . 'GTUBE-STANDARD-ANTI-UBE-TEST-EMAIL*C.34X';
    my $eicar = 'X5O!P%@AP[4\\PZX54(P^)7CC)7}$' . 'EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*';
    my @mail = (
        { kind => 'clean', name => 'the clean message', subject => 'a clean message' },
        { kind => 'spam', name => "the sample of spam (GTUBE)", subject => 'the sample of spam' },
        { kind => 'virus', name => "the sample of a virus (EICAR)", subject => 'the sample of a virus' },
    );
    # where the log is now: what comes after it is read
    my %from = map { $_ => -s $_ } grep { -f } @files;
    my $log = sub {
        my @lines;
        if (-d '/run/systemd/system' && open(my $j, '-|', "journalctl --no-pager -q -o short --since '\@$begun' 2>/dev/null")) {
            @lines = <$j>;
            close($j);
        }
        for my $f (keys %from) {
            open(my $fh, '<', $f) or next;
            # (a log that was begun anew meanwhile is read from its start)
            seek($fh, $from{$f}, 0) if -s $fh >= $from{$f};
            push @lines, <$fh>;
            close($fh);
        }
        return @lines;
    };
    chomp(my $host = `uname -n`);
    for my $m (@mail) {
        $m->{id} = "$id.$m->{kind}\@$check_domain";
        $m->{full} = "Maia Mailguard's check $id: $m->{subject}";
        my $text = "This message was sent by \"./install --check --mail\" on $host, the host\n" .
                   "of this Maia Mailguard, to see that mail comes through as it should. There\n" .
                   "is nothing to do about it, and it can be deleted.\n";
        my @head = ("From: Maia Mailguard's check <$m->{kind}\@$check_domain>", "To: <$to>", "Subject: $m->{full}",
                    "Date: " . english_date(), "Message-ID: <$m->{id}>", "MIME-Version: 1.0");
        my $body;
        if ($m->{kind} eq 'virus') {
            require MIME::Base64;
            my $b = "maia-check-$id";
            push @head, "Content-Type: multipart/mixed; boundary=\"$b\"";
            $body = "--$b\nContent-Type: text/plain; charset=us-ascii\n\n$text\n--$b\n" .
                    "Content-Type: application/octet-stream; name=\"eicar.txt\"\nContent-Transfer-Encoding: base64\n" .
                    "Content-Disposition: attachment; filename=\"eicar.txt\"\n\n" . MIME::Base64::encode_base64($eicar) . "\n--$b--\n";
        } else {
            push @head, "Content-Type: text/plain; charset=us-ascii";
            $body = $text . ($m->{kind} eq 'spam' ? "\n$gtube\n" : '');
        }
        my $smtp = Net::SMTP->new($server, Port => $port, Timeout => 60, Hello => $host);
        if (!$smtp) {
            line('bad', "nothing takes mail at $server:$port: the messages could not be sent");
            return 0;
        }
        my $ok = $smtp->mail('') && $smtp->to($to) && $smtp->data(join("\n", @head) . "\n\n" . $body);
        my $said = join(' ', $smtp->code || '', $smtp->message || '');
        $said =~ s/\s+/ /g;
        $smtp->quit;
        if (!$ok) {
            line('bad', "$m->{name} was not taken at port $port: $said");
            line('do', $said =~ /relay|user unknown|unknown in|does not exist/i
                ? "this host has to take mail for that address: name one of a domain that Maia filters"
                : "the mail log has more of it");
            # (the others would fare no better)
            return 0;
        }
        ($m->{queue}) = $said =~ /queued as ([0-9A-Za-z]+)/;
        $m->{sent} = time();
    }

    # What becomes of them. maiad says it in one line of the log each ("Passed
    # CLEAN, ... Message-ID: <...>, Hits: 0.1, 2310 ms"); Maia's database has
    # them by their subject; and Postfix's lines have the message's name in
    # its queue, and once it came back from maiad, another one.
    my $end = time() + $seconds;
    my ($rest, $heard);
    while (1) {
        my @lines = $log->();
        $heard ||= @lines;
        for my $m (@mail) {
            if (!$m->{did}) {
                for (@lines) {
                    next unless index($_, "<$m->{id}>") >= 0 && /\b(Passed|Blocked) ([A-Z-]+)(?: \((.*?)\))?,/;
                    @$m{qw(did as virus)} = ($1, $2, $3);
                    ($m->{hits}) = /, Hits: (-?[\d.]+)/;
                    ($m->{ms}) = /, (\d+) ms/;
                }
            }
            if ($dbh && !$m->{type}) {
                my ($type, $score) = eval { $dbh->selectrow_array(
                    "SELECT r.type, m.score FROM maia_mail m, maia_mail_recipients r WHERE m.id = r.mail_id AND m.subject = ? AND r.type <> 'X' ORDER BY m.id DESC",
                    undef, $m->{full}) };
                if (defined $type) {
                    $m->{type} = $type;
                    $m->{hits} = $score if !defined $m->{hits} && defined $score;
                    $m->{seen} = time();
                }
            }
            if ($m->{queue}) {
                for (@lines) {
                    next unless /[\s:]\Q$m->{queue}\E: to=<.*? relay=(.*?),.* status=(\w+) \((.*)\)\s*$/;
                    my ($relay, $status, $why) = ($1, $2, $3);
                    if (!$m->{back} && $status eq 'sent' && $why =~ /.*queued as ([0-9A-Za-z]+)/) {
                        $m->{back} = 1;
                        $m->{queue} = $1;
                        next;
                    }
                    @$m{qw(relay status why)} = ($relay, $status, $why);
                }
            }
        }
        my $open = grep { !$_->{did} && !$_->{type} } @mail;
        # (one that maiad let through: where Postfix took it, too)
        # And the log's line for each, which maiad writes a moment after the
        # database has the message.
        my $way = grep { $_->{did} ? $_->{queue} && $_->{did} eq 'Passed' && !$_->{status} : $heard } @mail;
        $rest ||= time() + 20 if !$open;
        last if !$open && (!$way || time() >= $rest) || time() >= $end;
        select(undef, undef, undef, 1);
    }

    my $on = filtered($dbh, $to);
    my @off;
    for my $m (@mail) {
        my $as = $m->{as} || { H => 'CLEAN', W => 'CLEAN', S => 'SPAM', P => 'SPAM', V => 'INFECTED', F => 'BANNED', B => 'BAD-HEADER', L => 'BLACKLISTED' }->{$m->{type} || ''};
        if (!defined $as) {
            line('bad', "$m->{name}: nothing came of it in ", span(time() - $m->{sent}), defined $m->{status} ? ": Postfix has it as $m->{status} ($m->{why})" : '');
            line('do', "see that maiad runs, and what the mail log says of <$m->{id}>");
            next;
        }
        my $passed = $m->{did} ? $m->{did} eq 'Passed' : $m->{type} =~ /[HWP]/;
        my $how = defined $m->{ms} ? sprintf(" in %.1f seconds", $m->{ms} / 1000) : '';
        my $score = defined $m->{hits} ? sprintf(", with a score of %.1f", $m->{hits}) : '';
        # (one that nobody looked for, as the address's settings have it)
        if ($passed && exists $on->{$m->{kind}} && !$on->{$m->{kind}} && $as ne 'SPAM' && $as ne 'INFECTED') {
            push @off, $m->{kind};
            next;
        }
        if ($m->{kind} eq 'clean') {
            if ($as ne 'CLEAN') {
                line('warn', "$m->{name} was taken for $as$score", $passed ? ', and passed on' : '');
                line('do', "the tests that made its score are on its page in the web interface");
            } elsif (($m->{status} || '') eq 'sent') {
                line('ok', "$m->{name} was scanned$how$score, and delivered ($m->{relay}: ", short($m->{why}), ")");
            } elsif (defined $m->{status}) {
                line('warn', "$m->{name} was scanned$how$score, and is not delivered: $m->{status} ($m->{why})");
                line('do', "that is Postfix's to do: the address has to have a mailbox here, or a server to go on to (docs/mail-routing.txt)");
            } else {
                line('ok', "$m->{name} was scanned$how$score, and passed on");
            }
        } elsif ($m->{kind} eq 'spam') {
            if ($as eq 'SPAM') {
                line('ok', "$m->{name} was found$how$score, ", $passed ? "and passed on, marked, as the address's settings want it" : "and is in the quarantine");
            } else {
                line('bad', "$m->{name} was not found: it was taken for $as$score", $passed ? ', and passed on' : '');
                line('do', ($m->{hits} || 0) > 900 ? "spam filtering is off, or passes spam on, in that address's settings or in the System Configuration"
                                                   : "see that spam filtering is on for the address and in the System Configuration, and that SpamAssassin works, above");
            }
        } else {
            if ($as eq 'INFECTED') {
                line('ok', "$m->{name} was found$how", $m->{virus} ? " ($m->{virus})" : '', $passed ? ", and passed on, as the address's settings want it" : ", and is in the quarantine");
            } else {
                line('bad', "$m->{name} was not found: it was taken for $as$score", $passed ? ', and passed on' : '');
                line('do', "see that virus scanning is on for the address and in the System Configuration, and that clamd works, above");
            }
        }
    }
    if (@off) {
        line('warn', @off == 2 ? "nothing is filtered in mail for $to: both samples went through" :
                     $off[0] eq 'spam' ? "spam is not filtered in mail for $to: the sample of spam (GTUBE) went through" :
                     "viruses are not looked for in mail for $to: the sample of a virus (EICAR) went through");
        line('do', "that is how its settings in Maia are. To have it filtered, log in to the web interface for that address, and choose another protection level on its first page");
    }
    # what SpamAssassin noted of the senders
    if ($dbh) {
        for my $t (qw(txrep awl)) {
            eval { local $dbh->{PrintError} = 0; $dbh->do("DELETE FROM $t WHERE email LIKE ?", undef, "%$check_domain") };
        }
        $dbh->disconnect;
    }
    return 0;
}

sub filters {
    my ($to, $conf) = @_;
    my ($dbh) = dbh((maia_conf($conf))[0 .. 2]);
    my $n = 0;
    if ($dbh) {
        (my $domain = lc($to)) =~ s/^.*\@/\@/;
        ($n) = $dbh->selectrow_array("SELECT COUNT(*) FROM maia_domains WHERE LOWER(domain) = ?", undef, $domain);
        ($n) = $dbh->selectrow_array("SELECT COUNT(*) FROM users WHERE email IN (?, ?)", undef, lc($to), $domain) if !$n;
        $dbh->disconnect;
    }
    print $n ? "yes\n" : "no\n";
    return 0;
}

# filtered DBH ADDRESS: whether spam and viruses are looked for in its mail, by
# the settings that maiad goes by: the address's own, or else its domain's, or
# else those for all
sub filtered {
    my ($dbh, $to) = @_;
    my %on = (spam => 1, virus => 1);
    return \%on if !$dbh;
    (my $domain = lc($to)) =~ s/^.*\@/\@/;
    for my $who (lc($to), $domain, '@.') {
        my $p = eval { $dbh->selectrow_arrayref("SELECT policy.bypass_spam_checks, policy.bypass_virus_checks FROM users, policy WHERE policy.id = users.policy_id AND users.email = ?", undef, $who) };
        next if !$p;
        @on{qw(spam virus)} = map { ($_ || '') eq 'Y' ? 0 : 1 } @$p;
        last;
    }
    return \%on;
}

# short TEXT: cut, for the middle of a line
sub short {
    my ($t) = @_;
    return length($t) > 90 ? substr($t, 0, 87) . '...' : $t;
}

# english_date: now, as a message's Date has it
sub english_date {
    my @t = localtime;
    my @days = qw(Sun Mon Tue Wed Thu Fri Sat);
    my %name = reverse %month;
    return sprintf("%s, %d %s %d %02d:%02d:%02d %s", $days[$t[6]], $t[3], $name{$t[4]}, $t[5] + 1900, @t[2, 1, 0], POSIX::strftime('%z', @t));
}

# trouble LINE: maiad's message, where it is one of trouble. By how maiad begins
# such messages, or by the words that it has in capitals for them: the other
# lines have words of the mail's in them (a subject, an address, a file's name),
# or the names of Perl's modules, of which one is Fatal.pm.
sub trouble {
    my ($text) = $_[0] =~ /\]:\s*(?:<[\w.]+>\s*)?(?:\((?:\d+-)+\d+(?:-\d+)?\)\s*)?(?:\([!]+\)\s*)?(.*?)\s*$/ or return undef;
    return undef if $text =~ /^(?:Passed|Blocked|SPAM|extra modules loaded|modules loaded|\.\.\.)/;
    return $text if $text =~ /\b(?:TROUBLE|FAILED|TIMED OUT)\b|^FATAL: |^(?:run_command\w*|\S+): child process \[/
        || $text =~ /(?:is|TO BE) (?:to be )?PRESERVED\b|^PRESERVING EVIDENCE/
        || $text =~ /^(?:connect_to_\w+|lookup_\w+): (?:unable to connect|bind \S+ failed|DBD)|Can't connect to|SQL server\(s\) not reachable/
        || $text =~ /^Maia: \[\w+\] Couldn't |^WARN: all \w+ virus scanners failed|^Error in config file/;
    return undef;
}
# (maiad's lines, by the name of the program before its number: with its path
# where maiad writes its log itself, and does not leave it to syslog)
my $of_maiad = qr{ (?:\S*/)?(?:maiad|amavisd?)\[\d+\]: };
sub maiad_log {
    my (@files) = @_;
    my $stdin = grep { $_ eq '-' } @files;
    # (the lines that tell of trouble are kept, and the others only counted: a
    # busy server's day has a million of them)
    my (@lines, $seen);
    my $look = sub {
        $seen++;
        push @lines, $_[0] if defined trouble($_[0]);
    };
    my $from = time() - 86400;
    if ($stdin) {
        # (whoever sends them has asked for a day of them, perhaps: a line
        # without a time counts)
        while (<STDIN>) {
            next unless /$of_maiad/;
            my $t = when($_);
            $look->($_) if !defined $t || $t >= $from;
        }
    } elsif (-d '/run/systemd/system' && open(my $j, '-|', "journalctl --no-pager -q -o short-iso --since '24 hours ago' 2>/dev/null")) {
        while (<$j>) { $look->($_) if /$of_maiad/ }
        close($j);
    }
    my $where = $stdin ? 'the log that was given' : "systemd's journal";
    if (!$seen && !$stdin) {
        for my $f (@files) {
            open(my $fh, '<', $f) or next;
            $where = $f;
            # (a day of a busy server: the last 200 MB at most)
            seek($fh, -200_000_000, 2) if -s $fh > 200_000_000;
            # (once one is of the last day, so are those after it)
            my $in = 0;
            while (<$fh>) {
                next unless /$of_maiad/;
                if (!$in) {
                    my $t = when($_);
                    $in = 1 if defined $t && $t >= $from;
                }
                $look->($_) if $in;
            }
            close($fh);
            last if $seen;
        }
    }
    if (!$seen) {
        line('note', "maiad logged nothing in the last day that is found here (looked in ",
             $stdin ? $where : join(', ', (-d '/run/systemd/system' ? "systemd's journal" : ()), grep { -f } @files) || 'no log', ")");
        return 0;
    }
    my (%n, %last, @order);
    for (@lines) {
        my $key = trouble($_);
        (my $shown = $key) =~ s/^(.{180}).+/$1.../;
        $key =~ s/<[^>]*>/<>/g;
        $key =~ s/[0-9A-Fa-f]{6,}|\d+/N/g;
        $key = substr($key, 0, 90);
        push @order, $key if !$n{$key}++;
        $last{$key} = [ /^(\S+T\S+|\w{3}\s+\d+ \S+)/ ? $1 : '', $shown ];
    }
    my $total = 0;
    $total += $_ for values %n;
    if (!$total) {
        line('ok', "maiad logged no trouble in the last day (", $seen, " lines, in $where)");
        return 0;
    }
    my @top = sort { $n{$b} <=> $n{$a} } @order;
    # (how long ago the last of it was: whether it goes on)
    my $ago = when($lines[-1]);
    $ago = defined $ago && $ago <= time() ? ($total == 1 ? ', ' : ', the last of them ') . span(time() - $ago) . ' ago' : '';
    line('warn', "maiad logged trouble in the last day, ", $total == 1 ? 'once' : "$total times", "$ago (in $where)");
    for my $k (@top[0 .. ($#top > 3 ? 3 : $#top)]) {
        line('do', ($n{$k} > 1 ? "$n{$k} times, last at " : "at "), "$last{$k}[0]: $last{$k}[1]");
    }
    line('do', "and ", $#top - 3, " more kinds of it") if $#top > 3;
    return 0;
}

# when LINE: the time a line of syslog has, as "Dec 27 08:01:02",
# "2026-12-27T08:01:02+01:00" or "2026-12-27T08:01:02.123Z"
sub when {
    my ($line) = @_;
    require Time::Local;
    if ($line =~ /^(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d):(\d\d)(?:[.,]\d+)?(?:(Z)|([-+])(\d\d):?(\d\d))?/) {
        my @t = ($6, $5, $4, $3, $2 - 1, $1);
        return eval { Time::Local::timelocal(@t) } if !defined $7 && !defined $8;
        my $off = defined $8 ? ($9 * 3600 + $10 * 60) * ($8 eq '-' ? -1 : 1) : 0;
        return eval { Time::Local::timegm(@t) - $off };
    }
    my ($mon, $day, $h, $m, $s) = $line =~ /^([A-Z][a-z]{2})\s+(\d+)\s+(\d+):(\d+):(\d+)/ or return undef;
    return undef if !exists $month{$mon};
    my $year = (localtime)[5] + 1900;
    my $t = eval { Time::Local::timelocal($s, $m, $h, $day, $month{$mon}, $year) };
    return undef if !defined $t;
    # (December's lines, in January)
    $t = eval { Time::Local::timelocal($s, $m, $h, $day, $month{$mon}, $year - 1) } if $t > time() + 86400;
    return $t;
}

my $what = shift(@ARGV) || '';
my %do = (
    greet => \&greet, settings => \&settings, 'conf-db' => \&conf_db, db => \&db,
    templates => \&templates, 'mail-out' => \&mail_out, clamd => \&clamd, dns => \&dns, web => \&web, log => \&maiad_log, mail => \&mail, filters => \&filters, days => \&days,
);
$do{$what} or die "check.pl: $what is not something it checks\n";
exit($do{$what}->(@ARGV) || 0);
