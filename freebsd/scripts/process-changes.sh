#!/bin/sh
# process-changes.sh: writes maia.conf, maiad.conf and config.php in the
# directory the installer runs in, from freebsd/cfg_template and the parameters in
# installer.tmpl. The installer puts them in place afterwards.
#
# The values go through the environment to perl, so that a password with
# "#", "/", "@", "$" or "&" in it is written as it is; one with "'" or "\"
# gets the "\" before each that Perl's and PHP's strings want. A database
# other than MySQL on 3306 gets its own connection lines (db_dsn_set,
# installer-lib.sh).

. "$(dirname "$0")/installer-lib.sh"

# DBTYPE, DBPORT, DB_LOAD_TABLES: values they can have
tmpl_check || exit 1

MAIA_HOST=$(tmpl HOST)
MAIA_DOMAIN=$(tmpl DOMAIN)
MAIA_DBHOST=$(tmpl DBSERVER)
MAIA_DBUSER=$(tmpl DBUSER)
MAIA_DBNAME=$(tmpl DBNAME)
MAIA_PASSWORD=$(tmpl MAIAPASS)
MAIA_WEBSRV=$(tmpl WEBSRV)
export MAIA_HOST MAIA_DOMAIN MAIA_DBHOST MAIA_DBUSER MAIA_DBNAME MAIA_PASSWORD MAIA_WEBSRV

for f in maia.conf maiad.conf config.php; do
  rm -f "$f"
  if ! MAIA_FILE=$f perl -p -e '
        BEGIN { s/([\\\x27])/\\$1/g for @ENV{qw(MAIA_DBUSER MAIA_DBNAME MAIA_PASSWORD)} }
        s/__HOST__/$ENV{MAIA_HOST}/g;
        s/__DOMAIN__/$ENV{MAIA_DOMAIN}/g;
        s/__DBHOST__/$ENV{MAIA_DBHOST}/g;
        s/__DBUSER__/$ENV{MAIA_DBUSER}/g;
        s/__DBNAME__/$ENV{MAIA_DBNAME}/g;
        s/__PASSWORD__/$ENV{MAIA_PASSWORD}/g;
        s{_OS_PURIFIER_CACHE_DIR_}{/var/www/cache}g;
        s{http://example\.com/}{http://$ENV{MAIA_WEBSRV}/maia/}g if $ENV{MAIA_FILE} eq "maia.conf";
      ' "freebsd/cfg_template/$f.tmpl" >"$f"; then
    fail "could not write $f"
    exit 1
  fi
  chmod 600 "$f"
done
db_dsn_set maia.conf maiad.conf config.php || { fail "could not write the database connection"; exit 1; }
# mailboxes on this host (DELIVERY=local): the web interface's logins are
# theirs, checked by Dovecot over IMAP
if [ "$(delivery)" = local ]; then
  for f in config.php maia.conf; do
    maia_auth_imap "$f" || { fail "could not set the web interface's logins to IMAP in $f"; exit 1; }
  done
fi
# an earlier Maia's settings, for a host that takes it over (IMPORT)
. ./frontend/import.sh
import_confs || exit 1
ok "maia.conf, maiad.conf and config.php are written"
