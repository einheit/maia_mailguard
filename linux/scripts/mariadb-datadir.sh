#!/bin/sh
#
# mariadb-datadir.sh: the data folder of the MariaDB (or MySQL) server here,
# as the server itself says it: its option files' datadir, or else the one it
# was built with. That is /var/lib/mysql on most systems. Ubuntu 26.04's is
# /var/lib/mariadb, but for a host upgraded from 24.04, whose package writes an
# option file that keeps /var/lib/mysql.
#
#   mariadb-datadir.sh [--default] [SERVER]
#
#   --default   the one it was built with, whatever its option files say
#   SERVER      the server's program, where it is not in PATH
#
# Where no server can say it, the folder that is there, or /var/lib/mysql.

default=0
if [ "${1:-}" = --default ]; then default=1; shift; fi
server=${1:-}
if [ -z "$server" ]; then
    PATH=$PATH:/usr/sbin:/usr/libexec
    server=$(command -v mariadbd 2>/dev/null) || server=$(command -v mysqld 2>/dev/null) || server=
fi

# says [OPTION]: its datadir, with this option first
says() {
    [ -n "$server" ] || return 0
    "$server" ${1:-} --verbose --help 2>/dev/null </dev/null | awk '$1 == "datadir" { d = $2 } END { print d }'
}

dir=
[ "$default" = 1 ] || dir=$(says)
# (option files that it cannot read stop it)
[ -n "$dir" ] || dir=$(says --no-defaults)
case "$dir" in
/*) ;;
*)
    dir=/var/lib/mysql
    [ -d "$dir" ] || [ ! -d /var/lib/mariadb ] || dir=/var/lib/mariadb
    ;;
esac
echo "${dir%/}"
