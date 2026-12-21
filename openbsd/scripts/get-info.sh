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
  grep -v '^MAIAPASS=' installer.tmpl
  echo "MAIAPASS=(not shown)"
  echo
  exit 0
fi

# answer DEFAULT: the line typed, or DEFAULT for an empty one
answer() {
  read -r _a || _a=
  [ -n "$_a" ] || _a=$1
  echo "$_a"
}

stage "A few questions first"

echo "Is the database server to be installed on this machine? Say no when"
echo "Maia's database is on another server already."
ask "Install a database server here? (y/N)"
localdb=$(answer n)
dbtype=mysql
case "$localdb" in
[yY]*) localdb=1; dbserver=localhost ;;
*)
  localdb=0
  ask "The database server's address or name:"
  dbserver=$(answer "")
  [ -n "$dbserver" ] || { fail "no database server given"; exit 1; }
  echo "Is that a MariaDB or MySQL server, or a PostgreSQL server?"
  ask "m for MariaDB or MySQL, p for PostgreSQL (M/p):"
  case "$(answer m)" in
  [pP]*) dbtype=pgsql ;;
  esac
  ;;
esac

ask "The database's name (Enter for maia):"
dbname=$(answer maia)
ask "The database account Maia uses (Enter for maia):"
dbuser=$(answer maia)

# the password, not shown as it is typed, and asked twice
while :; do
  stty -echo
  ask "That account's password:"
  read -r pass1 || pass1=
  echo
  ask "The password again:"
  read -r pass2 || pass2=
  echo
  stty echo
  if [ -z "$pass1" ]; then
    warn "the password can not be empty"
  elif [ "$pass1" != "$pass2" ]; then
    warn "the two passwords differ"
  else
    break
  fi
done

# OpenBSD keeps the host's full name (hostname(1) prints it); its first
# part is the short name, and the rest the domain
fqdn=$(hostname)
shost=$(hostname -s)
domain=${fqdn#"$shost".}
[ "$domain" != "$fqdn" ] || domain=

echo
echo "This host is $fqdn."
ask "The mail domain (Enter for ${domain:-none}):"
domain=$(answer "$domain")
[ -n "$domain" ] || { fail "no mail domain given"; exit 1; }

# where filtered mail goes (DELIVERY): no default, one has to be picked
echo
echo "Where does mail for $domain go once it is filtered?"
echo "  l  to mailboxes on this host: its system accounts, which mail programs"
echo "     read with IMAP or POP3 (Dovecot), and send through port 587"
echo "  s  on to another mail server, which has the mailboxes"
echo "  n  nowhere that the installer sets: Postfix's routing is left as it is"
delivery=
while [ -z "$delivery" ]; do
  ask "l, s or n:"
  case "$(answer "")" in
  [lL]*) delivery=local ;;
  [sS]*) delivery=server ;;
  [nN]*) delivery=none ;;
  *) echo "type l, s or n" ;;
  esac
  # mailboxes here, with the database elsewhere: the transport, local:, is
  # kept in the database, for every Maia host that uses it
  if [ "$delivery" = local ] && [ "$localdb" = 0 ]; then
    warn "Maia's database is on another server, and the domain's transport, local:,"
    warn "is kept there: every Maia host that uses this database delivers"
    warn "$domain to mailboxes of its own."
    ask "Mailboxes on this host all the same? (y/N)"
    case "$(answer n)" in
    [yY]*) ;;
    *) delivery= ;;
    esac
  fi
done
# mailboxes here: a mail setup this host has of its own is kept, unless
# asked otherwise (MAIL_SETUP; mail_setup_question, installer-lib.sh)
mail_setup=
[ "$delivery" = local ] && mail_setup_question
nexthop=
while [ "$delivery" = server ] && [ -z "$nexthop" ]; do
  ask "That mail server's name or address (with :PORT when not 25):"
  nexthop=$(answer "")
done

{
  echo "HOST=$shost"
  echo "FQDN=$fqdn"
  echo "DOMAIN=$domain"
  echo "DBSERVER=$dbserver"
  echo "DBUSER=$dbuser"
  echo "DBNAME=$dbname"
  echo "MAIAPASS=$pass1"
  echo "WEBSRV=$fqdn"
  echo "DBTYPE=$dbtype"
  [ "$localdb" = 1 ] && echo "DB_INSTALL"
  echo "DELIVERY=$delivery"
  [ -n "$nexthop" ] && echo "NEXTHOP=$nexthop"
  [ -n "$mail_setup" ] && echo "MAIL_SETUP=$mail_setup"
} >installer.tmpl
chmod 600 installer.tmpl

stage "The install's parameters"
grep -v '^MAIAPASS=' installer.tmpl
echo "MAIAPASS=(not shown)"
echo
echo "They are in installer.tmpl. To change one, edit that file in another"
echo "terminal before going on."
exit 0
