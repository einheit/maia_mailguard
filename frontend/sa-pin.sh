# frontend/sa-pin.sh: what files/spamassassin.pin says, for the installers'
# questions (frontend/questions.sh) and for what builds and installs Maia's
# patched SpamAssassin (frontend/sa-source.sh). Read from the top of the
# source tree.
#
# Maia Mailguard installs one release of SpamAssassin on every system, the
# one the pin names, from Apache's own download and with the fixes of
# SpamAssassin's own that the release does not have yet, in place of the
# system's package. The systems' packages have it late, or never, and none
# has the fixes.

. ./frontend/sa-system.sh

# (MAIA_SPAMASSASSIN_PIN: another pin, in the same form, for a site that
# moves to a release ahead of this source tree, and for the tests)
sa_pin_file=${MAIA_SPAMASSASSIN_PIN:-./files/spamassassin.pin}

# sa_pin NAME: the value of NAME in the pin; nothing when it has none
sa_pin() {
  sed -n "s/^$1=//p" "$sa_pin_file" 2>/dev/null | head -n 1
}

# What the installer, the upgrade and --rescue call it, so that no one takes
# it for the release as Apache has it, which the system's package can be too:
#   sa_full            4.0.3-maia20261227: its version, as it gives it itself:
#                      the release's, and the tag of the pin's fixes
#   sa_patched         4.0.3-maia20261227, patched    (after "SpamAssassin")
#   sa_patched_fixes   4.0.3-maia20261227, patched (11 fixes)    (with "," as
#                      its argument, one after it, for the middle of a sentence)
#   sa_ours            Maia's patched SpamAssassin 4.0.3-maia20261227
#   sa_ours_here       the same of the one that is installed, by its record
#   sa_theirs VERSION  the system's unpatched VERSION, or package
# With a pin that adds no fixes: 4.0.3, Maia's SpamAssassin 4.0.3, and the
# system's VERSION.
sa_full() {
  _tag=
  [ -z "$(sa_pin PATCH)" ] || _tag=$(sa_pin PATCH_TAG)
  echo "$(sa_pin VERSION)${_tag:+-$_tag}"
}
sa_fixes() {
  _n=$(sa_pin PATCH_FIXES)
  if [ "$_n" = 1 ]; then echo "1 fix"; else echo "${_n:+$_n }fixes"; fi
}
sa_patched() {
  if [ -n "$(sa_pin PATCH)" ]; then echo "$(sa_full), patched"; else sa_pin VERSION; fi
}
sa_patched_fixes() {
  if [ -n "$(sa_pin PATCH)" ]; then echo "$(sa_full), patched ($(sa_fixes))${1:-}"; else sa_pin VERSION; fi
}
sa_ours() {
  if [ -n "$(sa_pin PATCH)" ]; then echo "Maia's patched SpamAssassin $(sa_full)"; else echo "Maia's SpamAssassin $(sa_pin VERSION)"; fi
}
sa_theirs() {
  if [ -z "$(sa_pin PATCH)" ] || sa_package_ahead "$1"; then echo "the system's ${1:-package}"; else echo "the system's unpatched ${1:-package}"; fi
}
sa_ours_here() {
  _v=$(sa_perl_version | cut -d ' ' -f 1)
  if grep -q '^PATCH=.' "$sa_marker" 2>/dev/null; then echo "Maia's patched SpamAssassin $_v"; else echo "Maia's SpamAssassin $_v"; fi
}

# sa_offer PACKAGE VERSION: what is offered, and why, for the question. PACKAGE
# begins the sentence about the system's package, whose VERSION it is (none
# where that is not known).
sa_offer() {
  printf '%s' "SpamAssassin does Maia's spam scoring."
  if [ -n "$(sa_pin PATCH)" ]; then
    [ -n "$2" ] && printf '%s' " $1 $2, without these fixes."
    printf '%s' " Maia's is $(sa_pin VERSION) patched with $(sa_fixes) SpamAssassin's developers have made since, not in any release yet."
    printf '%s' " They mend $(sa_pin PATCH_REASON)."
  else
    [ -n "$2" ] && printf '%s' " $1 $2."
    printf '%s' " Maia's is $(sa_pin VERSION), from Apache's own download, the same on every system."
  fi
  if [ -n "$2" ] && sa_older "$2" "$(sa_pin VERSION)"; then
    printf '%s' " And $(sa_pin VERSION) itself $(sa_pin REASON)."
  fi
  return 0
}
# sa_offer_ask: the question itself, without its answers
sa_offer_ask() {
  if [ -n "$(sa_pin PATCH)" ]; then echo "Install the patched SpamAssassin $(sa_full)?"; else echo "Install Maia's SpamAssassin $(sa_pin VERSION)?"; fi
}

# sa_source_offered: the installer installs the pinned release on this
# system: it has a package manager this knows, and the pin names a release
sa_source_offered() {
  [ -n "$sa_pm" ] && [ -n "$(sa_pin VERSION)" ]
}

# sa_package_ahead VERSION: the system's package, of that version, is newer
# than the pin's release (or is that release, where the pin adds no fixes to
# it): it is what is used then
sa_package_ahead() {
  [ -n "$1" ] || return 1
  _w=$(sa_pin VERSION)
  sa_older "$1" "$_w" && return 1
  [ -z "$(sa_pin PATCH)" ] || sa_older "$_w" "$1"
}

# sa_source_here: SpamAssassin on this host is a release the installer
# installed, in the package's place: its record says so, that is where Perl
# finds it, and it is not the package's (FreeBSD and OpenBSD have the
# package's in the same place)
sa_source_here() {
  [ -f "$sa_marker" ] || return 1
  _lib=$(sa_lib)
  [ -n "$_lib" ] || return 1
  case "$(sa_perl_version | cut -d ' ' -f 2)" in
  "$_lib"/*) ;;
  *) return 1 ;;
  esac
  case "$sa_pm" in
  pkg | pkg_add) if sa_package_installed; then return 1; fi ;;
  esac
  return 0
}

# sa_no_package: the lists of packages (linux/packages/, and the BSDs'
# scanner-packages.sh) leave the system's package of SpamAssassin out: a
# release is here in its place; or the upgrade (sa_do, in
# upgrade/maia-upgrade.sh) is about to put it in the place of the package
# that is here, or to install it again for a newer Perl; or that package is
# locked, and stays as it is (sa_lock_stays)
sa_no_package() {
  case "${sa_do:-}" in again | switch) return 0 ;; esac
  [ "${sa_lock_stays:-0}" = 1 ] || sa_source_here
}

# sa_source_behind: what the SpamAssassin that the installer installed here
# lacks of what the pin names:
#   release   it is an older release
#   fixes     it is that release, built without the pin's fixes, or with an
#             earlier set of them (its tag's date, or its record, say which)
#   tag       it has the fixes, and was built before its version said so
# Nothing where it is what the pin names, or newer.
sa_source_behind() {
  _h=$(sa_perl_version | cut -d ' ' -f 1)
  _w=$(sa_pin VERSION)
  if sa_older "${_h%%-*}" "$_w"; then echo release; return 0; fi
  _fix=$(sa_pin PATCH)
  _tag=$(sa_pin PATCH_TAG)
  [ "${_h%%-*}" = "$_w" ] && [ -n "$_fix" ] || return 0
  if [ "${_h#*-maia}" != "$_h" ]; then
    [ -n "$_tag" ] && [ "${_h#*-maia}" -lt "${_tag#maia}" ] 2>/dev/null && echo fixes
  elif [ "$(sed -n 's/^PATCH=//p' "$sa_marker" 2>/dev/null | head -n 1)" != "$_fix" ]; then
    echo fixes
  elif [ -n "$_tag" ]; then
    echo tag
  fi
  return 0
}
# sa_source_current: there is nothing of it to install
sa_source_current() {
  [ -z "$(sa_source_behind)" ]
}

# sa_older HAVE THAN: release HAVE is older than release THAN (also when
# HAVE is not known)
sa_older() {
  [ -n "$1" ] || return 0
  # (part by part, as numbers; sort -V is not everywhere: NetBSD has none)
  echo "$1 $2" | awk '{
    n = split($1, a, "."); m = split($2, b, ".")
    for (i = 1; i <= n || i <= m; i++) {
      if (a[i] + 0 < b[i] + 0) { older = 1; break }
      if (a[i] + 0 > b[i] + 0) break
    }
    exit !older
  }'
}
