Maia Mailguard is a sophisticated system designed not only to deliver and route your e-mail, but to scan it for viruses and filter out unwanted UBE (Unsolicited Bulk E-mail), coloquially known as "spam". 

Maia Mailguard allows you to control the way the mail server processes your mail. A per-user web portal allows review of cached messages, and setting of protection levels, whitelisting and other parameters.

That said, users are not required to use the web interface, and many choose not to, as all messages can be confirmed or reported in daily message digest emails (which are also optional BTW).

Maia Mailguard 1.0.6a has been confirmed working on the following platforms:

* Alma Linux 9,10 ([notes](docs/README-rhel-family.txt))
* Arch 2025.12.01 ([notes](docs/README-arch.txt))
* Centos 10 ([notes](docs/README-rhel-family.txt))
* Debian 12,13 ([notes](docs/README-debian.txt))
* Fedora 44,45 ([notes](docs/README-fedora.txt))
* FreeBSD 14 and 15 ([notes](docs/README-freebsd.txt))
* OpenBSD 7.9 and 8.0 ([notes](docs/README-openbsd.txt))
* NetBSD 10 and 11 ([notes](docs/README-netbsd.txt))
* RHEL 9,10 ([notes](docs/README-rhel-family.txt))
* Rocky Linux 9,10 ([notes](docs/README-rhel-family.txt))
* Ubuntu 24.04,26.04 ([notes](docs/README-ubuntu.txt))

Each platform's notes say where Maia's files go on that system, which accounts and services it uses, how the web interface is served, and what is particular to it.

To install Maia as superuser:
 
 $ git clone https://github.com/einheit/maia_mailguard.git

 $ cd maia_mailguard

 $ ./install

 ...and answer its questions. ./install finds the installer for your system in installers/ and runs it; what it shows is kept in install.log too. ./install -n only says which installer that is, and ./install --help lists its options.

The installer asks first, and installs nothing until its summary is answered with yes: whether this is a new Maia Mailguard or one more host for one that works already, what runs on this host, and what those parts need. On a host that has Maia Mailguard already, it shows what it found and asks whether to upgrade it, check it, use rescue mode, or leave. The questions come as menus where the system has whiptail, bsddialog or dialog (on NetBSD, the Perl module Curses::UI); where it has none, the installer offers to install one, or goes on as plain text (see [docs/installer-questions.txt](docs/installer-questions.txt)).

The installer can install a MariaDB server on the same host, or use a MariaDB, MySQL or PostgreSQL database on another server. With a database on another server, it checks that it can reach the database, and offers to load Maia's tables into it when it has none.

It asks where mail goes once it is filtered: to mailboxes on the same host, on to another mail server, which has the mailboxes, or wherever Postfix's own settings send it. With mailboxes on the same host, Maia's host is the whole mail server: the host's system accounts are the mailboxes, Dovecot serves them over IMAP and POP3, mail programs send through Postfix's ports 587 and 465, and the web interface, which has HTTPS ([docs/https.txt](docs/https.txt)), takes the same logins. For mailboxes here or on another mail server, Postfix takes the domains it receives mail for, and each one's transport, from Maia's database, so that further domains are added in the web interface, with nothing to change in Postfix (see [docs/mail-routing.txt](docs/mail-routing.txt)).

To upgrade a host that has Maia 1.05 or later already, Maia 1.0.4 from the FreeBSD package, or a Linux install from before 1.05, run ./install from the newer source tree in the same way: its installer finds the install and upgrades it, keeping configuration files and the templates and themes changed on the host. See docs/upgrade.txt. To move to a new host instead, name the old ones, whatever system they have, to ./install --import on the new one, as in ./install --import you@web1 you@mx1: over ssh, it brings in their settings and their database, and changes nothing on them (see [docs/import.txt](docs/import.txt)). ./install --check looks over an install at any time, and says what is wrong and what helps, changing nothing (see [docs/check.txt](docs/check.txt)). For a host that is past upgrading, ./install --rescue is rescue mode: it shows a list to tick of what to move aside (Maia's folders, Postfix, Dovecot, ClamAV, SpamAssassin, the cron jobs, optionally the web server), installs their packages again as they come, and then installs as on a new host. Maia's database is kept for it, unless it is ticked to be wiped (see "Rescue mode" in docs/upgrade.txt).

![maia login page](https://github.com/einheit/maia-screenshots/blob/master/maia_105_login.png "maia login page")

![maia welcome page](https://github.com/einheit/maia-screenshots/blob/master/maia_105_welcome.png "maia welcome page")

![maia help page](https://github.com/einheit/maia-screenshots/blob/master/maia_105_help.png "maia help page")

![maia stats page](https://github.com/einheit/maia-screenshots/blob/master/maia_105_stats.png "maia stats page")

![maia wblist page](https://github.com/einheit/maia-screenshots/blob/master/maia_105_wblist.png "maia wblist page")

![maia settings page](https://github.com/einheit/maia-screenshots/blob/master/maia_105_settings.png "maia settings page")

![maia languages page](https://github.com/einheit/maia-screenshots/blob/master/maia_105_languages.png "maia languages page")

---

Maia is flexible and scalable. It can be deployed in a number of configurations - everything in a single container, VM or physical machine, or dividing it up into MTAs, maiad/spamassasin servers, clamav servers, database servers, and web servers.

-- 

The README from the original technion fork is below:

The original license has been replaced with a GPL license with the blessing of the project's original creator. See license.txt for further information.

This fork brings the project in line with current deployments and technology, such as newer versions of PHP.

Some features are known to be untested and probably broken, such as authentication mechanisms other than "internal".

There are some new requirements on PHP modules, these are easiest identified by running the standard configtest.php.

I would greatly appreciate an updated installation guide for this fork, if anyone wanted to contribute.

# maia_mailguard
