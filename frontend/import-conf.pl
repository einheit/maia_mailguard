#!/usr/bin/perl
# import-conf.pl: a new host's configuration file, with what an earlier Maia
# Mailguard's site had set in its own (./install --import).
#
#   import-conf.pl KIND NEW SETTINGS HOST LEFT [NAME ...]
#
# KIND is maiad.conf, maia.conf or config.php; NEW this host's file, as the
# installer has just made it; SETTINGS what frontend/import-conf.awk found in the
# file of HOST. Prints NEW with these settings: each takes the place of the one
# that is there, below the text that explains it, and one that NEW does not set
# goes to its end. Settings by NAME are left out. What cannot be taken over as it
# is goes to the file LEFT, a line each, as the awk writes them.
use strict;
use warnings;

my ($kind, $new, $settings, $host, $left, @skip) = @ARGV;
die "usage: import-conf.pl maiad.conf|maia.conf|config.php NEW SETTINGS HOST LEFT [NAME ...]\n"
    unless defined $left && $kind =~ /^(?:maiad\.conf|maia\.conf|config\.php)\z/;
my %skip = map { $_ => 1 } @skip;
my $php  = $kind eq 'config.php';
my $mark = $php ? '//' : '#';

sub lines_of {
    my ($f) = @_;
    open(my $fh, '<', $f) or die "$f: $!\n";
    my @l = <$fh>;
    close($fh);
    return @l;
}

# --- what is taken over: name => all that the old file does to it, in order
my (@order, %text, %last);
{
    my ($name, $line, $what);
    for (lines_of($settings)) {
        if (/^=(\S+)\t(\d*)\t(\w+)$/) { ($name, $line, $what) = ($1, $2, $3); $last{$name} = $line; next; }
        s/^\|// or next;
        push @order, $name unless exists $text{$name};
        push @{ $text{$name}{$line} }, $_;
        $text{$name}{'what', $line} = $what;
    }
}
open(my $out, '>>', $left) or die "$left: $!\n";
my %take;
for my $name (grep { !$skip{$_} } @order) {
    my $all = '';
    for my $line (sort { $a <=> $b } grep { /^\d+\z/ } keys %{ $text{$name} }) {
        my $t = join '', @{ $text{$name}{$line} };
        $t =~ s/\s+\z//;
        # (PHP's last statement can do without, before its closing tag)
        $t .= ';' unless $t =~ /[;}]\s*(?:#.*|\/\/.*)?\z/ || $t =~ /<<<?~?\s*["']?\w/;
        $all .= "$t\n";
    }
    # a file or folder that is not here
    if ($all =~ /^\S+\s*=\s*(["'])(\/[^"'\$]*)\1\s*;/ && !-e $2) {
        print $out "$name\t$last{$name}\tnames a file that is not on this host\t$2\n";
        next;
    }
    # the old host itself
    if ($name =~ /^\$auth_(?:imap|pop3|ldap)_(?:host|server)\z/) {
        $all =~ s/(=\s*["'](?:ssl:\/\/|tls:\/\/)?)(?:localhost|127\.0\.0\.1|::1)(?=["'\/:])/$1$host/;
    }
    $take{$name} = $all;
}
close($out);

# --- the new file: where each setting is made. Its lines are Maia's own: a
# setting begins a line, and ends at the first one that ends with a ;
my @l = lines_of($new);
my @comment;
{
    my $in = 0;
    for (@l) {
        if ($php) {
            my $was = $in;
            if (!$in && m{^\s*/\*}) { $in = $was = 1 }
            $in = 0 if $was && m{\*/};
            push @comment, $was || m{^\s*(?://|\#)} ? 1 : 0;
        } else {
            push @comment, /^\s*#/ ? 1 : 0;
        }
    }
}
my %at;
for (my $i = 0; $i < @l; $i++) {
    next if $comment[$i];
    my $name;
    if ($l[$i] =~ /^\s*([\$\@%][A-Za-z_]\w*)\s*=(?![=~>])/) { $name = $1; }
    elsif ($l[$i] =~ /^\s*(date_default_timezone_set)\s*\(/) { $name = "$1()"; }
    else { next; }
    my $j = $i;
    $j++ while $j < $#l && ($comment[$j] || $l[$j] !~ /;\s*(?:(?:\#|\/\/).*)?$/);
    push @{ $at{$name} }, [$i, $j];
    $i = $j;
}

my @more;
for my $name (grep { exists $take{$_} } @order) {
    if (!$at{$name}) { push @more, $name; next; }
    # (the last one counts; any before it go)
    my @places = @{ $at{$name} };
    my ($from, $to) = @{ pop @places };
    my ($in) = $l[$from] =~ /^(\s*)/;
    my $t = $take{$name};
    $t =~ s/^/$in/ unless $t =~ /<<<?~?\s*["']?\w/;
    $l[$_] = '' for $from .. $to;
    $l[$from] = "$in$mark (from $host)\n$t";
    for my $p (@places) { $l[$_] = '' for $p->[0] .. $p->[1]; }
}
if (@more) {
    my $t = "\n$mark From $host, which this host took over (./install --import):\n" . join('', map { $take{$_} } @more);
    # before the last line: "1;", or PHP's closing tag
    my $end = $#l;
    $end-- while $end > 0 && $l[$end] !~ ($php ? qr/^\s*\?>/ : qr/^\s*1;/);
    if ($end > 0) { $l[$end] = "$t\n$l[$end]"; }
    else { push @l, $t; }
}
print @l;
