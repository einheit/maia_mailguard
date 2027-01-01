#!/bin/sh
# sa-package-back.sh: the system's package of SpamAssassin again, in place
# of the release that Maia Mailguard's installer put there (sa-source.sh,
# docs/spamassassin-source.txt), on every system.
#
#   sh sa-package-back.sh [FOLDER]
#
# Run as root. It needs nothing else of Maia's source tree but
# sa-system.sh, beside it: an upgrade that puts a release in the package's
# place leaves a copy of both in its backup folder, and rollback.sh there
# runs this one. FOLDER is where it keeps the settings files it takes away;
# /var/backups/maia-spamassassin-DATE without one.
#
# In this order:
# 1. The release's files are copied to a folder aside, and removed: those
#    on the list its install left. Perl looks where they are first, so the
#    package cannot work beside them.
# 2. The settings files that came with the release and that the package
#    does not have (v403.pre and the like, which load plugins an earlier
#    SpamAssassin lacks) move to FOLDER. Every other settings file stays as
#    it is.
# 3. The package is installed, and what was removed with it. If that fails,
#    the release's files are put back, and the host is as it was.
# 4. maia.conf's $sa_learn and a nightly sa-update in root's crontab name
#    the package's programs again.
#
# The version is the one the system has now, which can be newer than the
# one that was removed. The packages it needs stay marked as installed by
# hand. maiad has to be restarted afterwards: it has the release's code
# loaded (rollback.sh stops it first, and starts it at its end).

here=$(dirname "$0")
if [ ! -f "$here/sa-system.sh" ]; then
  echo "error: sa-system.sh is not beside this script, in $here" >&2
  exit 1
fi
. "$here/sa-system.sh"

ok() { echo "ok: $*"; }
warn() { echo "warning: $*"; }
fail() { echo "error: $*" >&2; }
recorded() { sed -n "s/^$1=//p" "$sa_marker" 2>/dev/null | head -n 1; }

# (Arch's and NetBSD's folders of programs are not in every PATH)
PATH=$PATH:$sa_pkg_bin:/usr/pkg/sbin
export PATH

[ "$(id -u)" = 0 ] || { fail "run this as root"; exit 1; }
if [ ! -f "$sa_marker" ]; then
  ok "SpamAssassin here is not a release that Maia's installer put there (no $sa_marker): nothing to do"
  exit 0
fi
[ -n "$sa_pm" ] || { fail "there is no package manager here that this knows, to install the package with"; exit 1; }
version=$(recorded VERSION)
packages=$(recorded PACKAGES)
packages=${packages:-$sa_name}
spamd=$(recorded SPAMD)
locked=$(recorded LOCKED)
# (a package that something installed beside the release, since)
beside=0
sa_package_installed && beside=1
conf=$(sa_confdir)
rules=$(sa_rules_dir "${version:-0}")
case "$sa_pm" in
pkg | pkg_add)
  # (the package's files are in the same places: with it installed since,
  # they are the package's now)
  if sa_package_installed; then
    rm -f "$sa_marker" "$sa_list"
    ok "SpamAssassin is the system's package here already, $(sa_package_version): the release's record is removed"
    exit 0
  fi
  ;;
esac

work=$(mktemp -d /var/tmp/maia-spamassassin.XXXXXX) || exit 1
trap 'rm -rf "${work:?}"' EXIT
trap 'exit 1' INT TERM HUP

sa_release_files >"$work/files"
if [ ! -s "$work/files" ]; then
  fail "the list of the files SpamAssassin $version installed ($sa_list) is not there, or none of them is: left as it is"
  exit 1
fi
[ -d "$rules" ] && find "$rules" -type f >>"$work/files"
for f in "$sa_marker" "$sa_list"; do
  if [ -f "$f" ]; then echo "$f" >>"$work/files"; fi
done
if ! sa_files_copy "$work/files" "" "$work/aside" 2>"$work/copy.log"; then
  fail "SpamAssassin $version could not be kept aside: left as it is"
  sed 's/^/  | /' "$work/copy.log" | head -n 5
  exit 1
fi

# settings_aside: the vNNN.pre files that are not the package's, to $keep.
# (dpkg knows them of a package removed too; the others once it is installed)
keep=${1:-/var/backups/maia-spamassassin-$(date +%Y%m%d-%H%M%S)}
settings_aside() {
  sa_package_conf | grep '\.pre$' >"$work/package.pre"
  [ -s "$work/package.pre" ] || return 0
  for f in "$conf"/v[0-9]*.pre; do
    [ -f "$f" ] || continue
    # (the folder may have a second name: Debian's /etc/mail/spamassassin)
    grep -q "/$(basename "$f")\$" "$work/package.pre" && continue
    mkdir -p "$keep" && mv "$f" "$keep/" && echo "$f" >>"$work/moved"
  done
}

: >"$work/moved"
[ "$sa_pm" = apt ] && settings_aside
sa_files_remove "$work/files"

echo "Installing the system's package of SpamAssassin ($packages) ..."
# shellcheck disable=SC2086
sa_packages_in $packages >"$work/install.log" 2>&1 </dev/null
has=$(sa_perl_version)
if [ -z "$has" ] || ! sa_package_installed || [ ! -x "$sa_pkg_bin/sa-update" ]; then
  fail "the system's package of SpamAssassin could not be installed:"
  tail -n 15 "$work/install.log" | sed 's/^/  | /'
  # (nothing of a package that is half there may stay beside the release)
  # shellcheck disable=SC2086
  [ "$beside" = 1 ] || sa_packages_out $packages >/dev/null 2>&1 </dev/null
  sa_files_copy "$work/files" "$work/aside" ""
  while read -r f; do mv "$keep/${f##*/}" "$f"; done <"$work/moved"
  rmdir "$keep" 2>/dev/null
  fail "Maia's SpamAssassin $version is back in place: this host is as it was"
  exit 1
fi
settings_aside
ok "SpamAssassin is the system's package again, ${has%% *}; Maia's $version is removed"
[ -s "$work/moved" ] && echo "  settings files that came with $version are in $keep: $(sed 's|.*/||' "$work/moved" | tr '\n' ' ')"
rmdir "$(dirname "$sa_marker")" 2>/dev/null

# locked again, if it was when the release took its place
again=
for p in $locked; do
  sa_pkg_here "$p" && sa_packages_lock on "$p" && again="$again $p"
done
[ -n "$again" ] && ok "the package is $(sa_lock_called) again, as it was:$again"

# spamd, which Maia does not use: set to start at boot only if it was
for u in $spamd; do
  sa_spamd_does start "$u" && ok "$u is set to start at boot, as it was"
done
if [ "$sa_pm" = apt ] || [ "$sa_pm" = dnf ] || [ "$sa_pm" = pacman ]; then
  for u in $(sa_spamd_enabled); do
    case " $spamd " in *" $u "*) ;; *) sa_spamd_does stop "$u" ;; esac
  done
fi

sa_paths /usr/local/bin "$sa_pkg_bin"

# (status 1: there are no newer rules than the ones here)
"$sa_pkg_bin/sa-update" >"$work/rules.log" 2>&1
case $? in
0 | 1) ok "its rules are the current ones (sa-update)" ;;
*)
  # (most systems' packages have no rules of their own)
  warn "sa-update could not fetch SpamAssassin's rules, and without them it scores nothing: run $sa_pkg_bin/sa-update again until it does, then restart maiad"
  ;;
esac
if ! "$sa_pkg_bin/spamassassin" --lint >"$work/lint.log" 2>&1; then
  warn "spamassassin --lint has something to say about the settings in $conf:"
  head -n 10 "$work/lint.log" | sed 's/^/  | /'
fi
exit 0
