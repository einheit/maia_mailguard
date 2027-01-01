# services.sh: the services beside maiad on this host: which run, which are
# set to start at boot, and what fetches ClamAV's new signatures; and whether
# mail programs read mail here. Read by the upgrade (maia-upgrade.sh), which
# starts freshclam's service, and clamd's, where it is set to start at boot and
# does not run, and by ./install --check (check.sh). $OS is the system, as maia-upgrade.sh
# has it; job_files is in roles.sh.

# service_runs SERVICE, service_boots SERVICE: it runs; and it is set to start
# at boot (on Linux, or something that is does start it: a socket, another
# service)
service_runs() {
    case "$OS" in
    freebsd) service "$1" onestatus ;;
    openbsd) rcctl check "$1" ;;
    netbsd) [ -x "/etc/rc.d/$1" ] && "/etc/rc.d/$1" onestatus ;;
    *) systemctl -q is-active "$1.service" ;;
    esac >/dev/null 2>&1 </dev/null
}
service_boots() {
    case "$OS" in
    freebsd) service "$1" enabled ;;
    openbsd) rcctl ls on | grep -q -x -e "$1" ;;
    netbsd) ( . /etc/rc.subr; load_rc_config "$1"; checkyesno "$1" ) ;;
    *) systemctl -q is-enabled "$1.service" || systemctl show -p WantedBy -p RequiredBy -p TriggeredBy "$1.service" | grep -q '=.' ;;
    esac >/dev/null 2>&1 </dev/null
}
# service_start SERVICE: one that is set to start at boot is started
service_start() {
    case "$OS" in
    freebsd) service "$1" start ;;
    openbsd) rcctl start "$1" ;;
    netbsd) "/etc/rc.d/$1" start ;;
    *) systemctl start "$1.service" ;;
    esac </dev/null
}
# service_turn_on SERVICE: the command that sets it to start at boot, and
# starts it
service_turn_on() {
    case "$OS" in
    freebsd) echo "sysrc $( [ "$1" = mysql-server ] && echo mysql || echo "$1" | tr - _ )_enable=YES && service $1 start" ;;
    openbsd) echo "rcctl enable $1 && rcctl start $1" ;;
    netbsd) echo "echo $1=YES >>/etc/rc.conf && /etc/rc.d/$1 start" ;;
    *) echo "systemctl enable --now $1" ;;
    esac
}

# signatures_find: what fetches ClamAV's new signatures on this host:
# sig_service, a service of freshclam's that runs; or sig_job, the job that
# runs it. Where freshclam is here and neither does, sig_off is the service
# that would.
signatures_find() {
    sig_service=; sig_job=; sig_off=
    for _s in clamav-freshclam clamav_freshclam freshclam freshclamd; do
        if service_runs "$_s"; then sig_service=$_s; return 0; fi
    done
    job_files >"$tmp/job-files"
    while IFS='|' read -r _where _f; do
        if grep -v '^[[:space:]]*#' "$_f" 2>/dev/null | grep -q freshclam; then sig_job=$_where; return 0; fi
    done <"$tmp/job-files"
    command -v freshclam >/dev/null 2>&1 || return 0
    case "$OS" in
    freebsd) sig_off=clamav_freshclam; [ -f /usr/local/etc/rc.d/clamav_freshclam ] || sig_off=clamav-freshclam ;;
    openbsd) sig_off=freshclam ;;
    netbsd) sig_off=freshclamd ;;
    *) sig_off=clamav-freshclam ;;
    esac
}

# signatures_here: ClamAV has its signatures, without which clamd does not start
# (in a folder of its own on each system; sig_dirs: others, for the tests)
signatures_here() {
    for _d in ${sig_dirs:-/var/lib/clamav /var/db/clamav /var/clamav}; do
        ls "$_d"/main.c?d "$_d"/daily.c?d >/dev/null 2>&1 && return 0
    done
    return 1
}
# signatures_come: waits until they are here, where freshclam has only begun to
# fetch them: for five minutes at most
signatures_come() {
    _n=0
    until signatures_here; do
        [ "$_n" -lt "${sig_tries:-150}" ] || return 1
        sleep 2
        _n=$((_n + 1))
    done
}
# clamd_find: clamd_off, the virus scanner's daemon, where it is set to start at
# boot and does not run; nothing where one runs, or none is set to start
clamd_find() {
    clamd_off=
    for _s in clamav-daemon clamd@scan clamd clamav_clamd clamav-clamd; do
        if service_runs "$_s"; then clamd_off=; return 0; fi
        [ -n "$clamd_off" ] || ! service_boots "$_s" || clamd_off=$_s
    done
}

# mailboxes_here: mail programs read their mail on this host: its Dovecot is
# the installer's, or the one that Postfix here asks about logins
mailboxes_here() {
    _dc=$(dovecot_conf_dir)/dovecot.conf
    [ -f "$_dc" ] && command -v dovecot >/dev/null 2>&1 || return 1
    grep -q "^# Written by Maia's installer" "$_dc" && return 0
    [ "$role_mx" = 1 ] && [ "$(postconf -h smtpd_sasl_type 2>/dev/null)" = dovecot ]
}
