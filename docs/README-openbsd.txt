Maia Mailguard on OpenBSD
=========================

How Maia is installed on OpenBSD, and what is particular to it.

  Releases     OpenBSD 7.9 and 8.0, the releases OpenBSD supports
  Installer    installers/openbsd.sh, which ./install runs
  Unattended   "Unattended install", below
  Upgrading    run ./install again: docs/upgrade.txt

  ./install

or, from the top of the source tree, as root:

  sh installers/openbsd.sh

The installer asks its questions, as menus when the dialog package is
installed, which it offers to install first (see installer-questions.txt). It
can put everything on one machine, or the mail server and scanner, or the web
interface, of a Maia Mailguard on several hosts. Everything on one machine is:
Postfix, ClamAV, SpamAssassin, maiad and Maia's scripts, the web interface
with OpenBSD's httpd and PHP 8.3, and, when asked to, MariaDB with Maia's
database.

What sets OpenBSD apart: the web server is OpenBSD's own httpd, not
Apache, and it and PHP run chrooted in /var/www; Postfix replaces
OpenBSD's own smtpd; and the accounts are named OpenBSD's way, _maia and
_clamav.


What goes where
---------------

Maia has the layout of its Linux installs, which suits OpenBSD: the
configuration in /etc, maiad in /usr/local/sbin, and its working folders
in the home of the account it runs as. maiad and the scripts are the
Linux copies, unchanged: OpenBSD's own Perl is /usr/bin/perl too.

  /etc/maia/maia.conf, maiad.conf   the configuration (root's, readable
                                    by _maia, mode 640: they hold the
                                    database password)
  /usr/local/sbin/maiad             maiad, root's (docs/maiad-install-path.txt)
  /var/lib/maia                     the _maia account's home:
    scripts/                        Maia's scripts (configtest.pl, ...)
    templates/                      the mail templates
    tmp/, db/                       maiad's working folders
    maiad                           a link to /usr/local/sbin/maiad
  /var/log/maia/maiad.log           maiad's log
  /var/run/maia                     its pid and lock files; the rc script
                                    makes the folder
  /etc/rc.d/maiad                   its rc script (rcctl start maiad)
  /var/www/maia                     the web interface, with config.php
                                    (root's, readable by www, mode 640)
  /var/db/spamassassin              SpamAssassin's rules, from sa-update
  /etc/mail/spamassassin            its configuration, with Maia's
                                    clamav.cf, sanesecurity.cf
                                    and kam_maia_scores.cf,
                                    and the settings that keep Bayes and
                                    TxRep in Maia's database
                                    (bayes-txrep-sql.txt)

What the web interface loads is inside the chroot: see "The web
interface".


Accounts
--------

  _maia     maiad and the scripts run as it; home /var/lib/maia, no login
            shell. Run a command as it with
            su -s /bin/sh _maia -c COMMAND
  _clamav   ClamAV's. maiad keeps this group too ($daemon_group in
            maiad.conf), to reach clamd's socket, and /var/lib/maia/tmp,
            where maiad unpacks mail, belongs to it (mode 2775) so that
            clamd can read it.
  www       httpd's and PHP-FPM's. The themes' compiled folders are
            _maia:www, 775.


Packages
--------

Everything is an OpenBSD package, installed with pkg_add, except:

- The PEAR modules the web interface loads, with Composer, from
  files/composer/composer.lock (files/composer/README.txt), in
  /var/www/maia-php/vendor (/maia-php/vendor in the chroot): Mail_mimeDecode
  (Maia's own copy, fixed for PHP 8), Pager, Net_Socket, Net_SMTP,
  Auth_SASL, Log, Net_POP3, Maia's own IMAP client in place of PEAR's
  Net_IMAP, and what these need. Composer and the modules come from
  github.com, and git is installed for it. Should that fail, they come from
  the copies shipped in files/pear instead (pear.php.net is only an archive
  now; files/pear/README.txt), with pear install --offline: Mail, Mail_Mime,
  Mail_mimeDecode, Pager, Net_Socket, Net_SMTP, Auth_SASL, Log, Net_POP3,
  Numbers_Roman, Numbers_Words and Math_BigInteger, and what these need,
  with Maia's copies of Mail_mimeDecode and of its IMAP client.
- Smarty 3.1.34 and HTML Purifier 4.18.0, from files/ in the source tree.

Not packaged for OpenBSD, and so not installed: arj and unarj, nomarch,
rar and unzoo. maiad unpacks those formats with what is there: arc, zoo,
and 7-Zip with its RAR support (7zip-rar on 8.0, p7zip-rar on 7.9).

pkg_add ends without an error when it can not find a package, so the
installer checks each one against the installed list afterwards and names
any that is missing.


The firewall
------------

The installer turns no firewall on and changes no rules, out of caution: a
mistake there can lock you out of the host. It ends with the ports that have
to be open, for you to open, and with the line for /etc/pf.conf where pf is on:

  25/tcp    mail from other mail servers
  80/tcp    the web interface
  443/tcp   the same with HTTPS
  587/tcp   mail that mail programs send        (with mailboxes here)
  465/tcp   the same, with TLS from the start   (with mailboxes here)
  143, 993, 110 and 995/tcp   IMAP and POP3     (with mailboxes here)

A firewall in front of the host (a router's, a cloud provider's security
group) has to let them in too.


SpamAssassin
------------

The installer installs a patched SpamAssassin: Apache's release, with fixes
that its developers have made since and that no release has yet, in place of
OpenBSD's package. An install with questions asks, with yes as the answer
offered, and an unattended one does so unless installer.tmpl has
SPAMASSASSIN=package. The system's updates do not cover it: newer ones come
with a newer Maia Mailguard. What that does and what it changes for the host
is in spamassassin-source.txt.


The services
------------

  maiad        rcctl check maiad
  postfix
  clamd
  freshclam    keeps ClamAV's signatures up to date
  httpd        the web interface
  php83_fpm    runs its PHP pages
  mysqld       MariaDB, when the database was installed here

They start at boot: rcctl enable has been run for each.

- Postfix 3.11 from packages, in its flavour with lookups in Maia's
  database (postfix--mysql%stable or postfix--pgsql%stable), takes over
  mail from OpenBSD's own smtpd, which is stopped and disabled:
  postfix-enable, from the package, points /etc/mailer.conf at it. Postfix
  hands mail to maiad on 127.0.0.1:10024 and takes it back on
  127.0.0.1:10025, as on the other platforms (the maia_config lines in
  /etc/postfix/master.cf).
- Where filtered mail goes: with the answer "s" to the installer's
  question (DELIVERY=server), on to another mail server, and Postfix
  takes the domains it receives mail for, and each one's transport, from
  Maia's database. Further domains are added in the web interface. See
  mail-routing.txt.
- With the answer "l" (DELIVERY=local), mail for the domain is delivered to
  mailboxes on this host: its system accounts, each one's mail in ~/Maildir.
  The installer installs Dovecot (dovecot) for IMAP and POP3, and sets up
  Postfix's ports 587 and 465 for mail programs, with a TLS certificate signed
  by itself in /etc/maia/tls, for you to replace with a real one. See
  mail-routing.txt.
- clamd listens on /var/db/clamav/clamd.sock, set in /etc/clamd.conf, in
  the _clamav group, mode 660 (LocalSocketGroup, LocalSocketMode). maiad
  is started as root and keeps only the groups maiad.conf's $daemon_group
  names, so that names _clamav as well as _maia: '_maia _clamav'. A socket
  in a group maiad does not keep is out of its reach, and every message is
  then scanned by the backup scanner, clamscan, which is much slower.
  clamd makes the socket as _clamav, so it can not give it to the _maia
  group. An install from before 1.0.6, or from 1.0.6's first installer,
  has maiad keep _maia alone, and the latter asks clamd for the _maia
  group; the upgrade says so, and gives the commands that set both right.
  clamd is given five minutes to start (rcctl set clamd timeout 300), as
  it takes a while to load its signatures.
- SpamAssassin is Maia's patched one (above); sa-update keeps its rules in
  /var/db/spamassassin, and the installer loads them into Maia's database
  with load-sa-rules.pl. maiad runs SpamAssassin itself: spamd is not
  used.
- MariaDB, with DB_INSTALL: the server package, initialised with
  mariadb-install-db, the database with utf8mb4, and its account for
  localhost and for any host.
- Message size: Postfix takes messages of up to 25 MB (message_size_limit
  in /etc/postfix/main.cf, where main.cf sets none of its own), as maiad
  does (maia_config.size_limit, on the web interface's System
  Configuration page; oversize_policy says what becomes of larger ones).
  maiad keeps a quarantined message whole, in one row, and takes none
  larger than the database server's max_allowed_packet, less 1024 bytes.
  MariaDB installed here has it at 64 MB, in a block of its own at the end
  of /etc/my.cnf (MariaDB's own default is 16 MB). A database server
  elsewhere needs max_allowed_packet = 64M, under [mysqld]; configtest.pl
  says when it is below maiad's limit. While maiad scans a large message,
  its process takes many times the message's size in memory: some 225 MB
  for 16 MB.


The web interface
-----------------

It has HTTPS, at https://HOST/maia/, with the certificate for mail, signed by
itself until you put a real one in its place, and http beside it: https.txt.

OpenBSD's httpd serves it at http://HOST/maia/, and PHP 8.3's php-fpm
(php83_fpm) runs its pages; both run chrooted in /var/www. On a host
without /etc/httpd.conf the installer writes one (openbsd/etc/httpd.conf);
on a host that has one, it says to add that file's two /maia/ locations to
its server.

Inside the chroot PHP sees only /var/www, so what the pages load while
they run is copied in there:

  /var/www/maia-php/vendor     the PEAR modules, installed with Composer
                               (/maia-php/vendor in the chroot;
                               composer.lock beside it)
  /var/www/usr/local/share/pear  PEAR's folder: a copy of
                               /usr/local/share/pear, where pear installs
                               the PEAR modules when Composer could not,
                               at the same path inside the chroot
  /var/www/maia-php/Smarty     Smarty 3
  /var/www/var/htmlpurifier    HTML Purifier
  /var/www/cache               HTML Purifier's cache
  /var/www/etc/hosts           for PHP's mail to localhost

/var/www/maia/.user.ini puts /usr/local/share/pear and /maia-php on the
pages' include path, for Maia's pages alone. After pear upgrade, copy
/usr/local/share/pear to /var/www/usr/local/share/pear again.

config.php reaches a database on this host at 127.0.0.1, over TCP, as
MariaDB's socket is outside the chroot. For the same reason its paths are
the chroot's: $purifier_cache is /cache, which is /var/www/cache.

The PHP extensions it uses (gd, mysqli, pdo_mysql, pdo_pgsql, pgsql,
mcrypt) are turned on by links in /etc/php-8.3 to their .ini files in
/etc/php-8.3.sample. PHP's command line is php-8.3, and it is not
chrooted: for it, HTML Purifier has a link at /var/htmlpurifier too.


Unattended install
------------------

With MAIA_INSTALL_UNATTENDED=1 in the environment the installer asks
nothing, and takes the parameters from installer.tmpl, in the directory
it is run from (the top of the source tree). It is the file it writes
itself after asking its questions:

  HOST=mx
  FQDN=mx.example.com
  DOMAIN=example.com
  DBSERVER=localhost
  DBUSER=maia
  DBNAME=maia
  MAIAPASS=the-database-password
  WEBSRV=mx.example.com
  DB_INSTALL
  DELIVERY=server
  NEXTHOP=mail.example.com

  HOST      the short host name
  FQDN      the fully qualified host name
  DOMAIN    the mail domain
  DBSERVER  the database server; localhost with DB_INSTALL
  DBUSER    the database account Maia uses
  DBNAME    the database
  MAIAPASS  that account's password: any characters but spaces, written as
            they are, with no quotes around them
  WEBSRV    the name the web interface is reached at

DB_INSTALL, a line by itself, installs MariaDB here and creates the
database. Leave it out when the database is on another server.
PARTS, which the installer's questions write, names the parts on this
host: PARTS=mx scan installs the mail server and its scanner without the
web interface, PARTS=web the web interface alone, and cron with either
adds the maintenance jobs, which one host only runs (see
installer-questions.txt). It can be left out, for a host with all three,
which gets the maintenance jobs too when it has DB_INSTALL.
ROOTPASS, if MariaDB's root account has a password, gives it.

DELIVERY says where filtered mail goes: local, to mailboxes on this host,
its system accounts, with Dovecot for IMAP and POP3 and Postfix's port
587 and 465; server, on to another mail server that has the mailboxes, NEXTHOP
(its name or address, with :PORT when it is not 25); or none, Postfix's
routing left as it is, for you to set (also when the line is left out).
With DELIVERY=local or server, Postfix reads the domains it takes mail
for, and where each one's mail goes, from Maia's database, and the
installer adds DOMAIN there with its transport: local:, or NEXTHOP.
Further domains are added in the web interface. With DELIVERY=local,
TLS_CERT and TLS_KEY can name a certificate and its key that are there
already; without them the installer makes one signed by itself, in
/etc/maia/tls, for you to replace with a real one. Where this host has a
mail setup of its own (its own dovecot.conf, TLS certificate, delivery or
submission service), MAIL_SETUP=keep, the default, leaves it as it is, and
MAIL_SETUP=replace moves it aside for Maia's. See mail-routing.txt.

For a database on another server, DBTYPE is mysql for MariaDB or MySQL
(also when the line is left out) or pgsql for PostgreSQL, and DBPORT the
server's port when it is not the type's own (3306, 5432). DB_INSTALL
installs MariaDB only: a PostgreSQL database is always on another server.

A mail server on OpenBSD needs MariaDB or MySQL, until OpenBSD has a newer
Postfix package. The one up to postfix-3.11.8v0 crashes when it logs in to a
PostgreSQL server with a password, as it does for each message, to look up
the domains that Maia filters: it has OpenSSL built in, while PostgreSQL's
library uses LibreSSL. Its maintainer has mended that in the port (December
2026): postfix-3.11.8p0 and newer ones work with PostgreSQL. "pkg_info -Q
postfix" lists the packages there are for this release.

The installer looks for itself, and says before it installs anything when
there is none that works. ./install --check says when Postfix cannot look
the domains up. The scanner and the web interface work with PostgreSQL all
the same.

Without DB_INSTALL, the installer checks, once Perl's database drivers are
installed, that the details reach the database on the other server, before
it installs the configuration. When they do not, it says why (nothing
answers there, the host name is unknown, the password is refused, no such
database), and asks for the details again; unattended, it stops, unless
installer.tmpl has a line DB_LATER, for a database that is set up after
the install (configtest.pl checks it then).

Once the details reach it, the installer checks that the database has
Maia's tables. When it has none of them, it loads them
(files/maia-mysql-linux.sql or files/maia-pgsql.sql) when installer.tmpl
has a line DB_LOAD_TABLES=yes, which the installer's questions write for
a new Maia Mailguard on a database server there is already. Without that
line it asks whether to load them, and stops if the answer is no;
unattended, it stops. A database with some of
Maia's tables but not all of them stops the install: nothing is loaded
over them. When the install stops there, nothing has been changed in the
database.

  MAIA_INSTALL_UNATTENDED=1 sh installers/openbsd.sh </dev/null

A step that needs attention stops the install, where it would wait for Enter
otherwise. Run again, it starts the one that did not finish again (see "An
install that did not finish" in upgrade.txt). At its end it looks over what it
installed (./install --check, check.txt), and its exit status is 1 when
something does not work.


Afterwards
----------

configtest.pl checks what maiad and the scripts need:

  su -s /bin/sh _maia -c /var/lib/maia/scripts/configtest.pl

and admin/configtest.php what the web interface needs:

  https://HOST/maia/admin/configtest.php

Then set up the web interface at https://HOST/maia/internal-init.php, and
register its first administrator at
https://HOST/maia/login.php?super=register.

Cron jobs keep the quarantine, the rules and the statistics up to date, and
send users the digest of their quarantine. They run on one host only. On the
host that has the maintenance jobs (the one with everything, or the one the
installer's questions were told runs them), the installer sets them up: Maia's
scripts in the crontab of the _maia account (crontab -u _maia -l), between two
marker lines, and in root's sa-update, each night, which restarts maiad when
it fetched new rules. The weekly reminder mail is there too, commented out. A
crontab that runs Maia's scripts already is left as it is. On any other host
it sets up sa-update alone, where that host scans. To move the jobs to another
host later, run ./install --cron there, and take them out of the first one's
crontab. docs/cronjob.txt has the jobs, and what each does.
