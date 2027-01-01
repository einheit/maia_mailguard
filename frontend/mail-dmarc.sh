# mail-dmarc.sh: Perl's Mail::DMARC, which SpamAssassin needs to check mail
# against the DMARC policy of the domain it says it is from. Read from the
# top of the source tree, after installer-lib.sh and sa-pin.sh, by the lists
# of packages (linux/packages/, and the BSDs' scanner-packages.sh), and by
# the upgrade.
#
# SpamAssassin loads its DMARC plugin as it comes, and without this module the
# plugin checks nothing, which only "spamassassin -D" says. The rules that go
# by it, SpamAssassin's own and those of the KAM channel, then never match.
# FreeBSD's package of SpamAssassin has the plugin itself off, too
# (sa-plugins.sh).
#
# Debian from 12 on, Ubuntu, Fedora and the BSDs have a package of it. Where
# there is none (the RHEL family, Arch) it is built from CPAN: this release,
# as the ones after it need Perl 5.40, and RHEL 9 has 5.32. It is built
# without its own tests, which would bring modules that nothing else here
# needs; whether it loads is looked at instead.
mail_dmarc_dist=MSIMERSON/Mail-DMARC-1.20260306.tar.gz

# mail_dmarc_here: Perl has it, with all that it loads
mail_dmarc_here() {
  perl -MMail::DMARC::PurePerl -e 1 >/dev/null 2>&1
}

# (sa_plugin_off, sa_plugin_on)
. ./frontend/sa-plugins.sh
mail_dmarc_off() { sa_plugin_off DMARC v400.pre; }
mail_dmarc_on() { sa_plugin_on DMARC v400.pre DMARC; }

# mail_dmarc_settings: the module's own settings are put where it looks for a
# file of them, when it says that it misses one. From 2.x on it prints "no
# mail-dmarc.ini found; using bundled defaults" for each message that
# spamassassin is run on by hand. The file is a copy of those defaults, so
# nothing else changes; one that is there already is left alone.
# shellcheck disable=SC2154
mail_dmarc_settings() {
  # (it looks in ./etc, too)
  _said=$(cd / && perl -MMail::DMARC::PurePerl -e 'Mail::DMARC::PurePerl->new->config' 2>&1 >/dev/null)
  case "$_said" in
  *"no mail-dmarc.ini found"*) ;;
  *) return 0 ;;
  esac
  _ini=/etc/mail-dmarc.ini
  [ "$sa_pm" != pkg ] || _ini=/usr/local/etc/mail-dmarc.ini
  _bundled=$(perl -MFile::ShareDir=dist_file -e 'print dist_file("Mail-DMARC", "mail-dmarc.ini")' 2>/dev/null)
  if [ ! -e "$_ini" ] && [ -s "$_bundled" ] && {
      echo "; A copy of the defaults of Perl's Mail::DMARC, which SpamAssassin checks DMARC"
      echo "; with. Maia Mailguard's installer put it here, as the module prints a warning"
      echo "; for every message when there is no such file."
      echo
      cat "$_bundled"
  } >"$_ini" && chmod 644 "$_ini"; then
    ok "Mail::DMARC's settings are in $_ini, as it warns of every message without that file"
  else
    warn "Mail::DMARC warns that it finds no mail-dmarc.ini, and $_ini could not be written"
  fi
}

# mail_dmarc_ready: there is nothing to do for SpamAssassin's DMARC checks
mail_dmarc_ready() {
  mail_dmarc_here && ! mail_dmarc_off
}

# mail_dmarc_install: it is installed, unless it is here already, and the
# plugin put on where FreeBSD's package has it off. Where the module cannot be
# installed, that is said, and all else goes on.
#
# On FreeBSD the upgrade runs this with nothing but its own pkg in PATH, to
# see what pkg would do (pkg_plan, upgrade/requirements.sh).
# shellcheck disable=SC2154
mail_dmarc_install() {
  if mail_dmarc_ready; then mail_dmarc_settings; return 0; fi
  if mail_dmarc_here; then
    stage "Putting SpamAssassin's DMARC checks on"
    mail_dmarc_on
    mail_dmarc_settings
    return 0
  fi
  stage "Installing Perl's Mail::DMARC, for SpamAssassin's DMARC checks"
  case "$sa_pm" in
  pkg) pkg install -y p5-Mail-DMARC ;;
  pkg_add) pkg_add_all p5-Mail-DMARC ;;
  pkgin) pkgin_all p5-Mail-DMARC ;;
  *)
    _pkg=$(mail_dmarc_packages Mail::DMARC)
    # shellcheck disable=SC2086
    if [ -n "$_pkg" ]; then mail_dmarc_add $_pkg; fi
    mail_dmarc_here || mail_dmarc_cpan
    ;;
  esac
  if mail_dmarc_here; then
    ok "Mail::DMARC $(perl -MMail::DMARC -e 'print $Mail::DMARC::VERSION') is installed"
    if mail_dmarc_off; then mail_dmarc_on; fi
    mail_dmarc_settings
  else
    warn "Mail::DMARC could not be installed: without it, SpamAssassin does not check"
    warn "mail against DMARC policies. ./install, run again, tries again."
  fi
  return 0
}

# mail_dmarc_cpan: it is built from CPAN, with the modules it needs from this
# system's packages, as far as there are any; cpanm builds the others
mail_dmarc_cpan() {
  _miss=
  for _m in Config::Tiny DBD::SQLite DBIx::Simple Email::MIME Email::Sender Email::Simple \
      File::ShareDir File::ShareDir::Install HTTP::Tiny IO::Socket::SSL Module::Build \
      Net::DNS Net::IDN::Encode Net::IP Net::SSLeay Regexp::Common Socket6 \
      Test::File::ShareDir URI XML::LibXML; do
    perl -e 'exit !eval "require $ARGV[0]"' "$_m" >/dev/null 2>&1 || _miss="$_miss $_m"
  done
  command -v cpanm >/dev/null 2>&1 || _miss="$_miss App::cpanminus"
  # shellcheck disable=SC2086
  _pkgs=$(mail_dmarc_packages $_miss)
  # shellcheck disable=SC2086
  if [ -n "$_pkgs" ]; then mail_dmarc_add $_pkgs; fi
  quietly "Mail::DMARC, built from CPAN" cpanm --notest "$mail_dmarc_dist"
}

# mail_dmarc_packages MODULE...: this Linux system's packages of these Perl
# modules, those that it has, one a line
mail_dmarc_packages() {
  [ $# -gt 0 ] || return 0
  case "$sa_pm" in
  dnf)
    _caps=
    for _m in "$@"; do _caps="$_caps${_caps:+,}perl($_m)"; done
    dnf -q repoquery --qf '%{name}\n' --whatprovides "$_caps" 2>/dev/null | grep '^perl' | sort -u
    ;;
  pacman)
    for _m in "$@"; do
      _p=perl-$(echo "$_m" | sed 's/::/-/g' | tr '[:upper:]' '[:lower:]')
      [ "$_m" != App::cpanminus ] || _p=cpanminus
      if pacman -Si "$_p" >/dev/null 2>&1; then echo "$_p"; fi
    done
    ;;
  apt)
    for _m in "$@"; do
      _p=lib$(echo "$_m" | sed -e 's/::/-/g' -e 's/SQLite$/SQLite3/' | tr '[:upper:]' '[:lower:]')-perl
      [ "$_m" != App::cpanminus ] || _p=cpanminus
      if apt-cache show "$_p" >/dev/null 2>&1; then echo "$_p"; fi
    done
    ;;
  esac
}
mail_dmarc_add() {
  case "$sa_pm" in
  dnf) dnf install -y "$@" ;;
  pacman) pacman -S --noconfirm --needed "$@" ;;
  apt) apt-get install -y "$@" ;;
  esac
}
