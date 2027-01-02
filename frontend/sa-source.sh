# sa-source.sh: Maia's patched SpamAssassin, built from Apache's release with
# its developers' later fixes, in place of the system's package, on every
# system that Maia Mailguard's installer runs on. Read
# from the top of the source tree, after installer-lib.sh, by the
# installers, the upgrade (upgrade/maia-upgrade.sh) and --rescue
# (upgrade/rescue.sh).
#
# Why: SpamAssassin does Maia's spam scoring. Its releases reach the
# systems' packages late, or never, and the release itself has bugs that
# spoil what it learns in a database, which SpamAssassin has fixed since.
# files/spamassassin.pin names one release, with its checksum, and the fixes
# that are added to it: what the tests have run on, on each system, is what
# every host gets.
#
# An install with questions asks (frontend/questions.sh), with yes as its
# answer as it comes. An unattended one does the same as that answer. To
# keep the system's package: SPAMASSASSIN=package in installer.tmpl.
# The package also stays where another package that is installed needs it,
# and where it is newer than the pin's release; and, unattended, where it is
# locked (pkg lock, apt-mark hold) and installer.tmpl has no line
# UPGRADE_UNLOCK.
#
#   sa_source_setup      for the installers, once the system's packages are
#                        installed: all of it, or why the package stays
#   sa_source_install    the release is downloaded and checked, built, and
#                        installed in place of the system's package, which
#                        is removed
#   sa_source_prepare    its two halves, for --rescue, which has other work
#   sa_source_put        to do between them
#
# What sa_source_install does, in this order, so that a host is never left
# without a SpamAssassin:
# 1. It stops if another installed package needs the system's package.
# 2. It downloads the release and its rules from Apache, and checks each
#    against the pin's SHA-256. MAIA_SPAMASSASSIN_URL names another place to
#    get them from first (a mirror, or file:///folder/%s); the checksums are
#    the pin's all the same.
# 3. It adds the pin's fixes (PATCH), builds the release, and installs it
#    into a folder of its own, for the paths it will have. It is Perl alone:
#    no compiler is needed, as spamc and spamd, which Maia does not use, are
#    left out. Its Perl modules are those of the system's packages, which
#    stay, and get the system's updates.
# 4. Only then it removes the system's package. The packages that one needs
#    are marked as installed by hand first, so that a later clean-up does
#    not take them. SpamAssassin's settings and rules stay as they are: a
#    file that the package takes with it is put back.
# 5. It copies the release's files into place (frontend/sa-system.sh says
#    where that is on each system), and keeps a list of them. The release
#    adds the settings files it has and the folder lacks (v403.pre among
#    them, which loads the handler that reads HTML mail).
# 6. It installs the rules released with it, and then runs sa-update for
#    the current ones.
# 7. It points maia.conf's $sa_learn at /usr/local/bin/sa-learn, and a
#    nightly sa-update in root's crontab at /usr/local/bin's, and leaves
#    /etc/maia/spamassassin-source (FreeBSD: in
#    /usr/local/etc/maia-mailguard), which says which release this is.
#
# On a host that has a release installed this way already, the same steps
# install the pinned release over it when that is newer, or when it is the
# same one with fixes that the release here was built without: there is no
# package to remove then. An older pin leaves a newer release as it is.
#
# If the build fails, nothing has changed and the system's package stays.
# If the install fails after the package was removed, the package is
# installed again. frontend/sa-package-back.sh is the way back later.

. ./frontend/sa-pin.sh

# sa_source_wanted: this host is to have the pinned release: installer.tmpl
# asks for it (the installer's questions write that line), or says nothing
# of it
sa_source_wanted() {
  case "$(tmpl SPAMASSASSIN)" in
  package) return 1 ;;
  *) sa_source_offered ;;
  esac
}

# sa_unlock_ok: a package of SpamAssassin that is locked (sa_packages_locked)
# may be unlocked, to be removed: the question has said so, or, unattended,
# installer.tmpl has the line UPGRADE_UNLOCK
sa_unlock_ok() {
  [ "${UNATTENDED:-0}" != 1 ] || grep -q '^UPGRADE_UNLOCK$' installer.tmpl 2>/dev/null
}

# sa_tmpl_check: installer.tmpl's SPAMASSASSIN line can be used: "source" or
# "package", or no line at all
sa_tmpl_check() {
  case "$(tmpl SPAMASSASSIN)" in
  '' | package | source) return 0 ;;
  esac
  fail "installer.tmpl: SPAMASSASSIN=$(tmpl SPAMASSASSIN), where it can be source or package"
  return 1
}

# sa_source_setup: for the installers. A release that was asked for by name
# and cannot be installed stops an unattended install, as any other step
# does; one that no one asked about does not: the package is there
sa_source_setup() {
  sa_source_wanted || return 0
  sa_source_install && return 0
  if [ "$(tmpl SPAMASSASSIN)" = source ]; then
    needs_attention
  else
    warn "SpamAssassin stays the system's package, $(sa_package_version)"
  fi
  return 0
}

# sa_sum KIND FILE: its checksum: KIND is 256 or 512 (Perl's own module:
# sha256sum and the like differ from system to system)
sa_sum() {
  perl -MDigest::SHA -e 'print Digest::SHA->new($ARGV[0])->addfile($ARGV[1], "b")->hexdigest, "\n"' "$1" "$2" 2>/dev/null
}

# sa_fetch FILE SHA256 TO: FILE downloaded to TO and checked: from
# MAIA_SPAMASSASSIN_URL if there is one, then Apache's site, then its
# archive. A copy whose checksum is not the pin's is not used.
sa_fetch() {
  for _base in "${MAIA_SPAMASSASSIN_URL:-}" "$(sa_pin URL)" "$(sa_pin ARCHIVE)"; do
    [ -n "$_base" ] || continue
    _url=$(echo "$_base" | sed "s|%s|$1|")
    rm -f "$3"
    case "$_url" in
    file://*) cp "${_url#file://}" "$3" 2>/dev/null ;;
    *) fetch_url "$_url" "$3" >/dev/null 2>&1 ;;
    esac
    [ -s "$3" ] || continue
    if [ "$(sa_sum 256 "$3")" = "$2" ]; then
      ok "downloaded $1 from ${_url%/*}, and its checksum is the pinned one"
      return 0
    fi
    warn "$1 from ${_url%/*} does not have the pinned checksum: not used"
  done
  rm -f "$3"
  return 1
}

# sa_learn_set FILE: maia.conf's $sa_learn, the one maiadbtool.pl
# --expire-bayes runs, is the release's
sa_learn_set() {
  [ -f "$1" ] && grep -q '^\$sa_learn = ' "$1" || return 0
  perl -pi -e 's{^\$sa_learn = .*}{\$sa_learn = '\''/usr/local/bin/sa-learn'\'';}' "$1"
}

# sa_paths_set: what names SpamAssassin's programs by their path names the
# release's: maia.conf's $sa_learn (the install's own maia.conf, before it
# is put in place; and the host's), and a nightly sa-update in root's
# crontab that was set up while the system's package was here
sa_paths_set() {
  sa_learn_set ./maia.conf
  sa_learn_set "$sa_maia_conf"
  sa_paths "$sa_pkg_bin" /usr/local/bin
}

# sa_step LABEL COMMAND...: a step that says a lot (a build, a package
# manager): what it says is kept, and its last lines shown only if it
# fails; one line when it is done. With a terminal there is the line of
# progress meanwhile (step_wait, installer-lib.sh). $sa_work is where.
sa_step() {
  _sl=$1
  shift
  "$@" >"$sa_work/step.log" 2>&1 </dev/null &
  if step_wait "$_sl" $!; then
    ok "$_sl: done"
    return 0
  fi
  tail -n 20 "$sa_work/step.log" | sed 's/^/  | /'
  return 1
}

# sa_done_with: the work folder goes
sa_done_with() {
  if [ -n "${sa_work:-}" ] && [ -d "$sa_work" ]; then rm -rf "${sa_work:?}"; fi
  sa_work=
}

# sa_conf_link: /etc/mail/spamassassin, the link to its settings folder that
# Debian's package has, and takes along as it is removed: Maia's installers
# and scripts use that name
sa_conf_link() {
  if [ "$sa_conf" = /etc/spamassassin ] && [ ! -e /etc/mail/spamassassin ] && [ ! -h /etc/mail/spamassassin ]; then
    mkdir -p /etc/mail && ln -s ../spamassassin /etc/mail/spamassassin
  fi
}

# sa_package_out: the system's package is removed, and those that are only
# parts of it ($_pkgs), and what SpamAssassin has on this host besides
# stays: the Perl modules it needs, its settings, and its rules. Uses
# $sa_work, a new folder, and $sa_conf.
sa_package_out() {
  mkdir "$sa_work/conf" "$sa_work/state"
  # (a socket is no setting, and cannot be copied: gpg-agent leaves its own
  # with sa-update's keys)
  for _d in "$sa_conf" "$sa_state"; do
    if [ -d "$_d" ]; then find "$_d" -type s -exec rm -f {} + 2>/dev/null; fi
  done
  [ -d "$sa_conf" ] && cp -Rp "$sa_conf/." "$sa_work/conf/"
  [ -d "$sa_state" ] && cp -Rp "$sa_state/." "$sa_work/state/"
  _pkgs=$(sa_packages_here)
  _runs=$(sa_spamd_enabled)
  _lkd=$(sa_packages_locked)
  sa_keep_dependencies
  for _u in $_runs; do sa_spamd_does stop "$_u"; done
  # shellcheck disable=SC2086
  if [ -n "$_lkd" ] && sa_packages_lock off $_lkd; then
    ok "the system's package of SpamAssassin was $(sa_lock_called), and is unlocked to be removed"
  fi
  # shellcheck disable=SC2086
  if ! sa_step "Removing the system's package of SpamAssassin" sa_packages_out $_pkgs || sa_package_installed; then
    for _u in $_runs; do sa_spamd_does start "$_u"; done
    # shellcheck disable=SC2086
    sa_packages_lock on $_lkd
    fail "the system's package of SpamAssassin could not be removed: it stays"
    return 1
  fi
  sa_conf_link
  # (Debian's package deletes /var/lib/spamassassin as it is removed,
  # whatever is in it)
  mkdir -p "$sa_state" && cp -Rp "$sa_work/state/." "$sa_state/"
  # (a settings file no one changed goes with the package on most systems;
  # one that was changed is renamed by rpm and pacman, FILE.rpmsave and
  # FILE.pacsave: each is put back as it was. The BSDs' samples of them are
  # the package's own.)
  mkdir -p "$sa_conf"
  ( cd "$sa_work/conf" && find . -type f ! -name '*.sample' ) | while read -r _f; do
    [ -e "$sa_conf/$_f" ] && continue
    mkdir -p "$(dirname "$sa_conf/$_f")"
    cp -p "$sa_work/conf/$_f" "$sa_conf/$_f"
    for _s in rpmsave pacsave; do
      if [ -f "$sa_conf/$_f.$_s" ] && cmp -s "$sa_conf/$_f" "$sa_conf/$_f.$_s"; then
        rm -f "${sa_conf:?}/${_f:?}.$_s"
      fi
    done
  done
  ok "the system's package of SpamAssassin is removed; the packages it needed stay"
}

# sa_second_package_out: the system's package, installed again beside a
# release that is here, is removed; the release, its settings and its rules
# stay (the upgrade offers it)
sa_second_package_out() {
  sa_conf=$(sa_confdir)
  sa_work=$(mktemp -d "${sa_tmp:-/tmp}/maia-spamassassin.XXXXXX") || return 1
  sa_package_out
  _st=$?
  sa_done_with
  [ "$_st" = 0 ] || return 1
  sa_paths_set
  /usr/local/bin/spamassassin --lint >/dev/null 2>&1 \
    || warn "spamassassin --lint has something to say about the settings in $sa_conf: run it to see"
  return 0
}

# sa_patch_add: the pin's fixes are added to the release's source ($sa_src),
# if the pin has any. (patch itself is not on every host: a small system of
# the RHEL family has none.) Status 1, having said why, when they cannot be.
sa_patch_add() {
  _fix=$(sa_pin PATCH)
  [ -n "$_fix" ] || return 0
  _file=$(dirname "$sa_pin_file")/$_fix
  if [ ! -f "$_file" ]; then
    fail "$_file, the fixes that files/spamassassin.pin names, is not there"
    return 1
  fi
  command -v patch >/dev/null 2>&1 || sa_packages_in patch >"$sa_work/patch.log" 2>&1 </dev/null
  if ! command -v patch >/dev/null 2>&1; then
    fail "patch is needed to patch SpamAssassin, and could not be installed"
    return 1
  fi
  if ! patch -d "$sa_src" -p1 -s -f -N -F 0 <"$_file" >"$sa_work/patch.log" 2>&1; then
    fail "the fixes, $_fix, do not fit SpamAssassin $sa_ver:"
    head -n 5 "$sa_work/patch.log" | sed 's/^/  /'
    return 1
  fi
  ok "patched with $(sa_fixes) SpamAssassin's developers have made since $sa_ver: $_fix"
}

# sa_configure: the release is set up for its places on this system
# (frontend/sa-system.sh). Its build leaves spamc, the one part that needs a
# compiler, and spamd out when it is told to, but asks on Windows alone.
sa_configure() (
  cd "$sa_src" || exit 1
  # (settings of root's own for Perl's modules would take it elsewhere)
  unset PERL_MM_OPT PERL5LIB
  perl -pi -e 's/^if \(RUNNING_ON_WINDOWS\) \{/if (1) {/ if $here; $here = /^# Windows platforms need some adjustments/' Makefile.PL
  _man=/usr/local/share/man
  [ "$sa_pm" = pkg_add ] && _man=/usr/local/man
  perl Makefile.PL PREFIX=/usr/local INSTALLDIRS=site NO_PACKLIST=1 NO_PERLLOCAL=1 \
    INSTALLSITELIB="$sa_site" INSTALLSITEARCH="$sa_site" \
    INSTALLSITEBIN=/usr/local/bin INSTALLSITESCRIPT=/usr/local/bin \
    INSTALLSITEMAN1DIR="$_man/man1" INSTALLSITEMAN3DIR="$_man/man3" \
    DATADIR=/usr/local/share/spamassassin CONFDIR="$sa_conf" LOCALSTATEDIR="$sa_state" \
    BUILD_SPAMC=no BUILD_SPAMD=no ENABLE_SSL=no \
    CONTACT_ADDRESS="the administrator of that system" </dev/null
)

# sa_build: it is built, and installed into $sa_work/stage
sa_build() (
  umask 022
  unset PERL_MM_OPT PERL5LIB
  make -C "$sa_src" && make -C "$sa_src" DESTDIR="$sa_work/stage" install
)

# sa_source_prepare: the pinned release, downloaded, checked and built, in
# $sa_work, with a list of its files; nothing on the host has changed yet.
# Status 1, having said why, when it could not be.
sa_source_prepare() {
  sa_ver=$(sa_pin VERSION)
  sa_rules=$(sa_pin RULES)
  sa_conf=$(sa_confdir)
  sa_site=$(sa_lib)
  _file=Mail-SpamAssassin-$sa_ver.tar.gz
  if ! sa_source_offered || [ -z "$sa_site" ]; then
    fail "$(sa_ours) cannot be built on this system"
    return 1
  fi
  if [ -z "$(sa_pin SHA256)" ] || [ -z "$sa_rules" ] || [ -z "$(sa_pin RULES_SHA256)" ]; then
    fail "files/spamassassin.pin does not name a release, its rules and their checksums"
    return 1
  fi
  for _need in perl make tar gzip; do
    command -v "$_need" >/dev/null 2>&1 || { fail "$_need is needed to build SpamAssassin, and is not installed"; return 1; }
  done
  if ! perl -MDigest::SHA -MExtUtils::MakeMaker -e 1 2>/dev/null; then
    fail "Perl's Digest::SHA and ExtUtils::MakeMaker are needed to build SpamAssassin, and are not installed"
    return 1
  fi
  sa_work=$(mktemp -d "${sa_tmp:-/tmp}/maia-spamassassin.XXXXXX") || return 1
  if ! sa_fetch "$_file" "$(sa_pin SHA256)" "$sa_work/$_file" \
      || ! sa_fetch "$sa_rules" "$(sa_pin RULES_SHA256)" "$sa_work/$sa_rules"; then
    fail "SpamAssassin $sa_ver could not be downloaded with the pinned checksum: nothing of SpamAssassin has changed"
    sa_done_with
    return 1
  fi
  sa_src=$sa_work/Mail-SpamAssassin-$sa_ver
  if ! ( cd "$sa_work" && gzip -dc "$_file" | tar -xf - ) || [ ! -f "$sa_src/Makefile.PL" ]; then
    fail "$_file could not be unpacked"
    sa_done_with
    return 1
  fi
  if ! sa_patch_add; then
    fail "nothing of SpamAssassin has changed"
    sa_done_with
    return 1
  fi
  if ! sa_configure >"$sa_work/configure.log" 2>&1 || grep -q -i 'REQUIRED module' "$sa_work/configure.log" \
      || [ ! -f "$sa_src/Makefile" ]; then
    fail "SpamAssassin $sa_ver cannot be built here:"
    { grep -i -e 'REQUIRED module' -e 'error' "$sa_work/configure.log" || tail -n 5 "$sa_work/configure.log"; } \
      | head -n 15 | sed 's/^/  /'
    sa_done_with
    return 1
  fi
  if ! sa_step "Building SpamAssassin $(sa_patched)" sa_build \
      || [ ! -f "$sa_work/stage$sa_site/Mail/SpamAssassin.pm" ] || [ ! -f "$sa_work/stage/usr/local/bin/sa-update" ]; then
    fail "SpamAssassin $sa_ver did not build: nothing of SpamAssassin has changed"
    sa_done_with
    return 1
  fi
  # (its settings files are apart: they are this host's once they are there)
  ( cd "$sa_work/stage" && find . -type f ) | sed 's/^\.//' >"$sa_work/all"
  awk -v c="$sa_conf/" 'index($0, c) != 1' "$sa_work/all" | sort >"$sa_work/files"
  awk -v c="$sa_conf/" 'index($0, c) == 1' "$sa_work/all" | sort >"$sa_work/settings"
  return 0
}

# sa_source_put: what sa_source_prepare built is installed. What is here
# goes first: a release installed before, whose files are kept until the
# new one is in place, or else the system's package. (A package beside a
# release that is here is left: something on the host brought it back.) If
# the install fails, what was here is put back, and the status is 1.
sa_source_put() {
  sa_was=
  sa_source_here && sa_was=$(sa_perl_version | cut -d ' ' -f 1)
  # (what is removed is recorded with the release, for the way back,
  # sa-package-back.sh; a move to a newer release keeps the record. spamd
  # only on a host that had Maia already: on a new one it is as the package
  # has just set it up, and Maia does not use it)
  sa_record=$(sa_packages_here)
  sa_lock=$(sed -n 's/^LOCKED=//p' "$sa_marker" 2>/dev/null)
  if [ -z "$sa_was" ]; then
    for _p in $(sa_packages_locked); do
      case " $sa_lock " in *" $_p "*) ;; *) sa_lock="${sa_lock:+$sa_lock }$_p" ;; esac
    done
  fi
  sa_spamd=
  if [ -n "$sa_was" ] || [ -z "$sa_record" ]; then
    sa_record=$(sed -n 's/^PACKAGES=//p' "$sa_marker" 2>/dev/null)
    sa_spamd=$(sed -n 's/^SPAMD=//p' "$sa_marker" 2>/dev/null)
  elif [ "${sa_upgrading:-0}" = 1 ]; then
    sa_spamd=$(sa_spamd_enabled | tr '\n' ' ' | sed 's/ $//')
  fi
  if [ -z "$sa_was" ] && sa_package_installed && ! sa_package_out; then
    sa_done_with
    return 1
  fi
  # (also one that Perl no longer finds: a new Perl came with the system's
  # updates, and looks in a folder of its own)
  sa_release_files >"$sa_work/was.files"
  if [ -s "$sa_work/was.files" ]; then
    if ! sa_files_copy "$sa_work/was.files" "" "$sa_work/was"; then
      fail "Maia's SpamAssassin${sa_was:+ $sa_was}, which is here, could not be kept aside: it stays"
      sa_done_with
      return 1
    fi
    sa_files_remove "$sa_work/was.files"
    ok "the SpamAssassin that Maia installed before${sa_was:+, $sa_was,} is removed"
  fi
  sa_conf_link
  mkdir -p "$sa_conf" "$sa_state"

  if ! sa_files_copy "$sa_work/files" "$sa_work/stage" "" 2>"$sa_work/step.log" \
      || [ "$(sa_perl_version)" != "$(sa_full) $sa_site/Mail/SpamAssassin.pm" ]; then
    head -n 10 "$sa_work/step.log" | sed 's/^/  | /'
    sa_files_remove "$sa_work/files"
    if [ -n "$sa_was" ]; then
      sa_files_copy "$sa_work/was.files" "$sa_work/was" ""
      fail "SpamAssassin $sa_ver could not be installed: $sa_was is put back"
    else
      fail "SpamAssassin $sa_ver could not be installed: the system's package is installed again"
      # shellcheck disable=SC2086
      sa_step "Installing the system's package of SpamAssassin" sa_packages_in ${sa_record:-$sa_name}
      for _u in $sa_spamd; do sa_spamd_does start "$_u"; done
      # shellcheck disable=SC2086
      sa_packages_lock on $sa_lock
    fi
    sa_done_with
    return 1
  fi
  while read -r _f; do
    [ -e "$_f" ] || cp -p "$sa_work/stage$_f" "$_f"
  done <"$sa_work/settings"
  ok "$(sa_ours) is installed: $sa_site/Mail/SpamAssassin.pm, and its programs in /usr/local/bin"

  # (recorded at once: the way back needs it, whatever comes after)
  mkdir -p "$(dirname "$sa_marker")"
  {
    echo "# SpamAssassin on this host was built and installed by Maia Mailguard's"
    echo "# installer, in place of the system's package. The system's updates do not"
    echo "# cover it: running a newer Maia Mailguard's installer again installs the"
    echo "# one that has."
    echo "VERSION=$sa_ver"
    if [ -n "$(sa_pin PATCH)" ]; then
      echo "# It is patched: $(sa_fixes) its developers have made since that release"
      echo "PATCH=$(sa_pin PATCH)"
      echo "# which gives its version this tag: $(sa_full)"
      echo "PATCH_TAG=$(sa_pin PATCH_TAG)"
    fi
    echo "INSTALLED=$(date +%Y-%m-%d)"
    echo "# the system's packages that were removed for it, spamd's service if that"
    echo "# was set to start at boot, and the packages that were locked (pkg lock,"
    echo "# apt-mark hold): sa-package-back.sh has it all as it was again"
    echo "PACKAGES=$sa_record"
    echo "SPAMD=$sa_spamd"
    echo "LOCKED=$sa_lock"
  } >"$sa_marker"
  {
    echo "# The files of $(sa_ours), which Maia Mailguard's"
    echo "# installer installed ($(basename "$sa_marker") is its record). They are no"
    echo "# package's: sa-package-back.sh removes them."
    cat "$sa_work/files"
  } >"$sa_list"

  # the rules released with it, where this release has none here yet, then
  # the current ones
  if [ ! -d "$(sa_rules_dir "$sa_ver")/updates_spamassassin_org" ]; then
    for _k in 256 512; do
      echo "$(sa_sum "$_k" "$sa_work/$sa_rules")  $sa_rules" >"$sa_work/$sa_rules.sha$_k"
    done
    if /usr/local/bin/sa-update --nogpg --install "$sa_work/$sa_rules" >"$sa_work/rules.log" 2>&1; then
      ok "the rules released with it are installed"
    else
      warn "the rules released with SpamAssassin $sa_ver could not be installed:"
      tail -n 5 "$sa_work/rules.log" | sed 's/^/  /'
    fi
  fi
  # (sa-update's status is 1 when there are no newer rules than the host has)
  quietly_ok=0 quietly_fine="0 1" quietly "SpamAssassin's rules (sa-update)" /usr/local/bin/sa-update
  case $? in
  0 | 1) ;;
  *) warn "sa-update could not fetch the current rules now: the nightly job tries again" ;;
  esac
  if ! /usr/local/bin/spamassassin --lint >"$sa_work/lint.log" 2>&1; then
    warn "spamassassin --lint has something to say about the settings in $sa_conf:"
    head -n 10 "$sa_work/lint.log" | sed 's/^/  /'
  fi
  sa_paths_set
  sa_done_with
  return 0
}

# sa_package_instead: the system's package is installed, on a host whose
# release a newer Perl no longer finds, when the release cannot be installed
# again now: maiad does not start without a SpamAssassin. The packages are
# those the release's record has. spamd, which Maia does not use, and which
# Debian's package starts, is on only if it was before the release.
sa_package_instead() {
  _back=$(sed -n 's/^PACKAGES=//p' "$sa_marker" 2>/dev/null)
  _ran=$(sed -n 's/^SPAMD=//p' "$sa_marker" 2>/dev/null)
  sa_work=$(mktemp -d "${sa_tmp:-/tmp}/maia-spamassassin.XXXXXX") || return 1
  # shellcheck disable=SC2086
  sa_step "Installing the system's package of SpamAssassin instead" sa_packages_in ${_back:-$sa_name}
  sa_done_with
  for _u in $(sa_spamd_enabled); do
    case " $_ran " in *" $_u "*) ;; *) sa_spamd_does stop "$_u" ;; esac
  done
  [ -n "$(sa_perl_version)" ]
}

sa_source_install() {
  _ver=$(sa_pin VERSION)
  if [ -n "$(sa_pin PATCH)" ]; then stage "Installing SpamAssassin $(sa_patched) by Maia"; else stage "Installing $(sa_ours)"; fi

  # here already, or a newer release is: the pin of an older source tree
  # does not take a host back (sa_source_current, frontend/sa-pin.sh)
  _have=$(sa_perl_version | cut -d ' ' -f 1)
  if sa_source_here; then
    if [ -x /usr/local/bin/spamassassin ] && sa_source_current; then
      if [ "$_have" = "$(sa_full)" ]; then
        ok "$(sa_ours) is installed already"
      else
        ok "$(sa_ours_here) is installed, which is newer than this source tree's $(sa_full): left as it is"
      fi
      sa_paths_set
      return 0
    fi
    _behind=$(sa_source_behind)
    if [ "$_behind" = tag ]; then
      echo "The SpamAssassin $_have that Maia installed here is built and installed again, with the fixes it has: its version is $(sa_full) then."
    elif [ "$_behind" != release ]; then
      echo "The SpamAssassin $_have that Maia installed here is built and installed again, patched with $(sa_fixes) for $(sa_pin PATCH_REASON)." \
        | fold -s -w 76 | sed 's, *$,,'
    else
      echo "The SpamAssassin that Maia installed here, $_have, moves to $(sa_patched_fixes)."
    fi
  elif sa_package_installed; then
    _pv=$(sa_package_version)
    if sa_package_ahead "$_pv"; then
      ok "the system's package of SpamAssassin, $_pv, is newer than this source tree's $_ver: it stays"
      return 0
    fi
    _others=$(sa_package_needed_by)
    if [ -n "$_others" ]; then
      warn "the system's package of SpamAssassin is needed by other packages installed here:"
      echo "$_others" | sed 's/^/  /'
      echo "  It cannot be removed, so SpamAssassin stays the system's package."
      # shellcheck disable=SC2086
      sa_needed_way "$(echo $_others)" | fold -s -w 76 | sed 's/^/  /; s/ *$//'
      return 1
    fi
    if [ -n "$(sa_packages_locked)" ] && ! sa_unlock_ok; then
      warn "the system's package of SpamAssassin is $(sa_lock_called): it stays."
      warn "A line UPGRADE_UNLOCK in installer.tmpl lets the installer unlock and replace it."
      return 1
    fi
  fi
  sa_source_prepare && sa_source_put && return 0
  if [ -z "$(sa_perl_version)" ]; then sa_package_instead; fi
  return 1
}
