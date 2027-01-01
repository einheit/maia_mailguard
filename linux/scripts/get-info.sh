#!/usr/bin/env bash 

# the messages and their colours, and the unattended mode
. "$(dirname "$0")/installer-lib.sh"

# Unattended install: with MAIA_INSTALL_UNATTENDED=1 nothing is asked, and
# the parameters are taken from an installer.tmpl that is already there
# (see docs/linux-unattended-install.txt).
if [ "$UNATTENDED" = "1" ]; then
  if [ ! -s installer.tmpl ]; then
    fail "MAIA_INSTALL_UNATTENDED=1 needs the parameters in installer.tmpl,"
    fail "in the directory the installer is run from; see"
    fail "docs/linux-unattended-install.txt"
    exit 1
  fi
  for param in HOST FQDN DOMAIN DBSERVER DBUSER DBNAME MAIAPASS WEBSRV
  do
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
