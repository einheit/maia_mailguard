#!/usr/bin/env perl
# sa-sql.pl: SpamAssassin's Bayes data and its record of senders (TxRep) in
# Maia's database, for the installers (frontend/sa-sql.sh) and the upgrade
# (upgrade/maia-upgrade.sh). See docs/bayes-txrep-sql.txt.
#
#   perl frontend/sa-sql.pl setup --conf maia.conf --dir DIR --account NAME
#       writes SpamAssassin's settings for both, in DIR, its settings folder;
#       makes TxRep's table where the database has none; and tries both, as
#       NAME, Maia's account: what does not work here is left off
#   perl frontend/sa-sql.pl look --dir DIR --account NAME [--no-count]
#       changes nothing, and says what a host that keeps TxRep in SQL has:
#       how many of its records are wrong, and whether this SpamAssassin
#       counts them right, as it is set here (not with --no-count: that is
#       tried, which takes hundreds of small steps in the database)
#   perl frontend/sa-sql.pl lines --dir DIR --account NAME
#       adds the settings that make SpamAssassin count right
#   perl frontend/sa-sql.pl start-over --dir DIR --account NAME
#       empties TxRep's table, and keeps a copy of it in the database
#
# It prints one line for each thing it has to say, "ok", "warn", "fail" or
# "say" and the text, and for "look" NAME=VALUE lines. --limit SECONDS: how
# long each test of SpamAssassin's own may take: another session can hold a
# lock on what it needs, and it would wait for that without end ("look" says
# late=SECONDS then). The shell shows what it prints as
# the installers show theirs. Status 0 when it is done, 1 when it could not
# do it.
use strict;
use warnings;
use Getopt::Long;
use POSIX ();

my $action = shift(@ARGV) || '';
my ($conf_file, $sa_dir, $account, $limit, $no_count) = ('maia.conf', '', '', 0, 0);
GetOptions('conf=s' => \$conf_file, 'dir=s' => \$sa_dir, 'account=s' => \$account, 'limit=i' => \$limit, 'no-count' => \$no_count)
    && $action =~ /^(?:setup|look|lines|start-over|as-account)$/ && $sa_dir ne '' && $account ne ''
    or die "usage: sa-sql.pl setup|look|lines|start-over --dir DIR --account NAME [--conf maia.conf] [--limit SECONDS] [--no-count]\n";

# read before local.cf (SpamAssassin reads a folder's files by name), so
# that a line of the site's own in local.cf has the last word
my $bayes_file = "$sa_dir/10_maia_bayes.cf";
my $txrep_file = "$sa_dir/10_maia_txrep.cf";
my $lines_file = "$sa_dir/10_maia_txrep_counts.cf";
# (*.pre are read by name too, and a plugin learns a message in the order it
# was loaded: a TxRep before Bayes, which v320.pre loads, learned a message
# whose class was corrected three times, in SpamAssassin up to 4.0.3 without
# the fixes that Maia's own install of it has. So this one's name is last.)
my $pre_file   = "$sa_dir/zz_maia.pre";
my $pre_before = "$sa_dir/maia.pre";

# the name the tests below keep their own records under, which go again: this
# host's own, as hosts that share the database can run them at the same time
my $test_names = 'maia-installer-test';
(my $test_host = lc((POSIX::uname())[1] || 'host')) =~ s/[^a-z0-9.-]//g;
my $test_name = $test_names . '-' . substr($test_host, 0, 60);

$| = 1;
sub ok   { print "ok @_\n" }
sub note { print "say @_\n" }
sub warning { print "warn @_\n" }
sub failed  { print "fail @_\n" }
sub one_line { my $t = join(' ', map { defined $_ ? $_ : '' } @_); $t =~ s/\s+/ /g; $t =~ s/^ | $//g; $t =~ s/ at \S+ line \d+\.?$//; $t }

my (undef, undef, $uid, $gid, undef, undef, undef, $home) = getpwnam($account);
if (!defined $uid) {
    failed("there is no account named $account here");
    exit 1;
}

# as_account WHAT ARGS...: what %asked's WHAT returns, run by a new perl as
# Maia's account, which is what reads these settings later. This file is given
# to it on its standard input: the account may not be able to read the source
# tree. Returns its lines, and why it did not come to its end, if so.
my %asked;
sub as_account {
    my ($what, @args) = @_;
    open(my $self, '<', $0) or die "$0: $!\n";
    pipe(my $r, my $w) or die "pipe: $!\n";
    my $pid = fork();
    defined $pid or die "fork: $!\n";
    if (!$pid) {
        close $r;
        open(STDIN, '<&', $self); open(STDERR, '>&', $w); open(STDOUT, '>&', $w);
        eval {
            if ($> == 0) {
                $( = $gid; $) = "$gid $gid"; $< = $uid; $> = $uid;
                $> == $uid or die "could not run as $account\n";
            }
            $ENV{HOME} = $home; $ENV{USER} = $ENV{LOGNAME} = $account; chdir('/');
            exec($^X, '-', 'as-account', '--conf', $conf_file, '--dir', $sa_dir, '--account', $account,
                 '--limit', $limit, $what, @args)
                or die "$^X: $!\n";
        };
        print STDOUT '!' . one_line($@) . "\n";
        POSIX::_exit(1);
    }
    close $w; close $self;
    my (@lines, @noise, $why, $late);
    local $SIG{ALRM} = sub { $late = 1; kill('TERM', $pid) };
    alarm($limit) if $limit;
    while (my $l = <$r>) {
        chomp $l;
        if ($l =~ s/^=//) { push @lines, $l } elsif ($l =~ s/^!//) { $why = $l } elsif ($l =~ /\S/) { push @noise, $l }
    }
    close $r;
    waitpid($pid, 0);
    my $status = $?;
    alarm(0);
    $why = "the database did not answer within $limit seconds" if $late;
    if ($status && !defined $why) {
        $why = ($status & 127) ? 'Perl crashed, with signal ' . ($status & 127) : $noise[-1] || 'status ' . ($status >> 8);
    }
    return { lines => \@lines, noise => \@noise, late => $late, why => defined $why ? one_line($why) : undef };
}

# a session of a test that was stopped goes too: the server would go on
# waiting for the lock, and then do what the test had asked for
sub limited {
    my ($dbh) = @_;
    return $dbh if !$limit || !$dbh;
    my $name = $dbh->{Driver}{Name} || '';
    if ($name eq 'Pg') {
        $dbh->do('SET statement_timeout = ' . (($limit + 5) * 1000));
    } elsif ($name =~ /^(?:mysql|MariaDB)$/) {
        $dbh->do('SET SESSION lock_wait_timeout = ' . ($limit + 5));
        $dbh->do('SET SESSION innodb_lock_wait_timeout = ' . ($limit + 5));
    }
    return $dbh;
}

# SpamAssassin, with the settings in $sa_dir, those in $more after them, and
# no user's own
sub spamassassin {
    my ($more) = @_;
    require Mail::SpamAssassin;
    my $sa = Mail::SpamAssassin->new({
        site_rules_filename => $sa_dir, userprefs_filename => '/dev/null',
        dont_copy_prefs => 1, local_tests_only => 1, home_dir_for_helpers => $home,
        (defined $more ? (post_config_text => $more) : ()),
    });
    $sa->init(1);
    return $sa;
}

# the count test: a sender whose mail is signed by it alone, by it and its
# mailing service, not signed but passing SPF, and neither, as TxRep.pm asks
# for each; every message -5 points. Afterwards every record has to average
# -5, and the ones each message counts for have to count them all.
# Returns "right", or what is wrong.
sub count_test {
    my ($conf, %set) = @_;
    require Mail::SpamAssassin::SQLBasedAddrList;
    my $signed = exists $conf->{auto_welcomelist_distinguish_signed}
        ? 'auto_welcomelist_distinguish_signed' : 'auto_whitelist_distinguish_signed';
    my %c = (%$conf, user_awl_sql_override_username => $test_name);
    $c{$signed} = $set{signed} if exists $set{signed};
    $c{txrep_spf} = $set{spf} if exists $set{spf};
    $c{txrep_welcomelist_out} = $set{out} if exists $set{out};
    my $list = Mail::SpamAssassin::SQLBasedAddrList->new->new_checker({ conf => \%c, username => $test_name });
    return 'it could not connect to the database' if !$list;
    my $dbh = limited($list->{dbh});
    my $table = $c{user_awl_sql_table};
    my $clear = sub { $dbh->do("DELETE FROM $table WHERE username = ?", undef, $test_name) };
    $clear->() or return 'the table ' . $table . ' cannot be written: ' . one_line($dbh->errstr);
    my $messages = 40;
    my $said = eval {
        local $SIG{__WARN__} = sub { };
        my @kinds = ('shop.example', 'shop.example mailer.example', 'spf', '', 'shop.example', '', 'spf');
        for my $n (0 .. $messages - 1) {
            my $kind = $kinds[$n % @kinds];
            my $by = $kind =~ /\./ ? ($c{$signed} ? $kind : undef)
                   : $kind eq 'spf' ? ($c{txrep_spf} ? 'spf-shop.example' : undef) : undef;
            my $ip = defined $by ? 'none' : '192.0';
            my $domain = defined $by && $by !~ /^spf/ ? $by : 'shop.example';
            my @records = (["news\@shop.example|ip=$ip", $by], ["$domain|ip=$ip", $by]);
            push @records, ['news@shop.example|ip=none', undef] if !defined $by;
            push @records, ['192.0.2.7|ip=none', undef];
            for my $r (@records) {
                my $entry = $list->get_addr_entry(@$r);
                $list->add_score($entry, -5);
            }
        }
        my ($n) = $dbh->selectrow_array("SELECT count(*) FROM $table WHERE username = ?", undef, $test_name);
        return 'it saves nothing' if !$n;
        my ($seen) = $dbh->selectrow_array("SELECT msgcount FROM $table WHERE username = ? AND email = ?",
                                           undef, $test_name, '192.0.2.7');
        return "it counted " . (defined $seen ? $seen : 'none') . " of $messages messages" if !defined $seen || $seen != $messages;
        my ($bad) = $dbh->selectrow_array("SELECT count(*) FROM $table WHERE username = ? AND abs(totscore + 5 * msgcount) > 0.01",
                                          undef, $test_name);
        return 'it writes wrong counts into some of the records' if $bad;
        return 'right';
    };
    my $why = $@;
    $clear->();
    return defined $said ? $said : one_line($why);
}

# write_file NAME TEXT: a settings file with the database's password: root's,
# readable by Maia's account
sub write_file {
    my ($name, $text, $mode) = @_;
    my $new = "$name.new";
    unlink $new;
    sysopen(my $fh, $new, POSIX::O_WRONLY() | POSIX::O_CREAT() | POSIX::O_EXCL(), 0600) or die "$new: $!\n";
    print {$fh} $text or die "$new: $!\n";
    close $fh or die "$new: $!\n";
    chown(0, $gid, $new) if $> == 0;
    chmod($mode, $new) or die "$new: $!\n";
    rename($new, $name) or die "$name: $!\n";
}

# the settings with which SpamAssassin's releases count right in TxRep's
# table (3.4's name for the first differs; 4.0.0 saves nothing at all in
# PostgreSQL, whatever is set)
my $count_lines = <<'CF';
# Every SpamAssassin up to 4.0.3 can write one record's count of messages
# into another record of the same sender, where records are kept apart by who
# signed a message (DKIM) and by the domain that SPF passed for. With both
# off, there is one record for each address and network, and the counts are
# right. Every host that shares this database needs the same settings.
if (version >= 4.000000)
  auto_welcomelist_distinguish_signed 0
else
  auto_whitelist_distinguish_signed 0
endif
txrep_spf 0
# (4.0.1 alone never reads the record of an address while this is on: the
# bonus for the addresses that this site's own users write to)
if (version == 4.000001)
  txrep_welcomelist_out 0
endif
CF

# what as_account runs, as Maia's account:
#
# learn STORE DSN: a test message learned into Bayes, under the test's own
# name; "learned", or else
$asked{learn} = sub {
    my ($store, $dsn) = @_;
    # (under the test's own name from the start: the store takes it as it
    # is opened. TxRep is not to learn the message too)
    my $sa = spamassassin("bayes_sql_override_username $test_name\nuse_txrep 0\n");
    my $c = $sa->{conf};
    return 'other ' . ($c->{bayes_store_module} || 'files') if ($c->{bayes_store_module} || '') ne "Mail::SpamAssassin::BayesStore::$store"
        || ($c->{bayes_sql_dsn} || '') ne $dsn;
    return 'off' if !$c->{use_bayes};
    my $text = "Received: from mail.example (mail.example [192.0.2.7]) by here.example; Fri, 01 Jan 2027 00:00:00 +0000\n"
        . "From: test\@example.com\nTo: test\@example.net\nSubject: installer test " . time() . "\n"
        . "Message-ID: <installer-" . time() . "-$$\@example.com>\nDate: Fri, 01 Jan 2027 00:00:00 +0000\n\n"
        . "This message tests that SpamAssassin's Bayes data can be kept in the database.\n";
    $sa->init_learner({ caller_will_untie => 1, wait_for_lock => 1, learn_to_journal => 0 });
    my $mail = $sa->parse($text);
    my $status = $sa->learn($mail, undef, 1, 0);
    my $did = $status->did_learn;
    $status->finish; $mail->finish;
    $sa->finish_learner;
    return $did ? 'learned' : 'refused';
};
# count DSN: the count test, with the settings that were written, and
# SpamAssassin's version
$asked{count} = sub {
    my ($dsn) = @_;
    my $c = spamassassin()->{conf};
    return 'other' if !$c->{use_txrep} || ($c->{user_awl_dsn} || '') ne $dsn || ($c->{txrep_factory} || '') !~ /SQLBasedAddrList$/;
    return (count_test($c), Mail::SpamAssassin::Version());
};

sub setup {
    our ($dsn, $username, $password);
    my $file = $conf_file =~ m{^\.?/} ? $conf_file : "./$conf_file";
    if (!-r $file) { failed("$conf_file cannot be read"); return 1 }
    do $file;
    if (!defined $dsn) { failed("$conf_file has no \$dsn"); return 1 }
    require DBI;
    my $dbh = DBI->connect($dsn, $username, $password, { PrintError => 0, RaiseError => 0, AutoCommit => 1 });
    if (!$dbh) {
        warning("the database cannot be reached: " . one_line($DBI::errstr));
        warning("SpamAssassin keeps its Bayes data in files of its own until it can, and TxRep is off.");
        warning("Once the database is there: sh frontend/sa-sql.sh, from this source tree, as root");
        return 1;
    }
    my $pg = $dbh->{Driver}{Name} eq 'Pg';
    if (!defined $dbh->selectrow_array('SELECT count(*) FROM bayes_vars')) {
        warning("the database has no Bayes tables, which Maia's own files have (files/maia-*.sql):");
        warning("SpamAssassin keeps its Bayes data in files of its own, and TxRep is off");
        return 1;
    }

    # TxRep's table, as SpamAssassin's own sql/txrep_mysql.sql and
    # sql/txrep_pg.sql have it
    my $table_why;
    if (!defined $dbh->selectrow_array('SELECT count(*) FROM txrep')) {
        my @make = $pg
            ? ("CREATE TABLE txrep (username varchar(100) NOT NULL default '', email varchar(255) NOT NULL default '', "
               . "ip varchar(40) NOT NULL default '', msgcount bigint NOT NULL default '0', totscore float NOT NULL default '0', "
               . "signedby varchar(255) NOT NULL default '', last_hit timestamp NOT NULL default CURRENT_TIMESTAMP, "
               . "PRIMARY KEY (username, email, signedby, ip))",
               "CREATE INDEX txrep_last_hit ON txrep (last_hit)",
               "CREATE OR REPLACE FUNCTION update_txrep_last_hit() RETURNS TRIGGER AS \$\$ BEGIN "
               . "NEW.last_hit = CURRENT_TIMESTAMP; RETURN NEW; END; \$\$ LANGUAGE plpgsql",
               "CREATE TRIGGER update_txrep_update_last_hit BEFORE UPDATE ON txrep FOR EACH ROW "
               . "EXECUTE PROCEDURE update_txrep_last_hit()",
               "ALTER TABLE txrep SET (fillfactor=95)")
            : ("CREATE TABLE txrep (username varchar(100) NOT NULL default '', email varchar(255) NOT NULL default '', "
               . "ip varchar(40) NOT NULL default '', msgcount int(11) NOT NULL default '0', totscore float NOT NULL default '0', "
               . "signedby varchar(255) NOT NULL default '', "
               . "last_hit timestamp NOT NULL default CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP, "
               . "PRIMARY KEY (username, email, signedby, ip), KEY last_hit (last_hit)) ENGINE=InnoDB");
        $dbh->begin_work if $pg;
        for my $sql (@make) {
            next if $dbh->do($sql);
            $table_why = one_line($dbh->errstr);
            last;
        }
        if ($pg) { $table_why ? $dbh->rollback : $dbh->commit }
        ok("the database has a table for TxRep now") if !$table_why;
    }

    # The name both are kept under. "maia", unless the database, another
    # host's too, has them under one already: every host of one Maia
    # Mailguard has to use the same. (Bayes: not the accounts' own,
    # maia-user-N, and not a name with an @.)
    my $name_of = sub {
        my ($sql) = @_;
        my $rows = $dbh->selectall_arrayref($sql) || [];
        my @r = grep { defined $_->[0] && $_->[0] =~ /^[\w.-]+$/ && $_->[0] !~ /^maia-user-\d+$/ && $_->[0] !~ /^\Q$test_names\E/
                       && $_->[1] } @$rows;
        return @r ? $r[0][0] : 'maia';
    };
    my $bayes_name = $name_of->('SELECT username, spam_count + ham_count FROM bayes_vars ORDER BY 2 DESC, 1');
    my $txrep_name = $table_why ? 'maia'
        : $name_of->('SELECT username, count(*) FROM txrep GROUP BY username ORDER BY 2 DESC, 1');
    # (a record with "signer" for its address is none of a sender: it is what
    # a message's scan went by, for when it is learned)
    my $by_signer = $table_why ? 0
        : ($dbh->selectrow_array("SELECT count(*) FROM txrep WHERE signedby <> '' AND ip <> 'signer' AND username NOT LIKE '$test_names%'"))[0];

    # (in SpamAssassin's settings a "#" starts a comment, unless it has a \)
    my ($u, $p) = map { my $t = defined $_ ? $_ : ''; $t =~ s/#/\\#/g; $t } ($username, $password);
    my $head = <<'CF';
# Written by Maia Mailguard's installer (frontend/sa-sql.pl), which writes it
# again when it runs again. SpamAssassin reads this file before local.cf: a
# line of your own there has the last word. See docs/bayes-txrep-sql.txt.
# It has the database's password: for root and Maia's account alone.
CF
    my $store = $pg ? 'PgSQL' : 'MySQL';
    unlink $txrep_file, $pre_file, $pre_before, $lines_file;
    my $bayes_login = "bayes_sql_username $u" . ($p ne '' ? "\nbayes_sql_password $p" : '');
    my $txrep_login = "user_awl_sql_username $u" . ($p ne '' ? "\nuser_awl_sql_password $p" : '');
    write_file($bayes_file, $head . <<CF, 0640);

# SpamAssassin's Bayes data, in Maia's database: every host that scans or
# learns shares it
use_bayes 1
bayes_store_module Mail::SpamAssassin::BayesStore::$store
bayes_sql_dsn $dsn
$bayes_login
bayes_sql_override_username $bayes_name

# old data is removed each night, by the maintenance jobs
# (maiadbtool.pl --expire-bayes), not while a message is scanned
bayes_auto_expire 0
CF

    # Bayes: a message is learned under the test's own name, and is there
    my $test = as_account('learn', $store, $dsn);
    my $answer = $test->{lines}[0] || '';
    my ($id, $spam) = $dbh->selectrow_array('SELECT id, spam_count FROM bayes_vars WHERE username = ?', undef, $test_name);
    if (defined $id) {
        $dbh->do("DELETE FROM $_ WHERE id = ?", undef, $id) for qw(bayes_token bayes_seen bayes_expire bayes_vars);
    }
    if ($answer =~ /^other (.*)/ || $answer eq 'off') {
        ok("SpamAssassin's own settings here (local.cf) say where Bayes keeps its data: left so");
        unlink $bayes_file;
    } elsif ($answer eq 'learned' && $spam) {
        ok("SpamAssassin keeps its Bayes data in Maia's database, under the name $bayes_name");
    } else {
        unlink $bayes_file;
        warning("SpamAssassin's Bayes data stays in files of its own: kept in the database, a test message was not learned");
        warning("(" . one_line($test->{why} || $test->{noise}[-1] || $answer || 'it did not say why') . ")");
    }

    # TxRep
    if ($table_why) {
        warning("TxRep, SpamAssassin's record of senders, is off: its table could not be made ($table_why)");
        warning("Give the account $username the right to make tables in the database, and run");
        warning("sh frontend/sa-sql.sh from this source tree, as root");
        return 0;
    }
    write_file($pre_file, <<'CF', 0644);
# Written by Maia Mailguard's installer (frontend/sa-sql.pl): the plugin that
# 10_maia_txrep.cf sets up. See docs/bayes-txrep-sql.txt.
loadplugin Mail::SpamAssassin::Plugin::TxRep
CF
    write_file($txrep_file, $head . <<CF, 0640);

# TxRep, SpamAssassin's record of the senders it has seen, in Maia's
# database: every host that scans or learns shares it
use_txrep 1
txrep_factory Mail::SpamAssassin::SQLBasedAddrList
user_awl_dsn $dsn
$txrep_login
user_awl_sql_table txrep
user_awl_sql_override_username $txrep_name

${count_lines}
CF
    $test = as_account('count', $dsn);
    $answer = $test->{lines}[0] || '';
    my $version = $test->{lines}[1] || '';
    if ($answer eq 'right') {
        ok("SpamAssassin keeps its record of senders (TxRep) in Maia's database, under the name $txrep_name, and counts right");
        if ($by_signer) {
            warning("other hosts of this Maia Mailguard keep TxRep's records apart by signer, which this one does not:");
            warning("SpamAssassin can count wrong then. docs/bayes-txrep-sql.txt has the lines they need");
        }
    } elsif ($answer eq 'other') {
        unlink $txrep_file;
        ok("SpamAssassin's own settings here (local.cf) say what TxRep does: left so");
    } else {
        unlink $txrep_file, $pre_file;
        my $why = $answer ne '' ? $answer : one_line($test->{why} || $test->{noise}[-1] || 'it did not say why');
        warning("TxRep, SpamAssassin's record of senders, is off: this SpamAssassin"
                . ($version ne '' ? " ($version)" : '') . " does not keep it right in SQL here ($why)");
    }
    $dbh->disconnect;
    return 0;
}

# what is wrong: a sender's average that no mail can have given. Learned mail
# adds 20 points and the average so far, so an honest average grows slowly
# with the count; 50 points more are left for the mail itself. (A record of
# one message can be a sender listed by hand, spamassassin
# --add-addr-to-welcomelist, at a hundred points and more: not counted.)
my $wrong = 'msgcount > 1 AND abs(totscore / msgcount) > 70 + 20 * ln(msgcount)';

# on_txrep CODE: CODE with the settings of a host that keeps TxRep in SQL and
# a connection to it; "txrep=no" on a host that does not
sub on_txrep {
    my ($code) = @_;
    my $c = spamassassin()->{conf};
    return 'txrep=no' if !$c->{use_txrep} || !$c->{user_awl_dsn} || ($c->{txrep_factory} || '') !~ /SQLBasedAddrList$/
        || ($c->{user_awl_sql_table} || '') !~ /^[\w.]+$/;
    require DBI;
    my $dbh = DBI->connect($c->{user_awl_dsn}, $c->{user_awl_sql_username}, $c->{user_awl_sql_password},
                           { PrintError => 0, RaiseError => 0, AutoCommit => 1 });
    return ('txrep=sql', 'why=' . one_line($DBI::errstr)) if !$dbh;
    limited($dbh);
    return ('txrep=sql', $code->($c, $dbh, $c->{user_awl_sql_table}));
}
$asked{look} = sub {
    my ($count) = @_;
    return on_txrep(sub {
        my ($c, $dbh, $table) = @_;
        my ($rows, $bad) = $dbh->selectrow_array("SELECT count(*), sum(CASE WHEN $wrong THEN 1 ELSE 0 END) FROM $table"
                                                 . " WHERE username NOT LIKE '$test_names%'");
        my $now = $count ? count_test($c) : 'not tried';
        my $with = !$count || $now eq 'right' ? $now : count_test($c, signed => 0, spf => 0,
            (Mail::SpamAssassin::Version() eq '4.0.1' ? (out => 0) : ()));
        return ("table=$table", 'rows=' . ($rows || 0), 'wrong=' . ($bad || 0), "counts=$now", "with_lines=$with",
                'version=' . Mail::SpamAssassin::Version());
    });
};
$asked{'counts'} = sub { return on_txrep(sub { return 'counts=' . count_test($_[0]) }) };
$asked{'start-over'} = sub {
    return on_txrep(sub {
        my ($c, $dbh, $table) = @_;
        my $copy = $table . '_before_' . POSIX::strftime('%Y%m%d_%H%M%S', localtime);
        $dbh->do("CREATE TABLE $copy AS SELECT * FROM $table") or return 'why=' . one_line($dbh->errstr);
        my ($had) = $dbh->selectrow_array("SELECT count(*) FROM $table");
        my ($has) = $dbh->selectrow_array("SELECT count(*) FROM $copy");
        return "why=the copy, $copy, is not whole ($has of $had records)" if !defined $has || $has < $had;
        defined $dbh->do("DELETE FROM $table") or return 'why=' . one_line($dbh->errstr);
        return ("copy=$copy", "rows=$has");
    });
};

sub look {
    my $r = as_account('look', $no_count ? 0 : 1);
    print "late=$limit\n" if $r->{late};
    if ($r->{why}) { print "txrep=unknown\nwhy=$r->{why}\n"; return 1 }
    print map { "$_\n" } @{ $r->{lines} };
    return 0;
}

sub lines {
    write_file($lines_file, <<CF, 0644);
# Written by Maia Mailguard's upgrade (frontend/sa-sql.pl). SpamAssassin reads
# this file before local.cf: a line of your own there has the last word.
${count_lines}
CF
    my $r = as_account('counts');
    if (grep { $_ eq 'counts=right' } @{ $r->{lines} }) {
        ok("SpamAssassin counts right in TxRep now ($lines_file)");
        return 0;
    }
    unlink $lines_file;
    warning("SpamAssassin still counts wrong in TxRep with the settings for it, which local.cf may set otherwise: they were not added");
    return 1;
}

sub start_over {
    my $r = as_account('start-over');
    my %got = map { split(/=/, $_, 2) } @{ $r->{lines} };
    if ($got{copy}) {
        ok("TxRep starts over: its $got{rows} records are kept in the database, in the table $got{copy}");
        return 0;
    }
    warning("TxRep's records could not be started over: " . one_line($got{why} || $r->{why} || 'it did not say why'));
    return 1;
}

# as-account WHAT ARGS...: the new perl that as_account starts
if ($action eq 'as-account') {
    my ($what, @args) = @ARGV;
    my $done = eval { print map { "=$_\n" } $asked{$what}->(@args); 1 };
    print '!' . one_line($@) . "\n" if !$done;
    exit($done ? 0 : 1);
}

my %do = (setup => \&setup, look => \&look, lines => \&lines, 'start-over' => \&start_over);
my $status = eval { $do{$action}->() };
if (!defined $status) {
    $action eq 'look' ? print "txrep=unknown\nwhy=" . one_line($@) . "\n" : failed(one_line($@));
    $status = 1;
}
exit $status;
