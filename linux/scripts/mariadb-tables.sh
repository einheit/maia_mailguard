#!/bin/sh
#
# mariadb-tables.sh DATADIR [ACCOUNT]: makes the MariaDB server's first tables
# in DATADIR, an empty folder of its account's (mysql), which rescue mode makes
# in the old one's place. Says what mariadb-install-db said, and has its status.
#
# It is run as that account, not as root with --user: on Ubuntu 26.04 AppArmor
# confines the server, and takes from root what lets it into a folder that is
# the account's alone, and what lets it become the account. With setpriv, not
# su: the account is an expired one there, which su refuses.

dir=$1
account=${2:-mysql}

# (through a pipe: AppArmor would close the server's way to a log file of root's)
said=$(cd / && setpriv --reuid="$account" --regid="$(id -gn "$account")" --init-groups \
    mariadb-install-db --force --datadir="$dir" --auth-root-socket-user="$account" --skip-test-db 2>&1 </dev/null)
status=$?
[ -z "$said" ] || printf '%s\n' "$said"
exit "$status"
