# sa-sql.sh: SpamAssassin's Bayes data and its record of senders (TxRep) in
# Maia's database (docs/bayes-txrep-sql.txt). The work is done by
# frontend/sa-sql.pl; this says what it did as the installers say things.
#
# The installers read it, from the top of the source tree, after
# installer-lib.sh, and call sa_sql_setup once the database is there and
# before maiad starts. The upgrade (upgrade/maia-upgrade.sh) uses
# sa_sql_run for what it offers a host that keeps TxRep in SQL already.
#
# Run by itself, as root, from the top of the source tree,
#
#   sh frontend/sa-sql.sh
#
# it does for a host that has Maia what the installers do for a new one,
# with the database in the host's own maia.conf: for an install whose
# database came later, or one from before Maia set this up. What Bayes had
# learned in files is not carried over: docs/bayes-txrep-sql.txt says how.

sa_sql_alone=0
case "$0" in
*sa-sql.sh)
  sa_sql_alone=1
  _os=$(uname | tr '[:upper:]' '[:lower:]')
  if [ ! -f "$_os/scripts/installer-lib.sh" ] || [ ! -f frontend/sa-sql.pl ]; then
    echo "Run this from the top of the Maia source tree." >&2
    exit 1
  fi
  . "./$_os/scripts/installer-lib.sh"
  ;;
esac

# sa_sql_folder: SpamAssassin's settings folder on this system
sa_sql_folder() {
  case "$(uname -s)" in
  FreeBSD) echo /usr/local/etc/mail/spamassassin ;;
  NetBSD) echo /usr/pkg/etc/spamassassin ;;
  *) echo /etc/mail/spamassassin ;;
  esac
}

# sa_sql_run ACTION [ACCOUNT DIR CONF]: frontend/sa-sql.pl's ACTION, and what
# it has to say, as the installers say it. Its status is sa-sql.pl's.
sa_sql_run() {
  [ -n "${cron_account:-}" ] || cron_values
  _sa_out=$(mktemp /tmp/maia-sa-sql.XXXXXX) || return 1
  # (the tests of a setup have a limit: another session can hold a lock on
  # what they need. What changes records has none.)
  _sa_limit=0
  [ "$1" = setup ] && _sa_limit=120
  behind "SpamAssassin and the database" env PATH="$cron_path:$PATH" \
    perl frontend/sa-sql.pl "$1" --account "${2:-$cron_account}" --dir "${3:-$(sa_sql_folder)}" \
    --conf "${4:-maia.conf}" --limit "$_sa_limit" >"$_sa_out" 2>"$_sa_out.err"
  _sa_status=$?
  while read -r _kind _text; do
    case "$_kind" in
    ok) ok "$_text" ;;
    warn) warn "$_text" ;;
    fail) fail "$_text" ;;
    say) echo "$_text" ;;
    esac
  done <"$_sa_out"
  # (sa-sql.pl says what goes wrong itself: anything here is Perl's own)
  if [ "$_sa_status" != 0 ] && [ ! -s "$_sa_out" ]; then
    warn "frontend/sa-sql.pl stopped with status $_sa_status:"
    head -n 5 "$_sa_out.err" | sed 's/^/  /'
  fi
  rm -f "$_sa_out" "$_sa_out.err"
  return "$_sa_status"
}

# sa_sql_setup: for the installers: both, on a host that has SpamAssassin
# (one with the scanner, or with the maintenance jobs). What does not work
# here is left off, and said: Maia works without.
sa_sql_setup() {
  stage "SpamAssassin's Bayes data and TxRep, in Maia's database"
  sa_sql_run setup
  # (a host that takes over an earlier Maia: before maiad starts)
  . ./frontend/import.sh
  . ./frontend/import-db.sh
  import_before_maiad
  return 0
}

# sa_sql_here: this host keeps SpamAssassin's Bayes data or TxRep in the
# database, as the installers set it up: the maintenance jobs remove what is
# old from both then (cron_block, installer-lib.sh)
sa_sql_here() {
  [ -f "$(sa_sql_folder)/10_maia_bayes.cf" ] || [ -f "$(sa_sql_folder)/10_maia_txrep.cf" ]
}

if [ "$sa_sql_alone" = 1 ]; then
  if [ "$(id -u)" != 0 ]; then
    fail "run this as root"
    exit 1
  fi
  case "$(uname -s)" in
  FreeBSD) _conf=/usr/local/etc/maia-mailguard/maia.conf ;;
  *) _conf=/etc/maia/maia.conf ;;
  esac
  if [ ! -f "$_conf" ]; then
    fail "$_conf is not there: Maia's scripts are not installed on this host"
    exit 1
  fi
  stage "SpamAssassin's Bayes data and TxRep, in Maia's database"
  sa_sql_run setup "" "" "$_conf" || exit 1
  echo
  echo "Restart maiad on this host for it to read the settings. Every host of this"
  echo "Maia Mailguard that scans mail or runs the maintenance jobs needs them: run"
  echo "this on each. The nightly clean-up of old data is one of the maintenance"
  echo "jobs, on the host that runs them (docs/cronjob.txt):"
  echo "  $cron_scripts/maiadbtool.pl --expire-bayes --expire-txrep 120"
fi
