#!/bin/sh
#
# NetBSD installer: Maia Mailguard on NetBSD 10 or 11, the releases NetBSD
# supports. See docs/README-netbsd.txt.
#
# Run as root from the top of the source tree (./install runs it):
#
#   sh installers/netbsd.sh
#
# or unattended, with the parameters in installer.tmpl:
#
#   MAIA_INSTALL_UNATTENDED=1 sh installers/netbsd.sh
#
# Maia gets the layout of its Linux installs: its configuration in
# /etc/maia, maiad in /usr/local/sbin, and its scripts, mail templates and
# working folders in /var/lib/maia, the home of the _maia account maiad
# runs as. maiad and the scripts are the Linux copies, pointed at pkgsrc's
# Perl, /usr/pkg/bin/perl, as they are installed (pkgsrc-perl.sh). The
# packages are pkgsrc's binary packages, installed with pkgin. Postfix from
# pkgsrc, which takes over from NetBSD's own, hands mail to maiad, clamd
# scans for viruses, and MariaDB holds the database when it is installed
# here. The web interface is in /var/www/maia, served by Apache with PHP
# 8.3's PHP-FPM.

if [ "$(uname)" != NetBSD ] || [ ! -f netbsd/scripts/installer-lib.sh ]; then
  echo "Run this installer on NetBSD, from the top of the Maia source tree." >&2
  exit 1
fi
. ./netbsd/scripts/installer-lib.sh

# The options, which are ./install's (./install --help): read before
# anything is shown
installer_options "$@"

# SpamAssassin from its own release, with its fixes since, in place of the
# system's package (files/spamassassin.pin, docs/spamassassin-source.txt)
. ./frontend/sa-source.sh

stage "Maia Mailguard: the installer for NetBSD"

if [ "$(id -u)" != 0 ]; then
  fail "run the installer as root"
  exit 1
fi
release=$(uname -r)
case "$release" in
10.*|11.*) ;;
*)
  # (one that is too old is upgrade_if_installed's to say: release_check,
  # installer-lib.sh. This is for one newer than this source tree.)
  . ./frontend/releases.sh
  release_here
  if [ -z "$rel_state" ]; then
    warn "this installer is for NetBSD 10 and 11; this is NetBSD $release"
    needs_attention
  fi
  ;;
esac

# Maia installed here already: upgraded instead (see docs/upgrade.txt)
upgrade_if_installed "$@"

PATH=/usr/pkg/sbin:/usr/pkg/bin:$(pwd)/netbsd/scripts:$PATH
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

echo "The install takes a while: it installs packages, builds Perl's MySQL"
echo "driver, and fetches ClamAV's signatures and SpamAssassin's rules."

# from here on, this host is changed: an install that stops before its end is
# known to the next run by this (frontend/unfinished.sh)
install_begins

. ./netbsd/scripts/packages-lib.sh

# rc_conf NAME VALUE: NAME=VALUE in /etc/rc.conf, in place of any line that
# sets NAME there already
rc_conf() {
  grep -v "^$1=" /etc/rc.conf >/etc/rc.conf.maia-new
  echo "$1=$2" >>/etc/rc.conf.maia-new
  cat /etc/rc.conf.maia-new >/etc/rc.conf
  rm -f /etc/rc.conf.maia-new
}
# rc_script NAME: pkgsrc's rc.d script for NAME in /etc/rc.d, where rc
# finds it (pkgsrc leaves it among its examples), set to start at boot
rc_script() {
  if [ ! -f "/etc/rc.d/$1" ]; then
    install -o root -g wheel -m 555 "/usr/pkg/share/examples/rc.d/$1" "/etc/rc.d/$1" \
      || { fail "pkgsrc has no rc.d script for $1"; return 1; }
  fi
  rc_conf "$1" YES
}
# conf_set FILE KEY VALUE: KEY set to VALUE in a clamd-style configuration
# file: the lines that set it already go, and the setting is added.
conf_set() {
  grep -v "^$2[[:space:]]" "$1" >"$1.maia-new"
  echo "$2 $3" >>"$1.maia-new"
  cat "$1.maia-new" >"$1"
  rm -f "$1.maia-new"
}

stage "Installing Perl"
slow
# (pkgsrc's: process-changes.sh and Maia's scripts run with it)
pkgin_all perl || { fail "Perl could not be installed"; exit 1; }

stage "Writing the configuration"
process-changes.sh || exit 1

# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# The Perl modules and SpamAssassin; the scanner's other packages (scanner-packages.sh)
if wants_scripts; then
. ./netbsd/scripts/scanner-packages.sh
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
# ClamAV
if has_part scan; then
stage "Setting up ClamAV"
# clamd's socket is in its own folder, /var/clamav, readable by the clamav
# group; the _maia account is in that group to reach it.
for f in clamd.conf freshclam.conf; do
  [ -f "/usr/pkg/etc/$f" ] || cp "/usr/pkg/share/examples/clamav/$f" "/usr/pkg/etc/$f"
  grep -v '^Example' "/usr/pkg/etc/$f" >"/usr/pkg/etc/$f.maia-new"
  cat "/usr/pkg/etc/$f.maia-new" >"/usr/pkg/etc/$f"
  rm -f "/usr/pkg/etc/$f.maia-new"
done
install -d -o clamav -g clamav -m 775 /var/clamav
conf_set /usr/pkg/etc/clamd.conf User clamav
conf_set /usr/pkg/etc/clamd.conf LocalSocket /var/clamav/clamd.sock
# the socket is in the clamav group, mode 660 (clamd makes it as clamav, so
# cannot give it to a group that account is not in); maiad reaches it
# because maiad.conf's $daemon_group names clamav as well: maiad is started
# as root and keeps only the groups named there
conf_set /usr/pkg/etc/clamd.conf LocalSocketGroup clamav
conf_set /usr/pkg/etc/clamd.conf LocalSocketMode 660
conf_set /usr/pkg/etc/clamd.conf FixStaleSocket yes
if quietly_ok=0 quietly "ClamAV's signatures (freshclam)" freshclam --quiet; then
  ok "freshclam fetched the signatures"
else
  warn "freshclam could not fetch the signatures: clamd starts once it has them"
fi
rc_script clamd
rc_script freshclamd

fi

# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# Maia's account, its scripts and templates; maiad, on a host with the scanner
if wants_scripts; then
stage "Setting up the _maia account, maiad and its scripts"
install -d -m 755 /var/lib/maia
grep -q '^_maia:' /etc/group || groupadd _maia
if ! id _maia >/dev/null 2>&1; then
  useradd -g _maia -d /var/lib/maia -s /sbin/nologin \
    -c "Maia Mailguard" _maia
fi
# (in ClamAV's group, on a host with the scanner: clamd reads what maiad
# unpacks)
if has_part scan; then
id -Gn _maia | tr ' ' '\n' | grep -q -x clamav || usermod -G clamav _maia
fi
install -d -o _maia -g _maia -m 755 /var/lib/maia \
  /var/lib/maia/scripts /var/lib/maia/templates /var/log/maia
# what maiad unpacks is scanned there by clamd, in the clamav group
if has_part scan; then
install -d -o _maia -g clamav -m 2775 /var/lib/maia/tmp
fi
if has_part scan; then
# maiad is started as root: root's, in a folder only root can change
# (docs/maiad-install-path.txt), with a link at its old Linux place
install -d -o root -g wheel -m 755 /usr/local /usr/local/sbin
install -o root -g wheel -m 755 linux/maiad /usr/local/sbin/maiad
pkgsrc-perl.sh /usr/local/sbin/maiad
ln -sfn /usr/local/sbin/maiad /var/lib/maia/maiad
fi
cp -R linux/maia_scripts/. /var/lib/maia/scripts/
pkgsrc-perl.sh /var/lib/maia/scripts/*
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
install -o root -g wheel -m 555 netbsd/etc/maiad.rc /etc/rc.d/maiad
rc_conf maiad YES
ok "maiad is in /usr/local/sbin, its scripts and templates in /var/lib/maia"
else
ok "Maia's scripts and templates are in /var/lib/maia"
fi
fi

if [ "$db_install" = 1 ]; then
  stage "Installing MariaDB and creating the database"
  slow
  pkgin_mariadb mariadb-server || { fail "MariaDB could not be installed"; needs_attention; }
  # (its rc.d script makes the system tables the first time it starts)
  rc_script mariadb
  # rows as large as the messages maiad keeps (installer-lib.sh)
  db_packet_conf /usr/pkg/etc/my.cnf
  /etc/rc.d/mariadb start
  # the database, its account and Maia's tables, as installer.tmpl names them
  # (installer-lib.sh)
  db_make || needs_attention
  db_packet_check db_root
fi

# For a host with Maia's scripts: one with the scanner, or with the
# maintenance jobs (wants_scripts, installer-lib.sh):
# SpamAssassin's rules, which the scanner uses and load-sa-rules.pl reads
if wants_scripts; then
cp files/*.cf /usr/pkg/etc/spamassassin/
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
  warn "run sa-update once the problem is solved, then /etc/rc.d/maiad restart"
fi
quietly "SpamAssassin's rules, into Maia's database (load-sa-rules.pl)" /var/lib/maia/scripts/load-sa-rules.pl || warn "load-sa-rules.pl could not load the rules into the database"
fi

stage "Setting up Postfix"
# Postfix from pkgsrc, as on Maia's other platforms: the newest Postfix,
# updated with pkgin. NetBSD's own Postfix, in the base
# system, is there so that the system's mail works; it is stopped, and the
# mail programs (/etc/mailer.conf) and /etc/rc.d/postfix are pointed at
# pkgsrc's, as its package's notes say. The two share the queue,
# /var/spool/postfix. pkgsrc's configuration is in /usr/pkg/etc/postfix:
# what was set in /etc/postfix is not carried over.
# with its module for lookups in Maia's database, of its type: postfix-mysql
# or postfix-pgsql
pkgin_all postfix "postfix-$(db_type)" || { fail "Postfix could not be installed from pkgsrc"; needs_attention; }
pf_dir=/usr/pkg/etc/postfix
pf_conf() { /usr/pkg/sbin/postconf -c "$pf_dir" "$@"; }
if /usr/sbin/postfix status >/dev/null 2>&1; then
  /usr/sbin/postfix stop >/dev/null 2>&1 && ok "NetBSD's own Postfix is stopped"
fi
# /etc/rc.d/postfix starts pkgsrc's: its settings in /etc/rc.conf.d/postfix
install -d -o root -g wheel -m 755 /etc/rc.conf.d
touch /etc/rc.conf.d/postfix
for line in "postfix_command='/usr/pkg/sbin/postfix'" \
            "required_files='$pf_dir/main.cf'" \
            "postconf='/usr/pkg/sbin/postconf'"; do
  grep -v "^${line%%=*}=" /etc/rc.conf.d/postfix >/etc/rc.conf.d/postfix.maia-new
  echo "$line" >>/etc/rc.conf.d/postfix.maia-new
  cat /etc/rc.conf.d/postfix.maia-new >/etc/rc.conf.d/postfix
  rm -f /etc/rc.conf.d/postfix.maia-new
done
# the mail programs: sendmail, mailq, newaliases
if ! grep -q '^sendmail[[:space:]][[:space:]]*/usr/pkg/sbin/sendmail' /etc/mailer.conf; then
  [ -f /etc/mailer.conf ] && cp -p /etc/mailer.conf "/etc/mailer.conf-save-$$"
  cat /usr/pkg/share/examples/postfix/mailer.conf >/etc/mailer.conf
fi
ok "pkgsrc's Postfix $(pf_conf -h mail_version) takes over from NetBSD's own"
echo "Its configuration is in $pf_dir; what was set in /etc/postfix is not carried over."

# main.cf as it was, before the changes below, as master.cf's is
cp -p $pf_dir/main.cf "$pf_dir/main.cf-save-$$"
# (a host with the web interface alone only sends its mail: Postfix listens
# on this host alone)
if has_part scan; then
pf_conf -e inet_interfaces=all
else
pf_conf -e inet_interfaces=loopback-only
fi
pf_conf -e "myhostname=$fqdn"
pf_conf -e "mydomain=$domain"
# (no maiad on a host that has the web interface alone: no content_filter)
if has_part scan; then
pf_conf -e "content_filter=maia:[127.0.0.1]:10024"
# messages of up to 25 MB, as maiad takes
pf_message_size pf_conf
else
pf_conf -X content_filter
fi
# the web interface's mail (PEAR Mail) may come without a Message-ID
pf_conf -e always_add_missing_headers=yes
[ -n "$relay" ] && pf_conf -e "relayhost=$relay"
if ! grep -q begin_maia_config $pf_dir/master.cf; then
  cp -p $pf_dir/master.cf "$pf_dir/master.cf-save-$$"
  cat >>$pf_dir/master.cf <<'MASTER'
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
# a master.cf may come with its smtpd on port 25 commented out
if ! grep -q '^smtp[[:space:]][[:space:]]*inet' $pf_dir/master.cf; then
  awk '!done && /^#smtp[ \t]+inet[ \t]/ { sub(/^#/, ""); done = 1 } { print }' \
    $pf_dir/master.cf >$pf_dir/master.cf.maia-new
  grep -q '^smtp[[:space:]][[:space:]]*inet' $pf_dir/master.cf.maia-new \
    || echo 'smtp      inet  n       -       n       -       -       smtpd' >>$pf_dir/master.cf.maia-new
  cat $pf_dir/master.cf.maia-new >$pf_dir/master.cf
  rm -f $pf_dir/master.cf.maia-new
  ok "Postfix's smtpd listens on port 25"
fi
/usr/pkg/bin/newaliases || warn "newaliases failed: $(pf_conf -h alias_database) may need a look"
# where filtered mail goes (DELIVERY in installer.tmpl): the domains Postfix
# takes mail for, and each one's transport, from Maia's maia_domains table,
# with this host's mail domain in it
if has_part scan && [ "$(delivery)" != none ]; then
  stage "Mail for $(mail_domain): Postfix takes it from Maia's database"
  { pf_maia_routing pf_conf $pf_dir \
      && maia_domain_route /var/lib/maia/scripts/maiadbtool.pl; } || needs_attention
fi
# mailboxes on this host (DELIVERY=local): the certificate, Postfix's
# delivery to ~/Maildir and its submission port, and Dovecot
if has_part scan && [ "$(delivery)" = local ]; then
  mailboxes_setup pf_conf $pf_dir/master.cf || needs_attention
fi
if has_part scan; then
# what Postfix will run with
cf=$(pf_conf -h content_filter)
if [ "$cf" = "maia:[127.0.0.1]:10024" ]; then
  ok "Postfix hands mail to maiad ($pf_dir/main.cf: content_filter = $cf)"
else
  fail "Postfix does not hand mail to maiad: content_filter is '$cf' in $pf_dir/main.cf"
  needs_attention
fi
fi
rc_conf postfix YES

# For a host with the web interface (has_part):
# The web interface, its packages and its web server
if has_part web; then
. ./netbsd/scripts/web-packages.sh
install_web_packages

stage "Setting up the web interface, /var/www/maia"
install -d -o root -g wheel -m 755 /var/www /var/www/maia
cp -R php/. /var/www/maia/
for t in /var/www/maia/themes/*; do
  [ -d "$t" ] && install -d -o "$(acct_or _maia www)" -g www -m 775 "$t/compiled"
done
# it holds the database password: root's, readable by www (PHP-FPM runs in
# that group)
install -o root -g www -m 640 config.php /var/www/maia/config.php
install -d -o www -g www -m 775 /var/www/cache
# Apache: mod_proxy and mod_proxy_fcgi, for PHP-FPM, and /maia/
httpd_conf=/usr/pkg/etc/httpd/httpd.conf
[ -f "$httpd_conf" ] || cp /usr/pkg/share/examples/httpd/httpd.conf "$httpd_conf"
install -o root -g wheel -m 644 netbsd/etc/httpd-maia.conf /usr/pkg/etc/httpd/maia.conf
sed -e 's|^#\(LoadModule proxy_module \)|\1|' -e 's|^#\(LoadModule proxy_fcgi_module \)|\1|' \
  "$httpd_conf" >"$httpd_conf.maia-new"
grep -q '^Include etc/httpd/maia.conf' "$httpd_conf.maia-new" \
  || printf '\n# Maia Mailguard (installers/netbsd.sh)\nInclude etc/httpd/maia.conf\n' >>"$httpd_conf.maia-new"
cat "$httpd_conf.maia-new" >"$httpd_conf"
rm -f "$httpd_conf.maia-new"
ok "Apache serves the web interface at /maia/, through PHP-FPM"
rc_script php_fpm83
rc_script apache
fi

stage "Starting the services"
if has_part scan; then
# start, or restart if it runs: pkgsrc's clamd script, told to restart a
# clamd that is not running, says so with a "kill" usage message
if /etc/rc.d/clamd status >/dev/null 2>&1; then
  /etc/rc.d/clamd restart
else
  /etc/rc.d/clamd start
fi || warn "clamd did not start: it needs ClamAV's signatures (freshclam)"
if /etc/rc.d/freshclamd status >/dev/null 2>&1; then
  /etc/rc.d/freshclamd restart
else
  /etc/rc.d/freshclamd start
fi
/etc/rc.d/maiad restart || fail "maiad did not start: /var/log/maia/maiad.log may say why"
fi
# (restarted only if it runs already: a restart would first stop it, and
# Postfix says "fatal: the Postfix mail system is not running")
if /usr/pkg/sbin/postfix status >/dev/null 2>&1; then
  /etc/rc.d/postfix restart
else
  /etc/rc.d/postfix start
fi || fail "Postfix did not start"
if has_part web; then
/etc/rc.d/php_fpm83 restart || fail "PHP-FPM did not start"
/etc/rc.d/apache restart || fail "Apache did not start: httpd -t checks its configuration"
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
echo "  su -m _maia -c /var/lib/maia/scripts/configtest.pl"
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
echo
echo "Postfix is pkgsrc's, in /usr/pkg/etc/postfix. root's PATH finds NetBSD's"
echo "own postconf, postqueue and postfix first, in /usr/sbin, which work on"
echo "/etc/postfix, not in use: run pkgsrc's by their path, such as"
echo "  /usr/pkg/sbin/postconf, /usr/pkg/sbin/postqueue -p, /usr/pkg/sbin/postfix reload"
echo "(docs/README-netbsd.txt)."

# last, so that it is not missed: the ports that have to be open
# (frontend/firewall.sh)
. ./frontend/firewall.sh
firewall_summary

# done: or, when something does not work, that is the last word, and the
# status is 1 (frontend/unfinished.sh)
install_ends
