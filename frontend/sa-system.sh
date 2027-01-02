# sa-system.sh: what differs from system to system about SpamAssassin: its
# package, the package manager, its folders; and the files of the release
# that Maia Mailguard's installer puts in the package's place. Read by
# sa-pin.sh, for the installers, the upgrade and --rescue, and by
# sa-package-back.sh, which an upgrade's backup folder has a copy of: it
# needs nothing else of Maia's source tree.
#
# The release is installed for Perl as a site's own modules are, where every
# system's Perl looks first (installsitelib), with its programs in
# /usr/local/bin:
#
#   Debian, Ubuntu    /usr/local/share/perl/VERSION
#   RHEL's family     /usr/local/share/perl5, with VERSION from 9 on; Fedora
#   Arch              /usr/share/perl5/site_perl
#   FreeBSD           /usr/local/lib/perl5/site_perl
#   OpenBSD           /usr/local/libdata/perl5/site_perl
#   NetBSD            /usr/pkg/lib/perl5/site_perl/VERSION
#
# On FreeBSD and OpenBSD that is where the package has its files too. The
# package is removed first, and what is there then is no package's: the
# nightly checks of the packages' files have nothing to say about it. Where
# the folder has Perl's VERSION in its name, a system with a new Perl needs
# the installer again, for this as for the modules it builds from CPAN.

# sa_pm: the package manager
case "$(uname -s)" in
FreeBSD) sa_pm=pkg ;;
OpenBSD) sa_pm=pkg_add ;;
NetBSD) sa_pm=pkgin ;;
*)
  sa_pm=
  if command -v apt-get >/dev/null 2>&1; then sa_pm=apt
  elif command -v dnf >/dev/null 2>&1; then sa_pm=dnf
  elif command -v pacman >/dev/null 2>&1; then sa_pm=pacman
  fi
  ;;
esac

# sa_name: the package; sa_pkg_bin: where it has its programs; sa_state:
# where sa-update puts the rules; sa_marker: the installer's record of a
# release it installed, and sa_list, that of its files; sa_maia_conf: where
# maia.conf is
sa_name=spamassassin
sa_pkg_bin=/usr/bin
sa_state=/var/lib/spamassassin
sa_marker=/etc/maia/spamassassin-source
sa_maia_conf=/etc/maia/maia.conf
case "$sa_pm" in
pacman) sa_pkg_bin=/usr/bin/vendor_perl ;;
pkg)
  sa_pkg_bin=/usr/local/bin
  sa_state=/var/db/spamassassin
  sa_marker=/usr/local/etc/maia-mailguard/spamassassin-source
  sa_maia_conf=/usr/local/etc/maia-mailguard/maia.conf
  ;;
pkg_add)
  sa_name=p5-Mail-SpamAssassin
  sa_pkg_bin=/usr/local/bin
  sa_state=/var/db/spamassassin
  ;;
pkgin)
  sa_pkg_bin=/usr/pkg/bin
  sa_state=/var/spamassassin
  ;;
esac
sa_list=$(dirname "$sa_marker")/spamassassin-files

# (the release's programs are found by name too, whatever PATH this has)
case ":$PATH:" in
*:/usr/local/bin:*) ;;
*) PATH=/usr/local/bin:$PATH; export PATH ;;
esac

# sa_lib: the folder a site's own Perl modules go to, the release's too
sa_lib() {
  perl -MConfig -e 'print $Config{installsitelib}, "\n"' 2>/dev/null
}

# sa_confdir: the folder of SpamAssassin's settings on this system
sa_confdir() {
  case "$sa_pm" in
  pkg) echo /usr/local/etc/mail/spamassassin ;;
  pkgin) echo /usr/pkg/etc/spamassassin ;;
  pkg_add | pacman) echo /etc/mail/spamassassin ;;
  *)
    if [ -d /etc/spamassassin ] && [ ! -h /etc/spamassassin ]; then
      echo /etc/spamassassin
    elif [ -d /etc/mail/spamassassin ]; then
      echo /etc/mail/spamassassin
    elif [ "$sa_pm" = apt ]; then
      echo /etc/spamassassin
    else
      echo /etc/mail/spamassassin
    fi
    ;;
  esac
}

# sa_rules_dir VERSION: where that release has its rules: 4.0.3's are in
# /var/lib/spamassassin/4.000003
sa_rules_dir() {
  echo "$sa_state/$(echo "$1" | awk -F. '{ printf "%d.%03d%03d", $1, $2, $3 }')"
}

# sa_perl_version: the version of the SpamAssassin Perl finds, and where
sa_perl_version() {
  perl -MMail::SpamAssassin -e 'print Mail::SpamAssassin::Version(), " ", $INC{"Mail/SpamAssassin.pm"}, "\n"' 2>/dev/null
}

# sa_pkg_here NAME: that package is installed
sa_pkg_here() {
  case "$sa_pm" in
  # (one that is on hold is "hold ok installed")
  apt) dpkg-query -W -f '${Status}\n' "$1" 2>/dev/null | grep -q '^[a-z]* ok installed' ;;
  dnf) rpm -q "$1" >/dev/null 2>&1 ;;
  pacman) pacman -Q "$1" >/dev/null 2>&1 ;;
  # (-N: a FreeBSD without pkg would be asked to install it)
  pkg) pkg -N >/dev/null 2>&1 && pkg info -e "$1" >/dev/null 2>&1 ;;
  pkg_add) pkg_info -e "$1-*" >/dev/null 2>&1 ;;
  pkgin) pkg_info -q -e "$1-[0-9]*" >/dev/null 2>&1 ;;
  *) return 1 ;;
  esac
}

# sa_package_installed: the system's package of SpamAssassin is installed
sa_package_installed() { sa_pkg_here "$sa_name"; }

# sa_packages_here: the system's package, and those that are only parts of
# it, that are installed, on one line. (Not spamc, a package of its own on
# Debian: it needs none of the others, and stays.)
sa_packages_here() {
  if [ "$sa_pm" = apt ]; then
    for _p in spamassassin sa-compile spamd; do
      if sa_pkg_here "$_p"; then echo "$_p"; fi
    done
  elif sa_package_installed; then
    echo "$sa_name"
  fi | tr '\n' ' ' | sed 's/ $//'
}

# sa_packages_locked: those of them that whoever runs this host keeps as they
# are (pkg lock on FreeBSD, apt-mark hold on Debian and Ubuntu), on one line.
# The package manager refuses to remove them, or to change them.
sa_packages_locked() {
  _lh=
  if [ "$sa_pm" = apt ]; then _lh=$(apt-mark showhold 2>/dev/null); fi
  for _p in $(sa_packages_here); do
    if [ "$sa_pm" = pkg ]; then
      if [ "$(pkg query '%k' "$_p" 2>/dev/null)" = 1 ]; then echo "$_p"; fi
    elif echo "$_lh" | grep -q -x "$_p"; then
      echo "$_p"
    fi
  done | tr '\n' ' ' | sed 's/ $//'
}

# sa_package_has PATH: this file is one of the system's package of
# SpamAssassin (of those of its parts too, on Debian and Ubuntu)
sa_package_has() {
  case "$sa_pm" in
  # (by its name in any folder: /lib is /usr/lib there now, and dpkg has some
  # files by their old path)
  apt) dpkg-query -S "*/${1##*/}" 2>/dev/null | grep -q -E '^(spamassassin|sa-compile|spamd)(, |:)' ;;
  dnf) rpm -qf --qf '%{NAME}\n' "$1" 2>/dev/null | grep -q -x spamassassin ;;
  pacman) pacman -Qoq "$1" 2>/dev/null | grep -q -x spamassassin ;;
  pkg) pkg which -q "$1" 2>/dev/null | grep -q "^$sa_name-[0-9]" ;;
  pkg_add) pkg_info -E "$1" 2>/dev/null | grep -q "$sa_name-[0-9]" ;;
  pkgin) pkg_info -Fe "$1" 2>/dev/null | grep -q "^$sa_name-[0-9]" ;;
  *) return 1 ;;
  esac
}

# sa_lock_called: what that is called on this system
sa_lock_called() {
  if [ "$sa_pm" = apt ]; then echo "on hold (apt-mark hold)"; else echo "locked (pkg lock)"; fi
}

# sa_packages_lock on|off PACKAGE...: they are locked, or no longer
sa_packages_lock() {
  _how=$1
  shift
  for _p in "$@"; do
    case "$sa_pm:$_how" in
    apt:on) apt-mark hold "$_p" ;;
    apt:off) apt-mark unhold "$_p" ;;
    pkg:on) pkg lock -y "$_p" ;;
    pkg:off) pkg unlock -y "$_p" ;;
    esac >/dev/null 2>&1 </dev/null || return 1
  done
}

# sa_package_version: the version of SpamAssassin in the system's own
# package: the one installed, else the one that would be, where the system
# can say so at once; nothing when neither can be told
sa_package_version() {
  _v=
  case "$sa_pm" in
  apt)
    _v=$(dpkg-query -W -f '${Status} ${Version}\n' spamassassin 2>/dev/null | sed -n 's/^[a-z]* ok installed //p')
    [ -n "$_v" ] || _v=$(apt-cache policy spamassassin 2>/dev/null | sed -n 's/^ *Candidate: //p' | grep -v '(none)')
    ;;
  # (the one installed only: asking dnf what it would install takes it a
  # while, with nothing to show meanwhile; so with OpenBSD's pkg_info)
  dnf) _v=$(rpm -q --qf '%{VERSION}\n' spamassassin 2>/dev/null | grep '^[0-9]') ;;
  pacman)
    _v=$(pacman -Q spamassassin 2>/dev/null | sed 's/^[^ ]* //')
    [ -n "$_v" ] || _v=$(LC_ALL=C pacman -Si spamassassin 2>/dev/null | sed -n 's/^Version *: //p' | head -n 1)
    ;;
  pkg)
    if pkg -N >/dev/null 2>&1; then
      _v=$(pkg query '%v' spamassassin 2>/dev/null)
      [ -n "$_v" ] || _v=$(pkg rquery -U '%v' spamassassin 2>/dev/null | head -n 1)
    fi
    ;;
  pkg_add) _v=$(pkg_info -q -I "$sa_name" 2>/dev/null | sed -n "s/^$sa_name-\([0-9]\)/\1/p" | head -n 1) ;;
  pkgin) _v=$(pkg_info -q -e 'spamassassin-[0-9]*' 2>/dev/null | sed -n 's/^spamassassin-\([0-9]\)/\1/p' | head -n 1) ;;
  esac
  # (the upstream version: without an epoch, and a revision of the package,
  # "-1", "_1", "p0", "nb3")
  echo "$_v" | sed 's/^[0-9]*://; s/[^0-9.].*//' | head -n 1
}

# sa_package_needed_by: the installed packages, other than SpamAssassin's
# own, that need the system's package of it: with one of them here, the
# package cannot be removed
sa_package_needed_by() {
  case "$sa_pm" in
  apt)
    dpkg-query -W -f '${db:Status-Abbrev}|${Package}|${Depends}, ${Pre-Depends}\n' 2>/dev/null \
      | awk -F'|' '$1 ~ /^.i/ && $3 ~ /(^|[ ,|])spamassassin([ ,(|]|$)/ { print $2 }' \
      | grep -v -x -e spamassassin -e sa-compile -e spamd -e spamc
    ;;
  dnf) rpm -q --whatrequires spamassassin 2>/dev/null | grep -v -e '^no package requires' -e '^spamassassin-' ;;
  pacman) LC_ALL=C pacman -Qi spamassassin 2>/dev/null | sed -n 's/^Required By *: *//p' | tr -s ' ' '\n' | grep -v -x -e None -e '' ;;
  pkg) sa_package_installed && pkg query '%rn' spamassassin 2>/dev/null ;;
  pkg_add | pkgin)
    # (a heading, then a name with its version on each line)
    sa_package_installed && pkg_info -q -R "$sa_name" 2>/dev/null | grep -v -e ':$' -e '^$' | sed 's/^[[:space:]]*//'
    ;;
  esac
  return 0
}

# sa_needed_way NAMES: what to do about them (sa_package_needed_by's, on one
# line). FreeBSD's sa-utils is the one that hosts have, and Maia does what it
# does. Each command begins a line, so that it is not broken over two.
sa_needed_way() {
  _else=$(for _p in $1; do [ "$_p" = sa-utils ] || echo "$_p"; done | tr '\n' ' ' | sed 's/ $//')
  case " $1 " in
  *" sa-utils "*)
    echo "Don't worry about removing sa-utils: it only fetches new rules for SpamAssassin each day, and Maia does that itself. To remove it:"
    echo "  pkg delete sa-utils"
    [ -z "$_else" ] || echo "Remove $_else too, if this host can do without."
    echo "Then run ./install again. For more rules, from other channels, Maia has --sa-add-channel=NAME:"
    echo "  ./install --help rules"
    ;;
  *) echo "If this host can do without $_else, remove that, then run ./install again." ;;
  esac
}

# sa_keep_dependencies: the packages the system's SpamAssassin needs are
# marked as installed by hand: the release needs the same Perl modules, and
# without the package nothing else would hold them when the system's
# unneeded packages are cleaned up
sa_keep_dependencies() {
  case "$sa_pm" in
  apt)
    for _p in $(dpkg-query -W -f '${Depends}, ${Recommends}\n' spamassassin 2>/dev/null \
        | tr ',|' '\n\n' | sed 's/([^)]*)//g; s/:any//g; s/[[:space:]]//g' | sort -u); do
      sa_pkg_here "$_p" && apt-mark manual "$_p" >/dev/null 2>&1
    done
    ;;
  dnf)
    _deps=$(rpm -qR spamassassin 2>/dev/null | sed 's/ .*//' | grep -v '^rpmlib(' | sort -u \
      | while read -r _c; do rpm -q --whatprovides --qf '%{NAME}\n' "$_c" 2>/dev/null | grep -v ' '; done | sort -u \
      | grep -v -x spamassassin)
    # (Fedora's dnf calls it user, RHEL's install)
    # shellcheck disable=SC2086
    [ -z "$_deps" ] || dnf mark user -y $_deps >/dev/null 2>&1 || dnf mark install $_deps >/dev/null 2>&1
    ;;
  pacman)
    _deps=$(LC_ALL=C pacman -Qi spamassassin 2>/dev/null | sed -n '/^Depends On/,/^Optional Deps/p' \
      | sed '/^Optional Deps/d; s/^Depends On *: *//' | tr -s ' ' '\n' | sed 's/[<>=].*//' | grep -v -x -e None -e '')
    for _p in $_deps; do
      pacman -Qq "$_p" 2>/dev/null
    done | sort -u | while read -r _p; do pacman -D --asexplicit "$_p" >/dev/null 2>&1 </dev/null; done
    ;;
  pkg)
    pkg query '%dn' spamassassin 2>/dev/null | sort -u | while read -r _p; do
      pkg set -y -A 0 "$_p" >/dev/null 2>&1 </dev/null
    done
    ;;
  pkg_add)
    # (pkg_add marks one that is installed as asked for by name)
    _deps=$(pkg_info -q -f "$sa_name" 2>/dev/null | sed -n 's/^@depend [^:]*:[^:]*://p' | sed 's/-[0-9][^-]*$//' | sort -u)
    # shellcheck disable=SC2086
    [ -z "$_deps" ] || pkg_add -I $_deps >/dev/null 2>&1 </dev/null
    ;;
  pkgin)
    pkg_info -q -N spamassassin 2>/dev/null | sed 's/^[[:space:]]*//; s/-[0-9][^-]*$//' | grep -v -e ':$' -e '^$' | sort -u | while read -r _p; do
      sa_pkg_here "$_p" && pkgin -y keep "$_p" >/dev/null 2>&1 </dev/null
    done
    ;;
  esac
  return 0
}

# sa_packages_out PACKAGE...: removed, and nothing with them
sa_packages_out() {
  case "$sa_pm" in
  apt) DEBIAN_FRONTEND=noninteractive apt-get remove -y "$@" ;;
  dnf) dnf remove -y --setopt=clean_requirements_on_remove=False "$@" ;;
  pacman) pacman -R --noconfirm "$@" ;;
  pkg) pkg delete -y "$@" ;;
  pkg_add) pkg_delete -I "$@" ;;
  pkgin) pkgin -y remove "$@" ;;
  esac
}

# sa_packages_in PACKAGE...: installed, once more with a fresh list of
# packages when that failed: an old one names packages that are gone.
# Settings files that are here and that the package manager does not know,
# as after a release, stay as they are: dpkg would stop to ask about them,
# and pacman refuse to install over them.
sa_packages_in() {
  case "$sa_pm" in
  apt)
    sa_apt_in "$@" || { apt-get update; sa_apt_in "$@"; }
    ;;
  dnf) dnf install -y "$@" ;;
  pacman)
    pacman -S --noconfirm --overwrite '/etc/mail/spamassassin/*' "$@" \
      || pacman -Sy --noconfirm --overwrite '/etc/mail/spamassassin/*' "$@"
    ;;
  pkg) pkg install -y "$@" ;;
  pkg_add) pkg_add -I "$@" ;;
  pkgin) pkgin -y install "$@" || { pkgin -y update; pkgin -y install "$@"; } ;;
  esac
}

sa_apt_in() {
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"
}

# sa_package_conf: the settings files that are the installed package's
sa_package_conf() {
  _c=$(sa_confdir)
  case "$sa_pm" in
  apt) dpkg-query -L spamassassin ;;
  dnf) rpm -ql spamassassin ;;
  pacman) pacman -Qlq spamassassin ;;
  # (the BSDs' packages have samples, and make the files from them)
  pkg) pkg query '%Fp' spamassassin | sed -n 's/\.sample$//p' ;;
  pkg_add) pkg_info -q -L "$sa_name" | sed -n "s|^/usr/local/share/examples/.*/\([^/]*\)\$|$_c/\1|p" ;;
  pkgin) pkg_info -q -L spamassassin | sed -n "s|^/usr/pkg/share/examples/.*/\([^/]*\)\$|$_c/\1|p" ;;
  esac 2>/dev/null
}

# sa_spamd_enabled: SpamAssassin's own daemon, which Maia does not use, is
# set to start at boot: its service's name, or nothing
sa_spamd_enabled() {
  case "$sa_pm" in
  pkg) service sa-spamd enabled >/dev/null 2>&1 && echo sa-spamd ;;
  pkg_add) rcctl ls on 2>/dev/null | grep -x spamassassin ;;
  pkgin) [ -x /etc/rc.d/spamd ] && grep -q -i '^[[:space:]]*spamd=["'\'']*yes' /etc/rc.conf 2>/dev/null && echo spamd ;;
  *)
    for _u in spamd spamassassin; do
      systemctl -q is-enabled "$_u.service" 2>/dev/null && echo "$_u"
    done
    ;;
  esac
  return 0
}

# sa_spamd_does start|stop SERVICE: (Linux's packages stop it themselves)
sa_spamd_does() {
  case "$sa_pm:$1" in
  pkg:start | pkg:stop) service "$2" "one$1" ;;
  pkg_add:*) rcctl "$1" "$2" ;;
  pkgin:*) "/etc/rc.d/$2" "one$1" ;;
  *:start) systemctl enable --now "$2.service" ;;
  *:stop) systemctl disable --now "$2.service" ;;
  esac >/dev/null 2>&1 </dev/null
}

# sa_release_files: the files of the release that is installed here, by its
# record, and there: the list the installer made. (The first hosts that got
# a release this way, on Linux alone, have no list: make's own record of
# the files, .packlist, is read there.)
sa_release_files() {
  if [ -f "$sa_list" ]; then
    grep '^/' "$sa_list"
  elif [ -f "$sa_marker" ]; then
    {
      find /usr/local/lib /usr/local/lib64 -path '*/auto/Mail/SpamAssassin/.packlist' 2>/dev/null \
        | while read -r _p; do sed 's/ [a-z_]*=.*//' "$_p"; echo "$_p"; done
      find /usr/local/share/spamassassin /usr/local/share/doc/spamassassin -type f 2>/dev/null
    } | grep '^/usr/local/' | sort -u
  fi | while read -r _f; do
    if [ -f "$_f" ] || [ -h "$_f" ]; then echo "$_f"; fi
  done
}

# sa_files_copy LIST FROM TO: the files LIST names, copied from the folder
# FROM to TO, with the folders they are in; status 1 when one could not be
sa_files_copy() (
  umask 022
  sed 's|/[^/]*$||' "$1" | sort -u | while read -r _d; do
    [ -d "$3$_d" ] || mkdir -p "$3$_d" || exit 1
  done || exit 1
  while read -r _f; do
    cp -p "$2$_f" "$3$_f" || exit 1
  done <"$1"
)

# sa_files_remove LIST: the files LIST names, and SpamAssassin's own folders
# that are empty without them
sa_files_remove() {
  while read -r _f; do rm -f -- "$_f"; done <"$1"
  sed 's|/[^/]*$||' "$1" | grep -i spamassassin \
    | awk '{ while (tolower($0) ~ /spamassassin/) { print; sub("/[^/]*$", "") } }' | sort -u -r \
    | while read -r _d; do rmdir "$_d" 2>/dev/null; done
  return 0
}

# sa_paths FROM TO: what names SpamAssassin's programs by their path in the
# folder FROM names them in TO: maia.conf's $sa_learn (which maiadbtool.pl
# --expire-bayes runs), and a nightly sa-update in root's crontab
sa_paths() {
  [ "$1" != "$2" ] || return 0
  # (/etc/maia.conf: an install from before 1.05)
  for _f in "$sa_maia_conf" /etc/maia.conf; do
    [ -f "$_f" ] && [ ! -h "$_f" ] && grep -q "^\\\$sa_learn = .*$1/sa-learn" "$_f" || continue
    if perl -pi -e 'BEGIN { ($from, $to) = splice(@ARGV, 0, 2) } s{\Q$from\E/sa-learn}{$to/sa-learn} if /^\$sa_learn = /' "$1" "$2" "$_f"; then
      ok "$_f: \$sa_learn is $2/sa-learn now"
    else
      warn "$_f names $1/sa-learn in \$sa_learn, which is gone: change it to $2/sa-learn"
    fi
  done
  # (Fedora's sbin folders are links to bin, and an earlier installer can
  # have found it there)
  _sb=${1%/bin}/sbin
  crontab -u root -l 2>/dev/null | grep -q -e "^[^#]*$1/sa-update" -e "^[^#]*$_sb/sa-update" || return 0
  # (some systems' crontab -l shows a header that is not in the file)
  if crontab -u root -l 2>/dev/null \
      | sed -e '/^# DO NOT EDIT THIS FILE/d' -e '/^# (.* installed on /d' -e '/^# (Cron version/d' \
        -e "/^[^#]/s|$1/sa-update|$2/sa-update|g" -e "/^[^#]/s|$_sb/sa-update|$2/sa-update|g" | crontab -u root -; then
    ok "root's crontab runs $2/sa-update each night now"
  else
    warn "root's crontab still runs $1/sa-update, which is gone: change it to $2/sa-update"
  fi
}
