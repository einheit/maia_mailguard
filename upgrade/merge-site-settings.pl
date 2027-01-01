#!/usr/bin/perl
# merge-site-settings.pl TEMPLATE CURRENT
#
# Prints TEMPLATE, one of the configuration templates in linux/cfg_tpl or
# freebsd/cfg_template, with the settings the installer fills in for a site
# (the database, the host and domain names, the web interface's address)
# taken from CURRENT, the configuration file in use on this host. The result
# is this version's configuration file as the installer would have written it
# for this host: maia-upgrade.sh puts it beside the file in use as .pkgnew,
# so that the two differ only where this version's defaults do.
#
# A template line is a site setting when it assigns a value with a
# placeholder in it (__DBHOST__ and the like, or example.com in the web
# interface's address). It is replaced by the line in CURRENT that assigns
# the same variable, when CURRENT has exactly one such line that is not a
# comment; otherwise it is left as it is. So are $pid_dir, which the
# installer sets on a host that has Maia's scripts and no maiad, $sa_learn,
# which Arch's sets, and $auth_method, $auth_imap_host and
# $address_rewriting_type, which it sets where the mailboxes are on this host.
#
# Two more lines are as the installer leaves them, so that a file no one
# has changed since is not taken for one the site changed:
# - FreeBSD's config.php template has a comment line with a placeholder of
#   its own, _OS_PURIFIER_CACHE_DIR_, which FreeBSD's installer fills in with
#   /var/www/cache (process-changes.sh);
# - Arch's installer takes the comment off the template's $smarty_path line
#   for /usr/share/php/Smarty (arch-fix-smarty-path.sh): where CURRENT has
#   that line set, so has the result.
use strict;
use warnings;

@ARGV == 2 or die "usage: $0 TEMPLATE CURRENT\n";
my ($template, $current) = @ARGV;

sub read_lines {
    my ($file) = @_;
    open(my $fh, '<', $file) or die "$file: $!\n";
    my @lines = <$fh>;
    close($fh);
    return @lines;
}

sub is_comment { return $_[0] =~ m{^\s*(?:#|//)}; }

# The variable a line assigns, as written: '$dsn', '@lookup_sql_dsn', ...
sub assigned {
    my ($line) = @_;
    return undef if is_comment($line);
    return $1 if $line =~ /^\s*([\$\@%][A-Za-z_][A-Za-z0-9_]*)\s*=/;
    return undef;
}

# Settings without a placeholder that the installer sets for a host all the
# same: $pid_dir, the scripts' lock folder, on a host that has Maia's
# scripts and no maiad (scripts_lock_folder, in installer-lib.sh);
# $sa_learn, where sa-learn is, which Arch's installer sets; and the web
# interface's logins, which are the mailboxes' where those are on this host
# (maia_auth_imap, in installer-lib.sh).
my %installer_sets = map { $_ => 1 } qw($pid_dir $sa_learn $auth_method $auth_imap_host $address_rewriting_type);

my %site;
foreach my $line (read_lines($current)) {
    my $var = assigned($line);
    next unless defined $var;
    push(@{ $site{$var} }, $line);
}

# Arch: config.php's $smarty_path line for /usr/share/php/Smarty, set
my $arch_smarty = qr{^(\s*)//\s*(\$smarty_path = "/usr/share/php/Smarty";.*)$}s;
my $arch_smarty_set = grep { m{^\s*\$smarty_path = "/usr/share/php/Smarty";} } read_lines($current);

foreach my $line (read_lines($template)) {
    $line =~ s{_OS_PURIFIER_CACHE_DIR_}{/var/www/cache}g;
    $line = "$1$2" if $arch_smarty_set && $line =~ $arch_smarty;
    my $var = assigned($line);
    if (defined $var && ($line =~ /__[A-Z]+__/ || $line =~ /example\.com/ || $installer_sets{$var})
            && $site{$var} && @{ $site{$var} } == 1) {
        print $site{$var}[0];
    } else {
        print $line;
    }
}
