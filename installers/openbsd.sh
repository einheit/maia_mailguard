#!/bin/sh
#
# OpenBSD installer: Maia Mailguard on OpenBSD 7.9 or 8.0, the releases
# OpenBSD supports. See docs/README-openbsd.txt.
#
# Run as root from the top of the source tree (./install runs it):
#
#   sh installers/openbsd.sh
#
# or unattended, with the parameters in installer.tmpl:
#
#   MAIA_INSTALL_UNATTENDED=1 sh installers/openbsd.sh
#
# Maia gets the layout of its Linux installs, which suits OpenBSD: its
# configuration in /etc/maia, maiad in /usr/local/sbin, and its scripts,
# mail templates and working folders in /var/lib/maia, the home of the
# _maia account maiad runs as. maiad and the scripts are the Linux copies:
# OpenBSD's Perl is /usr/bin/perl too. Postfix from packages takes over
# from OpenBSD's own smtpd, clamd scans for viruses, and MariaDB holds the
# database when it is installed here. The web interface is in
# /var/www/maia, served by OpenBSD's httpd with PHP 8.3's php-fpm, both
# chrooted in /var/www.

if [ "$(uname)" != OpenBSD ] || [ ! -f openbsd/scripts/installer-lib.sh ]; then
  echo "Run this installer on OpenBSD, from the top of the Maia source tree." >&2
  exit 1
fi
. ./openbsd/scripts/installer-lib.sh

# The options, which are ./install's (./install --help): read before
# anything is shown
installer_options "$@"

# SpamAssassin from its own release, with its fixes since, in place of the
# system's package (files/spamassassin.pin, docs/spamassassin-source.txt)
. ./frontend/sa-source.sh

stage "Maia Mailguard: the installer for OpenBSD"

if [ "$(id -u)" != 0 ]; then
  fail "run the installer as root"
  exit 1
fi
release=$(uname -r)
case "$release" in
7.9|8.0) ;;
*)
  # (one that is too old is upgrade_if_installed's to say: release_check,
  # installer-lib.sh. This is for one newer than this source tree.)
  . ./frontend/releases.sh
  release_here
  if [ -z "$rel_state" ]; then
    warn "this installer is for OpenBSD 7.9 and 8.0; this is OpenBSD $release"
    needs_attention
  fi
  ;;
esac

# Maia installed here already: upgraded instead (see docs/upgrade.txt)
upgrade_if_installed "$@"

PATH=$(pwd)/openbsd/scripts:$PATH
export PATH

# the parameters, in installer.tmpl
get-info.sh || exit 1
# installer.tmpl's SPAMASSASSIN line is one that can be used here
# (frontend/sa-source.sh)
sa_tmpl_check || exit 1
tmpl() { sed -n "s/^$1=//p" installer.tmpl | head -n 1; }
fqdn=$(tmpl FQDN)
domain=$(tmpl DOMAIN)
relay=$(tmpl RELAY)
db_install=0
grep -q -x DB_INSTALL installer.tmpl && db_install=1

echo "The install takes a while: it installs packages, fetches ClamAV's"
echo "signatures and SpamAssassin's rules."

# from here on, this host is changed: an install that stops before its end is
# known to the next run by this (frontend/unfinished.sh)
install_begins

stage "Writing the configuration"
process-changes.sh || exit 1

# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# The Perl modules and SpamAssassin; the scanner's other packages (scanner-packages.sh)
if wants_scripts; then
. ./openbsd/scripts/scanner-packages.sh
install_scanner_packages
# SpamAssassin's release that files/spamassassin.pin names, in place of the
# system's package, unless installer.tmpl keeps that; it also stays where
# the release cannot be installed (frontend/sa-source.sh)
sa_source_setup
# a database on another server: do its details reach it? (installer-lib.sh)
db_reachable

# conf_set FILE KEY VALUE: KEY set to VALUE in a clamd-style configuration
# file: the lines that set it already go, and the setting is added.
conf_set() {
  sed -i "/^$2[[:space:]]/d" "$1"
  echo "$2 $3" >>"$1"
}

fi

# For a host with the mail server and its scanner (PARTS in installer.tmpl;
# has_part, installer-lib.sh):
# ClamAV
if has_part scan; then
stage "Setting up ClamAV"
# The configuration files come with a line that keeps clamd and freshclam
# from starting until it is removed. clamd's socket goes in its database
# folder, which stays across reboots, in the _clamav group, mode 660 (clamd
# makes it as _clamav, so cannot give it to a group that account is not
# in). maiad reaches it because maiad.conf's $daemon_group names _clamav
# as well: maiad is started as root and keeps only the groups named there.
sed -i '/^Example/d' /etc/clamd.conf /etc/freshclam.conf
install -d -o _clamav -g _clamav -m 755 /var/db/clamav
conf_set /etc/clamd.conf LocalSocket /var/db/clamav/clamd.sock
conf_set /etc/clamd.conf LocalSocketGroup _clamav
conf_set /etc/clamd.conf LocalSocketMode 660
conf_set /etc/clamd.conf FixStaleSocket yes
if quietly_ok=0 quietly "ClamAV's signatures (freshclam)" freshclam --quiet; then
  ok "freshclam fetched the signatures"
else
  warn "freshclam could not fetch the signatures: clamd starts once it has them"
fi
rcctl enable clamd freshclam
# clamd takes a while to load the signatures
rcctl set clamd timeout 300

fi

# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# Maia's account, its scripts and templates; maiad, on a host with the scanner
if wants_scripts; then
stage "Setting up the _maia account, maiad and its scripts"
install -d -m 755 /var/lib/maia
groupinfo -e _maia || groupadd _maia
if ! userinfo -e _maia; then
  useradd -g _maia -L daemon -d /var/lib/maia -s /sbin/nologin \
    -c "Maia Mailguard" _maia
fi
# (in ClamAV's group, on a host with the scanner: clamd reads what maiad
# unpacks)
if has_part scan; then
usermod -G _clamav _maia
fi
install -d -o _maia -g _maia -m 755 /var/lib/maia \
  /var/lib/maia/scripts /var/lib/maia/templates /var/log/maia
# what maiad unpacks is scanned there by clamd, in the _clamav group
if has_part scan; then
install -d -o _maia -g _clamav -m 2775 /var/lib/maia/tmp
fi
if has_part scan; then
# maiad is started as root: root's, in a folder only root can change
# (docs/maiad-install-path.txt), with a link at its old Linux place
install -o root -g bin -m 755 linux/maiad /usr/local/sbin/maiad
ln -sfn /usr/local/sbin/maiad /var/lib/maia/maiad
fi
cp -R linux/maia_scripts/. /var/lib/maia/scripts/
cp -R maia_templates/. /var/lib/maia/templates/
chown -R _maia:_maia /var/lib/maia/scripts /var/lib/maia/templates
install -d -o root -g wheel -m 755 /etc/maia
# they hold the database password: root's, readable by _maia
# (a host with the scripts and no maiad: their lock files in a folder of
# Maia's own, as nothing there makes /var/run/maia: scripts_lock_folder)
scripts_lock_folder /var/lib/maia/run _maia
install -o root -g _maia -m 640 maia.conf /etc/maia/
if has_part scan; then
install -o root -g _maia -m 640 maiad.conf /etc/maia/
install -o root -g wheel -m 555 openbsd/etc/maiad.rc /etc/rc.d/maiad
rcctl enable maiad
ok "maiad is in /usr/local/sbin, its scripts and templates in /var/lib/maia"
else
ok "Maia's scripts and templates are in /var/lib/maia"
fi
fi

if [ "$db_install" = 1 ]; then
  stage "Installing MariaDB and creating the database"
  slow
  pkg_add_all mariadb-server || { fail "MariaDB could not be installed"; needs_attention; }
  if [ ! -d /var/mysql/mysql ]; then
    mariadb-install-db >/dev/null || { fail "mariadb-install-db failed"; needs_attention; }
  fi
  # rows as large as the messages maiad keeps (installer-lib.sh)
  db_packet_conf /etc/my.cnf
  rcctl enable mysqld
  rcctl start mysqld
  # the database, its account and Maia's tables, as installer.tmpl names them
  # (installer-lib.sh)
  db_make || needs_attention
  db_packet_check db_root
fi

# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# SpamAssassin's rules, which the scanner uses and load-sa-rules.pl reads
if wants_scripts; then
cp files/*.cf /etc/mail/spamassassin/
# SpamAssassin's Bayes data and TxRep, kept in Maia's database
# (frontend/sa-sql.sh): before maiad starts, and reads the settings
. ./frontend/sa-sql.sh
sa_sql_setup
stage "Fetching the SpamAssassin rules"
# sa-update: 0 updated, 1 nothing newer, anything else failed
quietly_fine="0 1" quietly "SpamAssassin's rules (sa-update)" sa-update
status=$?
if [ "$status" -gt 1 ]; then
  warn "sa-update failed (status $status): SpamAssassin has no rules"
  warn "run sa-update once the problem is solved, then rcctl restart maiad"
fi
quietly "SpamAssassin's rules, into Maia's database (load-sa-rules.pl)" /var/lib/maia/scripts/load-sa-rules.pl || warn "load-sa-rules.pl could not load the rules into the database"
fi

stage "Setting up Postfix"
# Postfix 3.11 ("stable"), in the flavour with lookups in Maia's database,
# mysql or pgsql. postfix-enable points the mail programs (/etc/mailer.conf)
# at it; OpenBSD's own smtpd is stopped.
pkg_add -I "postfix--$(db_type)%stable"
pkg_info -e 'postfix-*' >/dev/null 2>&1 || { fail "Postfix could not be installed"; needs_attention; }
/usr/local/sbin/postfix-enable >/dev/null
rcctl stop smtpd >/dev/null 2>&1
rcctl disable smtpd
# main.cf as it was, before the changes below, as master.cf's is
cp -p /etc/postfix/main.cf "/etc/postfix/main.cf-save-$$"
# (a host with the web interface alone only sends its mail: Postfix listens
# on this host alone)
if has_part scan; then
postconf -e inet_interfaces=all
else
postconf -e inet_interfaces=loopback-only
fi
postconf -e "myhostname=$fqdn"
postconf -e "mydomain=$domain"
# (no maiad on a host that has the web interface alone: no content_filter)
if has_part scan; then
postconf -e "content_filter=maia:[127.0.0.1]:10024"
# messages of up to 25 MB, as maiad takes
pf_message_size postconf
else
postconf -X content_filter
fi
# the web interface's mail (PEAR Mail) may come without a Message-ID
postconf -e always_add_missing_headers=yes
[ -n "$relay" ] && postconf -e "relayhost=$relay"
if ! grep -q begin_maia_config /etc/postfix/master.cf; then
  cp -p /etc/postfix/master.cf "/etc/postfix/master.cf-save-$$"
  cat >>/etc/postfix/master.cf <<'MASTER'
#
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
MASTER
fi
newaliases
# where filtered mail goes (DELIVERY in installer.tmpl): the domains Postfix
# takes mail for, and each one's transport, from Maia's maia_domains table,
# with this host's mail domain in it
if has_part scan && [ "$(delivery)" != none ]; then
  stage "Mail for $(mail_domain): Postfix takes it from Maia's database"
  { pf_maia_routing postconf /etc/postfix \
      && maia_domain_route /var/lib/maia/scripts/maiadbtool.pl; } || needs_attention
fi
# mailboxes on this host (DELIVERY=local): the certificate, Postfix's
# delivery to ~/Maildir and its submission port, and Dovecot
if has_part scan && [ "$(delivery)" = local ]; then
  mailboxes_setup postconf /etc/postfix/master.cf || needs_attention
fi
rcctl enable postfix

# For a host with the web interface (has_part):
# The web interface, its packages and its web server
if has_part web; then
. ./openbsd/scripts/web-packages.sh
install_web_packages

stage "Setting up the web interface, /var/www/maia"
install -d -o root -g bin -m 755 /var/www/maia
cp -R php/. /var/www/maia/
for t in /var/www/maia/themes/*; do
  [ -d "$t" ] && install -d -o "$(acct_or _maia www)" -g www -m 775 "$t/compiled"
done
# it holds the database password: root's, readable by www
install -o root -g www -m 640 config.php /var/www/maia/config.php
install -d -o www -g www -m 775 /var/www/cache
cat >/var/www/maia/.user.ini <<INI
; Maia Mailguard: where PHP finds the PEAR modules and Smarty inside
; php-fpm's chroot, /var/www (openbsd/scripts/web-packages.sh)
include_path = ".:$pear_dir:/maia-php"
INI
if [ ! -f /etc/httpd.conf ]; then
  install -o root -g wheel -m 644 openbsd/etc/httpd.conf /etc/httpd.conf
  ok "/etc/httpd.conf serves the web interface at /maia/"
elif grep -q '"/maia/' /etc/httpd.conf; then
  ok "/etc/httpd.conf serves /maia/ already"
else
  warn "/etc/httpd.conf is there already: add the two /maia/ locations of"
  warn "openbsd/etc/httpd.conf to its server, then rcctl restart httpd"
fi
rcctl enable php83_fpm httpd
fi

stage "Starting the services"
if has_part scan; then
rcctl start clamd || warn "clamd did not start: it needs ClamAV's signatures (freshclam)"
rcctl start freshclam
rcctl restart maiad || fail "maiad did not start: /var/log/maia/maiad.log may say why"
fi
rcctl restart postfix || fail "Postfix did not start"
if has_part web; then
rcctl restart php83_fpm || fail "php-fpm did not start"
rcctl restart httpd || fail "httpd did not start: httpd -n checks /etc/httpd.conf"
fi

# the web interface's address (WEBSRV in installer.tmpl, else this host's full
# name)
host=$(tmpl WEBSRV)
[ -n "$host" ] || host=$fqdn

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
echo "configtest.pl checks what maiad and the scripts need:"
echo "  su -s /bin/sh _maia -c /var/lib/maia/scripts/configtest.pl"
echo
echo "and admin/configtest.php what the web interface needs:"
echo "  $web_scheme://$host/maia/admin/configtest.php"
echo
# with mailboxes on this host, the web interface takes their logins
# (checked by Dovecot), and internal-init.php, for its own, refuses
# (a host that took over an earlier Maia has its administrators)
if import_admins "$web_scheme://$host/maia/"; then :
elif [ "$(delivery)" = local ]; then
echo "Then register the web interface's first administrator by logging in at"
echo "  $web_scheme://$host/maia/login.php?super=register"
echo "with a mailbox's address and password: an account on this host."
else
echo "Then set up the web interface by visiting"
echo "  $web_scheme://$host/maia/internal-init.php"
echo "and register its first administrator at"
echo "  $web_scheme://$host/maia/login.php?super=register"
fi
echo
# HTTPS, and its certificate (frontend/https.sh)
https_summary
echo
# the cron jobs, as cron_install left them (installer-lib.sh)
cron_summary
else
next_steps_subset "su -s /bin/sh _maia -c /var/lib/maia/scripts/configtest.pl"
fi

# last, so that it is not missed: the ports that have to be open
# (frontend/firewall.sh)
. ./frontend/firewall.sh
firewall_summary

# done: or, when something does not work, that is the last word, and the
# status is 1 (frontend/unfinished.sh)
install_ends
