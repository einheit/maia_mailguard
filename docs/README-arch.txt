Maia Mailguard on Arch Linux
============================

How Maia is installed on Arch Linux, and what is particular to it.

  Release      Arch is a rolling release: the installer is for Arch as it
               is on the day
  Installer    installers/arch.sh, which ./install runs
  Unattended   docs/linux-unattended-install.txt
  Upgrading    run ./install again: docs/upgrade.txt

  ./install

or, from the top of the source tree, as root:

  bash installers/arch.sh

The installer puts everything on one machine: Postfix, ClamAV,
SpamAssassin, maiad and Maia's scripts, the web interface with Apache and
PHP-FPM, and, when asked to, MariaDB with Maia's database.

It starts with a full system upgrade (pacman -Syu): Arch does not support
installing packages on a system that is partly out of date. Expect
everything installed to be upgraded, and restart afterwards if the kernel
was.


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
  /etc/systemd/system/maiad.service
                                    maiad's systemd unit
  /var/run/maia, /var/lock/maia     maiad's pid and lock files; the unit
                                    makes both folders at each start
  /usr/local/bin/check-maia-ports.sh  lists what listens on the mail,
                                    maiad, clamd and database ports
  /var/www/html/maia                the web interface, with config.php
  /srv/http/maia                    a link to it, in Apache's document
                                    root
  /var/www/cache                    HTML Purifier's cache
  /var/htmlpurifier                 HTML Purifier (a link to
                                    /var/htmlpurifier-4.18.0)
  /usr/share/php/Smarty             Smarty 3
  /usr/share/maia/vendor            the PEAR modules, installed with
                                    Composer (composer.lock beside it)
  /usr/lib/php/pear                 PEAR's folder
  /etc/mail/spamassassin            SpamAssassin's configuration, with
                                    Maia's clamav.cf, sanesecurity.cf
                                    and kam_maia_scores.cf,
                                    and the settings that keep Bayes and
                                    TxRep in Maia's database
                                    (bayes-txrep-sql.txt)

The web interface is in /var/www/html/maia, as on the other Linux
systems, and not in /srv/http, Arch's own place for web pages: the link
makes Apache find it.

maia.conf, maiad.conf and config.php hold the database password, so they
are root's, mode 640, and no other account can read them but the group
that needs them: maia for maia.conf and maiad.conf, and http, which
PHP-FPM runs as, for config.php. An upgrade sets them so on a host
installed earlier (docs/upgrade.txt).


Accounts
--------

  maia     maiad and the scripts run as it; home /var/lib/maia. Run a
           command as it with su -s /bin/sh maia -c COMMAND
  clamav   ClamAV's. /var/lib/maia/tmp, where maiad unpacks mail, belongs
           to the clamav group (mode 2775) so that clamd can read it.
  http     Apache's, and PHP-FPM's. The themes' compiled folders and the
           cache folder are http:http, 775.


Packages
--------

Most of it comes from Arch's repositories with pacman. Nothing is taken
from the AUR. The rest:

- From CPAN, with cpanm: LWP, forks, IP::Country::Fast, Net::LDAP::LDIF,
  Crypt::Blowfish, Crypt::CBC, Razor2::Client::Agent and Encode::Detect.
  base-devel, make and gcc are installed for building them.
- Mail::DMARC 1.20260306, for SpamAssassin's DMARC checks: from CPAN too, as
  only the AUR has a package of it, with the modules it needs from Arch's
  repositories where they have them.
- PEAR itself, which is not in Arch's repositories: its installer, from
  files/php-pear-arch.tar.gz in the source tree, puts it in
  /usr/lib/php/pear.
- The PEAR modules the web interface loads, with Composer, from
  files/composer/composer.lock (files/composer/README.txt), in
  /usr/share/maia/vendor: Mail_mimeDecode (Maia's own copy, fixed for PHP
  8), Pager, Net_Socket, Net_SMTP, Auth_SASL, Log, Net_POP3, Maia's own IMAP
  client in place of PEAR's Net_IMAP, and what these need. Composer and the
  modules come from github.com, and git is installed for it. Should that
  fail, they come from the copies shipped in files/pear instead
  (pear.php.net is only an archive now; files/pear/README.txt), with pear
  install --offline: Mail_mimeDecode, Pager, Net_Socket, Net_SMTP,
  Auth_SASL, Log and Net_POP3, and what these need, with Maia's copies of
  Mail_mimeDecode and of its IMAP client.
- Smarty 3, which is only in the AUR: Smarty 3.1.34 from files/ goes in
  /usr/share/php/Smarty, and the installer sets $smarty_path in config.php
  to it (linux/scripts/arch-fix-smarty-path.sh takes the comment off
  config.php's own line for it).
- HTML Purifier 4.18.0, from files/.
- mcrypt: the libmcrypt package, and PHP's mcrypt extension built from
  PECL (pecl install mcrypt). The web interface needs it only to show mail
  that maiad stored encrypted. When pacman brings a new PHP version (8.5
  after 8.4, say), build it again with pecl install mcrypt: until then PHP
  warns that it can not load mcrypt.so.

Arch keeps the programs of its Perl packages (sa-update, sa-learn, cpanm)
in /usr/bin/vendor_perl and /usr/bin/site_perl, which only a login shell
has in its PATH. In a cron job or a script, name them in full or set PATH.
The installer writes where sa-learn is into maia.conf's $sa_learn, which
maiadbtool.pl --expire-bayes uses; configtest.pl checks that it is there.
A host installed before that has /usr/bin/sa-learn there, which does not
exist: set it to where sa-learn is ("command -v sa-learn" in a login
shell says).

The programs maiad unpacks mail with: arj, unarj, cabextract, lzop, pax,
rpmextract, unrar and 7-Zip (7zip), which unpacks LHA archives too.
configtest.pl lists the unpackers it does not find; maiad does without
them.

The installer needs en_US.UTF-8, which the glibc-locales package has, with
every other language. /etc/locale.gen is left as it is.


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
Arch's package. An install with questions asks, with yes as the answer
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
  httpd              the web interface
  php-fpm            runs its PHP pages
  mariadb            when the database was installed here

All are enabled at boot. The spamassassin service (spamd), where the
package is kept, is stopped and disabled: maiad runs SpamAssassin itself.

- Postfix hands mail to maiad on 127.0.0.1:10024 and takes it back on
  127.0.0.1:10025: content_filter in /etc/postfix/main.cf, and the lines
  between begin_maia_config and end_maia_config in /etc/postfix/master.cf.
  The installer keeps main.cf and master.cf as they were beside them, as
  main.cf-save-<number> and master.cf-save-<number>. Arch's package does
  not build the aliases database, without which Postfix refuses every
  local recipient: the installer runs newaliases.
- Where filtered mail goes: with the answer "s" to the installer's
  question (DELIVERY=server), on to another mail server, and Postfix
  takes the domains it receives mail for, and each one's transport, from
  Maia's database, through postfix-mysql or postfix-pgsql. Further
  domains are added in the web interface. See mail-routing.txt.
- With the answer "l" (DELIVERY=local), mail for the domain is delivered
  to mailboxes on this host: its system accounts, each one's mail in
  ~/Maildir. The installer installs Dovecot (dovecot) for IMAP and POP3,
  and sets up Postfix's ports 587 and 465 for mail programs, with a TLS certificate
  signed by itself in /etc/maia/tls, for you to replace with a real one.
  See mail-routing.txt.
- clamd: Arch's /etc/clamav/clamd.conf sets no socket. The installer adds
  one, /run/clamav/clamd.ctl, for the clamav group, which maiad.conf
  names.
- SpamAssassin finds no spam without its rules. The installer runs
  sa-update for them; keep running it from cron (docs/cronjob.txt).
- MariaDB, when installed here: the mariadb package (not mariadb-lts,
  whose libraries conflict with what Perl's database drivers need),
  initialised with mariadb-install-db. That makes anonymous accounts,
  which MariaDB would prefer to Maia's own for a connection from
  localhost: the installer drops them. Then the database maia, utf8mb4,
  and the account maia, with the tables from files/maia-mysql-linux.sql.
- Message size: Postfix takes messages of up to 25 MB (message_size_limit
  in /etc/postfix/main.cf, where main.cf sets none of its own), as maiad
  does (maia_config.size_limit, on the web interface's System
  Configuration page; oversize_policy says what becomes of larger ones).
  maiad keeps a quarantined message whole, in one row, and takes none
  larger than the database server's max_allowed_packet, less 1024 bytes.
  MariaDB installed here has it at 64 MB, in /etc/my.cnf.d/maia.cnf
  (MariaDB's own default is 16 MB). A database server elsewhere needs
  max_allowed_packet = 64M, under [mysqld]; configtest.pl says when it is
  below maiad's limit. While maiad scans a large message, its process
  takes many times the message's size in memory: some 225 MB for 16 MB.


The web interface
-----------------

It has HTTPS, at https://HOST/maia/, with the certificate for mail, signed by
itself until you put a real one in its place, and http beside it: https.txt.

Apache serves it at http://HOST/maia/, and PHP-FPM runs its pages, through
its socket, /run/php-fpm/php-fpm.sock. The installer leaves Arch's
httpd.conf and php.ini as they are, and adds two files of its own:

  /etc/httpd/conf/conf.d/php.conf   .php pages go to PHP-FPM; mod_proxy and
                                    mod_proxy_fcgi loaded, unless httpd.conf
                                    loads them; index.php the index page of
                                    /srv/http/maia (files/php.conf-fpm)
  /etc/php/conf.d/maia.ini          the extensions the web interface uses
                                    (bcmath, gd, gettext, iconv, ldap,
                                    mysqli, pdo_mysql, pdo_pgsql, pgsql and
                                    mcrypt, those that are there and not
                                    loaded already), short_open_tag on, and
                                    PEAR's folder on the include path

Arch's httpd.conf reads conf/conf.d/*.conf; the installer adds that line
at its end if it is missing. A host installed earlier has those changes
made in httpd.conf and php.ini themselves, by patches; the upgrade does
not move them. After a pacman upgrade, look there for httpd.conf.pacnew
and php.ini.pacnew, and merge what changed.

The installer does not load SpamAssassin's rules into Maia's database
itself: its cron job runs load-sa-rules.pl each night (docs/cronjob.txt).
Run it once by hand, as the maia account, to have them there at once.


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
Arch has no cron by default: the installer installs cronie and enables it.
