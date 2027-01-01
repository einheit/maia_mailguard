#!/bin/sh
#
# FreeBSD 15 installer
#

OS=`uname | tr '[A-Z]' '[a-z]'`

# What every installer shares: the unattended mode (see
# docs/freebsd-unattended-install.txt), and the messages and their colours.
if [ ! -f "${OS}/scripts/installer-lib.sh" ]; then
  echo "Run this installer from the top of the Maia source tree." >&2
  exit 1
fi
. "./${OS}/scripts/installer-lib.sh"

# The options, which are ./install's (./install --help): read before
# anything is shown
installer_options "$@"

# SpamAssassin from its own release, with its fixes since, in place of the
# system's package (files/spamassassin.pin, docs/spamassassin-source.txt)
. ./frontend/sa-source.sh

DBG=0

stage "Maia Mailguard: the installer for FreeBSD 15"

# Maia installed here already: upgraded instead, or with --rescue started over
# (see docs/upgrade.txt)
upgrade_if_installed "$@"

# a MySQL or MariaDB client package that cannot stay beside the one Maia's
# Perl driver needs: the installer stops before it changes anything
# (installer-lib.sh)
db_conflict_check

echo "This install script is for FreeBSD 15"
echo "It installs a MySQL server here, or uses a MariaDB, MySQL or"
echo "PostgreSQL database on another server."
echo

# set path for the install
PATH=`pwd`/${OS}/scripts:$PATH
export PATH

# get the info, write params to a file
get-info.sh || exit 1
# installer.tmpl's SPAMASSASSIN line is one that can be used here
# (frontend/sa-source.sh)
sa_tmpl_check || exit 1

# The web interface is at http://HOST/maia/, as on the other platforms: an
# Alias in Apache's Includes/maia.conf, for Maia's directory. Something named
# maia in Apache's document root would no longer be served then, and could be
# taken for Maia's own files: the installer's questions ask whether to move
# it aside, to /usr/local/www/apache24/maia.moved, which Apache does not
# serve (WEB_MAIA in installer.tmpl: keep, the default, or move).
web_data=/usr/local/www/apache24/data
web_moved=
case "$(tmpl WEB_MAIA)" in
""|keep|move) ;;
*) fail "installer.tmpl: WEB_MAIA=$(tmpl WEB_MAIA), where it can be keep or move"; exit 1 ;;
esac
# (the installers' own link from before the Alias is not asked about: it goes)
web_maia_ours() {
  [ -L "$web_data/$1" ] && [ "$(readlink "$web_data/$1" | sed 's|/*$||')" = /usr/local/www/maia-mailguard ]
}
if { [ -e "$web_data/maia" ] || [ -L "$web_data/maia" ]; } && ! web_maia_ours maia; then
  web_moved=/usr/local/www/apache24/maia.moved
  [ -e "$web_moved" ] && web_moved=$web_moved-$(date +%Y%m%d-%H%M%S)
  # (asked by the installer's questions, frontend/questions.sh, or given
  # in an unattended install's installer.tmpl)
  [ "$(tmpl WEB_MAIA)" = move ] || web_moved=keep
fi

echo "If there are no errors, this script will run to completion."
echo
echo "Note that the install could take a good while, dependng on"
echo "available computing power and network bandwidth."
echo
echo "Feel free to take a break!"
echo

# packages that are locked (pkg lock) are unlocked for the "pkg install"
# lines they are in the way of, and locked again
. "./${OS}/scripts/pkg-locks.sh"

# from here on, this host is changed: an install that stops before its end is
# known to the next run by this (frontend/unfinished.sh)
install_begins

stage "Installing the base packages"
slow
# install stage 1 packages
pkg update
pkg install -y git
# Postfix with lookups in Maia's database, of its type: postfix-mysql or
# postfix-pgsql, each in place of the plain postfix package
pkg install -y "postfix-$(db_type)"
pkg install -y wget

# find out what we need to change
if [ $DBG != "0" ]; then
  echo "processing changes..."
  read -p "continue? " junk
fi

process-changes.sh || exit 1

if [ $DBG != "0" ]; then
  echo "checkpoint 1"
  read junk
fi

# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# The Perl modules and SpamAssassin; the scanner's other packages (scanner-packages.sh)
if wants_scripts; then
# the Perl modules, SpamAssassin, maiad's helper programs and ClamAV
. "./${OS}/scripts/scanner-packages.sh"
install_scanner_packages
# SpamAssassin's release that files/spamassassin.pin names, in place of the
# system's package, unless installer.tmpl keeps that; it also stays where
# the release cannot be installed (frontend/sa-source.sh)
sa_source_setup
# a database on another server: do its details reach it? (installer-lib.sh. A
# database of another kind can have been named then: Postfix's lookups in it)
_kind=$(db_type)
db_reachable
[ "$(db_type)" = "$_kind" ] || pkg install -y "postfix-$(db_type)"
fi


# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# Maia's account, its scripts and templates; maiad, on a host with the scanner
if wants_scripts; then
stage "Setting up the vscan account, maiad and its scripts"
# create vscan account 
pw user add vscan -c "Scanning Virus Account" -d /var/maiad -m -s /bin/sh

if [ $DBG != 0 ]; then
  echo "checkpoint 2"
  read junk
fi

mkdir -p /var/log/maia
chown -R vscan:vscan /var/log/maia

mkdir -p /var/maiad/tmp
mkdir -p /usr/local/share/maia-mailguard/scripts
mkdir -p /usr/local/etc/maia-mailguard/templates

cp -r ${OS}/maia_scripts/* /usr/local/share/maia-mailguard/scripts/
cp -r maia_templates/* /usr/local/etc/maia-mailguard/templates
ln -sfn /usr/local/etc/maia-mailguard/templates /usr/local/share/maia-mailguard/templates
if has_part scan; then
cp ${OS}/sbin/maiad /usr/local/sbin
fi

chown -R root:wheel /usr/local/share/maia-mailguard/
chown -R root:wheel /usr/local/etc/maia-mailguard/
has_part scan && chown root:wheel /usr/local/sbin/maiad

chmod 2775 /var/maiad/tmp
chown -R vscan:vscan /var/maiad
# what maiad unpacks is scanned there by clamd, in ClamAV's group: FreeBSD
# gives maiad's folders in it the clamav group, and maiad makes them
# readable by their group
# (ClamAV's group, on a host with the scanner: clamd reads what maiad unpacks)
has_part scan && chown vscan:clamav /var/maiad/tmp

mkdir -p /usr/local/etc/maia-mailguard/
# they hold the database password: root's, readable by the vscan account
# (a host with the scripts and no maiad: their lock files in a folder of
# Maia's own, as nothing there makes /var/run/maia: scripts_lock_folder)
scripts_lock_folder /var/maiad/run vscan
install -o root -g vscan -m 640 maia.conf /usr/local/etc/maia-mailguard/
# maiad's own configuration and its rc.d script, on a host with the scanner
if has_part scan; then
install -o root -g vscan -m 640 maiad.conf /usr/local/etc/maia-mailguard/
cp ${OS}/etc/maiad.rc /usr/local/etc/rc.d/maiad
fi
fi

# install mysql server if called for -
DBINST=`grep -x DB_INSTALL installer.tmpl | wc -l`
DB_INST=`expr $DBINST`

### work needed ###
# install mysql server if called for -
if [ $DB_INST -eq 1 ]; then
  stage "Creating Maia's database"
  # the MySQL server that goes with the client Maia's Perl driver needs
  # (mysql84-server; db_client_wanted, in installer-lib.sh); one that is
  # installed already is kept
  db_server_pkg=$(db_client_wanted | sed 's/-client$/-server/')
  if pkg info -e "$db_server_pkg"; then
    ok "the database server installed here is kept: $(pkg query '%n-%v' "$db_server_pkg")"
  else
    pkg install -y "$db_server_pkg"
  fi
  sysrc mysql_enable=YES >/dev/null
  # (it makes a new data folder's system tables the first time it starts)
  service mysql-server status >/dev/null 2>&1 || service mysql-server start
  # the database, its account and Maia's tables, as installer.tmpl names them
  # (installer-lib.sh)
  db_make || needs_attention
  # (MySQL 8's own max_allowed_packet, 64 MB, leaves room for the 25 MB
  # messages maiad keeps: nothing to set)
  db_packet_check db_root
fi

ok "stage 1 complete"

#
# the database should be working at this point.
#

# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# SpamAssassin's rules, which the scanner uses and load-sa-rules.pl reads
if wants_scripts; then
cp files/*.cf /usr/local/etc/mail/spamassassin/
# SpamAssassin's Bayes data and TxRep, kept in Maia's database
# (frontend/sa-sql.sh): before maiad starts, and reads the settings
. ./frontend/sa-sql.sh
sa_sql_setup

# FreeBSD's spamassassin package comes without rules. Until sa-update has
# fetched them SpamAssassin scores every message 0, and no spam is found.
stage "Fetching the SpamAssassin rules"
quietly_fine="0 1" quietly "SpamAssassin's rules (sa-update)" sa-update
status=$?
if [ $status -gt 1 ]; then
  warn "sa-update failed (status $status): SpamAssassin has no rules"
  warn "run sa-update once the problem is solved, then restart maiad"
fi

quietly "SpamAssassin's rules, into Maia's database (load-sa-rules.pl)" /usr/local/share/maia-mailguard/scripts/load-sa-rules.pl
fi

# For a host with the web interface (has_part):
# The web server, the web interface, its packages and folders
if has_part web; then
stage "Installing the web server and the web interface"
slow
#
# install the web stuff
#
pkg install -y apache24

mkdir -p /usr/local/www/maia-mailguard
cp -r php/* /usr/local/www/maia-mailguard

. "./${OS}/scripts/web-packages.sh"
install_web_packages

stage "Preparing the web interface's folders"

# temp bug workaround
for i in /usr/local/www/maia-mailguard/themes/*
do
 mkdir -p ${i}/compiled
done

chmod 775 /usr/local/www/maia-mailguard/themes/*/compiled
chown -R "$(acct_or vscan www)":www /usr/local/www/maia-mailguard/themes/*/compiled
# it holds the database password: root's, readable by PHP-FPM (www)
install -o root -g www -m 640 config.php /usr/local/www/maia-mailguard/config.php
mkdir -p /var/www/cache
chmod 775 /var/www/cache
chown www:www /var/www/cache
ln -sfn /var/www/cache /usr/local/www/maia-mailguard/cache

#
# configure apache for maia
#

# what is named maia in Apache's document root, asked about above: moved
# aside, or kept
if [ -n "$web_moved" ] && [ "$web_moved" != keep ]; then
  if mv "$web_data/maia" "$web_moved"; then
    ok "moved $web_data/maia aside, to $web_moved"
  else
    warn "$web_data/maia could not be moved aside: it is not served any more"
  fi
elif [ "$web_moved" = keep ]; then
  warn "$web_data/maia is kept where it is: Apache no longer serves it, and"
  warn "Maia's files are in /usr/local/www/maia-mailguard, not there"
fi
# the installers' own links to Maia's directory there, from before the Alias
for i in maia maia-mailguard; do
  web_maia_ours "$i" && rm -f "$web_data/$i"
done

# Apache's settings, in Includes/, which httpd.conf reads, so httpd.conf is
# not changed: php.conf, PHP through php-fpm with the proxy modules it needs,
# and maia.conf, the Alias /maia for Maia's directory, with index.php as its
# index page
cp ${OS}/etc/php.conf ${OS}/etc/maia.conf /usr/local/etc/apache24/Includes
# httpd.conf has to read them, and Apache to take them (web-packages.sh)
apache_checks

# PHP's settings: a php.ini that is there already is kept
if [ -f /usr/local/etc/php.ini ]; then
  echo "keeping the /usr/local/etc/php.ini that is there"
else
  cp -a /usr/local/etc/php.ini-production /usr/local/etc/php.ini
fi
fi


# enable the maia related services in /etc/rc.conf
#

echo "Enabling automatic startup of maia services..."

TGT=/etc/rc.conf
cp -a $TGT ${TGT}-save-$$

# (Postfix on every host; the others by the parts this host has)
ITEMS="postfix_enable"
if has_part web; then
  ITEMS="$ITEMS
apache24_enable
php_fpm_enable"
fi
if has_part scan; then
  ITEMS="$ITEMS
maiad_enable
clamav_clamd_enable
clamav_freshclam_enable"
fi
# the database server, when it was installed here
[ "$DB_INST" -eq 1 ] && ITEMS="$ITEMS
mysql_enable"

# (also where rc.conf has said no to one, or has its line as a comment)
for item in $ITEMS
do
    sysrc -f $TGT "$item=YES"
done

stage "Setting up Postfix"
# call postfix setup script
postfix-setup.sh || exit 1

# make sure postfix is set up for maia
has_pf_cfg=`grep "maia_config" /usr/local/etc/postfix/master.cf | wc -l`
if [ $has_pf_cfg == '0' ]; then
    cp -a /usr/local/etc/postfix/master.cf /usr/local/etc/postfix/master.cf-save-$$
    echo "#
# begin_maia_config
#
maia    unix    -       -       n       -       2       lmtp
    -o lmtp_data_done_timeout=1200
    -o lmtp_send_xforward_command=yes
#
127.0.0.1:10025 inet n -        n       -       -       smtpd
    -o content_filter=
    -o smtpd_delay_reject=no
    -o smtpd_client_restrictions=permit_mynetworks,reject
    -o smtpd_helo_restrictions=
    -o smtpd_sender_restrictions=
    -o smtpd_recipient_restrictions=permit_mynetworks,reject
    -o smtpd_data_restrictions=reject_unauth_pipelining
    -o smtpd_end_of_data_restrictions=
    -o smtpd_restriction_classes=
    -o mynetworks=127.0.0.0/8
    -o smtpd_error_sleep_time=0
    -o smtpd_soft_error_limit=1001
    -o smtpd_hard_error_limit=1000
    -o smtpd_client_connection_count_limit=0
    -o smtpd_client_connection_rate_limit=0
    -o receive_override_options=no_header_body_checks,no_unknown_recipient_checks,no_milters,no_address_mappings
    -o local_header_rewrite_clients=
    -o smtpd_milters=
    -o local_recipient_maps=
    -o relay_recipient_maps=
#
# end_maia_config
#
" >> /usr/local/etc/postfix/master.cf
fi

stage "Starting the services"
if has_part scan; then
# each that is set to start: restarted if it runs already, else started (a
# restart would first try to stop it, and say it is not running; Postfix
# then says "fatal: the Postfix mail system is not running"). The database
# server's service is mysql-server, its setting mysql_enable.
# clamd's folder for its socket, its own again where it is not (installer-lib.sh)
clamd_socket_folder /usr/local/etc/clamd.conf
fi
for i in apache24 php_fpm postfix maiad clamav_clamd clamav_freshclam mysql-server
do
    service $i enabled 2>/dev/null || continue
    if service $i status >/dev/null 2>&1; then
        service $i restart
    else
        service $i start
    fi
done
# clamd: said plainly when it did not start, with what to do
sleep 2
if service clamav_clamd enabled 2>/dev/null && ! service clamav_clamd status >/dev/null 2>&1; then
    warn "clamd did not start. Until it does, maiad scans for viruses with clamscan"
    warn "alone, which is much slower."
    if ls /var/db/clamav/main.c[vl]d >/dev/null 2>&1; then
        warn "Why is at the end of /var/log/clamav/clamd.log; then: service clamav_clamd start"
    else
        warn "ClamAV has no signatures yet: run freshclam, then service clamav_clamd start"
    fi
fi
if has_part web; then
# the web interface, fetched once from here (web-packages.sh)
apache_answers
fi

ok "stage 2 complete"


# the web interface's address, by the host's full name (WEBSRV in
# installer.tmpl, else FQDN): its short name is seldom one a browser
# elsewhere can reach
host=$(tmpl WEBSRV)
[ -n "$host" ] || host=$(tmpl FQDN)
[ -n "$host" ] || host=$(tmpl HOST)

# HTTPS for the web interface, with the certificate for mail (frontend/https.sh)
. ./frontend/firewall.sh
. ./frontend/https.sh
https_setup

stage "Setting up the cron jobs"
# the maintenance jobs, in the crontab of Maia's account, on the one host
# that has that part; sa-update, in root's, where this host has
# SpamAssassin's rules (cron_install, in installer-lib.sh)
cron_install
# rules from channels that others publish, where the install is to have some
# (--sa-add-channel, or SA_CHANNELS in installer.tmpl: frontend/sa-channels.sh)
. ./frontend/sa-channels.sh
sa_channels_setup

# what was installed is looked over, and the title says what came of it
# (frontend/unfinished.sh)
install_look
install_words

# (for a host with the mail server, its scanner and the web interface: one
# with some of them has next_steps_subset, installer-lib.sh)
if has_part scan && has_part web; then
# where filtered mail goes, and how a domain is added (installer-lib.sh)
maia_routing_summary

echo    "Any other site specific MTA configuration can be applied now."
echo
# HTTPS, and its certificate (frontend/https.sh)
https_summary
echo
# the cron jobs, as cron_install left them (installer-lib.sh)
cron_summary
echo
echo    "A good sanity check now is configtest.pl, for what maiad and the scripts need:"
echo    "  /usr/local/share/maia-mailguard/scripts/configtest.pl"
echo    "and, once the web server answers,"
echo    "admin/configtest.php, for what the web interface needs:"
echo    "  $web_scheme://$host/maia/admin/configtest.php"

# the ports that have to be open (frontend/firewall.sh)
. ./frontend/firewall.sh
firewall_summary

# Last, and on its own: how to become the web interface's administrator.
# With mailboxes on this host, the web interface takes their logins
# (checked by Dovecot), and internal-init.php, for its own, refuses.
# (a host that took over an earlier Maia has its administrators)
if import_admins_there; then
stage "Last step: log in"
import_admins "$web_scheme://$host/maia/"
else
stage "Last step: register Maia's first administrator"
if [ "$(delivery)" = local ]; then
echo    "Log in at"
echo    "  $web_scheme://$host/maia/login.php?super=register"
echo    "with a mailbox's address and password: an account on this host."
else
echo    "With a new maia mailguard database, first create the initial maia user at"
echo    "  $web_scheme://$host/maia/internal-init.php"
echo    "Maia sends its login credentials to the email address given in that form."
echo    "Then log in with them at (note the \"super=register\" argument)"
echo    "  $web_scheme://$host/maia/login.php?super=register"
fi
fi
echo
else
next_steps_subset "/usr/local/share/maia-mailguard/scripts/configtest.pl"
. ./frontend/firewall.sh
firewall_summary
fi

# done: or, when something does not work, that is the last word, and the
# status is 1 (frontend/unfinished.sh)
install_ends
