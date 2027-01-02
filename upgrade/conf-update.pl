#!/usr/bin/perl
# conf-update.pl: what an upgrade can bring up to date in a site's own
# configuration files, maiad.conf, maia.conf and config.php: a setting that this
# version has and the file does not name is added, with the text that explains
# it; one that has no effect any more is commented out, with the reason. Nothing
# else in the file changes.
#
#   conf-update.pl list KIND TEMPLATE FILE
#       what there is to do: a line for each setting, "add", "out" or "set",
#       the setting's name and the words for it, with tabs between
#   conf-update.pl make KIND TEMPLATE FILE [DATE]
#       the file as it is then
#   conf-update.pl differs KIND TEMPLATE FILE
#       the settings that the file sets otherwise than TEMPLATE, one a line
#
# KIND is maiad.conf, maia.conf or config.php; TEMPLATE this version's file for
# this host (upgrade/merge-site-settings.pl makes it). Run by maia-upgrade.sh
# and check.sh. What is to be added or commented out is listed here by name: a
# setting that is only new, and one that a site may have left out on purpose,
# are told apart by nobody else.
use strict;
use warnings;

# what this version adds, and what the setting is for
my %add = (
    'maiad.conf' => [
        [ '$sevenzip' => '7-Zip: without it maiad does not look into 7z, xz, ISO and other archives' ],
    ],
    'maia.conf'  => [],
    'config.php' => [
        [ '$enable_public_stats' => 'the public statistics page, which stays off' ],
        [ '$auth_internal_login' => 'what the login page asks for: a username, as before, or an e-mail address' ],
    ],
);
# what has no effect any more, and why
my %out = (
    'maiad.conf' => [
        [ '$enable_global_cache' => 'maiad checks every message on its own, and keeps no results' ],
        [ '$enable_db'           => 'maiad keeps no BerkeleyDB files any more' ],
        [ '$db_home'             => 'maiad keeps no BerkeleyDB files any more' ],
    ],
    'maia.conf'  => [],
    'config.php' => [
        map { [ $_ => 'the exchange login method is gone: Exchange Server takes IMAP logins' ] }
            qw($auth_exchange_nt_domain $auth_exchange_only_one_domain $auth_exchange_params),
    ],
);
# a line with this version's own name in it, as Maia shipped it
my %name = ('maiad.conf' => [ '$X_HEADER_LINE', qr/^(\s*\$X_HEADER_LINE\s*=\s*(["']))Maia Mailguard \d[\w.-]*(\2\s*;.*)$/s ]);

my ($do, $kind, $template, $file, $date) = @ARGV;
die "usage: conf-update.pl list|make|differs maiad.conf|maia.conf|config.php TEMPLATE FILE\n"
    unless defined $file && $do =~ /^(?:list|make|differs)$/ && $add{$kind};
my $mark = $kind eq 'config.php' ? '//' : '#';

sub lines_of {
    my ($f) = @_;
    open(my $fh, '<', $f) or die "$f: $!\n";
    my @l = <$fh>;
    close($fh);
    return @l;
}
# comments MARKS: which lines are comments, or in one (PHP's /* ... */ too)
sub comments {
    my ($in, @is) = (0);
    for (@_) {
        if ($kind eq 'config.php') {
            my $was = $in;
            if (!$in && m{^\s*/\*}) { $in = $was = 1 }
            $in = 0 if $was && m{\*/};
            push @is, $was || m{^\s*(?://|\#)} ? 1 : 0;
        } else {
            push @is, /^\s*#/ ? 1 : 0;
        }
    }
    return @is;
}
# statements LINES: [ name, first line, last line ] of each setting that is
# made at the start of a line, whether it is one line or goes over several
sub statements {
    my @l = @_;
    my @is = comments(@l);
    my @found;
    for (my $i = 0; $i < @l; $i++) {
        next if $is[$i] || $l[$i] !~ /^\s*([\$\@%][A-Za-z_]\w*)\s*=(?![=~>])/;
        my ($name, $j) = ($1, $i);
        $j++ while $j < $#l && ($is[$j] || $l[$j] !~ /;\s*(?:(?:\#|\/\/).*)?$/);
        push @found, [ $name, $i, $j ];
        $i = $j;
    }
    return @found;
}

my @file = lines_of($file);
my @tmpl = lines_of($template);
my @here = statements(@file);
my @there = statements(@tmpl);
my @is = comments(@file);
my %count;
$count{ $_->[0] }++ for @here;

# to_add: the settings of this version that the file does not name, not even
# commented out, which is a site's way to do without one
my $text = join('', @file);
my %there = map { $_->[0] => 1 } @there;
my @add = grep { $there{ $_->[0] } && $text !~ /(?<![\w\\])\Q$_->[0]\E(?!\w)/ } @{ $add{$kind} };
# to_out: those that have no effect, each on a line of its own, that nothing
# else in the file goes by; not while config.php logs users in that way
my @out;
if (!($kind eq 'config.php' && $text =~ /^\s*\$auth_method\s*=\s*["']exchange["']/m)) {
    my %gone = map { $_->[0] => $_->[1] } @{ $out{$kind} };
    for my $s (@here) {
        my ($n, $from, $to) = @$s;
        next unless $gone{$n} && $from == $to;
        # (more than one on the line: only if all of them are such)
        my $line = $file[$from];
        $line =~ s/["'][^"']*["']//g;
        next if grep { !$gone{$_} } $line =~ /;\s*([\$\@%]\w+)\s*=/g;
        my $used = 0;
        for my $i (0 .. $#file) {
            next if $i == $from || $is[$i];
            my $l = $file[$i];
            next if grep { $_->[1] == $i && $gone{ $_->[0] } } @here;
            $used = 1 if $l =~ /(?<![\w\\])\Q$n\E(?!\w)/ || $l =~ /\$\{\Q@{[substr($n, 1)]}\E\}/;
        }
        push @out, [ $n, $from, $gone{$n} ] unless $used;
    }
}
# the line with the version's name
my ($set, $set_line);
if ($name{$kind}) {
    my ($n, $re) = @{ $name{$kind} };
    my ($s) = grep { $_->[0] eq $n } @here;
    my ($t) = grep { $_->[0] eq $n } @there;
    if ($s && $t && $count{$n} == 1 && $file[ $s->[1] ] =~ $re && (my ($as) = $tmpl[ $t->[1] ] =~ /["'](Maia Mailguard \d[\w.-]*)["']/)) {
        my $new = $file[ $s->[1] ];
        $new =~ s/$re/$1$as$3/;
        ($set, $set_line) = ([ $n, "$as, in the header that it adds to mail" ], [ $s->[1], $new ]) if $new ne $file[ $s->[1] ];
    }
}

if ($do eq 'list') {
    print "add\t$_->[0]\t$_->[1]\n" for @add;
    print "out\t$_->[0]\t$_->[2]\n" for @out;
    print "set\t$set->[0]\t$set->[1]\n" if $set;
    exit 0;
}

if ($do eq 'differs') {
    # (without what is a matter of writing: spaces, and what is after #)
    my $plain = sub {
        my ($l, $s) = @_;
        my $t = join('', @$l[ $s->[1] .. $s->[2] ]);
        $t =~ s/^\s*(?:\#|\/\/).*$//mg;
        $t =~ s/;\s*(?:\#|\/\/).*$/;/mg;
        $t =~ s/\s+//g;
        return $t;
    };
    my (%a, %b);
    $a{ $_->[0] } .= $plain->(\@tmpl, $_) for @there;
    $b{ $_->[0] } .= $plain->(\@file, $_) for @here;
    my %said;
    for (@there) {
        my $n = $_->[0];
        print "$n\n" if defined $b{$n} && $b{$n} ne $a{$n} && !$said{$n}++;
    }
    exit 0;
}

# make: from the last line to the first, so that the lines before stay where
# they are
my @do;
$date = defined $date && $date ne '' ? ", $date" : '';
for my $o (@out) {
    my ($n, $at, $why) = @$o;
    my ($in) = $file[$at] =~ /^(\s*)/;
    push @do, [ $at, 1, "$in$mark (commented out by Maia's upgrade$date: it has no effect any more.\n",
        "$in$mark " . ($why =~ /^maiad /  ? $why : ucfirst($why)) . ".)\n", "$in$mark" . substr($file[$at], length($in)) ];
}
push @do, [ $set_line->[0], 1, $set_line->[1] ] if $set;
for my $x (@add) {
    my $n = $x->[0];
    my ($t) = grep { $there[$_][0] eq $n } 0 .. $#there;
    # its text: the comment above it, up to an empty line that has no comment
    # right above it
    my ($from, $to) = @{ $there[$t] }[ 1, 2 ];
    my @tc = comments(@tmpl);
    my $top = $from;
    $top-- while $top > 0 && $tmpl[ $top - 1 ] =~ /^\s*$/;
    if ($top > 0 && $tc[ $top - 1 ]) { $top-- while $top > 0 && $tc[ $top - 1 ] } else { $top = $from }
    my @block = @tmpl[ $top .. $to ];
    # where: after the setting that is before it in this version's file, or the
    # one before that; else before the file's last line
    my $at;
    for my $p (reverse 0 .. $t - 1) {
        my @s = grep { $_->[0] eq $there[$p][0] } @here;
        if (@s == 1) { $at = $s[0][2] + 1; last }
    }
    if (!defined $at) {
        ($at) = grep { !$is[$_] && $file[$_] =~ ($kind eq 'config.php' ? qr/^\s*\?>/ : qr/^\s*1\s*;/) } reverse 0 .. $#file;
        $at = @file unless defined $at;
    }
    my ($in) = $block[0] =~ /^([ \t]*)/;
    push @do, [ $at, 0, "\n", "$in$mark (added by Maia's upgrade$date)\n", @block, ($at < @file && $file[$at] !~ /^\s*$/ ? ("\n") : ()) ];
}
for my $d (sort { $b->[0] <=> $a->[0] || $b->[1] <=> $a->[1] } @do) {
    my ($at, $n, @new) = @$d;
    splice(@file, $at, $n, @new);
}
print @file;
