#!/bin/sh
# get-info.sh: asks for the install's parameters and writes them to
# installer.tmpl, in the directory the installer runs in (the top of the
# source tree), as the other platforms' installers do:
#
#   HOST, FQDN, DOMAIN    this host's short and full names, the mail domain
#   DBSERVER, DBNAME      the database server and the database
#   DBUSER, MAIAPASS      the account Maia uses there, and its password
#   WEBSRV                the name the web interface is reached at
#   DB_INSTALL            (a line by itself) a database server is installed
#                         here, and the database created
#   DBTYPE                mysql (MariaDB or MySQL) or pgsql (PostgreSQL, on
#                         another server only)
#   DELIVERY              where filtered mail goes: local (to mailboxes on
#                         this host), server (on to another mail server,
#                         NEXTHOP), or none (Postfix's routing is left as it
#                         is)
#   NEXTHOP               that mail server: a name or address, with :PORT
#                         when not 25
#   MAIL_SETUP            with DELIVERY=local, where this host has a mail
#                         setup of its own: keep (the default) or replace
#
# Unattended (MAIA_INSTALL_UNATTENDED=1), nothing is asked: installer.tmpl
# has to be there with them (docs/README-openbsd.txt).

. "$(dirname "$0")/installer-lib.sh"

if [ "$UNATTENDED" = "1" ]; then
  if [ ! -s installer.tmpl ]; then
    fail "MAIA_INSTALL_UNATTENDED=1 needs the parameters in installer.tmpl,"
    fail "in the directory the installer is run from; see docs/README-openbsd.txt"
    exit 1
  fi
  for param in HOST FQDN DOMAIN DBSERVER DBUSER DBNAME MAIAPASS WEBSRV; do
    if ! grep -q "^${param}=." installer.tmpl; then
      fail "installer.tmpl has no value for ${param}"
      exit 1
    fi
  done
  # DBTYPE, DBPORT, DB_LOAD_TABLES: values they can have (installer-lib.sh)
  tmpl_check || exit 1
  stage "Unattended install, with these parameters:"
  tmpl_show
  # IMPORT: what was exported on an earlier Maia's hosts (frontend/import.sh)
  . ./frontend/import.sh
  import_unattended || exit 1
  echo
  exit 0
fi

# The questions, for every platform the same: how this host begins, what runs
# on it, and what those parts need; a summary; and installer.tmpl, written
# once the summary is answered with yes (frontend/questions.sh)
sh ./frontend/questions.sh || exit 1
