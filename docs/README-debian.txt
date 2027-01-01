Maia Mailguard on Debian
========================

How Maia is installed on Debian, and what is particular to it. Ubuntu has
its own notes, docs/README-ubuntu.txt.

  Releases     Debian 12 and 13. Debian 11's long-term support ended in
               August 2026, and its mirrors no longer serve all of its
               packages: there and on an earlier Debian, ./install says that
               it is too old, and stops. To bring a Maia Mailguard on such a
               host up to date, upgrade Debian first, and then run ./install.
  Installers   installers/debian-12.sh, debian-13.sh. ./install runs the one
               for the release.
  Unattended   docs/linux-unattended-install.txt
  Upgrading    run ./install again: docs/upgrade.txt

  ./install

or, from the top of the source tree, as root:

  bash installers/debian-13.sh

The installer puts everything on one machine: Postfix, ClamAV,
SpamAssassin, maiad and Maia's scripts, the web interface with Apache, and,
when asked to, MariaDB with Maia's database.


What goes where
---------------

  /etc/maia/maia.conf               the scripts' configuration
  /etc/maia/maiad.conf              maiad's configuration
  /usr/local/sbin/maiad             maiad, root's (docs/maiad-install-path.txt)
  /var/lib/maia                     the maia account's home:
    scripts/                        Maia's scripts (configtest.pl, ...)
    templates/                      the mail templates
    tmp/, db/                       maiad's working folders
    maiad                           a link to /usr/local/sbin/maiad
  /var/log/maia/maiad.log           maiad's log
  /etc/systemd/system/maiad.service maiad's systemd unit
  /var/run/maia, /var/lock/maia     maiad's pid and lock files; the unit
                                    makes both folders at each start
  /usr/local/bin/check-maia-ports.sh  lists what listens on the mail,
                                    maiad, clamd and database ports
  /var/www/html/maia                the web interface, with config.php
  /var/www/cache                    HTML Purifier's cache
  /var/htmlpurifier                 HTML Purifier (a link to
                                    /var/htmlpurifier-4.18.0)
  /usr/share/maia/vendor            the PEAR modules, installed with
                                    Composer (composer.lock beside it)
  /usr/share/php                    PEAR's folder, and Smarty: a link
                                    Smarty to the smarty3 package's folder
  /etc/mail/spamassassin            SpamAssassin's configuration (Debian's
                                    link to /etc/spamassassin), with Maia's
                                    clamav.cf, sanesecurity.cf
                                    and kam_maia_scores.cf,
                                    and the settings that keep Bayes and
                                    TxRep in Maia's database
                                    (bayes-txrep-sql.txt)

maia.conf, maiad.conf and config.php hold the database password, so they
are root's, mode 640, and no other account can read them but the group
that needs them: maia for maia.conf and maiad.conf, and www-data, the web
server's account, for config.php. An upgrade sets them so on a host
installed earlier (docs/upgrade.txt).


Accounts
--------

  maia       maiad and the scripts run as it; home /var/lib/maia. Run a
             command as it with su -s /bin/sh maia -c COMMAND
  clamav     ClamAV's. /var/lib/maia/tmp, where maiad unpacks mail,
             belongs to the clamav group (mode 2775) so that clamd can
             read it.
  www-data   Apache's. The themes' compiled folders are maia:www-data, the
             cache folder www-data:maia, both 775.


Packages
--------

Everything comes from Debian's own packages with apt, except:

- From CPAN, with cpanm (in /usr/local/share/perl): Digest::SHA1,
  IP::Country::Fast, LWP, Net::LDAP::LDIF, Crypt::Blowfish, and on Debian 13
  Crypt::CBC. make, gcc and patch are installed for building them.
- The PEAR modules the web interface loads, with Composer, from
  files/composer/composer.lock (files/composer/README.txt), in
  /usr/share/maia/vendor: Mail_mimeDecode (Maia's own copy, fixed for PHP
  8), Pager, Net_Socket, Net_SMTP, Auth_SASL, Log, Net_POP3, Maia's own IMAP
  client in place of PEAR's Net_IMAP, and what these need. Composer and the
  modules come from github.com, and git is installed for it. Should that
  fail, they come from the copies shipped in files/pear instead
  (pear.php.net is only an archive now; files/pear/README.txt), with pear
  install --offline: Mail_mimeDecode, Pager, Net_Socket, Net_SMTP,
  Auth_SASL, Log, Net_POP3, Numbers_Roman, Numbers_Words, and what these
  need, with Maia's copies of Mail_mimeDecode and of its IMAP client.
- HTML Purifier 4.18.0, from files/ in the source tree.

On Debian 13, the installer added a third-party repository until December
2026, packages.sury.org (/etc/apt/sources.list.d/php.list), for PHP's mcrypt.
Debian 13 has that itself, and the installer adds it no longer: "apt upgrade"
took PHP's packages from it, and with them a newer PHP than Debian's. On a
host that still has it, ./install --check says so, unless PHP comes from it
already. To take it away:

   rm /etc/apt/sources.list.d/php.list
   apt-get update

mcrypt, which the web interface needs only to show mail that maiad stored
encrypted, is the php-mcrypt package on Debian 12, and php8.4-mcrypt on
Debian 13.

The installer removes Exim (apt-get remove --purge exim4 and its
packages), as Postfix takes its place. It adds en_US.UTF-8 to
/etc/locale.gen where the host does not have it, and runs locale-gen; the
languages that the host has stay.


The firewall
------------

The installer turns no firewall on, out of caution: a mistake there can lock
you out of the host. It ends with the ports that have to be open, for you to
open, with ufw's commands where that is installed. (Where firewalld runs, the
installer opens them in it.)

  25/tcp    mail from other mail servers
  80/tcp    the web interface
  443/tcp   the same with HTTPS
  587/tcp   mail that mail programs send        (with mailboxes here)
  465/tcp   the same, with TLS from the start   (with mailboxes here)
  143, 993, 110 and 995/tcp   IMAP and POP3     (with mailboxes here)

A firewall in front of the host (a router's, a cloud provider's security
group) has to let them in too. ./install --check looks at the rules of ufw
and firewalld, later on (check.txt).


SpamAssassin
------------

The installer installs a patched SpamAssassin: Apache's release, with fixes
that its developers have made since and that no release has yet, in place of
Debian's package. An install with questions asks, with yes as the answer
offered, and an unattended one does so unless installer.tmpl has
SPAMASSASSIN=package. The system's updates do not cover it: newer ones come
with a newer Maia Mailguard. What that does and what it changes for the host
is in spamassassin-source.txt.


The services
------------

  maiad              systemctl status maiad
  postfix
  clamav-daemon      clamd
  clamav-freshclam   keeps ClamAV's signatures up to date
  apache2            the web interface (PHP runs inside it, mod_php)
  mariadb            when the database was installed here

All are enabled at boot. spamd is stopped and disabled: maiad runs
SpamAssassin itself.

- Postfix hands mail to maiad on 127.0.0.1:10024 and takes it back on
  127.0.0.1:10025: content_filter in /etc/postfix/main.cf, and the lines
  between begin_maia_config and end_maia_config in /etc/postfix/master.cf.
  The installer keeps main.cf and master.cf as they were beside them, as
  main.cf-save-<number> and master.cf-save-<number>.
- Where filtered mail goes: with the answer "s" to the installer's
  question (DELIVERY=server), on to another mail server, and Postfix
  takes the domains it receives mail for, and each one's transport, from
  Maia's database, through postfix-mysql or postfix-pgsql. Further
  domains are added in the web interface. See mail-routing.txt.
- With the answer "l" (DELIVERY=local), mail for the domain is delivered
  to mailboxes on this host: its system accounts, each one's mail in
  ~/Maildir. The installer installs Dovecot (dovecot-imapd and
  dovecot-pop3d) for IMAP and POP3, and sets up Postfix's ports 587 and 465 for
  mail programs, with a TLS certificate signed by itself in /etc/maia/tls,
  for you to replace with a real one. See mail-routing.txt.
- clamd listens on /run/clamav/clamd.ctl, Debian's own setting, which
  maiad.conf names.
- AppArmor confines clamd on Debian. Its profile lets it read amavisd-new's
  folders but not Maia's, so the installer adds two lines for
  /var/lib/maia/tmp to /etc/apparmor.d/local/usr.sbin.clamd. If you move
  maiad's tmp folder, change them too, or clamd can not read the mail
  maiad asks it to scan.
- MariaDB, when installed here: the database maia, utf8mb4, and the
  account maia, with the tables from files/maia-mysql-linux.sql. On a host
  with MySQL's or Percona's server, which apt-get would remove to install
  MariaDB's, the installer stops before it changes anything; --rescue can
  replace it, with its line for the database server ticked ("Rescue mode"
  in docs/upgrade.txt).
- Message size: Postfix takes messages of up to 25 MB (message_size_limit
  in /etc/postfix/main.cf, where main.cf sets none of its own), as maiad
  does (maia_config.size_limit, on the web interface's System
  Configuration page; oversize_policy says what becomes of larger ones).
  maiad keeps a quarantined message whole, in one row, and takes none
  larger than the database server's max_allowed_packet, less 1024 bytes.
  MariaDB installed here has it at 64 MB, in
  /etc/mysql/mariadb.conf.d/90-maia.cnf (MariaDB's own default is 16 MB).
  A database server elsewhere needs max_allowed_packet = 64M, under
  [mysqld]; configtest.pl says when it is below maiad's limit. While maiad
  scans a large message, its process takes many times the message's size
  in memory: some 225 MB for 16 MB.


The web interface
-----------------

It has HTTPS, at https://HOST/maia/, with the certificate for mail, signed by
itself until you put a real one in its place, and http beside it: https.txt.

Apache serves it from /var/www/html/maia, inside its default site, at
http://HOST/maia/. PHP is the release's own (libapache2-mod-php), with
php-mysql, php-pgsql, php-mbstring, php-bcmath, php-gd, php-xml and
php-pear.

The installer does not load SpamAssassin's rules into Maia's database
itself: its cron job runs load-sa-rules.pl each night (docs/cronjob.txt).
Run it once by hand, as the maia account, to have them there at once.


A host with the web interface alone
-----------------------------------

The installer's questions offer the web interface alone, and the mail
server and scanner alone, for a Maia Mailguard on several hosts: see
installer-questions.txt. (Before 1.0.6, installers/debian-13-web-only.sh
installed the web interface alone, on Debian 13 only.)

A web-only host installed earlier has the full installer's Postfix
settings: content_filter hands mail to maiad on 127.0.0.1:10024, where
nothing listens, so the host's own mail waits in the queue (the web
interface's own mail is not held up). An upgrade points this out at its
end, and changes nothing. To take the filter out:

  postconf -X content_filter
  postfix reload


Afterwards
----------

configtest.pl checks what maiad and the scripts need:

  su -s /bin/sh maia -c /var/lib/maia/scripts/configtest.pl

and admin/configtest.php what the web interface needs:

  https://HOST/maia/admin/configtest.php

Then set up the web interface at https://HOST/maia/internal-init.php, and
register its first administrator at
https://HOST/maia/login.php?super=register.

Cron jobs keep the quarantine, the rules and the statistics up to date,
and send users the digest of their quarantine. They run on one host only.
On the host that has the maintenance jobs (the one with everything, or
the one the installer's questions were told runs them), the installer
sets them up: Maia's scripts in the crontab of the maia account
(crontab -u maia -l), between two marker lines, and in root's sa-update,
each night, which restarts maiad when it fetched new rules. The weekly
reminder mail is there too, commented out. A crontab that runs Maia's
scripts already is left as it is. On any other host it sets up sa-update alone, where that host scans. To
move the jobs to another host later, run ./install --cron
there, and take them out of the first one's crontab. docs/cronjob.txt has the jobs, and what
each does.
Where the system has no cron (a container image), the installer installs
it, and sets it to run.
