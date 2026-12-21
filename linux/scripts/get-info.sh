#!/usr/bin/env bash 

# the messages and their colours, and the unattended mode
. "$(dirname "$0")/installer-lib.sh"

mydbpass=""
localdb=0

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
  grep -v '^MAIAPASS=' installer.tmpl
  echo "MAIAPASS=(not shown)"
  echo
  exit 0
fi

# find out whether to install local db server
stage "A few questions first"
echo "Are we installing a db server on this machine?"
echo "if there is already a maia database server, the answer is no"
ask "install a local maia db server? (y/N)"
read junk

[ "${junk}X" == "X" ] && junk="n"
if [ $junk == 'y' ] || [ $junk == 'Y' ]; then
  localdb=1
  dbserver=localhost
fi

dbtype=mysql
if [ $localdb -eq 0 ]; then
  ask "Enter the IP or resolvable name of the maia DB server:"
  read dbserver
  echo
  echo "Is that a MariaDB or MySQL server, or a PostgreSQL server?"
  ask "m for MariaDB or MySQL, p for PostgreSQL (M/p):"
  read junk
  case "$junk" in
  [pP]*) dbtype=pgsql ;;
  esac
fi

echo
ask "Enter the maia database name (default: maia):"
read dbname
[ "${dbname}X" == "X" ] && dbname="maia"
    
echo
ask "Enter the maia db username (default: maia):"
read dbuser
[ "${dbuser}X" == "X" ] && dbuser="maia"
  
# get the maia password
echo
stty -echo
ask "Enter the maia db password:"
read mydbpass
stty echo
echo

#
# get short hostname, domain name, the mail domain and where its mail goes
#

shost=`hostname -s`
fqdn=`hostname -f`
domain=`echo $fqdn | sed s/${shost}\.//g`
  
echo "The mail domain: the domain this server takes mail for (user@$domain)."
ask "mail domain (Enter for $domain):"
read maildomain
[ -n "$maildomain" ] || maildomain=$domain
echo

# where filtered mail goes (DELIVERY): no default, one has to be picked
echo "Where does mail for $maildomain go once it is filtered?"
echo "  l  to mailboxes on this host: its system accounts, which mail programs"
echo "     read with IMAP or POP3 (Dovecot), and send through port 587"
echo "  s  on to another mail server, which has the mailboxes"
echo "  n  nowhere that the installer sets: Postfix's routing is left as it is"
delivery=
while [ -z "$delivery" ]; do
  ask "l, s or n:"
  read junk
  case "$junk" in
  [lL]*) delivery=local ;;
  [sS]*) delivery=server ;;
  [nN]*) delivery=none ;;
  *) echo "type l, s or n" ;;
  esac
  # mailboxes here, with the database elsewhere: the transport, local:, is
  # kept in the database, for every Maia host that uses it
  if [ "$delivery" = local ] && [ $localdb -eq 0 ]; then
    warn "Maia's database is on another server, and the domain's transport, local:,"
    warn "is kept there: every Maia host that uses this database delivers"
    warn "$maildomain to mailboxes of its own."
    ask "Mailboxes on this host all the same? (y/N)"
    read junk
    case "$junk" in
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
if [ "$delivery" = server ]; then
  while [ -z "$nexthop" ]; do
    ask "that mail server's name or address (with :PORT when not 25):"
    read nexthop
  done
fi
echo

#
# review settings - 
#

stage "Current settings"

echo "the short hostname is $shost"
echo
echo "the fully qualified hostname is $fqdn"
echo
echo "the domain seems to be $domain"
echo
if [ "$dbtype" = pgsql ]; then
  echo "database type: PostgreSQL"
else
  echo "database type: MariaDB or MySQL"
fi
echo
echo "database user: $dbuser"
echo
echo "database name: $dbname"
echo
echo "password for maia db: $mydbpass"
echo

echo "mail domain: $maildomain"
echo
case "$delivery" in
local) echo "filtered mail goes: to mailboxes on this host" ;;
server) echo "filtered mail goes on to: $nexthop" ;;
*) echo "filtered mail goes: where Postfix's own settings send it" ;;
esac
case "$mail_setup" in
keep) echo "this host's own mail setup: kept as it is" ;;
replace) echo "this host's own mail setup: moved aside, for Maia's" ;;
esac

echo

#
# final confirmation -
#

echo "HOST=$shost" > installer.tmpl
echo "FQDN=$fqdn" >> installer.tmpl
echo "DOMAIN=$domain" >> installer.tmpl
echo "DBSERVER=$dbserver" >> installer.tmpl
echo "DBUSER=$dbuser" >> installer.tmpl
echo "DBNAME=$dbname" >> installer.tmpl
echo "MAIAPASS=$mydbpass" >> installer.tmpl
echo "WEBSRV=$fqdn" >> installer.tmpl
echo "DBTYPE=$dbtype" >> installer.tmpl
echo "MAILDOMAIN=$maildomain" >> installer.tmpl
echo "DELIVERY=$delivery" >> installer.tmpl
[ -n "$nexthop" ] && echo "NEXTHOP=$nexthop" >> installer.tmpl
[ -n "$mail_setup" ] && echo "MAIL_SETUP=$mail_setup" >> installer.tmpl

[ $localdb == 1 ] && echo "DB_INSTALL" >> installer.tmpl

stage "Installation parameters"
cat installer.tmpl
echo 
echo "Verify the parameters above are correct"
echo
echo "If there are any incorrect parameters, open another terminal,"
echo "edit installer.tmpl and hit enter to continue"
echo
ask "Continue?"
read junk
echo

# installer.tmpl as it may have been edited
tmpl_check || exit 1

