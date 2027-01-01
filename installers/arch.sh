#!/usr/bin/env bash
#
# arch installer
#

OS=`uname | tr '[A-Z]' '[a-z]'`

# What every installer shares: the unattended mode (see
# docs/linux-unattended-install.txt), and the messages and their colours.
if [ ! -f "${OS}/scripts/installer-lib.sh" ]; then
  echo "Run this installer from the top of the Maia source tree." >&2
  exit 1
fi
. "./${OS}/scripts/installer-lib.sh"

# The options, which are ./install's (./install --help): read before
# anything is shown
installer_options "$@"

# The packages it installs: linux/packages/arch.sh, which the upgrade
# reads too (see docs/upgrade.txt)
. "./${OS}/packages/arch.sh"
# SpamAssassin from its own release, with its fixes since, in place of the
# system's package (files/spamassassin.pin, docs/spamassassin-source.txt)
. ./frontend/sa-source.sh

stage "Maia Mailguard: the installer for Arch Linux"

# Maia installed here already: upgraded instead (see docs/upgrade.txt)
upgrade_if_installed "$@"

echo "This install script is for arch Linux"
echo "It installs a MariaDB server here, or uses a MariaDB, MySQL or"
echo "PostgreSQL database on another server."
echo 
# set path for the install - 
# Arch puts the programs of Perl packages (cpanm, sa-update) in
# /usr/bin/vendor_perl and the like, which only a login shell has in its PATH.
PATH=`pwd`/${OS}/scripts:$PATH:/usr/bin/site_perl:/usr/bin/vendor_perl:/usr/bin/core_perl
export PATH

# get the info, write parames to a file
get-info.sh || exit 1
# installer.tmpl's SPAMASSASSIN line is one that can be used here
# (frontend/sa-source.sh)
sa_tmpl_check || exit 1

echo "If there are no errors, this script will run to completion."
echo
echo "Note that the install could take a good while, dependng on"
echo "available computing power and network bandwidth."
echo
echo "Feel free to take a break!"
echo

# from here on, this host is changed: an install that stops before its end is
# known to the next run by this (frontend/unfinished.sh)
install_begins

stage "Installing the base packages"
slow
# install stage 1 packages

# upodate
pacman -Syu --noconfirm

# en_US.UTF-8, which these packages have with every other (locale_en_us)
pacman -S --noconfirm --needed glibc-locales
locale_en_us

# basic requirements 
# (diffutils: cmp and diff, which the upgrade compares files with; a host
# without the web interface does not get them with its packages)
pacman -S --noconfirm --needed git perl postfix make gcc patch curl wget file vi less diffutils

# find out what we need to change
process-changes.sh || exit 1

#
# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# The Perl modules and SpamAssassin
if wants_scripts; then
install_scanner_packages
# SpamAssassin's release that files/spamassassin.pin names, in place of the
# system's package, unless installer.tmpl keeps that; it also stays where
# the release cannot be installed (frontend/sa-source.sh)
sa_source_setup
# a database on another server: do its details reach it? (installer-lib.sh)
db_reachable
fi


# For a host with the mail server and its scanner (PARTS in installer.tmpl;
# has_part, installer-lib.sh):
# ClamAV, Maia's account, maiad, its scripts and helper programs
if has_part scan; then
stage "Installing ClamAV"
slow
#
# clamav - installed before the maia directories are set up, so that the
# clamav group exists when the temp directory is handed to it below
#
pacman -S --noconfirm --needed clamav
# clamd listens where maiad looks for it (maiad.conf), as on Debian; Arch's
# clamd.conf has no socket set.
sed -i -e '/^#\{0,1\}LocalSocket /d' -e '/^#\{0,1\}LocalSocketGroup /d' \
       -e '/^#\{0,1\}LocalSocketMode /d' -e '/^#\{0,1\}FixStaleSocket /d' /etc/clamav/clamd.conf
cat >> /etc/clamav/clamd.conf <<CLAMD
LocalSocket /run/clamav/clamd.ctl
LocalSocketGroup clamav
LocalSocketMode 666
FixStaleSocket yes
CLAMD
# (an install that runs again: freshclam's service, started below, would hold
# its log, and this freshclam stop with "Failed to lock the log file")
systemctl stop clamav-freshclam 2>/dev/null
quietly "ClamAV's signatures (freshclam)" freshclam

fi

# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# Maia's account, its scripts and templates; maiad, on a host with the scanner
if wants_scripts; then
stage "Setting up the maia account, maiad and its scripts"
#
# add maia user and chown all its files/dirs
#
useradd -d /var/lib/maia maia
mkdir -p /var/lib/maia
chmod 755 /var/lib/maia
chown -R maia:maia /var/lib/maia

# create and chown dirs
mkdir -p /var/log/maia
chown -R maia:maia /var/log/maia

mkdir -p  /var/lib/maia/tmp
mkdir -p  /var/lib/maia/scripts
mkdir -p  /var/lib/maia/templates
# maiad is installed owned by root, outside the maia user's home directory.
# The link keeps the path it used to have working.
mkdir -p /usr/local/sbin
if has_part scan; then
install -o root -g root -m 755 ${OS}/maiad /usr/local/sbin/maiad
ln -sfn /usr/local/sbin/maiad /var/lib/maia/maiad
fi
cp -r ${OS}/maia_scripts/* /var/lib/maia/scripts/
cp -r maia_templates/* /var/lib/maia/templates/

chown -R maia:maia /var/lib/maia
if has_part scan; then
chown -R maia:clamav /var/lib/maia/tmp
fi
chmod 2775 /var/lib/maia/tmp

# Arch keeps sa-learn in /usr/bin/vendor_perl, not in /usr/bin, where
# maia.conf's $sa_learn has it (maiadbtool.pl --expire-bayes runs it)
if sa_learn=`command -v sa-learn`; then
  sed -i "s|^\\\$sa_learn = .*|\\\$sa_learn = '$sa_learn';|" maia.conf
else
  warn "sa-learn not found: set \$sa_learn in /etc/maia/maia.conf to where it is"
fi

mkdir -p /etc/maia
# they hold the database password: root's, readable by the maia account
# (a host with the scripts and no maiad: their lock files in a folder of
# Maia's own, as nothing there makes /var/run/maia: scripts_lock_folder)
scripts_lock_folder /var/lib/maia/run maia
install -o root -g maia -m 640 maia.conf /etc/maia/
# (maiad's own, on a host with the scanner)
if has_part scan; then
install -o root -g maia -m 640 maiad.conf /etc/maia/
fi
fi

# For a host with the mail server and its scanner (has_part):
# maiad's helper programs
if has_part scan; then

stage "Installing maiad's helper programs"
slow
# maiad helpers
# (Not lhasa: 7-Zip unpacks LHA archives, as maiad prefers)
pacman -S  --noconfirm --needed arj unarj cabextract lzop pax rpmextract unrar
# 7-Zip: maiad unpacks 7z, xz, lzma, zst and ISO files with it ($sevenzip)
pacman -S  --noconfirm --needed 7zip || warn "7-Zip not found"

# a handy tool for a quick check
cp -a ${OS}/extras/check-maia-ports.sh /usr/local/bin/
fi

# configtest.pl should work now unless installing a local DB server


# For a host with the web interface (has_part):
# The web server and the web interface
if has_part web; then
stage "Installing the web server and the web interface"
slow
#
# web interface
#

pacman -S --noconfirm --needed apache
mkdir -p /var/www/html/maia
cp -r php/* /var/www/html/maia
fi

# enable services
if has_part scan; then
cp ${OS}/extras/maiad.service /etc/systemd/system
systemctl enable maiad
fi

DBINST=`grep -x DB_INSTALL installer.tmpl | wc -l`
DB_INST=`expr $DBINST`

# install mysql server if called for -
if [ $DB_INST -eq 1 ]; then
  stage "Creating Maia's database"
  # mariadb, not mariadb-lts: the Perl DBD packages need mariadb-libs, which
  # mariadb-lts's libraries conflict with
  # mariadb-install-db makes anonymous accounts, which let anyone here in;
  # they are dropped.
  # max_allowed_packet: rows as large as the messages maiad keeps
  # (installer-lib.sh)
  { pacman -S --noconfirm --needed mariadb && \
  { [ -d /var/lib/mysql/mysql ] || mariadb-install-db --user=mysql --basedir=/usr --datadir=/var/lib/mysql --skip-test-db; } && \
  db_packet_conf /etc/my.cnf.d/maia.cnf && \
  systemctl enable --now mariadb; } || { fail "MariaDB could not be set up"; needs_attention; }
  db_root -N -e "SELECT CONCAT('DROP USER ''''@''', Host, ''';') FROM mysql.user WHERE User = ''" | db_root
  # the database, its account and Maia's tables, as installer.tmpl names them
  # (installer-lib.sh)
  db_make || needs_attention
  db_packet_check db_root
fi

ok "stage 1 complete"

#
# the database should be working at this point.
#

# SpamAssassin's Bayes data and TxRep, kept in Maia's database, on a host that
# has SpamAssassin (frontend/sa-sql.sh): before maiad starts, and reads the
# settings
if wants_scripts; then
. ./frontend/sa-sql.sh
sa_sql_setup
fi

# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# SpamAssassin's rules, which the scanner uses and load-sa-rules.pl reads
if wants_scripts; then
# Arch's spamassassin package comes without rules, as FreeBSD's does. Until
# sa-update has fetched them SpamAssassin scores every message 0, and no
# spam is found.
stage "Fetching the SpamAssassin rules"
quietly_fine="0 1" quietly "SpamAssassin's rules (sa-update)" sa-update
status=$?
if [ $status -gt 1 ]; then
  warn "sa-update failed (status $status): SpamAssassin has no rules"
  warn "run sa-update once the problem is solved, then restart maiad"
fi

fi

# For a host with the mail server and its scanner (has_part):
# ClamAV and maiad
if has_part scan; then
stage "Starting ClamAV and maiad"
# set up and start clamd
systemctl enable --now clamav-daemon
systemctl enable --now clamav-freshclam

# Maia's own rules for SpamAssassin, before maiad starts, which reads them then
cp files/*.cf /etc/mail/spamassassin/
systemctl restart maiad || fail "maiad did not start: journalctl -u maiad may say why"

# /var/lib/maia/scripts/load-sa-rules.pl
# maiad does not use spamd, it replaces spamd
# (the system's package of SpamAssassin has spamd; its own release, where
# that is installed in its place, has no service)
sa_source_here || systemctl disable --now spamassassin
fi

# For a host with the web interface (has_part):
# The web interface's packages and folders
if has_part web; then
install_web_packages

stage "Preparing the web interface's folders"

# temp bug workaround
for i in /var/www/html/maia/themes/*
do
 mkdir -p ${i}/compiled
done

chmod 775 /var/www/html/maia/themes/*/compiled
chown http:http /var/www/html/maia/themes/*/compiled
# the Smarty 3 that install_web_packages put in /usr/share/php/Smarty
arch-fix-smarty-path.sh config.php || exit 1
# it holds the database password: root's, readable by the web server's PHP
install -o root -g http -m 640 config.php /var/www/html/maia/config.php
mkdir -p /var/www/cache
chown http:http /var/www/cache
chmod 775 /var/www/cache

[ -e /srv/http/maia ] || [ -L /srv/http/maia ] || ln -s /var/www/html/maia /srv/http

# Apache: PHP through php-fpm, and index.php as the index page of Maia's
# folder, in a file of their own; httpd.conf is not changed. Arch's
# httpd.conf reads conf/conf.d/*.conf.
mkdir -p /etc/httpd/conf/conf.d
grep -q '^[[:space:]]*IncludeOptional[[:space:]]*conf/conf\.d/\*\.conf' /etc/httpd/conf/httpd.conf ||
  echo 'IncludeOptional conf/conf.d/*.conf' >>/etc/httpd/conf/httpd.conf
cp files/php.conf-fpm /etc/httpd/conf/conf.d/php.conf

# PHP: the extensions and settings the web interface needs, in a file of
# their own; php.ini is not changed. An extension PHP loads already, or
# that is not there, is left out (admin/configtest.php names any missing).
# The file of an earlier install goes first: PHP would load them from that
# one, and all of them would be left out of the new one.
rm -f /etc/php/conf.d/maia.ini
ext_dir=`php -r 'echo ini_get("extension_dir");'`
loaded=`php -m`
{
  echo "; Maia Mailguard's web interface: the PHP extensions and settings it"
  echo "; needs. Written by installers/arch.sh; php.ini is not changed."
  for e in bcmath gd gettext iconv ldap mysqli pdo_mysql pdo_pgsql pgsql mcrypt; do
    echo "$loaded" | grep -qix "$e" && continue
    [ -f "$ext_dir/$e.so" ] && echo "extension=$e"
  done
  echo 'short_open_tag = On'
  echo 'include_path = ".:/usr/lib/php:/usr/lib/php/pear"'
  echo 'mbstring.detect_order = auto'
} >/etc/php/conf.d/maia.ini

stage "Restarting the web server"
killall httpd
systemctl enable --now httpd
systemctl enable php-fpm
systemctl restart php-fpm
fi


ok "stage 2 complete"

stage "Setting up Postfix"
# call postfix setup script
# Arch's postfix package does not build the aliases database, and without
# it Postfix refuses every local recipient with "Temporary lookup failure"
newaliases
systemctl enable postfix
systemctl start postfix
# (the web interface alone: Postfix only sends its mail, with no
# content_filter, and listens on this host alone)
if has_part scan; then
postfix-setup.sh || exit 1
else
postfix-setup.sh --web-only || exit 1
fi
systemctl restart postfix

# HTTPS for the web interface, with the certificate for mail (frontend/https.sh)
. ./frontend/firewall.sh
. ./frontend/https.sh
https_setup

# the web interface's address (WEBSRV in installer.tmpl, else this host's full
# name): the short name is seldom one a browser elsewhere can reach
host=$(tmpl WEBSRV)
[ -n "$host" ] || host=$(tmpl FQDN)
[ -n "$host" ] || host=$(tmpl HOST)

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

echo	"any other site specific MTA configuration can be applied now - "
echo
echo
echo    "at this point, a good sanity check would be to run"
echo    " su -s /bin/sh maia -c /var/lib/maia/scripts/configtest.pl"
echo
echo    "If configtest.pl passes, check the web configuration at"
echo    " $web_scheme://$host/maia/admin/configtest.php"
echo
# with mailboxes on this host, the web interface takes their logins
# (checked by Dovecot), and internal-init.php, for its own, refuses
# (a host that took over an earlier Maia has its administrators)
if import_admins "$web_scheme://$host/maia/"; then :
elif [ "$(delivery)" = local ]; then
echo    "if everything passes, register the first administrator by logging in at"
echo    " $web_scheme://${host}/maia/login.php?super=register"
echo    "with a mailbox's address and password: an account on this host."
else
echo    "if everything passes, and you are creating a database for the"
echo    "first time, i.e. no existing database, create the initial maia user"
echo    "by visiting $web_scheme://$host/maia/internal-init.php"
echo
echo    "maia will send your login credentials to the email addess you"
echo    "supplied in the internal-init form. Use those credentials to"
echo    "log into the url below (note the super=register arg)"
echo    " $web_scheme://${host}/maia/login.php?super=register"
fi
echo
if ! import_admins_there; then
echo	"There have been reports of the admin having to log in with"
echo 	"super=register more than once before the admin option appears"
echo	"in their welcome page"
echo
echo	"You can achieve the same thing by setting the user_level to S in" 
echo	"the maia_users table for the admin user"
echo
fi
# HTTPS, and its certificate (frontend/https.sh)
https_summary
echo
# the cron jobs, as cron_install left them (installer-lib.sh)
cron_summary
echo
else
next_steps_subset "su -s /bin/sh maia -c /var/lib/maia/scripts/configtest.pl"
fi

# last, so that it is not missed: the ports that have to be open
# (frontend/firewall.sh)
. ./frontend/firewall.sh
firewall_summary

# done: or, when something does not work, that is the last word, and the
# status is 1 (frontend/unfinished.sh)
install_ends
