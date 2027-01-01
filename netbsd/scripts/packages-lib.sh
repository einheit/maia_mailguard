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
# pkgin_mariadb NAME: mariadb-client or mariadb-server installed, of that
# release (its newest package); as pkgin picks it, where the release is not
# known or pkgin has no such package of it. One that is installed already
# stays, whatever its release: a server's data does not go back to an
# earlier one.
pkgin_mariadb() {
  pkgin_ready || return 1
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
