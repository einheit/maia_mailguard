#!/usr/bin/perl
# import-sa.pl: an earlier Maia Mailguard's SpamAssassin files, made ready for
# the SpamAssassin of this host (./install --import; from maiamailguard-docker's
# maia-sa-clean).
#
#   import-sa.pl --etc DIR --out DIR --report FILE [--rules DIR] FOLDER
#
# FOLDER holds copies of the old SpamAssassin folder; DIR of --etc is where this
# host's SpamAssassin has its settings, with what the installer put there.
# Cleaned copies of the files worth keeping go to --out, and what was changed
# or left out, line by line and why, to the report. FOLDER and --etc stay as
# they are. The names of the files are printed, a line each. --rules names the
# folder with SpamAssassin's rules, where it would not find them itself (for
# the tests).
#
# What it does:
#   - Leaves out settings that Maia makes itself: where Bayes data and sender
#     reputation are kept (Maia's database), and the paths of DCC, Pyzor and
#     Razor; and resolvers of DNS, which are the old network's.
#   - Leaves out SpamAssassin's own .pre files (init.pre, v310.pre, ...): this
#     host has their current versions. Plugins they loaded that are not loaded
#     here are named. And files that the installer writes itself.
#   - Leaves out a rule file whose every rule SpamAssassin has itself now,
#     such as an old copy of the Mailspike or DNSWL rules; scores of the site's
#     in it that differ from SpamAssassin's go to local.cf.
#   - Changes settings SpamAssassin calls deprecated to their new names.
#   - Leaves out lines SpamAssassin cannot read with the plugins of this host,
#     and scores and descriptions of rules that do not exist.
#   - Lints the result, as SpamAssassin reads it here.
#
# Exit status: 0 the result lints clean; 2 SpamAssassin still has complaints
# (in the report); 1 it could not be done.
use strict;
use warnings;
use File::Basename qw(basename);
use File::Copy qw(copy);
use File::Path qw(make_path remove_tree);
use File::Temp qw(tempdir);
use Getopt::Long qw(GetOptions);

my ($sa_etc, $out_dir, $report_file, $rules);
GetOptions('etc=s' => \$sa_etc, 'out=s' => \$out_dir, 'report=s' => \$report_file, 'rules=s' => \$rules)
    && @ARGV == 1 && defined $sa_etc && defined $out_dir && defined $report_file
    or die "usage: import-sa.pl --etc DIR --out DIR --report FILE FOLDER\n";
sub fail { print STDERR "import-sa.pl: @_\n"; exit 1; }

my $in_dir = $ARGV[0];
$in_dir =~ s{/+\z}{} unless $in_dir eq '/';
fail("$in_dir is not a folder") unless -d $in_dir;
s{/+\z}{} for $sa_etc, $out_dir;
fail("$out_dir is there already") if -e $out_dir;

# --- what this host has, without any file of the old one's ----------------------------
# Its site files, but for local.cf: the old one takes its place.
my $tmp = tempdir('maia-sa-clean.XXXXXX', TMPDIR => 1, CLEANUP => 1);
sub private_dir {
    my ($dir) = @_;
    make_path($dir);
    chmod(0700, $dir);
}
sub private_copy {
    my ($from, $to) = @_;
    copy($from, $to) or fail("cannot copy $from: $!");
    chmod(0600, $to);
}
my $base = "$tmp/base";
private_dir($base);
my %ours;
opendir(my $etc, $sa_etc) or fail("cannot read $sa_etc: $!");
for my $name (sort readdir($etc)) {
    next if $name =~ /^\./ || $name eq 'local.cf' || !-f "$sa_etc/$name";
    $ours{$name} = 1;
    private_copy("$sa_etc/$name", "$base/$name");
}
closedir($etc);

# SpamAssassin's configuration with these site files: its rules (the update
# folder's, the channels' among them), their scores, and its plugins. Only
# those are kept, and SpamAssassin let go of at once: its rules take
# room.
sub sa_conf {
    my ($site) = @_;
    require Mail::SpamAssassin;
    local $SIG{__WARN__} = sub { };
    my $sa = Mail::SpamAssassin->new({
        site_rules_filename => $site, userprefs_filename => '/nonexistent',
        dont_copy_prefs => 1, local_tests_only => 1,
        (defined $rules ? (rules_filename => $rules) : ()),
    });
    $sa->init(0);
    my $conf = $sa->{conf};
    my %summary = (
        test_types => { map { $_ => 1 } keys %{ $conf->{test_types} || {} } },
        scoreset   => [ map { { %{ $conf->{scoreset}[$_] || {} } } } 0 .. 3 ],
        plugins    => { map { ref($_) => 1 } @{ $sa->{plugins}->{plugins} || [] } },
    );
    $sa->finish();
    return \%summary;
}
my $stock_conf = sa_conf($base);
my %stock_plugins = %{ $stock_conf->{plugins} };

# --- the files ------------------------------------------------------------------
# Each file of the folder, and what becomes of it. Only the folder's top
# level counts: SpamAssassin reads no other.
my %file_notes;
my (%files, @order);   # name => [lines], in the order written
my %old_plugins;       # plugins the old SpamAssassin .pre files loaded
my @carried;           # score lines for local.cf, from rule files left out
sub note_file { my ($name, $text) = @_; push @{ $file_notes{$name} }, $text; }
my @rule_types = qw(header body rawbody full uri meta mimeheader askdns uri_detail
                    urirhssub urirhsbl uridnsbl uridnssub urinsrhsbl urinsrhssub
                    urifullnsrhsbl urifullnsrhssub);
my $rule_re = '^\s*(?:' . join('|', @rule_types) . ')\s+([A-Za-z0-9_]+)';

opendir(my $in, $in_dir) or fail("cannot read $in_dir: $!");
my @names = sort grep { !/^\.\.?\z/ } readdir($in);
closedir($in);
my (@not_read, @folders);
for my $name (@names) {
    my $path = "$in_dir/$name";
    if (-d $path) {
        push @folders, "$name/";
        next;
    }
    next unless -f $path;
    if ($name =~ /^\./ || $name =~ /(?:\.sample|\.dist|\.orig|\.bak|~)$/ || $name =~ /\.bak-/) {
        push @not_read, $name;
        next;
    }
    if ($name =~ /^(?:init|v\d+)\.pre\z/) {
        stock_pre($name, $path);
        next;
    }
    if ($ours{$name} || $name =~ /^(?:10_maia_.*\.cf|maia[_-].*\.(?:cf|pre))\z/) {
        note_file($name, "left out: this host has a file of this name from its own install");
        next;
    }
    if ($name =~ /\.pm\z/) {
        push @order, $name;
        $files{$name} = undef;    # copied as it is
        note_file($name, "taken over as it is: a plugin of the site's own, loaded as $sa_etc/$name");
        next;
    }
    if ($name !~ /\.(?:cf|pre)\z/) {
        push @not_read, $name;
        next;
    }
    if ($name !~ /^[A-Za-z0-9._-]+\z/) {
        note_file($name, "left out: its name has characters that a file here should not have");
        next;
    }
    open(my $fh, '<', $path) or fail("cannot read $path: $!");
    my @lines = <$fh>;
    close($fh);
    chomp(@lines);
    s/\r\z// for @lines;
    if ($name =~ /^(?:KAM|nonKAMrules)\.cf\z/i) {
        # (the channel brings them)
        if (grep { /^kam_sa-channels_mcgrail_com\.cf\z/ } map { basename($_) } glob(update_dir() . '/*')) {
            note_file($name, "left out: KAM's channel brings its current rules");
            next;
        }
        note_file($name, "left out: a copy of KAM's rules goes stale. ./install --sa-add-channel=kam brings the current ones, and updates them each night");
        next;
    }
    if ($name =~ /\.cf\z/ && redundant($name, \@lines)) {
        next;
    }
    push @order, $name;
    $files{$name} = \@lines;
}

# SpamAssassin's folder of updates, its own and the channels'.
sub update_dir {
    require Mail::SpamAssassin;
    return Mail::SpamAssassin->new({ dont_copy_prefs => 1 })->sed_path('__local_state_dir__/__version__');
}

# SpamAssassin's own .pre files: this host has the current ones. The plugins
# an old one loaded that are not loaded here are named.
sub stock_pre {
    my ($name, $path) = @_;
    if (open(my $fh, '<', $path)) {
        while (my $line = <$fh>) {
            $old_plugins{$1} = 1 if $line =~ /^\s*loadplugin\s+(\S+)/;
        }
        close($fh);
    }
    note_file($name, "left out: one of SpamAssassin's own .pre files, which this host has in their current version");
}

# A rule file whose every rule SpamAssassin has itself now. Its scores that
# differ from SpamAssassin's are carried to local.cf.
sub redundant {
    my ($name, $lines) = @_;
    my (%defined, @scores);
    for my $line (@$lines) {
        next if $line =~ /^\s*#/;
        $defined{$1} = 1 if $line =~ /$rule_re/o;
        push @scores, $line if $line =~ /^\s*score\s+[A-Za-z0-9_]+\s/;
    }
    # Its own rules, the ones a score can name: those with names starting
    # "__" are parts of others, and named differently from file to file.
    delete $defined{$_} for grep { /^__/ } keys %defined;
    return 0 unless %defined;
    my @missing = grep { !exists $stock_conf->{test_types}{$_} } sort keys %defined;
    if (@missing) {
        my $have = keys(%defined) - @missing;
        note_file($name, "kept: SpamAssassin has $have of its " . scalar(keys %defined)
                       . " rules itself now, and these take their place") if $have;
        return 0;
    }
    my @differ;
    for my $line (@scores) {
        my ($rule, @values) = (split ' ', $line)[1 .. 5];
        @values = grep { defined } @values;
        next unless @values;
        my $same = 1;
        for my $set (0 .. 3) {
            my $mine  = @values == 1 ? $values[0] : $values[$set];
            my $theirs = $stock_conf->{scoreset}[$set]{$rule};
            $same = 0 if !defined $mine || !defined $theirs || $mine + 0 != $theirs + 0;
        }
        push @differ, $line unless $same;
    }
    if (@differ) {
        push @carried, '', "# The old host's scores for rules of $name, which SpamAssassin has itself now.", @differ;
    }
    note_file($name, "left out: SpamAssassin has its rules itself now (" . join(', ', sort keys %defined) . ")"
                   . (@differ ? "; its " . scalar(@differ) . " score(s) that differ from SpamAssassin's went to local.cf"
                              : "; its scores are SpamAssassin's"));
    return 1;
}

# --- settings that Maia makes itself ------------------------------------------------
my %maia_owns = (
    (map { $_ => 'database' } qw(bayes_store_module bayes_sql_dsn bayes_sql_username bayes_sql_password
        bayes_sql_username_authorized bayes_path bayes_file_mode
        user_awl_dsn user_awl_sql_username user_awl_sql_password user_awl_sql_table
        auto_whitelist_factory auto_whitelist_path auto_whitelist_file_mode auto_whitelist_db_modules
        txrep_factory txrep_path use_txrep
        user_scores_dsn user_scores_sql_username user_scores_sql_password user_scores_sql_custom_query
        user_scores_ldap_username user_scores_ldap_password)),
    (map { $_ => 'name' } qw(bayes_sql_override_username user_awl_sql_override_username)),
    (map { $_ => 'path' } qw(dcc_home dcc_path dcc_dccifd_path pyzor_path pyzor_options razor_config)),
    dns_server => 'dns',
    bayes_auto_expire => 'expire',
);
my %why = (
    database => "this host keeps Bayes data and sender reputation in Maia's database, as the installer sets it up",
    name     => "Maia names it",
    path     => "a place on the old host",
    dns      => "a resolver of the old host's network: SpamAssassin uses this host's own",
    expire   => "Maia removes old Bayes data at night, not while a message waits",
);
my %file_changes;   # name => { line => [ text ] }
# (a password is nobody's to read in a report)
sub change { my ($name, $n, $text) = @_; $text =~ s/(\b\w*password\w*\s+)\S+/$1(not shown)/gi; push @{ $file_changes{$name}{$n} }, "line $n: $text"; }
sub changes_of {
    my ($name) = @_;
    my $c = $file_changes{$name} or return ();
    return map { @{ $c->{$_} } } sort { $a <=> $b } keys %$c;
}

for my $name (@order) {
    my $lines = $files{$name} or next;
    for my $i (0 .. $#$lines) {
        my $line = $lines->[$i];
        next unless defined $line;
        next if $line =~ /^\s*(?:#|$)/;
        my ($option, $value) = $line =~ /^\s*(\S+)\s*(.*?)\s*\z/;
        my $kind = $maia_owns{lc $option} or next;
        change($name, $i + 1, "left out: $line -- $why{$kind}");
        $lines->[$i] = undef;
    }
}

# Paths into the old SpamAssassin folder: to this host's, for a file that
# comes along.
my @old_etc = ('/usr/local/etc/mail/spamassassin', '/etc/mail/spamassassin', '/etc/spamassassin',
               '/usr/pkg/etc/mail/spamassassin', '/usr/pkg/etc/spamassassin');
# (A path is matched where it starts: /usr/local/etc/mail/spamassassin holds
# /etc/mail/spamassassin.)
for my $name (@order) {
    my $lines = $files{$name} or next;
    for my $i (0 .. $#$lines) {
        my $line = $lines->[$i];
        next if !defined $line || $line =~ /^\s*#/;
        for my $old (@old_etc) {
            next if $old eq $sa_etc;
            my @named = $line =~ m{(?<![\w./-])\Q$old\E/([A-Za-z0-9._-]+)}g;
            for my $file (@named) {
                if (exists $files{$file}) {
                    (my $new = $line) =~ s{(?<![\w./-])\Q$old\E/\Q$file\E(?![\w.-])}{$sa_etc/$file}g;
                    change($name, $i + 1, "changed: $line -- to $new: this host's SpamAssassin folder");
                    $lines->[$i] = $line = $new;
                } else {
                    change($name, $i + 1, "note: $line -- names $old/$file, which is not among the files taken over");
                }
            }
        }
    }
}

# --- lint, and what SpamAssassin cannot read ------------------------------------------
# The files as SpamAssassin would read them here: this host's own, then these.
# For the lint, a path to a file that comes along leads to its copy there.
sub write_out {
    my ($dir, $lint) = @_;
    private_dir($dir);
    for my $name (@order) {
        if (!defined $files{$name}) {
            private_copy("$in_dir/$name", "$dir/$name");
            next;
        }
        open(my $fh, '>', "$dir/$name") or fail("cannot write $dir/$name: $!");
        for my $kept (grep { defined } @{ $files{$name} }) {
            my $line = $kept;
            if ($lint) {
                $line =~ s{\Q$sa_etc\E/([A-Za-z0-9._-]+)}{exists $files{$1} ? "$dir/$1" : "$sa_etc/$1"}ge;
            }
            print $fh "$line\n";
        }
        close($fh);
        chmod(0600, "$dir/$name");
    }
}
# The lines as written, numbered, for each file: written line N is $map{name}[N-1].
sub line_map {
    my %map;
    for my $name (@order) {
        my $lines = $files{$name} or next;
        $map{$name} = [ grep { defined $lines->[$_] } 0 .. $#$lines ];
    }
    return \%map;
}
sub lint {
    my ($dir) = @_;
    my $with = defined $rules ? "-C '$rules'" : '';
    my $text = `spamassassin --lint -L --siteconfigpath='$dir' $with 2>&1`;
    my @lines = split /\n/, $text // '';
    s/^\w{3} +\d+ [\d:.]+ \[\d+\] (?:warn|info|error): // for @lines;
    return grep { !/^lint: \d+ issues? detected/ && /\S/ } @lines;
}

if (@carried) {
    if (!exists $files{'local.cf'}) {
        push @order, 'local.cf';
        $files{'local.cf'} = [];
        note_file('local.cf', "new: for scores of rules that SpamAssassin has itself now");
    }
    push @{ $files{'local.cf'} }, @carried;
}

my %rename_ok = map { $_ => 1 } ('pyzor_max pyzor_count_min', 'country_db_type geodb_module');
my %base_noise = map { $_ => 1 } lint($base);
# (without its rules it reads nothing, and says so)
fail("SpamAssassin has no rules yet") if grep { /no rules were found/ } keys %base_noise;
my @left;
for my $round (1 .. 4) {
    my $lint_dir = "$tmp/lint$round";
    remove_tree($lint_dir);
    private_dir($lint_dir);
    for my $name (glob("$base/*")) { private_copy($name, "$lint_dir/" . basename($name)); }
    write_out($lint_dir, 1);
    my $map = line_map();
    my $fixed = 0;
    @left = ();
    for my $message (lint($lint_dir)) {
        next if $base_noise{$message};
        if ($message =~ /^config: (?:failed to parse line|invalid '[^']*' value) in \Q$lint_dir\E\/([^ ]+) \(line (\d+)\): (.*)\z/) {
            my ($name, $n, $text) = ($1, $2, $3);
            my $index = exists $map->{$name} ? $map->{$name}[$n - 1] : undef;
            if (defined $index) {
                (my $why = $message) =~ s/ in \Q$lint_dir\E\/[^ ]+ \(line \d+\): .*//;
                $why =~ s/^config: //;
                change($name, $index + 1, "left out: $files{$name}[$index] -- SpamAssassin says: $why");
                $files{$name}[$index] = undef;
                $fixed++;
                next;
            }
        }
        # (as releases before 4.0.1 say it: without the line's number)
        if ($message =~ /^config: (failed to parse line|invalid '[^']*' value)[^"]* in "?\Q$lint_dir\E\/([^ "]+)"?: (.*)\z/ && $files{$2}) {
            my ($why, $name, $text) = ($1, $2, $3);
            my ($index) = grep { defined $files{$name}[$_] && $files{$name}[$_] =~ /^\s*\Q$text\E\s*(?:#.*)?\z/ } 0 .. $#{ $files{$name} };
            if (defined $index) {
                change($name, $index + 1, "left out: $files{$name}[$index] -- SpamAssassin says: $why");
                $files{$name}[$index] = undef;
                $fixed++;
                next;
            }
        }
        # A deprecated name is changed where the new one takes the same value;
        # SpamAssassin's other deprecations are left to you, in the report.
        if ($message =~ /^(?:config: )?deprecated setting used, change (\S+) to (\S+)/
                && ($rename_ok{"$1 $2"} || 0)) {
            my ($old, $new) = ($1, $2);
            for my $name (@order) {
                my $lines = $files{$name} or next;
                for my $i (0 .. $#$lines) {
                    next unless defined $lines->[$i] && $lines->[$i] =~ /^(\s*)\Q$old\E(\s)/;
                    my $was = $lines->[$i];
                    $lines->[$i] =~ s/^(\s*)\Q$old\E(\s)/$1$new$2/;
                    change($name, $i + 1, "changed: $was -- to $new, the name SpamAssassin has for it now");
                    $fixed++;
                }
            }
            next;
        }
        push @left, $message;
    }
    # Scores, descriptions and flags of rules that do not exist, with these
    # files read as well. Inside "if" and "ifplugin" a rule may be missing on
    # purpose: SpamAssassin skips those lines with it. A rule SpamAssassin 4
    # renamed (WHITELIST to WELCOMELIST, BLACKLIST to BLOCKLIST) takes the
    # new name.
    my $conf = sa_conf($lint_dir);
    for my $name (@order) {
        my $lines = $files{$name} or next;
        my $depth = 0;
        for my $i (0 .. $#$lines) {
            my $line = $lines->[$i];
            next unless defined $line;
            if ($line =~ /^\s*(?:if|ifplugin)\b/) { $depth++; next; }
            if ($line =~ /^\s*endif\b/) { $depth-- if $depth; next; }
            next if $depth;
            next unless $line =~ /^\s*(score|describe|tflags|priority)\s+([A-Za-z0-9_]+)\b/;
            my $rule = $2;
            next if exists $conf->{test_types}{$rule};
            (my $renamed = $rule) =~ s/WHITELIST/WELCOMELIST/g;
            $renamed =~ s/BLACKLIST/BLOCKLIST/g;
            if ($renamed ne $rule && exists $conf->{test_types}{$renamed}) {
                (my $new = $line) =~ s/\b\Q$rule\E\b/$renamed/;
                change($name, $i + 1, "changed: $line -- to $new, the rule's name since SpamAssassin 4.0");
                $lines->[$i] = $new;
                $fixed++;
                next;
            }
            my $hint = '';
            $hint = "; DCC's plugin is not loaded here" if $rule =~ /^DCC_/ && !grep { /::DCC\z/ } keys %stock_plugins;
            change($name, $i + 1, "left out: $line -- there is no rule $rule, in SpamAssassin's rules or these files$hint");
            $lines->[$i] = undef;
            $fixed++;
        }
    }
    last unless $fixed;
}

# --- the copies, and the report ------------------------------------------------------
# A file left with nothing but comments and empty lines is not written.
for my $name (@order) {
    my $lines = $files{$name} or next;
    next if grep { defined && !/^\s*(?:#|$)/ } @$lines;
    note_file($name, "left out: nothing is left in it but comments");
    $files{$name} = 'empty';
}
@order = grep { !defined $files{$_} || ref $files{$_} } @order;
private_dir($out_dir);
write_out($out_dir);

# SpamAssassin 4.0 renamed two plugins; the old names load the new ones.
my %plugin_renamed = ('Mail::SpamAssassin::Plugin::WhiteListSubject' => 'Mail::SpamAssassin::Plugin::WelcomeListSubject');
my @plugins_gone = grep { !$stock_plugins{$_} && !$stock_plugins{ $plugin_renamed{$_} // '' } } sort keys %old_plugins;
my %plugin_why = (
    'Mail::SpamAssassin::Plugin::AWL'           => 'sender reputation is TxRep here, in the database',
    'Mail::SpamAssassin::Plugin::RelayCountry'  => 'it needs a GeoIP database',
    'Mail::SpamAssassin::Plugin::TextCat'       => 'ok_languages needs it',
);

my @r;
for my $name (@names) {
    my @notes = (@{ $file_notes{$name} || [] }, changes_of($name));
    next unless @notes || grep { $_ eq $name } @order;
    my $state = (grep { $_ eq $name } @order) ? ': taken over' : '';
    push @r, "$name$state";
    push @r, map { "  $_" } @notes;
    push @r, "  as it was" unless @notes;
}
if (!grep { $_ eq 'local.cf' } @names) {
    if (grep { $_ eq 'local.cf' } @order) {
        push @r, "local.cf: new", map { "  $_" } @{ $file_notes{'local.cf'} || [] }, changes_of('local.cf');
    }
}
push @r, "", "Not read by SpamAssassin, so left out: " . join(', ', @not_read) if @not_read;
push @r, "Folders, which SpamAssassin does not read, left out: " . join(', ', @folders) if @folders;
if (@plugins_gone) {
    push @r, "", "Plugins that the old .pre files loaded, and that are not loaded here:";
    push @r, map { "  $_" . ($plugin_why{$_} ? ": $plugin_why{$_}" : '') } @plugins_gone;
    push @r, "To load one, put a line such as \"loadplugin $plugins_gone[0]\" in a file of your own, local.pre.";
}
push @r, "";
if (@left) {
    push @r, "SpamAssassin still says this about the result:";
    push @r, map { "  $_" } @left;
} else {
    push @r, "SpamAssassin reads the result without a complaint (spamassassin --lint).";
}
open(my $rep, '>', $report_file) or fail("cannot write $report_file: $!");
print $rep "  $_\n" for @r;
close($rep);
print "$_\n" for @order;
exit(@left ? 2 : 0);
