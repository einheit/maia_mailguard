# sa-plugins.sh: SpamAssassin's plugins that FreeBSD's package of it has off,
# and that Maia uses. Read from the top of the source tree, after
# installer-lib.sh and sa-pin.sh, by mail-dmarc.sh, freebsd/scripts/
# scanner-packages.sh and the upgrade.
#
# SpamAssassin comes with the DMARC and Razor plugins on. In FreeBSD's package
# their lines in v400.pre and v310.pre are comments, unless it was built with
# its DMARC and RAZOR options, which are off by default. So Mail::DMARC and
# razor-agents, which Maia's installer brings, did nothing there.

sa_plugin_note='# (put on by Maia Mailguard: a comment in the package of SpamAssassin)'

# sa_plugin_off PLUGIN FILE: the plugin is off on this host as FreeBSD's
# package has it: its line in FILE is that comment, and no other file loads
# it. (One that the installer has put on, and someone turned off again since,
# stays off: the line above it says that the installer was here.)
# shellcheck disable=SC2154
sa_plugin_off() {
  [ "$sa_pm" = pkg ] || return 1
  _pre=$(sa_confdir)/$2
  _line="loadplugin Mail::SpamAssassin::Plugin::$1"
  grep -q "^# $_line\$" "$_pre" 2>/dev/null || return 1
  if grep -A 1 -x -F "$sa_plugin_note" "$_pre" | grep -q "$_line\$"; then return 1; fi
  ! cat "${_pre%/*}"/*.pre "${_pre%/*}"/*.cf 2>/dev/null | grep -q "^[[:space:]]*$_line\$"
}

# sa_plugin_on PLUGIN FILE NAME: it is put on
sa_plugin_on() {
  _pre=$(sa_confdir)/$2
  _new=$(awk -v note="$sa_plugin_note" -v line="loadplugin Mail::SpamAssassin::Plugin::$1" \
      '$0 == "# " line { print note; print line; next } { print }' "$_pre")
  if [ -n "$_new" ] && printf '%s\n' "$_new" >"$_pre" && ! sa_plugin_off "$1" "$2"; then
    ok "SpamAssassin's $3 plugin is on, in $_pre"
  else
    warn "SpamAssassin's $3 plugin could not be put on in $_pre"
  fi
}

# sa_razor_on: Razor's plugin is put on where it is off as above, and
# razor-agents is here
sa_razor_on() {
  if sa_plugin_off Razor2 v310.pre && perl -MRazor2::Client::Agent -e 1 >/dev/null 2>&1; then
    sa_plugin_on Razor2 v310.pre Razor
  fi
}
