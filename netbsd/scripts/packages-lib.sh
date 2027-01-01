# packages-lib.sh: pkgin_all, for the NetBSD package lists
# (scanner-packages.sh, web-packages.sh), read from the top of the source
# tree after installer-lib.sh. The packages are pkgsrc's binary packages,
# installed with pkgin; pkgsrc keeps its programs in /usr/pkg/bin and
# /usr/pkg/sbin, which go first in PATH.

PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH
export PATH

# netbsd_mirror: where pkgsrc's binary packages and the release's sets come
# from, cdn.NetBSD.org, or MAIA_NETBSD_MIRROR (another NetBSD mirror, such
# as https://ftp.NetBSD.org, laid out as it is): pkgin's repositories.conf
# then names it too
netbsd_mirror=${MAIA_NETBSD_MIRROR:-https://cdn.NetBSD.org}

# pkgin_ready: pkgin is here, with its list of packages up to date (once).
# A system without it gets it with pkg_add, from the binary packages built
# for this release; pkgin's own repositories.conf names them.
pkgin_updated=0
pkgin_ready() {
  if ! command -v pkgin >/dev/null 2>&1; then
    _release=$(uname -r | sed 's/_.*//')
    _repo="$netbsd_mirror/pub/pkgsrc/packages/NetBSD/$(uname -m)/$_release/All"
    stage "Installing pkgin, pkgsrc's binary package manager"
    PKG_PATH=$_repo pkg_add pkgin || { fail "pkgin could not be installed from $_repo"; return 1; }
  fi
  _rc=/usr/pkg/etc/pkgin/repositories.conf
  if [ -n "${MAIA_NETBSD_MIRROR:-}" ] && [ -f "$_rc" ] && grep -q -i 'cdn\.NetBSD\.org' "$_rc"; then
    sed "s#https*://cdn\.[Nn]et[Bb][Ss][Dd]\.org#$MAIA_NETBSD_MIRROR#" "$_rc" >"$_rc.maia-new" \
      && cat "$_rc.maia-new" >"$_rc"
    rm -f "$_rc.maia-new"
    ok "pkgin gets its packages from $MAIA_NETBSD_MIRROR"
  fi
  if [ "$pkgin_updated" = 0 ]; then
    pkgin -y update >/dev/null 2>&1 || warn "pkgin could not update its list of packages"
    pkgin_updated=1
  fi
  return 0
}

# pkgin_all NAME...: the packages installed, and each one checked
# afterwards, as pkgin may leave one out and still end without an error.
# The missing ones are named; status 1 if there are any.
pkgin_all() {
  pkgin_ready || return 1
  pkgin -y install "$@"
  _missing=
  for _p in "$@"; do
    # (as NAME-VERSION: a name with a "-" in it, 7-zip, is not taken for one)
    pkg_info -q -e "$_p-[0-9]*" >/dev/null 2>&1 || _missing="$_missing $_p"
  done
  if [ -n "$_missing" ]; then
    # once more, by themselves: then what pkg_add said about them
    # shellcheck disable=SC2086
    pkgin -y install $_missing
    _still=
    for _p in $_missing; do
      pkg_info -q -e "$_p-[0-9]*" >/dev/null 2>&1 || _still="$_still $_p"
    done
    if [ -n "$_still" ]; then
      warn "not installed:$_still; pkg_add said:"
      tail -n 15 /var/db/pkgin/pkg_install-err.log 2>/dev/null
      return 1
    fi
  fi
  return 0
}

# MariaDB comes in more than one release under the same package names,
# mariadb-client and mariadb-server (11.4 and 11.8 as this is written), and
# only one client can be installed. pkgsrc builds what uses MySQL against
# one of them (Postfix's MySQL tables, postfix-mysql, among it), while pkgin
# asked for mariadb-client by name installs the newest. So the client and
# the server came as the newest, and installing postfix-mysql then replaced
# the client with the release it was built for, under a server of another.
# The installer asks for that release from the start, for both.
#
# mariadb_line: the release ("11.4") that this NetBSD's packages are built
# against, worked out from what postfix-mysql needs. Empty when pkgin does
# not say.
mariadb_line() {
  pkgin_ready || return 1
  pkgin show-deps postfix-mysql 2>/dev/null \
    | sed -n 's/^[[:space:]]*mariadb-client[-<>=]*\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' | head -n 1
}
# mariadb_release NAME: the release of that package that is installed, or nothing
mariadb_release() {
  pkg_info -e "$1-[0-9]*" 2>/dev/null | head -n 1 | sed -n 's/^mariadb-[a-z]*-\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p'
}
# mariadb_datadir_is: the server's data folder, as its rc.d script has it
mariadb_datadir_is() { ( . /etc/rc.conf 2>/dev/null; echo "${mariadb_datadir:-/var/db/mariadb}" ); }
# mariadb_unmixed: a server of another release than the client, as installers
# before 1.0.6 left them, makes way for the client's, where it has no databases.
# It could not start then: what makes its first tables needs my_print_defaults,
# which pkgsrc has in 11.4's server package and in 11.8's client package, so
# beside 11.8's server and 11.4's client it is missing. A server with databases
# has its tables, and stays. Status 1, having said why, where it cannot go.
mariadb_unmixed() {
  _ms=$(mariadb_release mariadb-server)
  _mc=$(mariadb_release mariadb-client)
  if [ -z "$_ms" ] || [ -z "$_mc" ] || [ "$_ms" = "$_mc" ]; then return 0; fi
  _md=$(mariadb_datadir_is)
  # (each database is a folder there, the server's own "mysql" too)
  if [ -n "$(find "$_md/." -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1)" ]; then return 0; fi
  if ! pkgin avail 2>/dev/null | grep "^mariadb-server-$(echo "$_mc" | sed 's/\./\\./g')\.[0-9]" >/dev/null; then
    warn "MariaDB's server here is $_ms and its client $_mc: together they cannot make a new"
    warn "database, and pkgin has no server $_mc to put in its place"
    return 0
  fi
  echo "MariaDB's server here is $_ms and its client $_mc: together they cannot make a new"
  echo "database. This one has none yet, so the server $_mc takes its place."
  /etc/rc.d/mariadb onestop >/dev/null 2>&1
  # (what a start that failed left there: a server of another release would not
  # start on it)
  if [ -n "$(ls -A "$_md" 2>/dev/null)" ]; then
    _mo=$_md.maia-$(date +%Y%m%d-%H%M%S)
    mkdir -m 700 "$_mo" && find "$_md/." -mindepth 1 -maxdepth 1 -exec mv {} "$_mo/" \; \
      || { fail "what is in $_md could not be moved aside"; return 1; }
    ok "what a start that failed left in $_md is in $_mo now: it can be deleted"
  fi
  if ! _mo=$(pkg_delete mariadb-server 2>&1); then
    echo "$_mo"
    fail "the package mariadb-server could not be removed"
    return 1
  fi
}
# pkgin_mariadb NAME: mariadb-client or mariadb-server installed, of that
# release (its newest package); as pkgin picks it, where the release is not
# known or pkgin has no such package of it. One that is installed already
# stays, whatever its release, as a server's data does not go back to an
# earlier one; but for a server without databases (mariadb_unmixed).
pkgin_mariadb() {
  pkgin_ready || return 1
  if [ "$1" = mariadb-server ]; then mariadb_unmixed || return 1; fi
  if pkg_info -q -e "$1-[0-9]*" >/dev/null 2>&1; then
    ok "$(pkg_info -e "$1-[0-9]*" 2>/dev/null | head -n 1) is here already"
    return 0
  fi
  # (beside a client or a server that is here, its release; else the one
  # the packages are built for)
  _line=$(pkg_info -e 'mariadb-client-[0-9]*' 2>/dev/null | head -n 1)
  [ -n "$_line" ] || _line=$(pkg_info -e 'mariadb-server-[0-9]*' 2>/dev/null | head -n 1)
  _line=$(echo "$_line" | sed -n 's/^mariadb-[a-z]*-\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')
  [ -n "$_line" ] || _line=$(mariadb_line)
  _full=
  if [ -n "$_line" ]; then
    _full=$(pkgin avail 2>/dev/null | awk '{ print $1 }' \
      | grep "^$1-$(echo "$_line" | sed 's/\./\\./g')\.[0-9]" | tail -n 1)
  fi
  if [ -z "$_full" ]; then
    pkgin_all "$1"
    return
  fi
  ok "MariaDB $_line, the release this NetBSD's packages are built for or the one here: $_full"
  pkgin -y install "$_full"
  if ! pkg_info -q -e "$_full" >/dev/null 2>&1; then
    warn "not installed: $_full; pkg_add said:"
    tail -n 15 /var/db/pkgin/pkg_install-err.log 2>/dev/null
    return 1
  fi
  return 0
}
