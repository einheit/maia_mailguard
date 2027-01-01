# unfinished.sh: an install that did not come to its end, and one that came
# there with something missing. Read by upgrade_if_installed (installer-lib.sh)
# for every installer, from the top of the source tree.
#
# From an install's first change to its end, /var/backups/maia-install-unfinished
# is on the host. The next run of the installer finds it when that install
# stopped in between (Ctrl-C, a connection that was lost, a reboot, an error):
# what is there then looks like a Maia Mailguard, and upgrading it would
# leave out all that the install had not come to. So the installer says it,
# and offers to start the install again, which goes over what is there
# already. At the end of an install, ./install --check looks it over, and one
# that has a problem says so, exits with status 1, and leaves the file.
#
# The file has a line for each thing that is known of the install:
#
#   STARTED=2026-12-27 14:05      INSTALLER=debian-13
#   STAGE=Installing ClamAV       (one for each stage it came to)
#   DB_MADE=maia                  it made this database, and
#   DB_LOADED=maia                loaded Maia's tables into it
#   DBUSER_MADE=maia              it made this account
#   PACKAGES=yum install -y ...   the system's package program did not do this
#   PARTS=scan web cron mx        what this host is to do
#
# and no password.
install_record=${MAIA_INSTALL_RECORD:-/var/backups/maia-install-unfinished}

# record_has KEY [VALUE]: the record has that line; record_of KEY: its last
# value
record_has() {
  if [ $# = 1 ]; then grep -q "^$1=" "$install_record" 2>/dev/null
  else grep -q -x -F -e "$1=$2" "$install_record" 2>/dev/null; fi
}
record_of() { sed -n "s/^$1=//p" "$install_record" 2>/dev/null | tail -n 1; }
# install_note KEY VALUE: added to the record, while an install goes on
install_note() {
  [ "${MAIA_INSTALL_GOING:-0}" = 1 ] && [ -f "$install_record" ] || return 0
  printf '%s=%s\n' "$1" "$2" >>"$install_record"
}

# install_begins: before an install's first change. What an earlier one that
# did not finish says of the database stays: it made that itself.
install_begins() {
  mkdir -p "$(dirname "$install_record")"
  {
    echo "# An install of Maia Mailguard began on this host, and has not come to its end."
    echo "# ./install offers to start it again (docs/upgrade.txt)."
    echo "STARTED=$(date '+%Y-%m-%d %H:%M')"
    echo "INSTALLER=$(basename "$0" .sh)"
    echo "PARTS=$(install_parts)"
    grep -E '^(DB_MADE|DB_LOADED|DBUSER_MADE)=' "$install_record" 2>/dev/null
  } >"$install_record.new"
  if ! mv -f "$install_record.new" "$install_record"; then
    fail "$install_record cannot be written: nothing was changed"
    exit 1
  fi
  chmod 600 "$install_record"
  MAIA_INSTALL_GOING=1; MAIA_INSTALL_RECORD=$install_record
  export MAIA_INSTALL_GOING MAIA_INSTALL_RECORD
  install_bad=0
  trap install_stopped EXIT
  trap 'exit 130' INT TERM HUP
  # the system's package program, with patience (frontend/patient.sh)
  for _p in apt-get yum dnf pacman pkg pkg_add; do
    command -v "$_p" >/dev/null 2>&1 && PATH=$PWD/frontend/patient/$_p:$PATH
  done
  export PATH
}
# install_stopped: the installer ends, and the install had not
install_stopped() {
  _st=$?
  [ "${MAIA_INSTALL_GOING:-0}" = 1 ] || exit "$_st"
  {
    printf '%sTHE INSTALL DID NOT COME TO ITS END%s\n' "$c_bold" "$c_off"
    echo
    echo "It stopped at: $(record_of STAGE)."
    echo "Run the installer again once what stopped it is put right (above): it says"
    echo "that this one did not finish, and offers to start it again."
  } | banner
  exit "$_st"
}
# install_parts: what this host is to do, of installer.tmpl
install_parts() {
  _ip=
  for _p in scan web cron mx; do if has_part "$_p"; then _ip="$_ip${_ip:+ }$_p"; fi; done
  echo "$_ip"
}
# install_look_at FILE PARTS: ./install --check's report on this host, in
# FILE; its status
install_look_at() {
  MAIA_CHECK_PARTS=$2 MAIA_INSTALL_UNATTENDED=1 MAIA_INSTALL_TTY=0 MAIA_COLOR='' NO_COLOR=1 \
    sh ./upgrade/maia-upgrade.sh --check >"$1" 2>&1
}

# install_left: an install did not finish here, where there is a Maia
# Mailguard. One that all works now is taken for done (its problem was put
# right since), and its record goes.
install_left() {
  [ -f "$install_record" ] || return 1
  _il=$(mktemp /tmp/maia-look.XXXXXX) || return 0
  behind "An install did not finish here: looking at what there is" install_look_at "$_il" "$(record_of PARTS)"
  _ls=$?
  rm -f "$_il"
  [ "$_ls" -le 1 ] || return 0
  rm -f "$install_record"
  return 1
}
# install_left_says: when it began, and how far it came
install_left_says() {
  _is=$(record_of STAGE)
  if record_has ENDED; then
    echo "The install of $(record_of STARTED) ended with something that does not work, and that is still so."
  else
    echo "The install that began here on $(record_of STARTED) did not come to its end${_is:+: it stopped at \"$_is\"}."
  fi
}
# install_left_lately: in the last week. An older one may well be of a host
# that is in use since: starting the install again is not the first choice
# there, as it sets Maia up anew.
install_left_lately() {
  [ -n "$(find "$install_record" -mtime -7 2>/dev/null)" ]
}
# install_again: it is started again: what it writes over is kept
install_again() {
  MAIA_INSTALL_AGAIN=1
  export MAIA_INSTALL_AGAIN
  _ik=/var/backups/maia-before-install-$(date +%Y%m%d-%H%M%S)
  for _f in "$(maia_conf_dir)" /var/www/html/maia/config.php /var/www/maia/config.php \
      /usr/local/www/maia-mailguard/config.php; do
    [ -e "$_f" ] || continue
    if ! { mkdir -p "$_ik$(dirname "$_f")" && chmod 700 "$_ik" && cp -Rp "$_f" "$_ik$_f"; }; then
      fail "$_f could not be copied to $_ik: nothing was changed"
      exit 1
    fi
  done
  [ ! -d "$_ik" ] || echo "Maia's configuration as it is here now is kept in $_ik."
}

# install_look: at the end of an install, before its last words: what was
# installed is looked over, as ./install --check does. Leaves install_bad=1,
# and the problems in $install_bads, when something does not work.
install_look() {
  # (a host that takes over an earlier Maia: the rest of its settings)
  . ./frontend/import.sh
  import_finish
  stage "Looking over what was installed"
  echo "(this takes half a minute or so)"
  _il=$(mktemp /tmp/maia-look.XXXXXX) || return 0
  install_bads=$_il.bad
  behind "Looking over what was installed" install_look_at "$_il" "$(install_parts)"
  _ls=$?
  # the problems and warnings with all of their text, from the report itself:
  # its short list at the end cuts them (not that there is no administrator
  # yet, which the last words are about)
  awk -v bad="$install_bads" '
    /^==> What wants a look/ { exit }
    /^==> / { kind = ""; next }
    /^  (ok|warning|problem|--) / {
      kind = $1
      if (/has no administrator yet/) kind = ""
      $1 = ""; sub(/^ +/, "")
      if (kind == "problem") print "- " $0 >bad
      if (kind == "warning") print "- " $0
      next
    }
    /^            / {
      if (kind == "problem") print "  " substr($0, 13) >bad
      if (kind == "warning") print "  " substr($0, 13)
      next
    }
    { kind = "" }' "$_il" >"$_il.warn"
  case "$_ls" in
  0 | 1)
    ok "it works: no problem was found (./install --check looks again at any time)"
    if [ -s "$_il.warn" ]; then
      echo "Worth a look:"
      sed 's/^/  /' "$_il.warn"
    fi
    ;;
  2)
    install_bad=1
    fail "something does not work:"
    sed 's/^/  /' "$install_bads"
    ;;
  *)
    install_bad=1
    echo "- there is no Maia Mailguard here that could be looked over" >"$install_bads"
    fail "there is no Maia Mailguard here that could be looked over:"
    tail -n 5 "$_il" | sed 's/^/  /'
    ;;
  esac
  rm -f "$_il" "$_il.warn"
}
# install_words: the title over the last words
install_words() {
  if [ "${install_bad:-0}" = 0 ]; then stage "The install is done. What to do next:"
  else stage "The install is not complete (the end of this says what is wrong). What to do next:"; fi
  import_words
}
# install_ends: the very end. With a problem, that is the last thing said, and
# the status is 1.
install_ends() {
  MAIA_INSTALL_GOING=0
  if [ "${install_bad:-0}" = 0 ]; then
    rm -f "$install_record" "${install_bads:-}"
    return 0
  fi
  echo "ENDED=$(date '+%Y-%m-%d %H:%M')" >>"$install_record"
  {
    printf '%sTHE INSTALL IS NOT COMPLETE: something does not work%s\n' "$c_bold" "$c_off"
    echo
    cat "$install_bads"
    if record_has PACKAGES; then
      echo
      echo "The system's package program did not do these, asked twice:"
      sed -n 's/^PACKAGES=/  /p' "$install_record" | sort -u | fold -s -w 68
    fi
    echo
    echo "Once that is put right: ./install --check looks again, and ./install offers"
    echo "to start the install again, which goes over what is here already."
  } | banner
  rm -f "$install_bads"
  exit 1
}
