# left.sh: what is not right on this host and is not the upgrade's to change:
# said at its end (upgrade/maia-upgrade.sh, which reads this), with what
# helps, and by ./install --check (upgrade/check.sh). Each function says
# nothing where there is nothing to say; its warn lines say what is wrong,
# and the others what helps.

# filter_left: Postfix here still hands mail to maiad's port on this host,
# which maiad does not serve: the web-only installer set it up so before
# 1.0.6. Mail sent with sendmail (cron's, the system's) waits in Postfix's
# queue. Said, not changed: Postfix is the host's.
filter_left() {
    [ "${role_scan:-0}" = 1 ] && return 0
    command -v postconf >/dev/null 2>&1 || return 0
    _cf=$(postconf -h content_filter 2>/dev/null)
    case "$_cf" in
    *"[127.0.0.1]:10024"*|*"[localhost]:10024"*|*"127.0.0.1:10024"*|*"localhost:10024"*) ;;
    *) return 0 ;;
    esac
    echo
    warn "Postfix here hands mail to maiad ($_cf), but maiad does not scan mail on"
    warn "this host: what is sent with sendmail, such as cron's mail, waits in its queue."
    echo "Where this host has the web interface alone, take the filter out (the web"
    echo "interface sends its own mail through 127.0.0.1:10025, which is not filtered):"
    echo "  ${pf_sbin:+$pf_sbin/}postconf -X content_filter && ${pf_sbin:+$pf_sbin/}postfix reload"
}
# channels_left: a host that scans mail and has no channel of rules added
# (frontend/sa-channels.sh): that there is an option for it
channels_left() {
    [ "$has_scanner" = 1 ] || return 0
    ls "$sa_dir"/maia-channels/*.conf >/dev/null 2>&1 && return 0
    echo
    echo "SpamAssassin can have the KAM rules too: ./install --sa-add-channel=kam (see"
    echo "docs/sa-channels.txt)."
}
# check_left: that there is a check of the whole (upgrade/check.sh), and that it
# sends test messages, on a host that mail goes through
check_left() {
    echo
    echo "./install --check looks over all of this host's Maia Mailguard, now or at any"
    echo "time, and changes nothing (docs/check.txt)."
    [ "$has_scanner" = 1 ] || return 0
    echo "After an upgrade, have it send three test messages through this host too, and"
    echo "say what becomes of them:"
    echo "  ./install --check --mail=you@example.com"
}
# txr_left: TxRep, kept in SQL here, is not right, and was not set right
txr_left() {
    if [ -n "$txr_done" ] || [ -z "$txr_say" ]; then return 0; fi
    echo
    echo "warning: TxRep, SpamAssassin's record of senders, is not right in the database. $txr_say" \
        | fold -s -w 78 | sed 's/ *$//' | while IFS= read -r _l; do warn "${_l#warning: }"; done
    if [ -n "$txr_offer" ]; then
        echo "To set it right, run this upgrade with its questions, which offers it, or"
        echo "unattended with a line TXREP=repair in installer.tmpl. See"
        echo "docs/bayes-txrep-sql.txt."
    else
        echo "docs/bayes-txrep-sql.txt says what helps."
    fi
    return 0
}
# sa_stays_left: SpamAssassin is the system's package still, as another
# package needs it, or it is locked
sa_stays_left() {
    [ -z "$sa_do" ] || return 0
    if [ -n "$sa_needed" ]; then
        warn "SpamAssassin is still $(sa_theirs "$sa_from"): other packages need it ($sa_needed)."
        sa_needed_way "$sa_needed" | fold -s -w 78 | sed 's/ *$//'
    elif [ "$sa_lock_stays" = 1 ]; then
        warn "SpamAssassin is still $(sa_theirs "$sa_from"): its package is $(sa_lock_called)."
        warn "A line UPGRADE_UNLOCK in installer.tmpl lets the upgrade unlock it, and put"
        warn "$(sa_ours) in its place."
    fi
    return 0
}
# sa_left: SpamAssassin here is a release of its own, and the system's
# package is here as well. Said, not changed: something on this host
# installed the package, and the release works.
sa_left() {
    command -v sa_source_here >/dev/null 2>&1 && sa_source_here && sa_package_installed || return 0
    _sn=$(sa_package_needed_by | tr '\n' ' ' | sed 's/ $//')
    echo
    warn "SpamAssassin is installed twice here: $(sa_ours_here),"
    warn "which maiad uses, and the system's package, $(sa_package_version)."
    if [ -n "$_sn" ]; then
        echo "Other packages here need the system's ($_sn), and use that one."
        echo "To have only the system's package:"
        echo "  sh frontend/sa-package-back.sh"
    else
        echo "To keep Maia's alone, run this upgrade with its questions: it offers to"
        echo "remove the package. (Removing it with the package manager would delete the"
        echo "rules of Maia's too on Debian.) To have only the system's package again:"
        echo "  sh frontend/sa-package-back.sh"
    fi
    return 0
}
# cron_left: where this host has Maia's scripts and the web interface, and
# no cron job runs the scripts, as the installers before 1.0.6 left it:
# said, with how to set the jobs up. They run on one host only, the web
# interface's as a rule: a host that only scans is told nothing.
cron_left() {
    [ "$has_scripts" = 1 ] && [ "$has_web" = 1 ] && [ "${found_cron:-0}" = 0 ] || return 0
    echo
    echo "Cron does not run Maia's scripts here ($scripts_dir): the quarantine, the"
    echo "rules and the statistics are kept up to date by them (docs/cronjob.txt)."
    echo "They run on one host only. If no other host runs them, the installer's cron"
    echo "jobs are set up here with:"
    echo "  ./install --cron"
}
# rules_left: nothing on this host fetches SpamAssassin's new rules, or what
# does it leaves maiad with the old ones, and no one was there to be asked
rules_left() {
    [ "$rules_say" != 0 ] || return 0
    echo
    if [ "$rules_say" = 2 ]; then
        warn "SpamAssassin's new rules are fetched here by $rules_by,"
        warn "and maiad is not restarted then: it goes on with the old ones until it is."
        warn "To have it restarted for them, by a line in root's crontab:"
        echo "  sh frontend/sa-nightly.sh"
        return 0
    fi
    warn "Nothing on this host updates SpamAssassin's rules: there is no nightly job for"
    warn "it, by cron or as a timer. To have one, in root's crontab:"
    echo "  sh frontend/sa-nightly.sh"
}
# netbsd_postfix_left: on NetBSD with pkgsrc's Postfix (the installer's
# since 1.0.6), root's PATH finds NetBSD's own postconf, postqueue and
# postfix first, which work on /etc/postfix, not in use: said, so the admin
# runs pkgsrc's by their path (docs/README-netbsd.txt)
netbsd_postfix_left() {
    [ "$OS" = netbsd ] && [ "${pf_sbin:-}" = /usr/pkg/sbin ] || return 0
    echo
    echo "Postfix is pkgsrc's, in /usr/pkg/etc/postfix. root's PATH finds NetBSD's"
    echo "own postconf, postqueue and postfix first, in /usr/sbin, which work on"
    echo "/etc/postfix, not in use: run pkgsrc's by their path, such as"
    echo "  /usr/pkg/sbin/postconf, /usr/pkg/sbin/postqueue -p, /usr/pkg/sbin/postfix reload"
    echo "(docs/README-netbsd.txt)."
}
# imap_left: the web interface checks logins against an IMAP server
# ($auth_method "imap" in config.php), now with Maia's own IMAP client
# (files/composer/net-imap). It connects to the server as a login would, and
# asks with no user name, so no password is sent: when it can not get that
# far (the server can not be reached, its certificate is not accepted, or
# config.php refuses a connection that is not encrypted), every IMAP login
# would fail too, and why is said. Said, not changed: config.php is the
# site's.
imap_left() {
    [ "${has_web:-0}" = 1 ] && [ -f "${web_path:-$web_dir}/config.php" ] || return 0
    [ "$(setting "${web_path:-$web_dir}/config.php" auth_method)" = imap ] || return 0
    php_cli || return 0
    _why=$(cd "${web_path:-$web_dir}" && "$php_bin" -d display_errors=0 -d log_errors=1 -d error_log= -r '
        require "./autoload.php";
        @include "./config.php";
        require_once "Net/IMAP.php";
        if (!defined("Net_IMAP::MSG_DENIED")) {
            exit(0);
        }
        $imap = new Net_IMAP(isset($auth_imap_host) ? $auth_imap_host : "localhost",
                             isset($auth_imap_port) ? $auth_imap_port : 143);
        $r = $imap->login("", "", false, false);
        $imap->disconnect();
        exit(is_object($r) && $r->getMessage() !== Net_IMAP::MSG_DENIED ? 1 : 0);' 2>&1)
    [ $? = 1 ] || return 0
    echo
    warn "The web interface checks logins against IMAP with Maia's own IMAP client now,"
    warn "and it can not log in to the IMAP server config.php names, so every IMAP"
    warn "login fails:"
    echo "$_why" | sed -n 's/^.*Maia IMAP authentication/  Maia IMAP authentication/p' | head -n 3
    echo "Set it right in config.php (its IMAP section, in $cfg_tpl/config.php.tmpl, has"
    echo "the settings: \$auth_imap_tls_ca_file, \$auth_imap_tls_peer_name and the rest;"
    echo "docs/upgrade.txt)."
}
# exchange_left: config.php logs users in with the exchange method, which
# 1.0.6 removed, with PHP's imap extension it needed. It had not worked since
# PHP 7.1 (its login code failed with an ArgumentCountError). Microsoft
# Exchange Server takes IMAP logins, so the imap method does what it was
# for. Said, not changed: config.php is the site's.
exchange_left() {
    [ "${has_web:-0}" = 1 ] && [ -f "${web_path:-$web_dir}/config.php" ] || return 0
    [ "$(setting "${web_path:-$web_dir}/config.php" auth_method)" = exchange ] || return 0
    echo
    warn "config.php logs users in with the exchange method, which this version removed:"
    warn "no one can log in to the web interface until it uses the imap method."
    echo "Exchange Server takes IMAP logins when its IMAP service is on. In"
    echo "${web_path:-$web_dir}/config.php, set"
    echo "  \$auth_method = \"imap\";"
    echo "with \$auth_imap_host and \$auth_imap_port naming the Exchange server (the IMAP"
    echo "section of $cfg_tpl/config.php.tmpl has these and the rest). Its \$auth_exchange_"
    echo "settings can go (docs/upgrade.txt)."
}
# clamd_socket_left: clamd's socket is in a group maiad does not keep, and
# only that group may use it. maiad is started as root and keeps only the
# groups maiad.conf's $daemon_group names, so it cannot reach clamd, and
# every message is scanned by the backup scanner, clamscan, instead. The
# OpenBSD and NetBSD installers before 1.0.6 named _maia alone there. Some
# also had clamd.conf give the socket to the _maia group, which clamd, as
# it makes the socket as ClamAV's account, cannot do: it stays in ClamAV's
# group. Said, not changed: maiad.conf is the site's, clamd.conf ClamAV's.
clamd_socket_left() {
    [ "${has_scanner:-0}" = 1 ] || return 0
    case "$OS" in
    openbsd) _cc=/etc/clamd.conf; _cr="rcctl restart clamd"; _mr="rcctl restart maiad" ;;
    netbsd)  _cc=/usr/pkg/etc/clamd.conf; _cr="/etc/rc.d/clamd restart"; _mr="/etc/rc.d/maiad restart" ;;
    *) return 0 ;;
    esac
    [ -f "$_cc" ] && [ -f "$conf_dir/maiad.conf" ] || return 0
    _sock=$(sed -n 's/^LocalSocket[[:space:]]\{1,\}\([^[:space:]]*\).*/\1/p' "$_cc" | tail -n 1)
    _csg=$(sed -n 's/^LocalSocketGroup[[:space:]]\{1,\}\([^[:space:]]*\).*/\1/p' "$_cc" | tail -n 1)
    _sm=$(sed -n 's/^LocalSocketMode[[:space:]]\{1,\}\([0-7]*\).*/\1/p' "$_cc" | tail -n 1)
    # clamd's account's group: the one it can give the socket to
    _cu=$(sed -n 's/^User[[:space:]]\{1,\}\([^[:space:]]*\).*/\1/p' "$_cc" | tail -n 1)
    [ -n "$_cu" ] || { [ "$OS" = openbsd ] && _cu=_clamav || _cu=clamav; }
    _cg=$(id -gn "$_cu" 2>/dev/null) || return 0
    # the group and mode the socket has, or else will have
    if [ -n "$_sock" ] && [ -S "$_sock" ]; then
        _sg=$(group_of "$_sock"); _sm=$(mode_of "$_sock")
    else
        _sg=$_csg
    fi
    [ -n "$_sg" ] && [ -n "$_sm" ] || return 0
    # every account may use it
    case "$_sm" in *[67]) return 0 ;; esac
    _dg=$(setting "$conf_dir/maiad.conf" daemon_group)
    for _g in $(echo "$_dg" | tr ',' ' '); do
        [ "$_g" = "$_sg" ] && return 0
    done
    _first=$(echo "$_dg" | tr ',' ' ' | awk '{print $1}')
    [ -n "$_first" ] || return 0
    echo
    warn "clamd's socket ($_sock) is in the $_sg group, which maiad does not keep: it"
    warn "runs in the $_dg group alone. It cannot reach clamd, and every message is"
    warn "scanned by the backup scanner, clamscan, which is much slower."
    if [ "$_sg" != "$_cg" ] || [ "$_csg" != "$_cg" ]; then
        echo "clamd makes the socket as $_cu, and can give it to the $_cg group alone:"
        echo "  perl -pi -e 's/^LocalSocketGroup.*/LocalSocketGroup $_cg/' $_cc && $_cr"
    fi
    echo "Have maiad keep the $_cg group too (\$daemon_group in maiad.conf):"
    echo "  perl -pi -e 's/^\\\$daemon_group\\s*=.*/\\\$daemon_group = \\x27$_first $_cg\\x27;/' $conf_dir/maiad.conf && $_mr"
}
# signatures_left: nothing on this host fetches ClamAV's new signatures
# (signatures_find, in upgrade/services.sh). Said, not changed: the upgrade
# starts the service where it is set to start at boot (maia-upgrade.sh); one
# that is not may be so on purpose.
signatures_left() {
    [ "${has_scanner:-0}${role_scan:-0}" = 11 ] || return 0
    signatures_find
    [ -n "$sig_off" ] || return 0
    echo
    if [ "$OS" = linux ] && ! systemctl cat "$sig_off.service" >/dev/null 2>&1; then
        warn "Nothing on this host fetches ClamAV's new signatures: it has no service"
        warn "for that ($sig_off), and no job runs freshclam. Newer viruses"
        warn "are not found."
        echo "Install the service, which some systems have in a package of its own, or have a"
        echo "job run freshclam each day."
        return 0
    fi
    warn "Nothing on this host fetches ClamAV's new signatures: $sig_off"
    warn "does not run, and no job runs freshclam. Newer viruses are not found."
    echo "Have it run, now and after each boot:"
    echo "  $(service_turn_on "$sig_off")"
}
# clamd_left: clamd is set to start at boot, and does not run: the upgrade could
# not start it (maia-upgrade.sh)
clamd_left() {
    [ "${has_scanner:-0}${role_scan:-0}" = 11 ] || return 0
    clamd_find
    [ -n "$clamd_off" ] || return 0
    echo
    warn "$clamd_off, the virus scanner's daemon, does not run. Every"
    warn "message is scanned by clamscan without it, which is much slower."
    if ! signatures_here; then
        echo "It needs ClamAV's signatures, which freshclam fetches. Once they are here:"
    elif [ "$OS" = linux ]; then
        echo "See why (journalctl -u $clamd_off), and start it:"
    else
        echo "See why, in the log that LogFile in clamd.conf names, and start it:"
    fi
    case "$OS" in
    freebsd) echo "  service $clamd_off start" ;;
    openbsd) echo "  rcctl start $clamd_off" ;;
    netbsd) echo "  /etc/rc.d/$clamd_off start" ;;
    *) echo "  systemctl start $clamd_off" ;;
    esac
}
# firewall_left: this host's firewall keeps ports closed that Maia's parts are
# reached on (fw_here, in frontend/firewall.sh). The installers before 1.0.6
# opened some of them in firewalld, and not the one that mail programs send
# through. Said, not changed: they may be closed on purpose.
firewall_left() {
    mkdir -p "$tmp/firewall"
    if [ "$role_mx" = 1 ] && mailboxes_here; then _mb=1; else _mb=0; fi
    if [ "$has_web$role_web" = 11 ]; then _wb=1; else _wb=0; fi
    fw_here "$role_mx" "$_wb" "$_mb" "$tmp/firewall"
    [ -s "$tmp/firewall/out" ] || return 0
    echo
    if [ "$fw_kind" = firewalld-boot ]; then
        warn "firewalld is off now, starts with the next boot, and then keeps these"
        warn "ports closed, which Maia is reached on:"
    else
        warn "$fw_kind on this host keeps ports closed that Maia is reached on:"
    fi
    while IFS='|' read -r _p _s _w; do printf '  %3s/tcp   %s\n' "$_p" "$_w"; done <"$tmp/firewall/out"
    echo "Unless that is on purpose, open them:"
    fw_how_lines "$fw_kind" "$tmp/firewall/out"
}
# size_left: maiad treats mail larger than maia_config.size_limit as
# oversized: it is bounced, or passed on unscanned (oversize_policy). Before
# 1.0.6 a new install set that limit to 1 MB, while Postfix takes 10 MB (its
# own default) or more; a new install sets both to 25 MB now. maiad also
# takes no message larger than the MySQL or MariaDB server's
# max_allowed_packet, less 1024 bytes, as it keeps a quarantined message in
# one row (MariaDB's default is 16 MB). Said where Postfix here takes larger
# mail than maiad, or where the database server is what limits maiad. Not
# changed: the limits are the site's.
size_left() {
    [ "${has_scanner:-0}" = 1 ] && [ -f "${db_conf:-}" ] || return 0
    command -v postconf >/dev/null 2>&1 || return 0
    _pf=$(postconf -h message_size_limit 2>/dev/null)
    case "$_pf" in ''|*[!0-9]*) return 0 ;; esac
    _db=$(perl -MDBI -e '
        our ($dsn, $username, $password); do $ARGV[0];
        my $dbh = DBI->connect($dsn, $username, $password, {PrintError => 0, RaiseError => 0})
            or exit 1;
        my ($limit, $policy) = $dbh->selectrow_array(
            "SELECT size_limit, oversize_policy FROM maia_config WHERE id = 0") or exit 1;
        my $packet = "";
        ($packet) = $dbh->selectrow_array(q{SELECT @@max_allowed_packet})
            if $dsn =~ /^dbi:(mysql|mariadb):/i;
        print join(" ", $limit // "", $policy // "", $packet // ""), "\n";' "$db_conf" 2>/dev/null) || return 0
    set -- $_db
    _limit=${1:-}; _policy=${2:-}; _packet=${3:-}
    case "$_limit" in ''|*[!0-9]*) return 0 ;; esac
    case "$_packet" in *[!0-9]*) _packet= ;; esac
    _takes=$_limit
    if [ -n "$_packet" ] && [ "$_limit" -gt "$_packet" ]; then
        _takes=$((_packet - 1024))
        echo
        warn "maiad takes no message larger than $_takes bytes: the database server's"
        warn "max_allowed_packet, $_packet, is below maiad's size limit, $_limit"
        warn "(maia_config.size_limit)."
        echo "Set max_allowed_packet = 64M on the database server, under [mysqld], and"
        echo "restart it."
    fi
    [ "$_limit" -lt "$_pf" ] || return 0
    case "$_policy" in
    [pP]) _what="passed on unscanned" ;;
    *) _what="bounced" ;;
    esac
    echo
    warn "Postfix here takes messages of up to $_pf bytes (message_size_limit),"
    warn "maiad up to $_takes: those in between are $_what (oversize_policy)."
    echo "A new install sets both to 25 MB. To have maiad take as much as Postfix, set"
    echo "its size limit on the web interface's System Configuration page, or:"
    echo "  UPDATE maia_config SET size_limit = $_pf WHERE id = 0;"
    if [ -n "$_packet" ] && [ "$_pf" -gt "$_packet" ]; then
        echo "with max_allowed_packet on the database server at least $((_pf + 1024)) bytes."
    fi
    return 0
}
# say_web_left: a web interface left as it is, and how it is finished later
say_web_left() {
    if [ -n "$web_held" ]; then
        warn "The web interface in $web_held was left as it is: $web_hold."
        echo "Run the upgrade again once that is solved, and it upgrades the web interface"
        echo "too. If this host does not serve the web interface, it can stay as it is."
    elif [ -n "$left_web" ]; then
        warn "The web interface in $left_web is from before 1.05, and was left as it is."
        echo "Run the upgrade again to upgrade it (it asks), or move it away."
    fi
    return 0
}
