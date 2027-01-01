#!/usr/bin/env bash
#
# The Fedora installer, for the releases Fedora supports: Fedora 44 and 45
# when this was written. Each Fedora release is supported for about 13
# months, so one installer serves them all, not one per release.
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

# The packages it installs: linux/packages/fedora.sh, which the upgrade
# reads too (see docs/upgrade.txt)
. "./${OS}/packages/fedora.sh"
# SpamAssassin from its own release, with its fixes since, in place of the
# system's package (files/spamassassin.pin, docs/spamassassin-source.txt)
. ./frontend/sa-source.sh

fedora_ver=$(. /etc/os-release; echo "${VERSION_ID:-}")
stage "Maia Mailguard: the installer for Fedora (this is Fedora $fedora_ver)"

# It is tested on Fedora 44 and 45. An earlier release no longer gets
# updates, and its packages may be gone from the mirrors: a new install stops
# there (release_check, installer-lib.sh; frontend/releases.sh).

# Maia installed here already: upgraded instead (see docs/upgrade.txt)
upgrade_if_installed "$@"

echo "This script is written for Fedora"
echo "It installs a MariaDB server here, or uses a MariaDB, MySQL or"
echo "PostgreSQL database on another server."
echo 
# (what the questions' first screen says besides: frontend/questions.sh;
# an unattended install has no such screen, and is told here)
MAIA_INSTALL_NOTE="SELinux is set to permissive mode by this installer. To keep it enforcing, Maia needs an SELinux policy of its own, which the installer does not bring."
export MAIA_INSTALL_NOTE
if [ "$UNATTENDED" = 1 ]; then
  echo "$MAIA_INSTALL_NOTE" | fold -s -w 76
  echo
fi

# set path for the install - 
PATH=`pwd`/${OS}/scripts:$PATH
export PATH

# the questions, and their summary's yes, before anything is installed or
# changed here: get the info, write params to file (frontend/questions.sh)
get-info.sh || exit 1
# installer.tmpl's SPAMASSASSIN line is one that can be used here
# (frontend/sa-source.sh)
sa_tmpl_check || exit 1

# from here on, this host is changed: an install that stops before its end is
# known to the next run by this (frontend/unfinished.sh)
install_begins

# set selinux to warn mode (where there is SELinux: a container, say, has
# no setenforce)
if command -v setenforce >/dev/null 2>&1; then
  setenforce 0
fi

stage "Installing the base packages"
slow
# basic dependencies - 
yum install -y curl wget make gcc sudo net-tools less which rsync git


echo "If there are no errors, this script will run to completion."
echo
echo "Note that the install could take a good while, dependng on"
echo "available computing power and network bandwidth."
echo
echo "Feel free to take a break!"

stage "Installing Perl and Postfix"
slow
# looks like we need to make sure perl and postfix are installed first
yum install -y perl
yum install -y postfix
systemctl enable postfix
systemctl restart postfix

# apply changes to config files
process-changes.sh || exit 1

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
else
# the web interface alone: the tools its packages are installed with
yum install -y telnet file tar
fi


# For a host with the mail server and its scanner (PARTS in installer.tmpl;
# has_part, installer-lib.sh):
# ClamAV, Maia's account, maiad, its scripts and helper programs
if has_part scan; then
stage "Installing ClamAV"
slow
yum install -y clamav 
yum install -y clamav-update 
yum install -y clamav-data 
yum install -y clamav-server

# Fedora's ClamAV is packaged as on Rocky Linux 9: the same scan.conf
# serves, with clamd's socket where maiad looks for it.
cp -a /etc/clamd.d/scan.conf /etc/clamd.d/scan.conf-`date +%F`
cp ${OS}/extras/scan.conf-rocky-9 /etc/clamd.d/scan.conf
# scan.conf puts clamd's socket in /run/clamav, which nothing else makes;
# /run is emptied at every boot, so systemd makes it each time
echo 'd /run/clamav 0755 clamscan virusgroup -' > /etc/tmpfiles.d/clamd-maia.conf
systemd-tmpfiles --create /etc/tmpfiles.d/clamd-maia.conf

fi

# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# Maia's account, its scripts and templates; maiad, on a host with the scanner
if wants_scripts; then
stage "Setting up the maia account, maiad and its scripts"
#
# add maia user and chown/chmod its files/dirs
#
useradd -d /var/lib/maia maia
mkdir -p /var/lib/maia
chmod 755 /var/lib/maia

# create and chown dirs
mkdir -p /var/log/maia
chown -R maia:maia /var/log/maia

if has_part scan; then
mkdir -p /var/log/clamav
chmod 775 /var/lib/clamav/
fi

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
if has_part scan; then
chown -R maia:virusgroup /var/lib/maia/tmp
fi
chmod 2775 /var/lib/maia/tmp

mkdir -p /etc/maia
# they hold the database password: root's, readable by the maia account
# (a host with the scripts and no maiad: their lock files in a folder of
# Maia's own, as nothing there makes /var/run/maia: scripts_lock_folder)
scripts_lock_folder /var/lib/maia/run maia
install -o root -g maia -m 640 maia.conf /etc/maia/
# (maiad's own, on a host with the scanner)
if has_part scan; then
install -o root -g maia -m 640 maiad.conf /etc/maia/
cp ${OS}/extras/maiad.service /etc/systemd/system/
fi
fi

# For a host with the mail server and its scanner (has_part):
# maiad's helper programs
if has_part scan; then

stage "Installing maiad's helper programs"
slow
# maiad helpers
yum install -y arc
yum install -y arj
yum install -y cpio
yum install -y lzop
# No pax: Fedora's package leaves it as /usr/bin/opax, as its post-install
# script never makes the pax link (it hands alternatives a stray argument and
# fails). maiad does without it, as on RHEL: tar archives are read with
# Archive::Tar, cpio and rpm archives are unpacked with 7-Zip.
# 7-Zip: maiad unpacks 7z, xz, lzma, zst and ISO files with it ($sevenzip)
yum install -y 7zip || yum install -y p7zip p7zip-plugins || warn "7-Zip not found"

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
yum install -y httpd httpd-tools
systemctl enable httpd
mkdir -p /var/www/html/maia
cp -r php/* /var/www/html/maia
fi

# enable services
if has_part scan; then
systemctl enable maiad.service
systemctl enable clamd@scan.service
fi

# install mysql client to begin with - 
yum install -y mariadb 

DBINST=`grep -x DB_INSTALL installer.tmpl | wc -l`
DB_INST=`expr $DBINST`

# install mysql server if called for - 
if [ $DB_INST -eq 1 ]; then
  stage "Creating Maia's database"
  yum install -y mariadb-server
  systemctl enable mariadb.service
  # rows as large as the messages maiad keeps (installer-lib.sh)
  db_packet_conf /etc/my.cnf.d/maia.cnf
  systemctl start mariadb.service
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
# For a host with the mail server and its scanner (PARTS in installer.tmpl;
# has_part, installer-lib.sh):
# maiad, ClamAV and the SpamAssassin rules
if has_part scan; then
stage "Starting ClamAV and maiad"
# ClamAV's signatures first, as clamd does not start without them, and then
# freshclam's service, which keeps them up to date from now on. (An install that
# runs again: the service would hold freshclam's log.)
systemctl stop clamav-freshclam.service 2>/dev/null
quietly "ClamAV's signatures (freshclam)" freshclam
systemctl enable --now clamav-freshclam.service
systemctl start clamd@scan.service

# Maia's own rules for SpamAssassin, before maiad starts, which reads them then
cp files/*.cf /etc/mail/spamassassin/
systemctl restart maiad.service || fail "maiad did not start: journalctl -u maiad may say why"
fi
# /var/lib/maia/scripts/load-sa-rules.pl

# For a host with the web interface (has_part):
# The web interface's packages and folders
if has_part web; then
install_web_packages

### checkpoint 3

stage "Preparing the web interface's folders"

# temp bug workaround
for i in /var/www/html/maia/themes/*
do
 mkdir -p ${i}/compiled
done

chmod 775 /var/www/html/maia/themes/*/compiled
chown apache:"$(acct_or maia apache)" /var/www/html/maia/themes/*/compiled
# it holds the database password: root's, readable by the web server's PHP
install -o root -g apache -m 640 config.php /var/www/html/maia/config.php
mkdir -p /var/www/cache
chown apache:"$(acct_or maia apache)" /var/www/cache
chmod 775 /var/www/cache

stage "Restarting the web server"
systemctl restart httpd
fi

ok "stage 2 complete"

stage "Setting up Postfix"
# call postfix setup script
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
echo 	"at this point, a good sanity check would be to run"
echo	" su -s /bin/sh maia -c /var/lib/maia/scripts/configtest.pl" 
echo 
echo	"If configtest.pl passes, check the web configuration at"
echo	" $web_scheme://$host/maia/admin/configtest.php"
echo
# with mailboxes on this host, the web interface takes their logins
# (checked by Dovecot), and internal-init.php, for its own, refuses
# (a host that took over an earlier Maia has its administrators)
if import_admins "$web_scheme://$host/maia/"; then :
elif [ "$(delivery)" = local ]; then
echo    "if everything passes, register the first administrator by logging in at"
echo	" $web_scheme://${host}/maia/login.php?super=register"
echo    "with a mailbox's address and password: an account on this host."
else
echo	"if everything passes, and you are creating a database for the"
echo	"first time, (no existing database) create the initial maia user" 
echo	"by visiting $web_scheme://$host/maia/internal-init.php"
echo
echo	"maia will send your login credentials to the email addess you"
echo	"supplied in the internal-init form. Use those credentials to"
echo	"log into the url below (note the "super=register" arg)"
echo	" $web_scheme://${host}/maia/login.php?super=register"
fi
echo
# HTTPS, and its certificate (frontend/https.sh)
https_summary
echo
# the cron jobs, as cron_install left them (installer-lib.sh)
cron_summary
else
next_steps_subset "su -s /bin/sh maia -c /var/lib/maia/scripts/configtest.pl"
fi

# last, so that they are not missed: what is left to do about SELinux, and the
# ports that have to be open (frontend/firewall.sh)
. ./frontend/firewall.sh
selinux_summary
firewall_summary

# done: or, when something does not work, that is the last word, and the
# status is 1 (frontend/unfinished.sh)
install_ends
