# pkg-locks.sh: packages that are locked (pkg lock), for the FreeBSD
# installers, which read it once the install has been said yes to.
#
# pkg refuses a whole "pkg install" line when it names a package that is
# locked, or would have to change one that is: with one locked Perl module,
# none of the modules on that line would be installed. So "pkg install" here
# first asks pkg what it would do (pkg install -n), when anything is locked
# at all; what is locked and in the way is unlocked for that line, and
# locked again right after it, at the version it has then.
#
# With questions, the installer's summary says so (frontend/questions.sh).
# Unattended, that takes a line UPGRADE_UNLOCK in installer.tmpl, as it does
# for the upgrade; without it, pkg is left to refuse the line, which is said.
# Any other use of pkg goes to pkg as it is.
pkg() {
  if [ "${1:-}" != install ] || [ -z "$(pkg_locked)" ]; then
    command pkg "$@"
    return $?
  fi
  _pl_done=
  # (once more after the first: what was in the way can hide another)
  for _pl_n in 1 2 3; do
    _pl=$(pkg_in_the_way "$@")
    [ -n "$_pl" ] || break
    if [ "${UNATTENDED:-0}" = 1 ] && ! grep -q '^UPGRADE_UNLOCK$' installer.tmpl 2>/dev/null; then
      fail "locked (pkg lock), and pkg does not go on with it locked: $_pl"
      fail "A line UPGRADE_UNLOCK in installer.tmpl lets the installer unlock it for the"
      fail "install, and lock it again."
      break
    fi
    for _pl_p in $_pl; do
      if command pkg unlock -y "$_pl_p" >/dev/null 2>&1; then _pl_done="$_pl_done $_pl_p"; fi
    done
  done
  [ -z "$_pl_done" ] || ok "locked (pkg lock), and unlocked for this:$_pl_done"
  _pl_int=0
  trap '_pl_int=1' INT TERM
  command pkg "$@"
  _pl_st=$?
  _pl_back=
  for _pl_p in $_pl_done; do
    if command pkg info -e "$_pl_p" && command pkg lock -y "$_pl_p" >/dev/null 2>&1; then
      _pl_back="$_pl_back $_pl_p"
    else
      warn "$_pl_p was locked (pkg lock), and could not be locked again"
    fi
  done
  trap - INT TERM
  [ -z "$_pl_back" ] || ok "locked again:$_pl_back"
  if [ "$_pl_int" = 1 ]; then exit 130; fi
  return "$_pl_st"
}

# pkg_locked: the packages that are locked, one a line (nothing where pkg
# itself is not there yet)
pkg_locked() {
  command pkg -N >/dev/null 2>&1 || return 0
  command pkg query -a '%k %n' 2>/dev/null | sed -n 's/^1 //p'
}

# pkg_in_the_way install ARGUMENT...: those of them that this "pkg install"
# would refuse to go on for, on one line
pkg_in_the_way() {
  shift
  for _a in "$@"; do
    shift
    [ "$_a" = -y ] || set -- "$@" "$_a"
  done
  command pkg install -n "$@" 2>&1 </dev/null \
    | sed -n 's/^\(pkg: \)\{0,1\}\([^ ]*\) is locked and may not be modified.*/\2/p' \
    | sed 's/-[^-]*$//' | sort -u | tr '\n' ' ' | sed 's/ $//'
}
