#!/bin/sh
# maia-upgrade.sh: upgrades the Maia Mailguard install on this host (1.05 or
# later) to the version in this source tree. See docs/upgrade.txt.
#
# The installers run it when they find Maia installed already, instead of
# installing over it. It can also be run by itself, as root, from the top of
# the source tree:
#
#   sh upgrade/maia-upgrade.sh              upgrade, after asking
#   sh upgrade/maia-upgrade.sh --installed  only say whether Maia is installed
#                                           here: exit 0 if it is, 1 if not
#   sh upgrade/maia-upgrade.sh --show-roles only show the roles found on this
#                                           host: mail server, scanner, web
#                                           interface, database, maintenance
#                                           jobs (./install --show-roles, and
#                                           the installer's first screen)
#   sh upgrade/maia-upgrade.sh --check      only look over what is here, and
#                                           say what is wrong and what helps
#                                           (upgrade/check.sh, ./install
#                                           --check)
#   sh upgrade/maia-upgrade.sh --find       only show where the files of a Linux
#                                           install from before 1.05 seem to be
#   sh upgrade/maia-upgrade.sh --rescue      rescue mode instead, for an installer
#                                           run with --rescue (upgrade/rescue.sh)
#   sh upgrade/maia-upgrade.sh --cron       only set Maia's maintenance jobs up,
#                                           as the installers do, on the one
#                                           host that is to run them: they
#                                           are shown, and it asks first
#                                           (./install --cron)
#
# What it does, in this order:
#
#   1. finds what this host does for Maia, its roles: scan (maiad), web (a
#      web server serves the web interface), cron (cron runs the scripts),
#      and mx (Postfix hands mail to maiad; shown only). It shows them, with
#      the database, and each can be corrected (upgrade/roles.sh). A part
#      that is here but not in use is dormant: it is upgraded, not started;
#   2. asks maiadbtool.pl whether the database has the current layout, and
#      if it has not, stops and offers to upgrade it, with a dump first;
#   3. says what it will do, and asks;
#   4. copies everything it replaces to a dated folder in /var/backups, with
#      a rollback.sh that puts it back;
#   5. replaces maiad, the scripts and the web interface's code. The
#      configuration files are never changed: where this version's defaults
#      differ, its version goes beside them as <file>.pkgnew. The mail
#      templates, themes, maiad's service file and Maia's SpamAssassin files
#      are replaced only when they are as Maia shipped them
#      (upgrade/shipped-checksums.txt); one changed on this host is kept,
#      with this version beside it as .pkgnew and the difference saved.
#      Files of the web interface that an earlier version had and this one
#      has not move to the backup folder (upgrade/old-files.sh);
#   6. starts maiad if this host scans mail, checks that it answers, runs
#      configtest.pl and sums up.
#
# What this version needs that is missing here (configtest.pl and
# admin/configtest.php say what) is installed first, the way this system's
# installer installs it: upgrade/requirements.sh. The daemon account and its
# home stay as they are.
#
# A web interface whose config.php is from before 1.05 is upgraded, with its
# config.php converted (upgrade/convert-config.php): in its own folder for an
# install of 1.05 or later, in a new folder at the same place for one laid
# out before 1.05, and where a new install puts it for the FreeBSD package's.
#
# Maia 1.0.4 from the FreeBSD package (security/maia) is upgraded too, with
# more to it: the package is saved and removed, the packages it depends on are
# kept, the packages this version needs are installed, and its files move to
# this version's places, with links left at the old ones. See
# upgrade/freebsd-package.sh.
#
# So is a Linux install from before 1.05, laid out by hand: each of its paths
# is confirmed first (or given in installer.tmpl), and its files move to
# this version's places, with links left at the old ones; maiad.service takes
# over from its service. See upgrade/linux-legacy.sh.
#
# Unattended (MAIA_INSTALL_UNATTENDED=1): nothing is asked. installer.tmpl
# has to have a line UPGRADE, a line UPGRADE_DB too when the database
# layout needs upgrading, and a line UPGRADE_PACKAGE too for the FreeBSD
# package; without them the upgrade stops having changed nothing. A line
# ROLES= corrects the roles found, and a line OLD_WEB=move or OLD_WEB=upgrade
# moves an unused web interface from before 1.05 to the backup folder, or
# upgrades it.
#
# The upgrade puts the release of SpamAssassin that files/spamassassin.pin
# names in the place of the system's package, as the installers do for a new
# host (frontend/sa-source.sh): it asks, with yes as the answer as it comes;
# unattended, it does so unless there is a line SPAMASSASSIN=package. A host
# that has a release installed this way already moves to the pinned one when
# that is newer, or has fixes the one here lacks, unasked.
set -u

OS=$(uname | tr '[:upper:]' '[:lower:]')
if [ ! -f "${OS}/scripts/installer-lib.sh" ] || [ ! -f upgrade/shipped-checksums.txt ]; then
    echo "Run this from the top of the Maia source tree." >&2
    exit 1
fi
. "./${OS}/scripts/installer-lib.sh"

# Where an install has its files, and where they come from in the tree.
case "$OS" in
linux)
    conf_dir=/etc/maia
    scripts_dir=/var/lib/maia/scripts
    templates_dir=/var/lib/maia/templates
    web_dir=/var/www/html/maia
    service_src=linux/extras/maiad.service
    service_file=/etc/systemd/system/maiad.service
    sa_dir=/etc/mail/spamassassin
    maiad_src=linux/maiad
    # maiad's place before it moved to /usr/local/sbin; now a link there
    maiad_old=/var/lib/maia/maiad
    cfg_tpl=linux/cfg_tpl
    # Arch puts the programs of Perl packages (cpanm, sa-update, sa-learn)
    # in /usr/bin/vendor_perl and the like, where only a login shell's PATH
    # looks: without them here, a Perl module that is missing cannot be
    # installed ("cpanm: command not found")
    if [ -d /usr/bin/vendor_perl ]; then
        PATH=$PATH:/usr/bin/site_perl:/usr/bin/vendor_perl:/usr/bin/core_perl
        export PATH
    fi
    ;;
freebsd)
    conf_dir=/usr/local/etc/maia-mailguard
    scripts_dir=/usr/local/share/maia-mailguard/scripts
    templates_dir=/usr/local/etc/maia-mailguard/templates
    web_dir=/usr/local/www/maia-mailguard
    service_src=freebsd/etc/maiad.rc
    service_file=/usr/local/etc/rc.d/maiad
    sa_dir=/usr/local/etc/mail/spamassassin
    maiad_src=freebsd/sbin/maiad
    maiad_old=
    cfg_tpl=freebsd/cfg_template
    ;;
openbsd)
    # the Linux layout, and the Linux copies of maiad and the scripts
    # (installers/openbsd.sh, docs/README-openbsd.txt)
    conf_dir=/etc/maia
    scripts_dir=/var/lib/maia/scripts
    templates_dir=/var/lib/maia/templates
    web_dir=/var/www/maia
    service_src=openbsd/etc/maiad.rc
    service_file=/etc/rc.d/maiad
    sa_dir=/etc/mail/spamassassin
    maiad_src=linux/maiad
    maiad_old=/var/lib/maia/maiad
    cfg_tpl=openbsd/cfg_tpl
    ;;
netbsd)
    # the Linux layout, and the Linux copies of maiad and the scripts,
    # pointed at pkgsrc's Perl (installers/netbsd.sh, docs/README-netbsd.txt)
    conf_dir=/etc/maia
    scripts_dir=/var/lib/maia/scripts
    templates_dir=/var/lib/maia/templates
    web_dir=/var/www/maia
    service_src=netbsd/etc/maiad.rc
    service_file=/etc/rc.d/maiad
    sa_dir=/usr/pkg/etc/spamassassin
    maiad_src=linux/maiad
    maiad_old=/var/lib/maia/maiad
    cfg_tpl=netbsd/cfg_tpl
    # pkgsrc's programs, Perl among them
    PATH=/usr/pkg/sbin:/usr/pkg/bin:$PATH
    export PATH
    # Postfix: the one /etc/mailer.conf points the mail programs at, pkgsrc's
    # (the installer's since 1.0.6) or NetBSD's own, in the base system
    # (before). pkgsrc's comes first in PATH even where it is installed but
    # not in use, so postconf and postfix are that one's, by its path.
    case "$(awk '$1 == "sendmail" { print $2; exit }' /etc/mailer.conf 2>/dev/null)" in
    /usr/pkg/*) pf_sbin=/usr/pkg/sbin ;;
    *) pf_sbin=/usr/sbin ;;
    esac
    if [ -x "$pf_sbin/postconf" ]; then
        postconf() { "$pf_sbin/postconf" "$@"; }
        postfix() { "$pf_sbin/postfix" "$@"; }
    fi
    ;;
*)
    fail "no upgrade for $OS"
    exit 1
    ;;
esac
maiad_bin=/usr/local/sbin/maiad
scripts_src=${OS}/maia_scripts
{ [ "$OS" = openbsd ] || [ "$OS" = netbsd ]; } && scripts_src=linux/maia_scripts

# A web interface's config.php from before 1.05, which connects to the
# database with a PEAR DB string ("mysql://user:password@...") in
# $maia_sql_dsn, where one from 1.05 or later has a PDO one ("mysql:host=...")
legacy_web_config() {
    grep -E "^[[:space:]]*[\$]maia_sql_dsn[[:space:]]*=[[:space:]]*['\"][a-z0-9]+://" "$1" >/dev/null 2>&1
}

# What this host has.
has_scanner=0; has_web=0; has_scripts=0
if [ -f "$conf_dir/maiad.conf" ] && { [ -e "$maiad_bin" ] || { [ -n "$maiad_old" ] && [ -e "$maiad_old" ]; }; }; then
    has_scanner=1
fi
# (web_left: a web interface whose config.php is from before 1.05, here or
# where an earlier upgrade recorded that it left one)
web_left=
if [ -f "$web_dir/config.php" ]; then
    if legacy_web_config "$web_dir/config.php"; then web_left=$web_dir; else has_web=1; fi
fi
web_record=$conf_dir/upgrade-web-left
if [ -z "$web_left" ] && [ -f "$web_record" ]; then
    _p=$(head -n 1 "$web_record")
    [ -n "$_p" ] && legacy_web_config "$_p/config.php" && web_left=$_p
fi
[ -d "$scripts_dir" ] && [ -f "$conf_dir/maia.conf" ] && has_scripts=1

# Maia 1.0.4 from the FreeBSD package (security/maia) keeps its files
# elsewhere: upgrade/freebsd-package.sh. old_layout: its configuration
# folder is there (not the link an upgrade leaves).
old_package=0; old_layout=0
if [ "$OS" = freebsd ]; then
    # (pkg -N: without asking to install pkg itself on a system that lacks it)
    if pkg -N >/dev/null 2>&1 && pkg info -e maia; then
        old_package=1
    fi
    if [ -f /usr/local/etc/maia/maiad.conf ] && [ ! -L /usr/local/etc/maia ]; then
        old_layout=1
    fi
fi

# A Linux install from before 1.05: upgrade/linux-legacy.sh
legacy=0
if [ "$OS" = linux ]; then
    . ./upgrade/linux-legacy.sh
    if [ $((has_scanner + has_scripts)) = 0 ] && legacy_present; then
        legacy=1
    fi
fi

installed=0
[ $((has_scanner + has_web + has_scripts + old_package + old_layout + legacy)) -gt 0 ] && installed=1

if [ "${1:-}" = --installed ]; then
    [ "$installed" = 1 ]
    exit $?
fi

# ---------------------------------------------------------------- helpers

# A file's owner and mode, to give the file that replaces it.
if [ "$OS" = freebsd ] || [ "$OS" = openbsd ] || [ "$OS" = netbsd ]; then
    owner_of() { stat -f '%u:%g' "$1"; }
    mode_of()  { stat -f '%Lp' "$1"; }
    user_of()  { stat -f '%Su' "$1"; }
    group_of() { stat -f '%Sg' "$1"; }
else
    owner_of() { stat -c '%u:%g' "$1"; }
    mode_of()  { stat -c '%a' "$1"; }
    user_of()  { stat -c '%U' "$1"; }
    group_of() { stat -c '%G' "$1"; }
fi
sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d ' ' -f 1
    elif [ "$OS" = netbsd ]; then
        # (NetBSD's cksum names its output; Perl's Digest::SHA does not)
        perl -MDigest::SHA -e 'print Digest::SHA->new(256)->addfile($ARGV[0])->hexdigest, "\n"' "$1"
    else
        sha256 -q "$1"
    fi
}
# confirm QUESTION: ask, and succeed on an answer starting with y or Y.
# (--rescue's; the upgrade's own questions: question, in upgrade/ask.sh)
confirm() {
    ask "$1"
    read -r answer || answer=
    case "$answer" in [yY]*) return 0 ;; *) return 1 ;; esac
}
in_tmpl() { [ -f installer.tmpl ] && grep -q "^$1\$" installer.tmpl; }
# setting FILE NAME: a scalar setting in a Perl configuration file.
setting() {
    sed -n "s/^[[:space:]]*\\\$$2[[:space:]]*=[[:space:]]*['\"]\\{0,1\\}\\([^'\";]*\\)['\"]\\{0,1\\}[[:space:]]*;.*/\\1/p" "$1" | tail -n 1
}
# Is maiad running? Is it running now that it was started?
maiad_running() {
    if [ "$OS" = freebsd ]; then
        service maiad onestatus >/dev/null 2>&1
    elif [ "$OS" = openbsd ]; then
        rcctl check maiad >/dev/null 2>&1
    elif [ "$OS" = netbsd ]; then
        # (by its pid file: rc.subr's status says nothing useful for a
        # maiad not set to start)
        _pid=$(cat /var/run/maia/maiad.pid 2>/dev/null)
        [ -n "$_pid" ] && kill -0 "$_pid" 2>/dev/null
    else
        systemctl -q is-active maiad 2>/dev/null
    fi
}
maiad_stop() {
    case "$OS" in
    freebsd) service maiad onestop ;;
    openbsd) rcctl stop maiad ;;
    netbsd) /etc/rc.d/maiad forcestop ;;
    *) systemctl stop maiad ;;
    esac
}
# Is maiad set to start at boot?
maiad_enabled() {
    if [ "$OS" = freebsd ] && [ ! -f /usr/local/etc/rc.d/maiad ]; then
        # (no rc script: the maia package was removed, rc.conf says still)
        case "$(sysrc -n maiad_enable 2>/dev/null)" in
        [Yy][Ee][Ss]|[Tt][Rr][Uu][Ee]|[Oo][Nn]|1) return 0 ;;
        *) return 1 ;;
        esac
    elif [ "$OS" = freebsd ]; then
        service maiad enabled >/dev/null 2>&1
    elif [ "$OS" = openbsd ]; then
        rcctl ls on 2>/dev/null | grep -q -x maiad
    elif [ "$OS" = netbsd ]; then
        ( . /etc/rc.subr; load_rc_config maiad; checkyesno maiad ) >/dev/null 2>&1
    else
        systemctl -q is-enabled maiad 2>/dev/null
    fi
}
maiad_start() {
    case "$OS" in
    freebsd) service maiad onestart ;;
    openbsd) rcctl start maiad ;;
    netbsd) /etc/rc.d/maiad forcestart ;;
    *) systemctl start maiad ;;
    esac
}
# start_again: the daemon stopped for the upgrade starts again, when the
# upgrade stops before replacing it
start_again() {
    [ "$has_scanner" = 1 ] && [ "$scan_running" = 1 ] || return 0
    # (not when pkg has removed the package, rc script and all)
    [ "$OS" = freebsd ] && [ ! -f /usr/local/etc/rc.d/maiad ] && return 0
    if [ "$from_legacy" = 1 ] && [ -n "$lg_service" ]; then
        systemctl start "$lg_service"
    elif [ "$from_legacy" = 1 ]; then
        "$lg_maiad" -c "$lg_maiad_conf"
    else
        maiad_start
    fi
}
# netbsd_rc_conf NAME VALUE: NAME=VALUE in NetBSD's /etc/rc.conf, in place of
# any line that sets it there already; with no VALUE, the line goes
netbsd_rc_conf() {
    grep -v "^$1=" /etc/rc.conf >"$tmp/rc.conf"
    [ -n "${2:-}" ] && echo "$1=$2" >>"$tmp/rc.conf"
    cat "$tmp/rc.conf" >/etc/rc.conf
}
# maiad_set_boot YES|NO: whether maiad starts at boot. On FreeBSD it is set
# in /etc/rc.conf, and what that said is kept for rollback.sh.
rc_conf_before=; enable_change=
maiad_set_boot() {
    make_backup
    if [ "$OS" = freebsd ]; then
        rc_conf_before=$(sysrc -f /etc/rc.conf -n maiad_enable 2>/dev/null)
        sysrc -f /etc/rc.conf maiad_enable="$1" >/dev/null
    elif [ "$OS" = openbsd ]; then
        if [ "$1" = YES ]; then rcctl enable maiad; else rcctl disable maiad; fi
    elif [ "$OS" = netbsd ]; then
        rc_conf_before=$(sed -n 's/^maiad=//p' /etc/rc.conf | tail -n 1)
        netbsd_rc_conf maiad "$1"
    elif [ "$1" = YES ]; then
        systemctl -q enable maiad
    else
        systemctl -q disable maiad
    fi
    if [ "$1" = YES ] && maiad_enabled; then
        ok "maiad is set to start at boot"
    elif [ "$1" = NO ] && ! maiad_enabled; then
        ok "maiad is no longer set to start at boot"
    else
        warn "maiad's start at boot could not be set to $1: another rc.conf file may set maiad_enable"
        return 1
    fi
}
# port_free PORT: nothing listens on the port any more, within 60 seconds
# (a stopped maiad's last processes can hold it while they finish a mail)
port_free() {
    perl -MIO::Socket::INET -e '
        my ($port) = @ARGV;
        for (1 .. 60) {
            my $s = IO::Socket::INET->new(LocalAddr => "127.0.0.1", LocalPort => $port,
                                          Listen => 1, ReuseAddr => 1);
            if ($s) { close($s); exit 0; }
            sleep 1;
        }
        exit 1;' "$1"
}
. ./frontend/maiad-answers.sh

# Everything an upgrade changes is recorded in the backup folder, made when
# the first change is: the files replaced (copied under files/), the files
# that are new, and the .pkgnew files and the differences saved for them.
backup=/var/backups/maia-upgrade-$(date +%Y%m%d-%H%M%S)
backup_made=0
make_backup() {
    [ "$backup_made" = 1 ] && return 0
    mkdir -p "$backup/files" "$backup/diffs" || { fail "could not make $backup"; exit 1; }
    chmod 700 "$backup"
    : >"$backup/replaced.txt"; : >"$backup/new.txt"; : >"$backup/kept.txt"
    backup_made=1
}
# keep_copy FILE: copy FILE, as it is, to the backup folder. When that cannot
# be done (a full disk, say), nothing is put in FILE's place, and the upgrade
# stops: rollback.sh could not put FILE back. (A part of a copy goes: rollback.sh
# would take it for the whole.)
# is_new PATH: this upgrade put it there itself, or a folder that it is in
# (new.txt), and rollback.sh removes it
is_new() {
    _n=$1
    while [ -n "$_n" ] && [ "$_n" != / ]; do
        grep -q -x -F -e "$_n" "$backup/new.txt" 2>/dev/null && return 0
        _n=${_n%/*}
    done
    return 1
}
keep_copy() {
    make_backup
    is_new "$1" && return 0
    # (a file that was changed in this run already: the first copy is the one)
    if [ -e "$backup/files$1" ] || [ -L "$backup/files$1" ]; then return 0; fi
    if mkdir -p "$backup/files$(dirname "$1")" && cp -Pp "$1" "$backup/files$1" \
            && { [ -L "$1" ] || cmp -s "$1" "$backup/files$1"; }; then
        return 0
    fi
    rm -f "$backup/files$1"
    fail "$1 could not be copied to the backup folder, $backup, so it is not replaced$(room_says "$backup")"
    exit 1
}
# keep_all PATH: the same for a file, or a folder with all that is in it.
keep_all() {
    make_backup
    if mkdir -p "$backup/files$(dirname "$1")" && cp -Rp "$1" "$backup/files$1"; then return 0; fi
    rm -rf "${backup:?}/files$1"
    fail "$1 could not be copied to the backup folder, $backup, so it stays as it is$(room_says "$backup")"
    exit 1
}
# room PATH: how many MB are free where PATH is, or is to be
room() {
    _rp=$1
    while [ ! -d "$_rp" ]; do _rp=$(dirname "$_rp"); done
    df -kP "$_rp" 2>/dev/null | awk 'NR == 2 { printf "%d\n", $4 / 1024 }'
}
# room_says PATH: for a message, when there is next to none
room_says() {
    _rm=$(room "$1")
    case "$_rm" in '' | *[!0-9]*) return 0 ;; esac
    [ "$_rm" -ge 5 ] || echo ": the disk is full"
}
# room_check: before anything changes: there is room for the copies, and for
# this version's files. (What packages take, pkg and its kind look at.)
room_need=50
room_check() {
    for _rc in "$(dirname "$backup")" "$(dirname "$maiad_bin")" "$scripts_dir" "${web_dir:-}"; do
        [ -n "$_rc" ] || continue
        _rm=$(room "$_rc")
        case "$_rm" in '' | *[!0-9]*) continue ;; esac
        if [ "$_rm" -lt "$room_need" ]; then
            fail "there are $_rm MB free where $_rc is, and the upgrade wants $room_need, for the copies of"
            fail "what it replaces and for this version's files: $nothing"
            exit 1
        fi
    done
}
# make_dirs DIR: makes DIR and any folder above it that is missing, each with
# the owner and mode of the one it is in, and records them as new.
make_dirs() {
    [ -d "$1" ] && return 0
    make_dirs "$(dirname "$1")"
    mkdir "$1" && chown "$(owner_of "$(dirname "$1")")" "$1" && chmod "$(mode_of "$(dirname "$1")")" "$1"
    echo "$1" >>"$backup/new.txt"
}
# put SOURCE TARGET: TARGET gets SOURCE's content. An existing TARGET keeps its
# owner and mode; a new one gets the owner of its folder and SOURCE's mode.
# When that cannot be done, TARGET stays as it was, and the upgrade stops.
put() {
    if [ -e "$2" ] && [ ! -L "$2" ]; then
        _owner=$(owner_of "$2"); _mode=$(mode_of "$2")
    else
        _dir=$(dirname "$2")
        make_dirs "$_dir"
        _owner=$(owner_of "$_dir"); _mode=$(mode_of "$1")
    fi
    if cp "$1" "$2.maia-upgrade.$$" && chown "$_owner" "$2.maia-upgrade.$$" \
        && chmod "$_mode" "$2.maia-upgrade.$$" && mv -f "$2.maia-upgrade.$$" "$2"; then return 0; fi
    rm -f "$2.maia-upgrade.$$"
    fail "$2 could not be written$(room_says "$2")"
    exit 1
}
count_replaced=0; count_new=0; count_kept=0; count_pkgnew=0
# program SOURCE TARGET: code; replaced when it differs.
program() {
    if [ ! -e "$2" ]; then
        make_backup
        put "$1" "$2" && echo "$2" >>"$backup/new.txt"
        count_new=$((count_new + 1))
    elif ! cmp -s "$1" "$2"; then
        keep_copy "$2"
        put "$1" "$2" && echo "$2" >>"$backup/replaced.txt"
        count_replaced=$((count_replaced + 1))
    fi
}
# pkgnew SOURCE TARGET: TARGET is kept; SOURCE goes beside it as TARGET.pkgnew,
# unless that is there already, and the difference is saved.
pkgnew() {
    if [ -f "$2.pkgnew" ] && cmp -s "$1" "$2.pkgnew"; then
        echo "$2" >>"$tmp/pending"
        return 0
    fi
    make_backup
    [ -e "$2.pkgnew" ] && keep_copy "$2.pkgnew" && echo "$2.pkgnew" >>"$backup/replaced.txt"
    [ -e "$2.pkgnew" ] || echo "$2.pkgnew" >>"$backup/new.txt"
    _owner=$(owner_of "$2"); _mode=$(mode_of "$2")
    cp "$1" "$2.pkgnew" && chown "$_owner" "$2.pkgnew" && chmod "$_mode" "$2.pkgnew"
    mkdir -p "$backup/diffs$(dirname "$2")"
    diff -u "$2" "$2.pkgnew" >"$backup/diffs$2.diff"
    echo "$2" >>"$backup/kept.txt"
    count_pkgnew=$((count_pkgnew + 1))
}
# shipped SOURCE TARGET TREEPATH: replaced only when it is a version Maia
# shipped as TREEPATH; one changed on this host is kept, with a .pkgnew.
shipped() {
    if [ ! -e "$2" ] || cmp -s "$1" "$2"; then
        program "$1" "$2"
    elif grep -q "^$(sha256_of "$2") $3\$" upgrade/shipped-checksums.txt; then
        program "$1" "$2"
    else
        pkgnew "$1" "$2"
        count_kept=$((count_kept + 1))
    fi
}
# removed_theme_ours DIR NAME: DIR, a theme folder this version does not have,
# is as Maia shipped it as php/themes/NAME and no one has used it here:
# every file in it is a version Maia shipped there, and nothing has been
# compiled in it (Smarty compiles a theme's templates when a page is shown
# with it, and the upgrade empties compiled/ each time).
removed_theme_ours() {
    [ -n "$(find "$1/compiled" -type f 2>/dev/null | head -n 1)" ] && return 1
    [ -n "$(find "$1" ! -type f ! -type d | head -n 1)" ] && return 1
    ( cd "$1" && find . -type f ! -path './compiled/*' ) | sed 's|^\./||' >"$tmp/theme-files"
    [ -s "$tmp/theme-files" ] || return 1
    while read -r _f; do
        grep -q -x -F "$(sha256_of "$1/$_f") php/themes/$2/$_f" upgrade/shipped-checksums.txt || return 1
    done <"$tmp/theme-files"
    return 0
}
# config TEMPLATE TARGET: a configuration file, brought up to date, or this
# version's beside it as .pkgnew
. ./upgrade/conf-update.sh
# the names of the accounts: the whole address, or the part before the @
. ./upgrade/account-names.sh

# The configuration files hold the database password. The installers before
# 1.0.6 copied them with root's umask, so every account could read them; they
# install them root's now, readable by the group that needs them, mode 640.
# others_read FILE: every account can read FILE.
others_read() {
    [ -e "$1" ] || return 1
    case "$(mode_of "$1")" in
    *[4567]) return 0 ;;
    esac
    return 1
}
# web_group DIR: the group PHP reads the web interface in DIR as. PHP writes
# to the folders it compiles the themes in, so it owns them (apache, http) or
# is in their group (www-data, www): the web server group that is their group,
# or their owner's.
web_group() {
    _c=$(ls -d "$1"/themes/*/compiled 2>/dev/null | head -n 1)
    [ -n "$_c" ] || return 1
    for _g in "$(group_of "$_c")" "$(id -gn "$(user_of "$_c")" 2>/dev/null)"; do
        case " www-data apache http www nginx " in
        *" $_g "*) echo "$_g"; return 0 ;;
        esac
    done
    return 1
}
# tighten FILE GROUP: FILE, and its .pkgnew, made root:GROUP, mode 640, where
# every account can read them; their owner and mode before go in modes.txt,
# for rollback.sh
count_tightened=0
tighten() {
    for _f in "$1" "$1.pkgnew"; do
        others_read "$_f" || continue
        make_backup
        echo "$(mode_of "$_f") $(owner_of "$_f") $_f" >>"$backup/modes.txt"
        if chown "root:$2" "$_f" && chmod 640 "$_f"; then
            ok "$_f is root:$2, mode 640 now: every account here could read it"
            count_tightened=$((count_tightened + 1))
        else
            warn "$_f could not be made root:$2, mode 640"
        fi
    done
}

# clamd_reach: on FreeBSD, maiad's work folder ($TEMPBASE) put in ClamAV's
# group, where clamd's account cannot read it. FreeBSD gives a new folder its
# parent's group, and maiad makes its folders readable by their group only,
# so clamd reads what maiad unpacks there through that group. Installs before
# 1.0.6 had the folder in maiad's own group, which clamd could not read:
# every message was scanned by the backup scanner, clamscan, instead.
clamd_reach() {
    _cu=$(sed -n 's/^User[[:space:]]\{1,\}\([^[:space:]]*\).*/\1/p' /usr/local/etc/clamd.conf 2>/dev/null | tail -n 1)
    [ -n "$_cu" ] || _cu=clamav
    # no ClamAV here
    id "$_cu" >/dev/null 2>&1 || return 0
    _home=$(setting "$conf_dir/maiad.conf" MYHOME)
    _tb=$(setting "$conf_dir/maiad.conf" TEMPBASE | sed "s|[$]MYHOME|$_home|")
    [ -n "$_tb" ] || _tb=$_home/tmp
    [ -d "$_tb" ] || return 0
    _tg=$(group_of "$_tb")
    # clamd's account can read it already
    id -Gn "$_cu" | tr ' ' '\n' | grep -q -x "$_tg" && return 0
    _cg=$(id -gn "$_cu")
    make_backup
    echo "$(mode_of "$_tb") $(owner_of "$_tb") $_tb" >>"$backup/modes.txt"
    if chgrp "$_cg" "$_tb"; then
        ok "$_tb is in the $_cg group now: clamd can read the mail maiad unpacks there"
    else
        warn "$_tb could not be put in the $_cg group: clamd cannot read the mail maiad"
        warn "unpacks there, and every message is scanned by clamscan instead"
    fi
}

# web_alias_maia: on FreeBSD, the web interface at http://HOST/maia/, as on
# the other platforms, through an Alias in Apache's Includes/maia.conf. The
# installers before 1.0.6 made a link to its directory in Apache's document
# root instead, maia-mailguard, and the address with it: the Alias is added,
# the link goes, and an Includes/php.conf that names the link is replaced
# with this version's. rollback.sh puts all three back as they were.
web_alias_maia() {
    _inc=/usr/local/etc/apache24/Includes
    _wd=/usr/local/www/apache24/data
    [ -d "$_inc" ] || return 0
    [ -f "$_inc/maia.conf" ] && return 0
    . ./freebsd/scripts/web-packages.sh
    # (an Alias for /maia that is there already, as the maia package's
    # message said to make one, is the site's: left as it is)
    _oa=$(apache_other_alias)
    if [ -n "$_oa" ]; then
        echo "The web interface: /maia is an Alias already, in $(echo $_oa), which is left as it is."
        return 0
    fi
    make_backup
    put freebsd/etc/maia.conf "$_inc/maia.conf" && echo "$_inc/maia.conf" >>"$backup/new.txt"
    [ "$web_path" = /usr/local/www/maia-mailguard ] \
        || sed -i '' "s|/usr/local/www/maia-mailguard|$web_path|g" "$_inc/maia.conf"
    if [ -L "$_wd/maia-mailguard" ] && [ "$(real_dir "$_wd/maia-mailguard")" = "$(real_dir "$web_path")" ]; then
        keep_copy "$_wd/maia-mailguard"
        rm -f "$_wd/maia-mailguard"
    fi
    if [ -f "$_inc/php.conf" ] && grep -q 'apache24/data/maia-mailguard"' "$_inc/php.conf"; then
        keep_copy "$_inc/php.conf"
        put freebsd/etc/php.conf "$_inc/php.conf" && echo "$_inc/php.conf" >>"$backup/replaced.txt"
    fi
    ok "the web interface is at http://HOST/maia/ now, as on the other platforms: an Alias"
    ok "in $_inc/maia.conf (it was at /maia-mailguard/, through a link)"
    if [ -e "$_wd/maia" ] || [ -L "$_wd/maia" ]; then
        warn "$_wd/maia is no longer served: /maia is Maia's web interface now, in"
        warn "$web_path. Move it away if it could be taken for Maia's files."
    fi
    apache_checks
    service apache24 status >/dev/null 2>&1 && service apache24 reload >/dev/null 2>&1
    return 0
}

# rollback_start: how rollback.sh starts what ran before the upgrade, and
# sets it to start at boot as it was
rollback_start() {
    if [ "${from_legacy:-0}" = 1 ] && [ "$has_scanner" = 1 ]; then
        echo 'systemctl disable maiad.service 2>/dev/null'
        if [ -n "$lg_service" ] && [ "$lg_service" != maiad.service ]; then
            [ "$scan_enabled" = 1 ] && echo "systemctl enable $lg_service"
            [ "$was_running" = 1 ] && echo "systemctl start $lg_service"
        elif [ -n "$lg_service" ]; then
            [ "$scan_enabled" = 1 ] && echo 'systemctl enable maiad.service'
            [ "$was_running" = 1 ] && echo 'systemctl start maiad.service'
        elif [ "$scan_running" = 1 ]; then
            echo "$lg_maiad -c $lg_maiad_conf"
        fi
        return 0
    fi
    case "$enable_change$OS" in
    enablelinux)   echo 'systemctl disable maiad' ;;
    disablelinux)  echo 'systemctl enable maiad' ;;
    enableopenbsd)  echo 'rcctl disable maiad' ;;
    disableopenbsd) echo 'rcctl enable maiad' ;;
    *netbsd)
        if [ -n "$enable_change" ]; then
            echo "grep -v '^maiad=' /etc/rc.conf >/etc/rc.conf.rollback"
            [ -n "$rc_conf_before" ] && echo "echo 'maiad=$rc_conf_before' >>/etc/rc.conf.rollback"
            echo 'cat /etc/rc.conf.rollback >/etc/rc.conf && rm -f /etc/rc.conf.rollback'
        fi
        ;;
    *freebsd)
        if [ -n "$enable_change" ] && [ -n "$rc_conf_before" ]; then
            echo "sysrc -f /etc/rc.conf maiad_enable=$rc_conf_before"
        elif [ -n "$enable_change" ]; then
            echo 'sysrc -f /etc/rc.conf -x maiad_enable'
        fi
        ;;
    esac
    if [ "$was_running" = 1 ]; then
        case "$OS" in
        freebsd) echo 'service maiad onestart' ;;
        openbsd) echo 'rcctl start maiad' ;;
        netbsd) echo '/etc/rc.d/maiad forcestart' ;;
        *) echo 'systemctl start maiad' ;;
        esac
    fi
    return 0
}

# write_rollback: the backup folder's rollback.sh, which removes what the
# upgrade added, puts back what it replaced, and the maia package if it was
# removed, and restarts maiad.
write_rollback() {
    # (no case inside $( ) below: OpenBSD's ksh takes a pattern's ")" for
    # the end of the command substitution)
    case "$OS" in
    freebsd) maiad_stop_line='service maiad onestop 2>/dev/null' ;;
    openbsd) maiad_stop_line='rcctl stop maiad 2>/dev/null' ;;
    netbsd) maiad_stop_line='/etc/rc.d/maiad forcestop 2>/dev/null' ;;
    *) maiad_stop_line='systemctl stop maiad 2>/dev/null' ;;
    esac
    cat >"$backup/rollback.sh" <<ROLLBACK
#!/bin/sh
# Puts back what maia-upgrade.sh replaced on $(date '+%Y-%m-%d %H:%M'), and
# removes what it added. Run as root. The database is not touched, but for the
# names of accounts where the upgrade changed those: to undo a layout upgrade,
# restore the dump in this folder, if one was made.
cd "\$(dirname "\$0")" || exit 1
$maiad_stop_line
# the names of the accounts, while maia.conf is still the upgrade's
[ -f account-names.sh ] && { sh ./account-names.sh || names=1; }
# SpamAssassin: the system's package again, if the upgrade put its own
# release in its place (this needs the system's package archive). First, as
# the release's record is among what the upgrade added, and the maia package
# depends on SpamAssassin's
[ -f sa-package-back.sh ] && { sh ./sa-package-back.sh "\$(pwd)/spamassassin" || status=1; }
while read -r f; do
    if [ -d "\$f" ] && [ ! -L "\$f" ]; then rm -rf "\$f"; else rm -f "\$f"; fi
done <new.txt
[ -f moved.txt ] && while read -r f; do
    if [ -e "\$f" ]; then
        echo "\$f is there again: what the upgrade moved from it is left in moved\$f"
    else
        mkdir -p "\$(dirname "\$f")" && mv "moved\$f" "\$f"
    fi
done <moved.txt
( cd files && find . -type f -o -type l ) | sed 's|^\\./|/|' | while read -r f; do
    rm -f "\$f"
    mkdir -p "\$(dirname "\$f")"
    cp -Pp "files\$f" "\$f"
done
# the owner and mode of the configuration files the upgrade made 640
[ -f modes.txt ] && while read -r m o f; do
    [ -e "\$f" ] && chown "\$o" "\$f" && chmod "\$m" "\$f"
done <modes.txt
# the folders of what was copied whole, with their owner and mode, empty
# ones too
[ -f dirs.txt ] && while read -r d; do
    ( cd "files\$d" && find . -type d ) | sed 's|^\\.||' | while read -r sub; do
        mkdir -p "\$d\$sub"
        chown "\$($( [ "$OS" = linux ] && echo "stat -c '%u:%g'" || echo "stat -f '%u:%g'") "files\$d\$sub")" "\$d\$sub"
        chmod "\$($( [ "$OS" = linux ] && echo "stat -c '%a'" || echo "stat -f '%Lp'") "files\$d\$sub")" "\$d\$sub"
    done
done <dirs.txt
# the maia package, if it was removed (-M: what it depends on may be missing)
for p in maia-*.pkg; do
    [ -f "\$p" ] && ! pkg info -e maia && pkg add -M "\$p"
done
# the locks as they were: maia's, and those of the packages the upgrade
# unlocked for pkg install (they stay at the versions pkg installed)
[ -f maia-locked ] && pkg lock -y maia
[ -f maia-lock-added ] && pkg info -e maia && pkg unlock -y maia
[ -f packages-unlocked.txt ] && while read -r p; do
    pkg info -e "\$p" && pkg lock -y "\$p"
done <packages-unlocked.txt
$( [ "$OS" = linux ] && [ "$has_scanner" = 1 ] && echo 'systemctl daemon-reload' )
$( rollback_start )
if [ "\${status:-0}" != 0 ]; then
    echo "put back what the upgrade replaced, but for SpamAssassin: see above"
    exit 1
fi
if [ "\${names:-0}" != 0 ]; then
    echo "put back what the upgrade replaced, but for the names of the accounts: see above"
    exit 1
fi
echo "put back what the upgrade replaced"
ROLLBACK
    chmod 700 "$backup/rollback.sh"
}

tmp=$(mktemp -d) || exit 1
# A stop once the backup folder is made (an error, or Ctrl-C) writes
# rollback.sh there, and says so (the upgrade's end writes it anyway)
on_exit() {
    # stopped half way: what pkg_guard unlocked is locked again, and a lock
    # the upgrade put on maia goes, while the package is still there
    command -v pkg_relock >/dev/null 2>&1 && pkg_relock
    if [ "$backup_made" = 1 ] && [ ! -f "$backup/rollback.sh" ] && [ -f "$backup/maia-lock-added" ] \
            && pkg info -e maia >/dev/null 2>&1; then
        pkg unlock -y maia >/dev/null 2>&1
    fi
    if [ "$backup_made" = 1 ] && [ ! -f "$backup/rollback.sh" ]; then
        write_rollback
        fail "the upgrade stopped before it was done: sh $backup/rollback.sh puts back what it changed"
        if [ "${from_package:-0}" = 1 ] && ! pkg info -e maia >/dev/null 2>&1; then
            if ls "$backup"/maia-*.pkg >/dev/null 2>&1; then
                fail "(the $pkg_label package too: it is saved as $(ls "$backup"/maia-*.pkg))"
            else
                fail "(but not the maia package itself: it was not installed when the upgrade began)"
            fi
        fi
    fi
    # --rescue, stopped while it reinstalled the database server's packages:
    # what kept them from starting it goes (upgrade/rescue.sh)
    [ "${rescue_policy_rc:-0}" = 1 ] && rm -f /usr/sbin/policy-rc.d
    # and the packages it had unlocked, and not locked again yet
    [ -n "${rescue_unlocked:-}" ] && rescue_lock_again
    rm -rf "$tmp"
}
trap on_exit EXIT
trap 'echo; fail "interrupted"; exit 130' INT TERM

# On NetBSD, maiad and the scripts are installed from copies pointed at
# pkgsrc's Perl (netbsd/scripts/pkgsrc-perl.sh), as the installer installs
# them: those are what a host has, and what runs here before the upgrade.
if [ "$OS" = netbsd ]; then
    mkdir -p "$tmp/pkgsrc-perl/scripts"
    cp -p "$maiad_src" "$tmp/pkgsrc-perl/maiad"
    cp -p "$scripts_src"/* "$tmp/pkgsrc-perl/scripts/"
    sh netbsd/scripts/pkgsrc-perl.sh "$tmp/pkgsrc-perl/maiad" "$tmp/pkgsrc-perl/scripts"/*
    maiad_src=$tmp/pkgsrc-perl/maiad
    scripts_src=$tmp/pkgsrc-perl/scripts
fi

# --cron: Maia's maintenance jobs, set up as the installers set them up
# (cron_jobs_setup, in installer-lib.sh): for a host that has the scripts and
# no cron job that runs them, as every install from before 1.0.6 is, or to
# move them here from another host. The account is the one maiad runs as
# here, or this system's for Maia; the scripts are where they are here.
#
# One host only may run them, so it shows which jobs they are, says what
# two hosts with them do, and asks, with no for Enter. Not when they are
# here already, which it says; and not unattended, where --cron is the
# answer.
if [ "${1:-}" = --cron ]; then
    [ "$(id -u)" = 0 ] || { fail "this has to run as root"; exit 1; }
    if [ "$has_scripts" != 1 ]; then
        fail "Maia's scripts are not on this host ($scripts_dir): there is nothing for cron to run"
        exit 1
    fi
    stage "Maia's maintenance jobs"
    _du=$(setting "$conf_dir/maiad.conf" daemon_user 2>/dev/null) || _du=
    id "$_du" >/dev/null 2>&1 || _du=
    cron_values
    [ -n "$_du" ] && cron_account=$_du
    cron_scripts=$scripts_dir
    if cron_lines "$cron_account" | grep -q -e "^[^#]*$cron_scripts/" -e '^# begin_maia_cron'; then
        echo "This host runs them already, from the crontab of $cron_account."
    else
        echo "These go in the crontab of the account $cron_account on this host:"
        echo
        echo "  process-quarantine.pl         every hour    trains Bayes with what users confirmed"
        echo "  stats-snapshot.pl             every hour    the statistics, for the web interface"
        echo "  expire-quarantine-cache.pl    every night   removes old unconfirmed spam"
        echo "  load-sa-rules.pl              every night   SpamAssassin's rules, into the database"
        [ -n "$(cron_block_sql)" ] \
            && echo "  maiadbtool.pl                 every night   removes old Bayes data, and senders not seen"
        echo "  send-quarantine-digests.pl    twice a day   mails each user their quarantine's digest"
        echo "  send-quarantine-reminders.pl  once a week   the reminder mail: commented out, and"
        echo "                                              off until its # is taken away"
        echo
        echo "and sa-update, each night, in root's crontab."
        echo
        echo "${c_warn}ONE host of a Maia Mailguard runs these jobs, and no other.${c_off} With them on"
        echo "two hosts, every user gets each digest and each reminder twice, and the"
        echo "quarantine is worked through twice. If another host runs them now, take"
        echo "them out of its crontab first: the lines between '# begin_maia_cron' and"
        echo "'# end_maia_cron' (docs/cronjob.txt)."
        echo
        if [ "$UNATTENDED" != 1 ]; then
            ask "Set them up on this host? (y/N)"
            read -r answer || answer=
            [ -t 0 ] || echo
            case "$answer" in
            y | Y | yes | Yes | YES) ;;
            *)
                echo "Nothing was changed: the maintenance jobs are not set up on this host."
                exit 1
                ;;
            esac
        fi
    fi
    cron_jobs_setup "$cron_account" "$scripts_dir" || exit 1
    # (sa-update, for the rules load-sa-rules.pl reads; maiad restarted when
    # it fetched new ones, where this host scans)
    if [ "$has_scanner" = 1 ]; then cron_rules_setup restart; else cron_rules_setup; fi
    cron_summary
    exit 0
fi

# --find: what the upgrade would take a Linux install from before 1.05 to
# be, before asking
if [ "${1:-}" = --find ]; then
    [ "$legacy" = 1 ] || { echo "no Linux install from before 1.05 here" >&2; exit 1; }
    legacy_find
    for k in maiad maiad_conf maia_conf scripts templates service web; do
        echo "$k=$(legacy_get "$k")"
    done
    exit 0
fi

# --rescue: rescue mode, for an installer run with --rescue: what Maia has
# here is moved aside and its database cleared, once confirmed, and the
# installer goes on as on a new host (upgrade/rescue.sh)
if [ "${1:-}" = --rescue ]; then
    . ./upgrade/rescue.sh
    # (it ends with exit, always: here, it did not run. OpenBSD's ksh goes
    # on after a syntax error in a file read with ".", and the installer
    # would then install as on a new host, with nothing moved)
    fail "upgrade/rescue.sh did not run to its end: the installer stops here"
    exit 1
fi

# ------------------------------------------------------------ 1. what is here

# (--show-roles: only the roles are shown, once they are found below; what
# is said on the way there goes nowhere, and nothing is asked. --check begins
# the same way.)
show_roles=0; check=0
case "${1:-}" in
--show-roles | --showroles) show_roles=1 ;;
--check) check=1 ;;
esac
[ "$show_roles$check" = 00 ] || exec 3>&1 >/dev/null
stage "Maia Mailguard is installed on this host already"
if [ "$(id -u)" != 0 ]; then
    if [ "$check" = 1 ]; then
        fail "the check has to run as root: it reads what only root can"
        exit 3
    fi
    fail "the upgrade has to run as root"
    exit 1
fi

# Maia 1.0.4 from the FreeBSD package, or what it left in its folders when
# pkg removed it (pkg_gone)
from_package=0; pkg_gone=0
# (files of the site's own in the folders that move, and folders that are not
# Maia's alone)
. ./upgrade/own-files.sh
if [ "$old_package" = 1 ] || [ "$old_layout" = 1 ]; then
    if [ $((has_scanner + has_web + has_scripts)) -gt 0 ]; then
        fail "This host has both Maia 1.0.4 from the package (/usr/local/etc/maia) and"
        fail "Maia 1.05 or later ($conf_dir, $web_dir). Remove the one not in use by"
        fail "hand first: nothing was changed."
        exit 1
    fi
    . ./upgrade/freebsd-package.sh
    from_package=1
    [ "$old_package" = 0 ] && pkg_gone=1
    package_find
    if [ "$pkg_gone" = 1 ]; then
        warn "The maia package is no longer installed, but $pkg_old_conf has its configuration:"
        warn "pkg removed it, maybe when it installed or upgraded other packages. The upgrade"
        warn "carries on from what it left, as it would after removing the package itself."
    else
        echo "This is $(pkg query '%n-%v (%o)' maia), from the FreeBSD package."
    fi
fi

# A Linux install from before 1.05: where its files are, confirmed
from_legacy=0
if [ "$legacy" = 1 ]; then
    from_legacy=1
    echo "Its files are laid out as before 1.05 (Maia 1.0.x or 1.04x)."
    if [ "$UNATTENDED" = 1 ] && [ "$show_roles$check" = 00 ] && ! in_tmpl UPGRADE; then
        fail "unattended install, and installer.tmpl has no line UPGRADE: nothing was changed"
        fail "add a line UPGRADE, and the LEGACY_ paths, to installer.tmpl (see docs/upgrade.txt)"
        exit 1
    fi
    legacy_find
    [ "$show_roles$check" != 00 ] || legacy_confirm
    [ -n "$lg_web" ] && web_left=$lg_web
    lg_user=; lg_group=; lg_pid=; lg_running_pid=
    [ -n "$lg_maiad_conf" ] && legacy_daemon_settings
fi

daemon_user=
if [ "$from_legacy" = 1 ]; then
    daemon_user=$lg_user
    [ -z "$daemon_user" ] && [ -n "$lg_scripts" ] && daemon_user=$(user_of "$lg_scripts")
elif [ "$from_package" = 1 ]; then
    daemon_user=$(setting "$pkg_old_conf/maiad.conf" daemon_user)
elif [ "$has_scanner" = 1 ]; then
    daemon_user=$(setting "$conf_dir/maiad.conf" daemon_user)
fi
if [ -z "$daemon_user" ] && [ "$has_scripts" = 1 ]; then
    daemon_user=$(user_of "$scripts_dir")
fi

# What this host does for Maia: upgrade/roles.sh
. ./upgrade/ask.sh
. ./upgrade/roles.sh
if [ "$from_package" = 1 ]; then
    scan_conf=$pkg_old_conf/maiad.conf; scripts_here=$pkg_old_share/scripts
    web_here=; [ -d "$pkg_old_web" ] && web_here=$pkg_old_web
    db_file=$pkg_old_conf/maia.conf
elif [ "$from_legacy" = 1 ]; then
    scan_conf=$lg_maiad_conf; scripts_here=$lg_scripts; web_here=$lg_web
    db_file=$lg_maia_conf
else
    scan_conf=$conf_dir/maiad.conf; scripts_here=$scripts_dir
    web_here=; [ "$has_web" = 1 ] && web_here=$web_dir
    [ -n "$web_left" ] && web_here=$web_left
    db_file=$conf_dir/maia.conf
fi
for f in "$db_file" "$scan_conf" "${web_here:+$web_here/config.php}"; do
    [ -n "$f" ] && [ -f "$f" ] && { db_file=$f; break; }
done
roles_find
# --show-roles: the five roles, as found here, and no more (why each is
# taken to be so is in the upgrade's own list, roles_confirm's)
if [ "$show_roles" = 1 ]; then
    exec 1>&3
    _row() { printf '  %-20s %s\n' "$1" "$2"; }
    _row "mail server (mx)" "$( [ "$role_mx" = 1 ] && echo yes || echo no)"
    _row "scanner (scan)" "$(role_state scan)"
    _row "web interface" "$(role_state web)"
    if [ -n "$db_file" ] && _db=$(db_describe "$db_file"); then
        case "$_db" in
        *" on localhost"|*" on 127.0.0.1"|*" on ::1") _row database "here: $_db" ;;
        *) _row database "elsewhere: $_db" ;;
        esac
    else
        _row database "unknown: no configuration here names it"
    fi
    _row "maintenance (cron)" "$(role_state cron)"
    case "$(role_state scan) $(role_state web) $(role_state cron)" in
    *dormant*) echo "  (dormant: its files are here, and it is not in use)" ;;
    esac
    [ "$from_package" = 1 ] && echo "  It is Maia 1.0.4, from the FreeBSD package."
    [ "$from_legacy" = 1 ] && echo "  Its files are laid out as before 1.05."
    exit 0
fi
# --check: a report on all of it, and no more: it ends there
if [ "$check" = 1 ]; then
    exec 1>&3
    . ./upgrade/check.sh
    # (OpenBSD's ksh goes on after a syntax error in a file read with ".")
    fail "upgrade/check.sh did not run to its end: not all was checked"
    exit 3
fi
up_menus_find
roles_confirm

if [ "$UNATTENDED" = 1 ] && ! in_tmpl UPGRADE; then
    fail "unattended install, and installer.tmpl has no line UPGRADE: nothing was changed"
    fail "add a line UPGRADE to installer.tmpl to upgrade this install (see docs/upgrade.txt)"
    exit 1
fi
if [ "$UNATTENDED" = 1 ] && [ "$from_package" = 1 ] && ! in_tmpl UPGRADE_PACKAGE; then
    fail "unattended install, and installer.tmpl has no line UPGRADE_PACKAGE: nothing was changed"
    fail "upgrading Maia from the FreeBSD package removes the package: add a line"
    fail "UPGRADE_PACKAGE to installer.tmpl for that (see docs/upgrade.txt)"
    exit 1
fi

if [ "$from_package" = 1 ]; then
    if [ "$role_scan" = 0 ] && [ "$role_cron" = 0 ] && [ "$role_web" = 0 ]; then
        fail "It is not in use here: maiad is not set to start, cron does not run its"
        fail "scripts, and no web server serves its web interface. Nothing was changed;"
        fail "remove the package with pkg delete maia if it is not wanted, or give this"
        fail "host its roles (see docs/upgrade.txt)."
        exit 1
    fi
fi

# A web interface whose config.php is from before 1.05: one in use is
# upgraded, with its config.php converted (upgrade/convert-config.php); an
# unused one is left where it is, moved to the backup folder, or upgraded all
# the same
old_web=
if [ -n "$web_left" ]; then
    old_web=leave
    if [ "$role_web" = 1 ]; then
        old_web=convert
    else
        echo
        warn "The web interface in $web_left has a config.php from before 1.05, and no web server here serves it."
        {
            echo "It is old code, with the database password in its config.php, in a folder a"
            echo "web server could serve. It can be left where it is, moved to the backup"
            echo "folder (rollback.sh would put it back), or upgraded to this version all the"
            echo "same, with its config.php converted."
        } >"$tmp/finding"
        cat "$tmp/finding"
        if [ "$UNATTENDED" = 1 ]; then
            in_tmpl OLD_WEB=move && old_web=move
            in_tmpl OLD_WEB=upgrade && old_web=convert
        elif [ "$up_menus" = 1 ]; then
            { echo "The web interface in $web_left has a config.php from before 1.05, and no web server here serves it."
              cat "$tmp/finding"; } >"$tmp/finding-box"
            old_web=$(sh ./frontend/ask.sh menu "A web interface from before 1.05" "$tmp/finding-box" "What is to be done with it?" leave \
                leave "Leave it where it is" \
                move "Move it to the backup folder" \
                convert "Upgrade it") || up_left
            echo "(answered: $old_web)"
        else
            ask "Leave it where it is (Enter), move it to the backup folder (m), or upgrade it (u)?"
            read -r answer || answer=
            case "$answer" in [mM]*) old_web=move ;; [uU]*) old_web=convert ;; esac
        fi
    fi
fi

# What is converted, and where it goes: a Linux install from before 1.05
# gets this version's web interface at the same place, in a new folder, and
# the package's goes where a new install puts it, with a link left at its old
# place. One of 1.05 or later whose config.php is the older kind keeps its
# folder.
conv_from=; conv_to=; conv_fresh=0
if [ "$old_web" = convert ]; then
    conv_from=$web_left; conv_to=$web_left
    [ "$from_legacy" = 1 ] && conv_fresh=1
elif [ "$from_package" = 1 ] && [ "$role_web" = 1 ]; then
    conv_from=$pkg_old_web; conv_to=$web_dir; conv_fresh=1
fi

# ------------------------------------------------- 2. the database's layout

upgrade_db=0; dump=0; dump_tool=; layout_later=0
# maiadbtool.pl of this version, and the maia.conf it reads; for the package,
# a copy reading the package's, which is where it is until the upgrade
db_conf=$conf_dir/maia.conf
dbtool=$scripts_src/maiadbtool.pl
if [ "$from_package" = 1 ]; then
    db_conf=$pkg_old_conf/maia.conf
elif [ "$from_legacy" = 1 ]; then
    db_conf=$lg_maia_conf
fi
if [ "$from_package" = 1 ] || [ "$from_legacy" = 1 ]; then
    dbtool=$tmp/maiadbtool.pl
    sed "s|$conf_dir/maia.conf|$db_conf|g" "$scripts_src/maiadbtool.pl" >"$dbtool"
fi
# (what this version needs here is found first: maiadbtool.pl may need a
# Perl module that is missing)
# what the upgrade says when it stops: the packages it installed stay
nothing="nothing was changed"

# ---------------------------------------- what this version needs here

# What this version needs that is missing here is installed first, the way
# this system's installer installs it (upgrade/requirements.sh). Without
# that installer, it is listed: an install from before 1.05 then stops, and
# the web interface is left as it is.
. ./upgrade/requirements.sh
# the web interface's files that this version no longer has
. ./upgrade/old-files.sh
packages_find
need_scan=0; need_web=0; need_php=0
# web_hold: why the web interface is left as it is, if it is
web_hold=
: >"$tmp/scan-missing"; : >"$tmp/web-missing"

# (a dormant part is only replaced: nothing is installed for it)
if [ "$from_package" = 0 ] && [ $((has_scanner + has_scripts)) -gt 0 ] && [ $((role_scan + role_cron)) -gt 0 ]; then
    scan_missing "$db_conf"
    if [ -s "$tmp/scan-missing" ] && [ "$pk_scan" = 1 ]; then
        need_scan=1
    elif [ -s "$tmp/scan-missing" ] && [ "$from_legacy" = 1 ]; then
        stage "What this version needs"
        sed 's/^/  /' "$tmp/scan-missing"
        fail "this version needs what is listed above, and $pk_why_not:"
        fail "install it first, then run the upgrade again. Nothing was changed."
        exit 1
    fi
fi

# fresh_start: the service that fetches ClamAV's new signatures, where it is
# set to start at boot, does not run, and no job does its work: it is started.
# (The RHEL family's installers before 1.0.6 set it so and did not start it:
# until the next boot, ClamAV stayed with the signatures of that day.)
. ./upgrade/services.sh
fresh_start=
if [ "$has_scanner$role_scan" = 11 ]; then
    signatures_find
    if [ -n "$sig_off" ] && service_boots "$sig_off"; then fresh_start=$sig_off; fi
fi
# clamd_start: the same of clamd. (Debian's and Ubuntu's installers before 1.0.6
# started it before freshclam had fetched the signatures that it needs, so it
# did not run until the next boot.)
clamd_start=
if [ "$has_scanner$role_scan" = 11 ]; then
    clamd_find
    clamd_start=$clamd_off
fi

# Maia's patched SpamAssassin (files/spamassassin.pin,
# frontend/sa-source.sh). sa_do: switch (the system's package gives way to
# the pinned release), move (a release installed this way gives way to the
# pinned one, which is newer, or the same with fixes that the one here was
# built without; or it has the fixes, and its version does not say so, which is
# asked: sa_behind, from sa_source_behind), again (Perl no longer finds the one that was installed: a
# newer Perl came with the system's updates), new (there is none at all: the
# system's package is installed first, as on a new host, for the Perl modules
# that come with it, and gives way to the pinned release), or nothing. A host
# that has the package, or none, is asked, with yes as the answer as it comes; unattended, that is
# what is done, unless installer.tmpl has SPAMASSASSIN=package. A dormant
# part gets none of them. sa_locked: the packages of it that are locked (pkg
# lock, apt-mark hold), which the package manager would not remove: the yes
# to the upgrade covers unlocking them, and unattended a line UPGRADE_UNLOCK.
# Without that, they stay (sa_lock_stays).
sa_do=; sa_behind=; sa_from=; sa_to=; sa_needed=; sa_done=; sa_second=0; sa_locked=; sa_lock_stays=0
if [ $((has_scanner + has_scripts)) -gt 0 ] && [ $((role_scan + role_cron)) -gt 0 ]; then
    . ./frontend/sa-source.sh
    # (its work folder goes with this script's own, however it ends)
    sa_tmp=$tmp
    if [ "$UNATTENDED" = 1 ] && ! sa_tmpl_check; then
        fail "nothing was changed"
        exit 1
    fi
    if ! sa_source_offered || { [ "$UNATTENDED" = 1 ] && [ "$(tmpl SPAMASSASSIN)" = package ]; }; then
        : # what is here stays
    elif sa_source_here; then
        sa_to=$(sa_full)
        sa_from=$(sa_perl_version | cut -d ' ' -f 1)
        sa_behind=$(sa_source_behind)
        if [ "$sa_behind" = tag ] && [ "$UNATTENDED" != 1 ]; then
            stage "SpamAssassin"
            {
                echo "Maia's patched SpamAssassin on this host, $sa_from, has the fixes that this"
                echo "version of Maia brings, and gives its version as the plain release does. Built"
                echo "again it gives $sa_to: what is here is then known by it, in"
                echo "\"spamassassin -V\", in Maia's own checks and in the headers of a message. It"
                echo "takes a minute or two, and changes nothing else."
            } >"$tmp/finding"
            question yes "SpamAssassin" "Build it again, as $sa_to?" && sa_do=move
        elif [ -n "$sa_behind" ]; then
            sa_do=move
        fi
        # the system's package as well, installed again since: it can go, but
        # not with the package manager alone, which on Debian takes the
        # release's rules along
        if sa_package_installed && [ "$UNATTENDED" != 1 ] && [ -z "$(sa_package_needed_by)" ]; then
            [ "$sa_behind" = tag ] && echo || stage "SpamAssassin"
            sa_locked=$(sa_packages_locked)
            {
                echo "SpamAssassin is installed twice on this host: $(sa_ours_here),"
                echo "which maiad uses, with its programs in /usr/local/bin; and the system's"
                echo "package, $(sa_package_version), whose programs in $sa_pkg_bin use the package's."
                echo "Nothing here needs the package."
                [ -z "$sa_locked" ] || echo "It is $(sa_lock_called): with yes, it is unlocked, to be removed."
            } >"$tmp/finding"
            question yes "SpamAssassin" "Remove the system's package, and keep SpamAssassin's settings and rules?" && sa_second=1
        fi
    elif sa_package_installed; then
        sa_to=$(sa_full)
        sa_from=$(sa_package_version)
        # (Maia 1.0.4's own package needs it too: this upgrade removes that)
        sa_needed=$(sa_package_needed_by | { if [ "$from_package" = 1 ]; then grep -v -x maia; else cat; fi; } \
            | tr '\n' ' ' | sed 's/ $//')
        sa_locked=$(sa_packages_locked)
        if sa_package_ahead "$sa_from"; then
            sa_needed= # the system's package is newer: nothing to say
        elif [ -n "$sa_needed" ]; then
            : # said below: the package cannot be removed
        elif [ -n "$sa_locked" ] && ! sa_unlock_ok; then
            sa_lock_stays=1 # said below too
        elif [ "$UNATTENDED" = 1 ]; then
            sa_do=switch
        else
            stage "SpamAssassin"
            {
                { sa_offer "This host has the system's SpamAssassin" "$sa_from"; echo; } | fold -s -w 78 | sed 's/ *$//'
                echo
                echo "Maia recommends it:"
                echo "  - it is downloaded from Apache, patched and built on this host, and uses the"
                echo "    Perl modules of the system's packages, and the settings SpamAssassin has here"
                echo "  - it takes the place of the system's package of SpamAssassin, which is"
                echo "    removed: the system's updates no longer cover SpamAssassin"
                [ -n "$sa_locked" ] && echo "  - that package is $(sa_lock_called): with yes, the upgrade unlocks" \
                    && echo "    it, to remove it"
                echo "  - a newer one comes with a newer Maia Mailguard: its upgrade installs it"
                echo "With no, the system's package stays, and the system updates it."
            } >"$tmp/finding"
            question yes "SpamAssassin" "$(sa_offer_ask)" && sa_do=switch
        fi
    elif [ -f "$sa_marker" ] && [ -z "$(sa_perl_version)" ]; then
        sa_to=$(sa_full)
        sa_do=again
        # (it is not missing, then: no package of it is installed first)
        scan_missing_but_sa
        [ -s "$tmp/scan-missing" ] || need_scan=0
    elif [ "$need_scan$from_package" != 00 ] && [ -z "$(sa_perl_version)" ]; then
        sa_to=$(sa_full)
        _sap=$(sa_package_version)
        if [ -n "$_sap" ] && sa_package_ahead "$_sap"; then
            : # the package that is installed now is newer
        elif [ "$UNATTENDED" = 1 ]; then
            sa_do=new
        else
            stage "SpamAssassin"
            {
                echo "SpamAssassin is not on this host, and maiad does not start without it."
                echo
                { sa_offer "This system's package is SpamAssassin" "$_sap"; echo; } | fold -s -w 78 | sed 's/ *$//'
                echo
                echo "Maia recommends it:"
                echo "  - it is downloaded from Apache, patched and built on this host, and uses the"
                echo "    Perl modules of the system's packages, and the settings SpamAssassin has here"
                echo "  - the system's updates do not cover it: a newer one comes with a newer Maia"
                echo "    Mailguard, whose upgrade installs it"
                echo "With no, the system's package is installed, and the system updates it."
            } >"$tmp/finding"
            question yes "SpamAssassin" "$(sa_offer_ask)" && sa_do=new
        fi
    fi
fi

# NetBSD 11: Perl's MySQL driver, as Maia's installers built it before, ends
# maiad and the scripts with a segmentation fault at the first value that
# starts with a letter beyond ASCII (mysql_driver_sound, in
# netbsd/scripts/scanner-packages.sh). It is built again.
driver_again=0
if [ "$OS" = netbsd ] && [ $((has_scanner + has_scripts)) -gt 0 ]; then
    mysql_driver_sound || driver_again=1
fi

# TxRep, SpamAssassin's record of senders, on a host that keeps it in SQL
# (frontend/sa-sql.pl, docs/bayes-txrep-sql.txt): SpamAssassin's releases up
# to 4.0.3 can count wrong in it, as they come, and mail is then scored far
# too high or too low. What is here is looked at: whether this SpamAssassin
# counts right as it is set, and how many records have averages that no mail
# can have given (a few can be senders listed by hand). txr_do: lines (the
# settings that make it count right are added, and TxRep starts over: records
# kept by signer do not fit them), over (it starts over alone), or nothing.
# With questions the host is asked; unattended, installer.tmpl's TXREP=repair
# asks for it, and without the line it is only said.
txr_do=; txr_offer=; txr_say=; txr_done=
txr() { sed -n "s/^$1=//p" "$tmp/txrep" | head -n 1; }
if [ $((has_scanner + has_scripts)) -gt 0 ] && [ -d "$sa_dir" ]; then
    . ./frontend/sa-sql.sh
    cron_values
    # (whether SpamAssassin counts right is not tried where the pinned release,
    # which does, goes on this host now. For 30 seconds at most: another
    # session can hold a lock on the table, or the database be busy.)
    _count=
    [ -n "$sa_do" ] && [ -n "$(sa_pin PATCH)" ] && _count=--no-count
    # shellcheck disable=SC2086
    behind "Looking at TxRep, SpamAssassin's record of senders" env PATH="$cron_path:$PATH" \
        perl frontend/sa-sql.pl look --dir "$sa_dir" --account "${daemon_user:-$cron_account}" --limit 30 $_count \
        >"$tmp/txrep" 2>/dev/null
    if [ -n "$(txr late)" ]; then
        echo
        warn "TxRep, SpamAssassin's record of senders, was not looked at: the database did"
        warn "not answer within $(txr late) seconds. It is busy, or another session holds the table."
        echo "The upgrade goes on without that, and changes nothing of TxRep."
    fi
    if [ "$(txr txrep)" = sql ] && [ -n "$(txr rows)" ]; then
        # (the pinned release, where it goes on this host now, has the fix)
        if [ "$(txr counts)" != right ] && ! { [ -n "$sa_do" ] && [ -n "$(sa_pin PATCH)" ]; }; then
            txr_say="SpamAssassin $(txr version) counts wrong in it, as it is set here: $(txr counts)."
            [ "$(txr with_lines)" = right ] && txr_offer=lines
        fi
        if [ "$(txr wrong)" -ge 5 ]; then
            txr_say="${txr_say:+$txr_say }$(txr wrong) of its $(txr rows) records have averages that no mail can have given: mail from those senders is scored far too high or too low."
            : "${txr_offer:=over}"
        fi
    fi
    if [ "$UNATTENDED" = 1 ]; then
        case "$(tmpl TXREP)" in
        repair) txr_do=$txr_offer ;;
        '') ;;
        *) fail "installer.tmpl: TXREP=$(tmpl TXREP), where it can only be repair"; fail "nothing was changed"; exit 1 ;;
        esac
    elif [ -n "$txr_offer" ]; then
        stage "TxRep, SpamAssassin's record of senders"
        {
            echo "TxRep scores mail by what SpamAssassin has seen of its sender before. This host keeps it in SQL. $txr_say" \
                | fold -s -w 78 | sed 's/ *$//'
            echo
            echo "The upgrade can set it right:"
            if [ "$txr_offer" = lines ]; then
                echo "  - the settings with which SpamAssassin counts right are added, in"
                echo "    $sa_dir/10_maia_txrep_counts.cf:"
                echo "    a sender is then known by address and network, not by who signed a message"
            fi
            echo "  - TxRep starts over, and knows its senders again as their mail comes in. A"
            echo "    copy of its records stays in the database. Senders that were listed by"
            echo "    hand (spamassassin --add-addr-to-welcomelist) have to be listed again"
            echo "Every host that shares this database needs it: upgrade each of them."
        } >"$tmp/finding"
        question yes "TxRep, SpamAssassin's record of senders" "Set TxRep right?" && txr_do=$txr_offer
    fi
fi

# SpamAssassin's rules, on a host that scans mail: what fetches new ones here
# each night (frontend/sa-nightly.sh: cron, the daily scripts, systemd's
# timers). An install from before 1.0.6 has nothing for it; and the timer or
# the daily script of the system's package goes with that package, where the
# pinned release takes its place now. rules_do: a line in root's crontab is
# added, which is asked; rules_say: unattended, that nothing does it is said.
# (2 for both: something fetches them, and does not restart maiad, which goes
# on with the old ones)
rules_do=0; rules_say=0
if [ "$has_scanner" = 1 ] && [ "$role_scan" = 1 ] && [ -d "$sa_dir" ]; then
    . ./frontend/sa-channels.sh
    cron_values
    _leaves=
    if [ "$sa_do" = switch ] || [ "$sa_second" = 1 ]; then _leaves=leaving; fi
    if [ -z "$(sa_nightly_by any $_leaves)" ]; then
        if [ "$UNATTENDED" = 1 ]; then
            rules_say=1
        else
            stage "SpamAssassin's rules"
            _by=
            [ -n "$_leaves" ] && _by=$(sa_nightly_by any)
            {
                if [ -n "$_by" ]; then
                    echo "New rules come out on most days. They are fetched here by $_by, which"
                    echo "goes with the system's package of SpamAssassin."
                else
                    echo "New rules come out on most days, and nothing on this host fetches them: no"
                    echo "job that does it is on, in root's crontab or cron's other files, among the"
                    echo "daily scripts, or as a timer."
                fi
                echo "Each host that scans mail needs its own: this is not one of the maintenance"
                echo "jobs, which one host only runs. maiad is restarted when there are new rules."
            } >"$tmp/finding"
            question yes "SpamAssassin's rules" "Update SpamAssassin's rules each night, from root's crontab?" && rules_do=1
        fi
    else
        rules_by=$(sa_reads_unread $_leaves)
        if [ -z "$rules_by" ]; then
            :
        elif [ "$UNATTENDED" = 1 ]; then
            rules_say=2
        else
            stage "SpamAssassin's rules"
            sa_reads_say "$rules_by" >"$tmp/finding"
            question yes "SpamAssassin's rules" "Restart maiad when there are new rules, from root's crontab?" && rules_do=2
        fi
    fi
fi

# The configuration files: settings that are new in this version, and those
# that have no effect any more (upgrade/conf-update.sh). A config.php that is
# converted has this version's settings then.
_wc=
[ "$has_web" = 1 ] && [ -z "$conv_from" ] && _wc=$web_dir/config.php
if [ "$from_package" = 1 ]; then conf_look "$pkg_old_conf/maiad.conf" "$pkg_old_conf/maia.conf" $_wc
elif [ "$from_legacy" = 1 ]; then conf_look "$lg_maiad_conf" "$lg_maia_conf" $_wc
else conf_look "$conf_dir/maiad.conf" "$conf_dir/maia.conf" $_wc; fi
if [ "$UNATTENDED" = 1 ]; then
    case "$(tmpl UPGRADE_CONF)" in
    no) conf_do=0 ;;
    '' | yes) ;;
    *) fail "installer.tmpl: UPGRADE_CONF=$(tmpl UPGRADE_CONF), where it can be yes or no"; fail "nothing was changed"; exit 1 ;;
    esac
elif [ -s "$tmp/conf-list" ]; then
    stage "Maia's configuration files"
    {
        echo "This version has settings that this host's files do not have, or they have some"
        echo "that do nothing any more. The upgrade can bring them up to date:"
        echo
        conf_say
        echo
        echo "What this host set in them stays as it is, and the files as they are now are kept"
        echo "in the backup folder. With no, this version's go beside them as .pkgnew, to be"
        echo "merged by hand."
    } >"$tmp/finding"
    question yes "Maia's configuration files" "Bring them up to date?" || conf_do=0
fi

# convert_now: the config.php the converted web interface will have, made
# in the temporary folder ($web_cfg), or why it can not be ($web_hold)
web_cfg=
convert_now() {
    if ! legacy_web_config "$conv_from/config.php"; then
        # (one that connects as this version does already is kept as it is)
        cp "$conv_from/config.php" "$tmp/config.php.new"
        echo "its config.php connects as this version does already: it is kept as it is" >"$tmp/convert.log"
        web_cfg=$tmp/config.php.new
    elif "$php_bin" upgrade/convert-config.php "$cfg_tpl/config.php.tmpl" "$conv_from/config.php" \
            >"$tmp/config.php.new" 2>"$tmp/convert.log"; then
        web_cfg=$tmp/config.php.new
    else
        web_hold="its config.php could not be converted: $(sed 's/^convert-config.php: //' "$tmp/convert.log")"
    fi
}

web_check=0
if [ -n "$conv_from" ]; then
    web_check=1
elif [ "$has_web" = 1 ] && [ "$role_web" = 1 ]; then
    web_check=1; web_cfg=$web_dir/config.php
fi
if [ "$web_check" = 1 ]; then
    if ! php_cli; then
        if [ "$pk_web" = 1 ]; then
            echo
            warn "PHP's command line is not installed here. The upgrade needs it to check what"
            warn "the web interface needs$( [ -n "$conv_from" ] && echo ', and to convert its config.php')."
            install_it=1
            if [ "$UNATTENDED" != 1 ]; then
                echo "PHP's command line is not installed here. The upgrade needs it to check what the web interface needs$( [ -n "$conv_from" ] && echo ', and to convert its config.php')." >"$tmp/finding-above"
                {
                    echo "The web interface's packages bring it. If they are not installed now, the web"
                    echo "interface is left as it is: run the upgrade again once PHP's command line is"
                    echo "installed, or leave it so if this host does not serve the web interface."
                } >"$tmp/finding"
                question yes "The web interface" "Install the web interface's packages, as installers/$pk_name.sh does?" || install_it=0
            fi
            if [ "$install_it" = 1 ]; then
                need_web=1; need_php=1
            else
                web_hold="PHP's command line is not installed"
            fi
        else
            web_hold="PHP's command line is not installed, and $pk_why_not"
        fi
    else
        [ -n "$conv_from" ] && convert_now
        if [ -z "$web_hold" ]; then
            web_missing "$web_cfg"
            if [ -s "$tmp/web-missing" ] && [ "$pk_web" = 1 ]; then
                need_web=1
            elif [ -s "$tmp/web-missing" ]; then
                web_hold="it needs what is missing, and $pk_why_not"
            fi
        fi
    fi
fi
if [ -n "$web_hold" ] && [ "$from_package" = 1 ] && [ -n "$conv_from" ]; then
    fail "Its web interface, $pkg_old_web, is in use here, and can not be upgraded:"
    fail "$web_hold."
    [ -s "$tmp/web-missing" ] && sed 's/^/  /' "$tmp/web-missing" >&2
    fail "Nothing was changed: removing the package would remove the web interface too."
    exit 1
fi

# ------------------------------------------- the database's layout, checked

# layout_check [first]: whether the database has this version's layout; if
# not, what upgrading it takes, and whether to (upgrade_db, dump, dump_tool)
layout_check() {
    [ -f "$db_conf" ] && [ -f "$dbtool" ] || return 0
    stage "Checking the database's layout"
    behind "Reading the database's layout" perl "$dbtool" --check-layout >"$tmp/layout" 2>&1
    layout=$?
    # 2 is the answer "can be upgraded" only with the report of what that
    # takes: perl itself exits 2 when a module cannot be loaded
    if [ "$layout" = 2 ] && ! grep -q 'upgrade-layout would make these changes' "$tmp/layout"; then
        layout=1
    fi
    # a module it needs is missing (configtest.pl does not check them all),
    # and the installer's package lines install it: checked after them.
    # Perl's own message (@INC, "BEGIN failed") is left out: the module's
    # name is enough.
    if [ "$layout" = 1 ] && [ "${1:-}" = first ] && grep -q "Can't locate" "$tmp/layout" \
            && { [ "$pk_scan" = 1 ] || [ "$from_package" = 1 ]; }; then
        sed -n "s|^Can't locate \([^ ]*\)\.pm .*|\1|p" "$tmp/layout" | head -n 1 \
            | sed 's|/|::|g; s|^|  maiadbtool.pl needs |; s|$|, which is not installed.|'
        warn "maiadbtool.pl needs a Perl module that is missing. The upgrade installs the"
        warn "missing packages first (under \"What the upgrade does\", below), then checks the"
        warn "database's layout, before anything else changes."
        if [ "$from_package" = 0 ] && [ "$need_scan" = 0 ]; then
            need_scan=1
            sed -n "s/^\(Can't locate [^ ]*\).*/maiadbtool.pl: \1/p" "$tmp/layout" | head -n 1 >>"$tmp/scan-missing"
        fi
        layout_later=1
        return 0
    fi
    sed 's/^/  /' "$tmp/layout"
    case "$layout" in
    0)
        ok "the database has the current layout"
        ;;
    2)
        warn "The database's layout has to be upgraded for this version: above is what that takes."
        {
            echo "The layout upgrade (maiadbtool.pl --upgrade-layout) changes the database every"
            echo "host using it shares. Stop maiad, the web interface and the Maia scripts on the"
            echo "other hosts first, and upgrade them to this version too."
        } >"$tmp/finding"
        if [ "$UNATTENDED" = 1 ]; then
            cat "$tmp/finding"
            if ! in_tmpl UPGRADE_DB; then
                fail "unattended install, and installer.tmpl has no line UPGRADE_DB: $nothing"
                exit 1
            fi
        elif { echo "The database's layout has to be upgraded for this version:"; cat "$tmp/layout"; echo; } >"$tmp/finding-above" \
                && ! question no "The database's layout" "Upgrade the database's layout as part of this upgrade?"; then
            fail "the database's layout is not upgraded, so neither is anything else: $nothing"
            exit 1
        fi
        upgrade_db=1
        # a dump first, if this host has the program for it
        driver=$(perl -e 'our $dsn; do $ARGV[0]; print $dsn =~ /^dbi:(\w+):/i ? lc($1) : ""' "$db_conf")
        case "$driver" in
        mysql|mariadb) for t in mariadb-dump mysqldump; do command -v "$t" >/dev/null 2>&1 && { dump_tool=$t; break; }; done ;;
        pg) command -v pg_dump >/dev/null 2>&1 && dump_tool=pg_dump ;;
        esac
        if [ -n "$dump_tool" ]; then
            dump=1
            if [ "$UNATTENDED" != 1 ]; then
                : >"$tmp/finding"
                question yes "The database's layout" "Save a dump of the database, made with $dump_tool, in the backup folder first?" || dump=0
            fi
        else
            warn "There is no ${driver:-database} dump program on this host: back the database up another way before going on."
        fi
        ;;
    *)
        # it could not connect: why, as far as the error says, and where
        # the details are (db_why, in installer-lib.sh)
        if grep -q -e 'DBI connect' -e "Can't connect to the Maia database" "$tmp/layout"; then
            _dberr=$(sed -n 's/^.*DBI connect([^)]*) failed: \(.*\) at .* line [0-9]*\.*$/\1/p' "$tmp/layout" | head -n 1)
            [ -n "$_dberr" ] || _dberr=$(db_try "$db_conf")
            echo
            db_why "$db_conf" "$_dberr"
            echo "The upgrade checks the database's layout before it changes anything, so it"
            echo "needs the database: run it again once maiadbtool.pl can reach it."
        fi
        if ! grep -q -i 'layout' "$tmp/layout" || grep -q 'FATAL ERROR' "$tmp/layout"; then
            fail "maiadbtool.pl could not check the database (above): $nothing."
        else
            fail "The database's layout can not be upgraded to this version's (above): $nothing."
        fi
        exit 1
        ;;
    esac
    return 0
}

room_check
layout_check first
[ "$web_check" = 1 ] && [ -z "$web_hold" ] && [ -n "$web_cfg" ] && names_ask "$web_cfg"

# Mail::DMARC, without which SpamAssassin's DMARC plugin checks nothing
# (frontend/mail-dmarc.sh), and which installers before this version did not
# install; or that plugin, which FreeBSD's package of SpamAssassin has off.
# dmarc_new: the checks come to this host's scanner now; need_dmarc: by
# themselves, as nothing else has the installer's package lines run. It is no
# reason to stop: where pkg would have to remove or change other packages for
# it, it is left out.
dmarc_new=0; need_dmarc=0; dmarc_not=
if [ "$has_scanner$role_scan" = 11 ] && ! mail_dmarc_ready; then
    if [ "$from_package" = 1 ] || [ "$need_scan" = 1 ]; then
        dmarc_new=1
    elif [ "$pk_scan" = 1 ]; then
        dmarc_new=1; need_dmarc=1
        if [ "$OS" = freebsd ] && ! mail_dmarc_here; then
            pkg_plan mail_dmarc_install
            # shellcheck disable=SC2086
            dmarc_not=$(printf '%s\n' $pkg_removes $pkg_plan_locked | sort -u | tr '\n' ' ' | sed 's/ $//')
            [ -z "$dmarc_not" ] || { dmarc_new=0; need_dmarc=0; }
            pkg_removes=; pkg_plan_locked=
        fi
    fi
fi

# Razor's plugin, which FreeBSD's package of SpamAssassin has off as well: it
# is put on where razor-agents is here, or comes with the package lines
razor_new=0
if [ "$has_scanner$role_scan" = 11 ] && sa_plugin_off Razor2 v310.pre \
        && { [ "$from_package" = 1 ] || [ "$need_scan" = 1 ] || perl -MRazor2::Client::Agent -e 1 >/dev/null 2>&1; }; then
    razor_new=1
fi

# On FreeBSD, what pkg would do with the package lines that will run, before
# anything changes: it may remove packages, and leaves locked ones alone
if [ "$OS" = freebsd ]; then
    _fns=
    { [ "$from_package" = 1 ] || [ "$need_scan" = 1 ]; } && _fns=install_scanner_packages
    [ "$need_web" = 1 ] && _fns="$_fns install_web_packages"
    if [ -n "$_fns" ]; then
        stage "What pkg would change"
        # shellcheck disable=SC2086
        pkg_plan $_fns
        pkg_verdict "Nothing was changed"
    fi
fi

# --------------------------------------------------- 3. what will be done

stage "What the upgrade does"
# (what follows goes to a file: with menus, it is the text of the last
# question's box)
{
[ "$from_package" = 1 ] && package_announce && echo
[ "$from_legacy" = 1 ] && legacy_announce && echo
if [ -s "$tmp/scan-missing" ] || [ -s "$tmp/web-missing" ] || [ "$need_php" = 1 ]; then
    warn "This version needs what is missing here:"
    sed 's/^/  /' "$tmp/scan-missing"
    sed 's/^/  the web interface: /' "$tmp/web-missing"
    [ "$need_php" = 1 ] && echo "  PHP's command line, for the upgrade to check the web interface with"
    if [ "$need_scan" = 1 ] || [ "$need_web" = 1 ]; then
        if [ "$OS" = freebsd ] || [ "$OS" = openbsd ] || [ "$OS" = netbsd ]; then
            echo "It is installed first, as $( [ "$OS" = freebsd ] && echo 'the FreeBSD installers install' || echo "installers/$OS.sh installs") it"
            echo "($( [ "$need_scan" = 1 ] && echo "$OS/scripts/scanner-packages.sh")$( [ "$need_scan$need_web" = 11 ] && echo ', ')$( [ "$need_web" = 1 ] && echo "$OS/scripts/web-packages.sh"))."
        else
            echo "It is installed first, as installers/$pk_name.sh installs it (linux/packages/$pk_name.sh:"
            echo "$( [ "$need_scan" = 1 ] && echo 'the Perl modules')$( [ "$need_scan$need_web" = 11 ] && echo ' and ')$( [ "$need_web" = 1 ] && echo "the web interface's packages"))."
        fi
        echo "That can upgrade packages already installed."
    fi
    if [ -s "$tmp/scan-missing" ] && [ "$need_scan" = 0 ]; then
        echo "What maiad and the scripts need is not installed: $pk_why_not."
        echo "Install it by hand; configtest.pl, at the end, lists it again."
    fi
    echo
fi
# (it changes how mail is scored: said before the question)
if [ "$dmarc_new" = 1 ]; then
    if mail_dmarc_here; then
        echo "SpamAssassin's DMARC plugin is off here, as FreeBSD's package has it, and is"
        echo "put on."
    elif [ "$need_dmarc" = 1 ]; then
        echo "Perl's Mail::DMARC is not here, and is installed first."
    fi
    echo "SpamAssassin then checks mail against the DMARC policy of the domain it says"
    echo "it is from. Mail that fails, as forged mail does, scores 1 to 2 points higher"
    echo "than before. Mailing lists and forwarded mail can fail too."
    echo
elif [ -n "$dmarc_not" ]; then
    warn "SpamAssassin's DMARC checks need Perl's Mail::DMARC, and pkg would have to remove"
    warn "or change locked packages for it: $dmarc_not. It is not installed."
    echo
fi
if [ "$razor_new" = 1 ]; then
    echo "SpamAssassin's Razor plugin is off here, as FreeBSD's package has it, and is"
    echo "put on. It asks Razor's servers (outgoing, TCP port 2703) whether others have"
    echo "reported a message as spam: checksums of it are sent, not its text. Mail that"
    echo "is known there scores 1 to 4 points higher than before."
    echo
fi
echo "Maia on this host is upgraded to the version in this source tree:"
if [ "$has_scanner" = 1 ]; then
    if [ "$role_scan" = 1 ]; then
        if [ "$scan_running" = 1 ]; then
            echo "  - maiad is stopped, replaced, and started again"
        else
            echo "  - maiad is replaced, and started (it is not running now)"
        fi
        [ "$scan_enabled" = 0 ] && echo "    It is set to start at boot, as this host scans mail."
        if [ ! -e "$sa_dir/kam_maia_scores.cf" ] && { [ -f "$sa_dir/maia-channels/kam.conf" ] || [ -f "$sa_dir/KAM.cf" ]; }; then
            echo "  - the KAM rules' scores for mail that fails DMARC, 7 and 4 points, are lowered"
            echo "    to 2 and 1.5, in $sa_dir/kam_maia_scores.cf"
        fi
    elif [ "$scan_enabled$scan_running" != 00 ]; then
        echo "  - maiad is stopped and replaced, and not started again: this host does"
        echo "    not scan mail.$( [ "$scan_enabled" = 1 ] && echo ' It is no longer set to start at boot.')"
    else
        echo "  - maiad is replaced, but not started: it is dormant"
    fi
fi
[ "$has_scripts" = 1 ] && echo "  - the scripts in $scripts_dir are replaced$( [ "$role_cron" = 0 ] && echo ' (dormant: cron does not run them)')"
if [ "$has_web" = 1 ] && [ -n "$web_hold" ]; then
    echo "  - the web interface in $web_dir is left as it is: $web_hold"
elif [ "$has_web" = 1 ]; then
    echo "  - the web interface's code in $web_dir is replaced$( [ "$role_web" = 0 ] && echo ' (dormant)')"
fi
if [ "$web_check" = 1 ] && [ -z "$web_hold" ] && ! composer_current; then
    echo "  - the PEAR modules the web interface loads are installed with Composer, from"
    echo "    files/composer/composer.lock and github.com, in $maia_vendor"
    composer_tools_here || echo "    (what Composer needs, git and PHP's phar and filter extensions, is installed for it)"
fi
if [ -n "$conv_from" ] && [ -z "$web_hold" ]; then
    if [ "$from_package" = 1 ]; then
        echo "  - its web interface is upgraded: this version goes in $web_dir, with a"
        echo "    config.php converted from the package's, and $pkg_old_web becomes a link"
        echo "    to it. Only dotfiles (.htaccess and the like) come across from the old"
        echo "    folder; the rest stays in the backup folder."
    elif [ "$conv_fresh" = 1 ]; then
        echo "  - the web interface in $conv_from, from before 1.05, is upgraded: the old"
        echo "    folder moves to the backup folder, and this version is installed in its"
        echo "    place, with a config.php converted from the old one. Only dotfiles"
        echo "    (.htaccess and the like) come across; the rest stays in the backup folder."
    else
        echo "  - the web interface in $conv_from gets a config.php converted from its own,"
        echo "    which is from before 1.05, and its code is replaced"
    fi
    if [ -n "$web_cfg" ]; then
        echo "    $(head -n 1 "$tmp/convert.log" | sed 's/^\$maia_sql_dsn: /The database connection: /')"
    else
        echo "    Its config.php is converted once PHP's command line is installed."
    fi
fi
if [ "$old_web" = move ]; then
    echo "  - the web interface from before 1.05, $web_left, is moved to the backup folder"
elif [ "$old_web" = leave ]; then
    echo "  - the web interface from before 1.05, $web_left, is left as it is"
elif [ -n "$conv_from" ] && [ -n "$web_hold" ]; then
    echo "  - the web interface from before 1.05, $conv_from, is left as it is: $web_hold"
fi
if [ "$sa_do" = switch ]; then
    echo "  - SpamAssassin $(sa_patched_fixes ,) replaces $(sa_theirs "$sa_from"),"
    echo "    which is removed. Its programs are in /usr/local/bin: maia.conf's \$sa_learn"
    echo "    and a nightly sa-update in root's crontab name them there."
    if [ -n "$sa_locked" ]; then
        echo "    The package is $(sa_lock_called): it is unlocked for that."
        echo "    rollback.sh removes Maia's SpamAssassin, installs the package again, and"
        echo "    locks it as it was."
    else
        echo "    rollback.sh removes Maia's SpamAssassin, and installs the package again."
    fi
    _spamd=$(sa_spamd_enabled | tr '\n' ' ' | sed 's/ $//')
    [ -n "$_spamd" ] && echo "    spamd, which is set to start at boot here ($_spamd), goes with the" \
        && echo "    package. Maia does not use it."
elif [ "$sa_do" = new ]; then
    echo "  - SpamAssassin $(sa_patched_fixes ,) is installed: this host has none."
    echo "    The system's package goes in first, for the Perl modules that come with it,"
    echo "    and is removed once Maia's is built"
elif [ "$sa_do" = again ]; then
    echo "  - SpamAssassin $(sa_patched_fixes ,) is built and installed again: this system"
    echo "    has a newer Perl than the one it was installed for, which does not find it"
elif [ "$sa_do" = move ] && [ "$sa_behind" = tag ]; then
    echo "  - Maia's SpamAssassin $sa_from is built and installed again, with the fixes it"
    echo "    has: its version is $sa_to then"
elif [ "$sa_do" = move ] && [ "$sa_behind" = fixes ]; then
    echo "  - Maia's SpamAssassin $sa_from is built and installed again, patched with fixes"
    echo "    it does not have yet: $(sa_patched_fixes)"
elif [ "$sa_do" = move ]; then
    echo "  - Maia's SpamAssassin moves from $sa_from to $(sa_patched_fixes)"
fi
[ "$sa_second" = 1 ] && echo "  - the system's package of SpamAssassin, here beside Maia's own, is removed"
[ "$rules_do" = 1 ] && echo "  - SpamAssassin's rules are updated each night, by a line in root's crontab"
[ "$rules_do" = 2 ] && echo "  - maiad is restarted when there are new rules for SpamAssassin, by a line in root's crontab"
if [ -n "$fresh_start" ]; then
    echo "  - $fresh_start, which fetches ClamAV's new signatures, is started: it is"
    echo "    set to start at boot, and does not run now"
fi
if [ -n "$clamd_start" ]; then
    echo "  - $clamd_start, the virus scanner's daemon, is started: it is set to start at"
    echo "    boot, and does not run now. Without it every message is scanned by clamscan,"
    echo "    which is much slower"
fi
if [ "$driver_again" = 1 ]; then
    echo "  - Perl's MySQL driver, DBD::mysql, is built again: as it is, NetBSD 11 stops maiad"
    echo "    and Maia's scripts at the first value that starts with a letter beyond ASCII"
fi
if [ "$txr_do" = lines ]; then
    echo "  - TxRep, SpamAssassin's record of senders, counts right from now on (settings in"
    echo "    $sa_dir/10_maia_txrep_counts.cf), and starts over;"
    echo "    a copy of its records stays in the database"
elif [ "$txr_do" = over ]; then
    echo "  - TxRep, SpamAssassin's record of senders, starts over: some of its records are"
    echo "    wrong. A copy of them stays in the database"
fi
if [ -z "$sa_do" ] && [ -n "$sa_needed" ]; then
    echo "  - SpamAssassin stays $(sa_theirs "$sa_from"): $(sa_ours)"
    echo "    would take its place, but other packages here need it ($sa_needed)"
elif [ "$sa_lock_stays" = 1 ]; then
    echo "  - SpamAssassin stays $(sa_theirs "$sa_from"): $(sa_ours)"
    echo "    would take its place, but the package is $(sa_lock_called), and"
    echo "    installer.tmpl has no line UPGRADE_UNLOCK"
fi
conf_plan
names_plan
loose=
for f in "$conf_dir/maiad.conf" "$conf_dir/maia.conf" "${pkg_old_conf:-/nonexistent}/maiad.conf" \
        "${pkg_old_conf:-/nonexistent}/maia.conf" "${lg_maiad_conf:-/nonexistent}" \
        "${lg_maia_conf:-/nonexistent}" "$web_dir/config.php" "${conv_from:-/nonexistent}/config.php"; do
    others_read "$f" && case " $loose " in *" $(basename "$f") "*) ;; *) loose="$loose $(basename "$f")" ;; esac
done
if [ -n "$loose" ]; then
    echo "  - every account here can read$loose, though they hold the database"
    echo "    password: they become root's, readable by the group that needs them"
    echo "    (mode 640), as the installers install them now"
fi
echo "  - mail templates, themes, maiad's service file and Maia's SpamAssassin files are"
echo "    replaced only where they are as Maia shipped them; changed ones are kept, with"
echo "    this version beside them as .pkgnew"
if [ "$has_web" = 1 ]; then
    echo "  - files of the web interface that an earlier version had, and this one has not,"
    echo "    move to the backup folder; a theme's file that was changed here stays"
fi
if [ "$upgrade_db" = 1 ]; then
    [ "$dump" = 1 ] && echo "  - the database is dumped with $dump_tool, and its layout is upgraded" \
        || echo "  - the database's layout is upgraded"
fi
echo "  - whatever is replaced is copied first to $backup,"
echo "    where rollback.sh puts it back"
[ -n "$daemon_user" ] && echo "  - the daemon account $daemon_user and its home stay as they are"
echo "configtest.pl, at the end, reports anything this version needs that is still missing."
} >"$tmp/finding" 2>&1
if [ "$UNATTENDED" = 1 ]; then
    cat "$tmp/finding"
elif ! question no "What the upgrade does" "Upgrade now?" "Go ahead" "Leave"; then
    fail "nothing was changed"
    exit 1
fi

# ----------------------------------------------------------------- 4. do it

web_held=
# was_running: maiad scanned mail before the upgrade (it ran, or was set to
# start at boot), for rollback.sh, whenever the upgrade stops
was_running=$found_scan

# The package is saved before anything is installed: pkg install may remove
# it (upgrade/freebsd-package.sh). From here on, a stop writes rollback.sh.
if [ "$from_package" = 1 ]; then
    package_save || exit 1
    nothing="Maia is not upgraded"
fi

# What this version needs that is missing, installed while the old maiad
# still runs (for the package, what maiad and the scripts need always is).
# On FreeBSD, what pkg would do is checked again first, now that a locked
# maia is unlocked.
if [ "$from_package" = 1 ] || [ "$need_scan" = 1 ]; then
    packages_refresh
    pkg_guard install_scanner_packages
    install_scanner_packages
    pkg_after
    [ "$from_package" = 1 ] || nothing="Maia is as it was; the packages installed stay"
    if [ "$need_scan" = 1 ]; then
        scan_razor=0
        scan_missing "$db_conf"
        if [ ! -s "$tmp/scan-missing" ]; then
            ok "maiad and the scripts have what this version needs"
        elif [ "$from_legacy" = 1 ]; then
            sed 's/^/  /' "$tmp/scan-missing"
            fail "this version still needs what is listed above: $nothing."
            exit 1
        else
            sed 's/^/  /' "$tmp/scan-missing"
            warn "this version still needs what is listed above; configtest.pl lists it again at the end"
        fi
    fi
fi
if [ "$need_dmarc" = 1 ]; then
    packages_refresh
    mail_dmarc_install
    nothing="Maia is as it was; the packages installed stay"
fi
if [ "$razor_new" = 1 ]; then
    sa_razor_on
    [ "$from_package" = 1 ] || nothing="Maia is as it was; the packages installed stay, and SpamAssassin's plugins on"
fi
# (Mail::DMARC's settings file, on a host that had the module before)
if [ "$has_scanner$role_scan" = 11 ] && mail_dmarc_here; then mail_dmarc_settings; fi
[ "$layout_later" = 1 ] && layout_check
if [ "$need_web" = 1 ]; then
    packages_refresh
    pkg_guard install_web_packages
    install_web_packages
    pkg_after
    [ "$from_package" = 1 ] || nothing="Maia is as it was; the packages installed stay"
    web_restart
fi

# The PEAR modules the web interface loads, with Composer, from this
# version's files/composer/composer.lock (install_web_packages, above, has
# installed them when it ran). When that can not be done, the modules PHP
# has already are used, as before.
if [ "$web_check" = 1 ] && [ -z "$web_hold" ] && [ "${composer_done:-0}" != 1 ] && ! composer_current; then
    stage "Installing the PEAR modules with Composer"
    if ! composer_tools_here; then
        pkg_guard composer_tools
        composer_tools
        pkg_after
    fi
    composer_modules || composer_fallback "the PEAR modules PHP has already are used, as before"
fi

# The web interface is checked again with what was installed; one from
# before 1.05 has its config.php converted, and connects with it, before
# anything of it changes. What can not be is left as it is.
if [ "$web_check" = 1 ] && [ -z "$web_hold" ]; then
    stage "Checking what the web interface needs"
    if ! php_cli; then
        web_hold="PHP's command line is still not installed"
    else
        [ -n "$conv_from" ] && [ -z "$web_cfg" ] && convert_now
        if [ -z "$web_hold" ]; then
            web_missing "$web_cfg"
            if [ -s "$tmp/web-missing" ]; then
                sed 's/^/  /' "$tmp/web-missing"
                web_hold="it still needs what is listed above"
            fi
        fi
        if [ -z "$web_hold" ] && [ -n "$conv_from" ]; then
            if "$php_bin" upgrade/convert-config.php --check "$web_cfg" 2>"$tmp/check.log"; then
                ok "$(cat "$tmp/check.log")"
            else
                web_hold="its converted config.php does not connect to the database: $(sed 's/^convert-config.php: //' "$tmp/check.log")"
            fi
        fi
        [ -z "$web_hold" ] && ok "PHP's command line finds what the web interface needs"
    fi
fi
if [ -n "$web_hold" ] && [ "$web_check" = 1 ]; then
    if [ "$from_package" = 1 ] && [ -n "$conv_from" ]; then
        fail "The package's web interface is in use here, and can not be upgraded: $web_hold."
        fail "$nothing: removing the package would remove the web interface too."
        exit 1
    fi
    warn "The web interface is left as it is: $web_hold."
    [ "$has_web" = 1 ] && web_held=$web_dir
    [ -n "$conv_from" ] && web_held=$conv_from
    conv_from=
    has_web=0
fi

# maiad is stopped while it is replaced. Afterwards it is started if this
# host scans mail (role_scan).
if [ "$has_scanner" = 1 ] && [ "$scan_running" = 1 ]; then
    if [ "$from_legacy" = 1 ] && [ -n "$lg_service" ]; then
        stage "Stopping $lg_service"
        systemctl stop "$lg_service" || warn "$lg_service did not stop cleanly"
    elif [ "$from_legacy" = 1 ]; then
        stage "Stopping the daemon (pid $lg_running_pid)"
        kill "$lg_running_pid"
        for _ in $(seq 1 60); do kill -0 "$lg_running_pid" 2>/dev/null || break; sleep 1; done
        kill -0 "$lg_running_pid" 2>/dev/null && warn "the daemon (pid $lg_running_pid) did not stop"
    else
        stage "Stopping maiad"
        maiad_stop || warn "maiad did not stop cleanly"
    fi
    _port=$(setting "$scan_conf" inet_socket_port)
    port_free "${_port:-10024}" || warn "port ${_port:-10024} is still in use: maiad's last processes have not ended"
fi

# Maia's patched SpamAssassin, while maiad is stopped: a maiad that
# runs has the old release's code loaded, and would read the new one's. If
# it cannot be built, nothing has changed; if it cannot be installed, the
# system's package is installed again. Either way the upgrade goes on.
# (Maia 1.0.4's own package needs the system's: there it waits until that
# one is removed, below.)
sa_change() {
    [ -n "$sa_do" ] || return 0
    # (maia.conf's $sa_learn is set: a copy of the file as it was is kept,
    # beside what rollback.sh puts back, not among it: rollback.sh sets
    # $sa_learn back, and leaves what else changed in the file since)
    make_backup
    [ -f "$conf_dir/maia.conf" ] && cp -p "$conf_dir/maia.conf" "$backup/maia.conf.before-spamassassin"
    sa_upgrading=1
    # (the release's record goes there: where the folder is new, rollback.sh
    # is to remove it)
    make_dirs "$conf_dir"
    if sa_source_install; then
        # (the package can be newer than was known: sa_source_install says so)
        sa_source_here && sa_done=$sa_do
        # (rollback.sh runs it, to have the system's package again)
        [ "$sa_done" = switch ] && cp frontend/sa-package-back.sh frontend/sa-system.sh "$backup/"
    elif { [ "$sa_do" = again ] || [ "$sa_do" = new ]; } && [ -n "$(sa_perl_version)" ]; then
        warn "SpamAssassin is the system's package for now, $(sa_perl_version | cut -d ' ' -f 1): the upgrade goes on"
    elif [ "$sa_do" = again ] || [ "$sa_do" = new ]; then
        warn "there is no SpamAssassin on this host that its Perl finds: maiad does not start without one"
    else
        warn "SpamAssassin is as it was${sa_from:+, $sa_from}: the upgrade goes on without changing it"
    fi
    return 0
}
[ "$from_package" = 1 ] || sa_change

if [ "$driver_again" = 1 ]; then
    make_backup
    install_mysql_driver || warn "DBD::mysql is as it was: maiad can stop at a message with such a value"
fi

if [ -n "$txr_do" ]; then
    stage "Setting TxRep right"
    # (rollback.sh leaves both: the settings make every release count right)
    make_backup
    if [ "$txr_do" = lines ] && ! sa_sql_run lines "$daemon_user" "$sa_dir"; then
        warn "TxRep is as it was"
    elif sa_sql_run start-over "$daemon_user" "$sa_dir"; then
        txr_done=$txr_do
    fi
fi

if [ "$sa_second" = 1 ]; then
    stage "Removing the system's package of SpamAssassin"
    make_backup
    sa_second_package_out || warn "SpamAssassin is still installed twice here"
fi

if [ "$upgrade_db" = 1 ]; then
    make_backup
    if [ "$dump" = 1 ]; then
        stage "Dumping the database"
        perl -e '
            our ($dsn, $username, $password); do $ARGV[0];
            my ($driver, $rest) = $dsn =~ /^dbi:(\w+):(.*)$/i;
            my %a;
            if ($rest =~ /=/) {
                %a = map { /^([^=]+)=(.*)$/ ? (lc($1), $2) : () } split(/;/, $rest);
                $a{database} //= $a{dbname} // $a{db};
            } else {
                @a{qw(database host port)} = split(/:/, $rest);
            }
            # the values for the dump program, for the shell to read
            for (["db", $a{database}], ["host", $a{host}], ["port", $a{port}],
                 ["user", $username], ["pass", $password]) {
                (my $v = $_->[1] // "") =~ s/\x27/\x27\\\x27\x27/g;
                print "db_$_->[0]=\x27$v\x27\n";
            }' "$db_conf" >"$tmp/db"
        . "$tmp/db"
        case "$dump_tool" in
        pg_dump)
            PGPASSWORD=$db_pass pg_dump -Fc ${db_host:+-h "$db_host"} ${db_port:+-p "$db_port"} \
                ${db_user:+-U "$db_user"} -f "$backup/database.pgdump" "$db_db"
            ;;
        *)
            MYSQL_PWD=$db_pass "$dump_tool" --single-transaction ${db_host:+-h "$db_host"} \
                ${db_port:+-P "$db_port"} ${db_user:+-u "$db_user"} "$db_db" >"$backup/database.sql"
            ;;
        esac
        status=$?
        chmod 600 "$backup"/database.* 2>/dev/null
        if [ "$status" != 0 ]; then
            fail "the dump failed (status $status): the database is left as it is"
            start_again
            exit 1
        fi
        ok "dumped the database to $(ls "$backup"/database.*)"
    fi
    stage "Upgrading the database's layout"
    if perl "$dbtool" --upgrade-layout; then
        ok "the database has the current layout"
    else
        fail "the layout upgrade stopped: see above. maiad, the scripts and the web interface were not changed."
        start_again
        exit 1
    fi
fi

[ "$from_legacy" = 1 ] && legacy_move
# (its maia.conf is in this version's place only now)
[ -n "$sa_done" ] && [ "$from_legacy" = 1 ] && sa_learn_set "$conf_dir/maia.conf"

if [ "$old_web" = move ]; then
    make_backup
    stage "Moving the web interface from before 1.05 to the backup folder"
    mkdir -p "$backup/moved$(dirname "$web_left")"
    if mv "$web_left" "$backup/moved$web_left"; then
        echo "$web_left" >>"$backup/moved.txt"
        ok "$web_left is now $backup/moved$web_left"
    else
        warn "$web_left could not be moved: it is left where it is"
        old_web=leave
    fi
fi

# (a stop here: the package is saved, and rollback.sh puts it back)
if [ "$from_package" = 1 ] && ! package_remove; then
    start_again
    exit 1
fi
[ "$from_package" = 1 ] && sa_change

# A web interface from before 1.05: its config.php converted, and, for one
# laid out before 1.05 or the package's, a new folder for this version, with
# only the dotfiles of the old one (which stays in the backup folder)
web_path=$web_dir; web_converted=0; compiled_from=
if [ -n "$conv_from" ]; then
    make_backup
    stage "Upgrading the web interface from before 1.05"
    if [ "$conv_fresh" = 1 ]; then
        if [ "$from_package" = 1 ]; then
            # package_remove copied it to the backup folder, and removed it
            old=$backup/files$conv_from
        else
            mkdir -p "$backup/moved$(dirname "$conv_from")"
            mv "$conv_from" "$backup/moved$conv_from" && echo "$conv_from" >>"$backup/moved.txt"
            old=$backup/moved$conv_from
            ok "$conv_from is now $old"
        fi
        mkdir "$conv_to" && chown "$(owner_of "$old")" "$conv_to" && chmod "$(mode_of "$old")" "$conv_to"
        echo "$conv_to" >>"$backup/new.txt"
        ( cd "$old" && find . -type f -name '.*' ) | sed 's|^\./||' | while read -r f; do
            put "$old/$f" "$conv_to/$f" && echo "$conv_to/$f" >>"$backup/new.txt"
        done
        # the folders the themes are compiled in: as the old ones were
        compiled_from=$(ls -d "$old"/themes/*/compiled 2>/dev/null | head -n 1)
        cp "$web_cfg" "$conv_to/config.php" && chown "$(owner_of "$old/config.php")" "$conv_to/config.php" \
            && chmod "$(mode_of "$old/config.php")" "$conv_to/config.php"
        echo "$conv_to/config.php" >>"$backup/new.txt"
        # what of the old folder stays in the backup folder
        ( cd php && find . -type f ) | sed 's|^\./||' | sort >"$tmp/web"
        ( cd "$old" && find . -type f ! -name '.*' ! -path './config.php' ! -path '*/compiled/*' ) \
            | sed 's|^\./||' | sort | comm -23 - "$tmp/web" >"$backup/web-not-carried.txt"
        # (a theme Maia shipped there, as it shipped it and unused, is not
        # the site's: see removed_theme_ours)
        for t in "$old"/themes/*/; do
            t=${t%/}
            [ -d "$t" ] && [ ! -d "php/themes/$(basename "$t")" ] || continue
            removed_theme_ours "$t" "$(basename "$t")" || basename "$t"
        done >"$tmp/old-themes"
        old_cfg=$old/config.php
    else
        old_cfg=$backup/files$conv_to/config.php
        keep_copy "$conv_to/config.php"
        put "$web_cfg" "$conv_to/config.php" && echo "$conv_to/config.php" >>"$backup/replaced.txt"
    fi
    mkdir -p "$backup/diffs$conv_to"
    diff -u "$old_cfg" "$conv_to/config.php" >"$backup/diffs$conv_to/config.php.converted.diff"
    cp "$tmp/convert.log" "$backup/config.php-conversion.txt"
    ok "$conv_to/config.php is converted from the one from before 1.05 (in $old_cfg)"
    sed 's/^/  /' "$tmp/convert.log"
    if [ "$from_package" = 1 ] && [ ! -e "$pkg_old_web" ]; then
        ln -s "$conv_to" "$pkg_old_web" && echo "$pkg_old_web" >>"$backup/new.txt"
        ok "$pkg_old_web is a link to $conv_to"
    fi
    web_path=$conv_to; has_web=1; web_converted=1
fi

if [ "$has_scanner" = 1 ]; then
    stage "Upgrading maiad"
    program "$maiad_src" "$maiad_bin"
    # an install from before maiad moved to /usr/local/sbin has the program
    # itself there; it becomes a link, as on a new install
    if [ -n "$maiad_old" ] && [ -f "$maiad_old" ] && [ ! -L "$maiad_old" ]; then
        keep_copy "$maiad_old"
        rm -f "$maiad_old" && ln -s "$maiad_bin" "$maiad_old"
        echo "$maiad_old" >>"$backup/replaced.txt"
        count_replaced=$((count_replaced + 1))
        ok "maiad is now in $maiad_bin; $maiad_old is a link to it"
    fi
    shipped "$service_src" "$service_file" "$service_src"
    # Maia's SpamAssassin files, where the host has them
    for f in files/clamav.cf files/sanesecurity.cf; do
        [ -f "$sa_dir/$(basename "$f")" ] && shipped "$f" "$sa_dir/$(basename "$f")" "$f"
    done
    [ "$OS" = linux ] && [ -e /usr/local/bin/check-maia-ports.sh ] \
        && program linux/extras/check-maia-ports.sh /usr/local/bin/check-maia-ports.sh
    config "$cfg_tpl/maiad.conf.tmpl" "$conf_dir/maiad.conf"
fi

if [ "$has_scripts" = 1 ]; then
    stage "Upgrading the scripts and the mail templates"
    for f in "$scripts_src"/*; do
        [ -f "$f" ] && program "$f" "$scripts_dir/$(basename "$f")"
    done
    for f in maia_templates/*; do
        [ -f "$f" ] && shipped "$f" "$templates_dir/$(basename "$f")" "$f"
    done
    config "$cfg_tpl/maia.conf.tmpl" "$conf_dir/maia.conf"
fi
# The scores for KAM's DMARC rules, new in 1.0.6: on a host with the scanner,
# also where KAM's rules are not, as they may be added later; and on one with
# the maintenance jobs alone, which load the rules' scores for the web
# interface, where KAM's rules are
if [ -d "$sa_dir" ] && { [ "$has_scanner" = 1 ] || [ -f "$sa_dir/kam_maia_scores.cf" ] \
        || [ -f "$sa_dir/maia-channels/kam.conf" ] || [ -f "$sa_dir/KAM.cf" ]; }; then
    shipped files/kam_maia_scores.cf "$sa_dir/kam_maia_scores.cf" files/kam_maia_scores.cf
fi
# The channels of rules that were added here (frontend/sa-channels.sh): what
# updates them, and the files of those this version knows, whose keys may
# have changed
if [ -f /usr/local/sbin/maia-sa-update ]; then
    program files/maia-sa-update /usr/local/sbin/maia-sa-update
    for f in files/sa-channels/*.conf; do
        [ -f "$sa_dir/maia-channels/$(basename "$f")" ] && program "$f" "$sa_dir/maia-channels/$(basename "$f")"
    done
fi
# and the nightly job for all rules, where nothing did that, if it was said
# yes to (frontend/sa-nightly.sh; rollback.sh leaves it)
if [ "$rules_do" = 1 ]; then
    stage "SpamAssassin's rules, each night"
    sa_nightly_add || warn "there is no nightly job for SpamAssassin's rules: docs/cronjob.txt has its line"
elif [ "$rules_do" = 2 ]; then
    stage "SpamAssassin's new rules, and maiad"
    sa_reads_add
fi

if [ "$has_web" = 1 ]; then
    stage "Upgrading the web interface"
    ( cd php && find . -type f ) | sed 's|^\./||' | sort >"$tmp/web"
    while read -r f; do
        case "$f" in
        themes/*) shipped "php/$f" "$web_path/$f" "php/$f" ;;
        *)        program "php/$f" "$web_path/$f" ;;
        esac
    done <"$tmp/web"
    # a theme an earlier version shipped and this one does not (dgm, removed
    # in 1.0.6) moves to the backup folder when no one has changed or used
    # it here; rollback.sh puts it back. One that was changed or used stays,
    # and its PHP files are named below as not part of this version.
    for theme in "$web_path"/themes/*/; do
        theme=${theme%/}
        [ -d "$theme" ] && [ ! -d "php/themes/$(basename "$theme")" ] || continue
        removed_theme_ours "$theme" "$(basename "$theme")" || continue
        make_backup
        mkdir -p "$backup/moved$web_path/themes"
        if mv "$theme" "$backup/moved$theme"; then
            echo "$theme" >>"$backup/moved.txt"
            basename "$theme" >>"$tmp/themes-moved"
            ok "$theme, a theme this version no longer has, is now $backup/moved$theme"
        fi
    done
    # single files an earlier version had and this one has not
    old_web_files "$web_path"
    [ "$count_old" -gt 0 ] && ok "files of an earlier version that this one no longer has are in $backup/moved$web_path now: $count_old"
    # a theme new in this version gets the folder Smarty compiles it in,
    # like the others: in a new folder, like the old folder's, or else as
    # the installers make them (the daemon account's, the web server's
    # group, 775); what the others have compiled is cleared
    compiled=$(ls -d "$web_path"/themes/*/compiled 2>/dev/null | head -n 1)
    [ -z "$compiled" ] && compiled=$compiled_from
    c_owner=; c_mode=
    if [ -n "$compiled" ]; then
        c_owner=$(owner_of "$compiled"); c_mode=$(mode_of "$compiled")
    elif [ "$web_converted" = 1 ]; then
        for g in www-data apache http www; do
            getent group "$g" >/dev/null 2>&1 && { c_owner=${daemon_user:-root}:$g; c_mode=775; break; }
        done
        [ -z "$c_owner" ] && warn "no web server group found: make themes/*/compiled in $web_path writable by the web server"
    fi
    for theme in "$web_path"/themes/*/; do
        theme=${theme%/}
        if [ ! -d "$theme/compiled" ] && [ -n "$c_owner" ]; then
            mkdir "$theme/compiled" && chown "$c_owner" "$theme/compiled" && chmod "$c_mode" "$theme/compiled"
            make_backup; echo "$theme/compiled" >>"$backup/new.txt"
        fi
        [ -d "$theme/compiled" ] && find "$theme/compiled" -type f -delete
    done
    config "$cfg_tpl/config.php.tmpl" "$web_path/config.php"
    # PHP files of the web interface this version does not have (but for the
    # themes' changed ones, which are named on their own)
    ( cd "$web_path" && find . -type f -name '*.php' ) | sed 's|^\./||' | sort >"$tmp/web-here"
    comm -23 "$tmp/web-here" "$tmp/web" | comm -23 - "$tmp/web-old-kept" \
        | grep -v -x -e config.php -e '.*\.pkgnew' >"$tmp/web-extra"
    # the folder HTML Purifier keeps its cache in, as a new install has it
    cache=$(setting "$web_path/config.php" purifier_cache)
    if [ "$web_converted" = 1 ] && [ -n "$cache" ] && [ ! -d "$cache" ] && [ -n "$c_owner" ]; then
        make_dirs "$cache"
        chown "$c_owner" "$cache" && chmod 775 "$cache"
        ok "made $cache, for HTML Purifier's cache"
    fi
fi

# the configuration files every account can read (see others_read)
if [ -n "$daemon_user" ] && conf_group=$(id -gn "$daemon_user" 2>/dev/null); then
    [ "$has_scanner" = 1 ] && tighten "$conf_dir/maiad.conf" "$conf_group"
    [ "$has_scripts" = 1 ] && tighten "$conf_dir/maia.conf" "$conf_group"
fi
if [ "$has_web" = 1 ] && [ -f "$web_path/config.php" ]; then
    if web_grp=$(web_group "$web_path"); then
        tighten "$web_path/config.php" "$web_grp"
    elif others_read "$web_path/config.php"; then
        warn "every account here can read $web_path/config.php, which holds the database"
        warn "password, and the group PHP reads it as was not found: chgrp it to that"
        warn "group, and chmod it 640"
    fi
fi

# the names of the accounts, by this version's files, before anyone logs in
if [ "$names_do" = 1 ] && [ "$has_web" = 1 ] && [ -f "$web_path/config.php" ]; then
    names_migrate "$scripts_dir/maiadbtool.pl" "$web_path/config.php" "$conf_dir/maia.conf"
elif [ "$names_do" = 1 ]; then
    warn "the accounts keep their names, as the web interface is left as it is"
fi

# maiad's work folder, where clamd cannot read it (FreeBSD; see clamd_reach)
[ "$OS" = freebsd ] && [ "$has_scanner" = 1 ] && [ -f "$conf_dir/maiad.conf" ] && clamd_reach
# the web interface at /maia/ (FreeBSD; see web_alias_maia)
[ "$OS" = freebsd ] && [ "$has_web" = 1 ] && web_alias_maia

[ "$from_legacy" = 1 ] && legacy_service

if [ "$has_scanner" = 1 ] && [ "$OS" = linux ] \
        && grep -q -x "$service_file" "$backup/replaced.txt" "$backup/new.txt" 2>/dev/null; then
    systemctl daemon-reload
fi

# whether maiad starts at boot follows the scan role (legacy_service has
# done it for an install from before 1.05)
if [ "$has_scanner" = 1 ] && [ "$from_legacy" = 0 ]; then
    if [ "$role_scan" = 1 ] && [ "$scan_enabled" = 0 ]; then
        maiad_set_boot YES && enable_change=enable
    elif [ "$role_scan" = 0 ] && [ "$scan_enabled" = 1 ]; then
        maiad_set_boot NO && enable_change=disable
    fi
fi

# --------------------------------------------------- 5. start and check

if [ "$has_scanner" = 1 ] && [ "$role_scan" = 1 ]; then
    stage "Starting maiad"
    maiad_start || fail "maiad did not start"
fi

answers=
if [ "$has_scanner" = 1 ] && [ "$role_scan" = 1 ]; then
    port=$(setting "$conf_dir/maiad.conf" inet_socket_port)
    if maiad_answers "${port:-10024}"; then
        answers=ok
        ok "maiad answers on port ${port:-10024}"
    else
        answers=no
        fail "maiad does not answer on port ${port:-10024}"
    fi
fi

# From the package or a layout from before 1.05, a maiad that does not
# answer on the configuration it had is a reason to go back: unattended at
# once, otherwise if wanted. (Not where pkg had removed the package: there
# is no package to go back to.)
if [ "$answers" = no ] && { { [ "$from_package" = 1 ] && [ "$pkg_gone" = 0 ]; } || [ "$from_legacy" = 1 ]; }; then
    write_rollback
    what="the earlier install"
    [ "$from_package" = 1 ] && what=$pkg_label
    back=1
    if [ "$UNATTENDED" != 1 ]; then
        echo "maiad does not answer on the configuration it had." >"$tmp/finding-above"
        : >"$tmp/finding"
        question yes "maiad does not answer" "Put $what back now?" || back=0
    fi
    if [ "$back" = 1 ]; then
        stage "Putting $what back"
        sh "$backup/rollback.sh"
        fail "the upgrade is undone, and $what is back; maiad's log says why it did not answer"
        exit 1
    fi
fi

if [ -n "$fresh_start" ]; then
    stage "Starting $fresh_start"
    # (one that finds fault with its configuration has ended a moment later)
    if service_start "$fresh_start" >"$tmp/fresh.log" 2>&1 && sleep 3 && service_runs "$fresh_start"; then
        ok "$fresh_start runs, which fetches ClamAV's new signatures"
    else
        sed 's/^/  /' "$tmp/fresh.log"
        warn "$fresh_start did not start$( [ "$OS" != linux ] || echo ": journalctl -u $fresh_start says why")"
    fi
fi
if [ -n "$clamd_start" ]; then
    stage "Starting $clamd_start"
    # (it needs signatures: freshclam may have begun to fetch them only now)
    signatures_find
    if ! signatures_here && [ -n "$sig_service" ]; then
        echo "waiting for freshclam, which fetches ClamAV's signatures: clamd starts with them"
        behind "ClamAV's signatures (freshclam)" signatures_come || :
    fi
    # (its socket's folder can be another account's on FreeBSD: installer-lib.sh)
    [ "$OS" != freebsd ] || clamd_socket_folder /usr/local/etc/clamd.conf
    # (it reads its signatures first, for half a minute or more; one that finds
    # fault with its configuration has ended a moment later)
    if ! signatures_here; then
        warn "ClamAV has no signatures yet, and $clamd_start does not start without them"
    elif behind "$clamd_start reads its signatures" service_start "$clamd_start" >"$tmp/clamd.log" 2>&1 && sleep 3 && service_runs "$clamd_start"; then
        ok "$clamd_start runs, and scans for viruses"
    else
        sed 's/^/  /' "$tmp/clamd.log"
        warn "$clamd_start did not start$( [ "$OS" != linux ] || echo ": journalctl -u $clamd_start says why")"
    fi
fi

if [ "$has_scripts" = 1 ] && [ -n "$daemon_user" ]; then
    stage "configtest.pl"
    # (stopped after 45 seconds: it takes a few seconds, and a check
    # that waits for ever, as one did in a FreeBSD jail, must not hold
    # the upgrade up at its end)
    ct=0
    if [ "$OS" = freebsd ] || [ "$OS" = netbsd ]; then
        behind "configtest.pl" timeout 45 su -m "$daemon_user" -c "$scripts_dir/configtest.pl" >"$tmp/configtest" 2>&1 || ct=$?
    else
        behind "configtest.pl" timeout 45 su -s /bin/sh "$daemon_user" -c "$scripts_dir/configtest.pl" >"$tmp/configtest" 2>&1 || ct=$?
    fi
    if [ "$ct" = 124 ]; then
        warn "configtest.pl did not finish in 45 seconds, so it was stopped: run"
        warn "$scripts_dir/configtest.pl to see where it waits"
    elif grep -i -e 'FAILED' -e 'NOT INSTALLED' -e 'not found' "$tmp/configtest" | grep -v -i 'optional' | grep -q .; then
        grep -i -e 'FAILED' -e 'NOT INSTALLED' -e 'not found' -e 'WARN' "$tmp/configtest" | sed 's/^/  /'
        warn "configtest.pl reports the problems above; $scripts_dir/configtest.pl shows all it checks"
    else
        ok "configtest.pl has nothing to complain about"
        # (a module only an optional feature needs is no problem: said, but
        # not as one)
        grep -i 'NOT INSTALLED' "$tmp/configtest" | grep -i 'optional' | sed 's/^/  (optional) /'
    fi
fi

# -------------------------------------------------------------- 6. sum up

# A web interface from before 1.05 that is left is recorded, so that a later
# run finds it wherever it is ($conf_dir/upgrade-web-left)
left_web=$web_held
[ -n "$web_left" ] && [ "$old_web" = leave ] && left_web=$web_left
if [ -d "$conf_dir" ]; then
    if [ -n "$left_web" ] && [ "$left_web" != "$web_dir" ] && [ "$(cat "$web_record" 2>/dev/null)" != "$left_web" ]; then
        make_backup
        if [ -f "$web_record" ]; then
            keep_copy "$web_record"; echo "$web_record" >>"$backup/replaced.txt"
        else
            echo "$web_record" >>"$backup/new.txt"
        fi
        echo "$left_web" >"$web_record"
    elif { [ -z "$left_web" ] || [ "$left_web" = "$web_dir" ]; } && [ -f "$web_record" ]; then
        make_backup
        keep_copy "$web_record"; echo "$web_record" >>"$backup/replaced.txt"
        rm -f "$web_record"
    fi
fi

# what is said, and not changed: upgrade/left.sh
. ./frontend/firewall.sh
. ./upgrade/left.sh
if [ "$has_web$role_web" = 11 ]; then
    names_with=$scripts_dir/maiadbtool.pl names_conf=$web_path/config.php names_maia=$conf_dir/maia.conf
fi

stage "The upgrade is done"
if [ "$backup_made" = 0 ]; then
    ok "nothing needed changing: this host already has this version"
    say_web_left
    filter_left
    size_left
    clamd_socket_left
    signatures_left
    clamd_left
    firewall_left
    imap_left
    names_left
    names_differ
    exchange_left
    netbsd_postfix_left
    sa_left
    rules_left
    txr_left
    cron_left
    channels_left
    if [ -s "$tmp/pending" ]; then
        echo
        warn "These are still waiting for their .pkgnew to be merged in:"
        sed 's/^/  /' "$tmp/pending"
    fi
    check_left
    [ "$answers" = no ] && exit 1
    exit 0
fi

write_rollback

if [ "$from_legacy" = 1 ]; then
    echo "Maia's files are in this version's places now; links are left at the old ones."
    if [ -n "$lg_service" ] && [ "$lg_service" != maiad.service ] && [ "$has_scanner" = 1 ]; then
        [ "$role_scan" = 1 ] && echo "maiad.service starts maiad; $lg_service is disabled." \
            || echo "$lg_service is disabled, and maiad.service is not enabled."
    fi
fi
if [ "$old_web" = move ]; then
    echo "The web interface from before 1.05 is in $backup/moved$web_left now."
fi
if [ -s "$tmp/themes-moved" ]; then
    echo "Themes this version no longer has, as shipped and unused here, are in"
    echo "$backup/moved$web_path/themes now: $(tr '\n' ' ' <"$tmp/themes-moved")"
fi
if [ "$web_converted" = 1 ]; then
    echo "The web interface in $web_path is this version's now, with a config.php"
    echo "converted from the one from before 1.05: $backup/config.php-conversion.txt"
    echo "says what came across, and $backup/diffs$web_path/config.php.converted.diff"
    echo "shows the difference."
    if [ "$conv_fresh" = 1 ]; then
        echo "The old folder is in $old: only its dotfiles came across."
        if [ -s "$tmp/old-themes" ]; then
            warn "Its themes that this version does not have stay there: $(tr '\n' ' ' <"$tmp/old-themes")"
        fi
        if [ -s "$backup/web-not-carried.txt" ]; then
            echo "So do $(wc -l <"$backup/web-not-carried.txt" | tr -d ' ') other files of it that this version does not have:"
            echo "$backup/web-not-carried.txt lists them."
        fi
    fi
    echo "What the web interface needs was checked with PHP's command line. The web"
    echo "server's PHP may differ: its admin/configtest.php page shows what that PHP has."
fi
if [ "$sa_done" = switch ]; then
    echo "SpamAssassin is now $(sa_patched_fixes). The system's package of it is"
    echo "removed. docs/spamassassin-source.txt says what that changes for this host."
    echo "rollback.sh installs the package again${sa_locked:+, and locks it as it was}."
elif [ "$sa_done" = again ]; then
    echo "SpamAssassin $(sa_patched_fixes ,) is installed again, for this system's Perl."
elif [ "$sa_done" = new ]; then
    echo "SpamAssassin $(sa_patched_fixes ,) is installed: this host had none."
    echo "docs/spamassassin-source.txt says what that means for it. rollback.sh leaves it."
elif [ "$sa_done" = move ] && [ "$sa_behind" != release ]; then
    echo "SpamAssassin is now $(sa_patched_fixes): $(sa_pin PATCH)."
    echo "rollback.sh leaves it so."
elif [ "$sa_done" = move ]; then
    echo "Maia's SpamAssassin moved from $sa_from to $(sa_patched_fixes)."
    echo "rollback.sh leaves it at $sa_to."
elif [ "$sa_do" = new ] && sa_package_ahead "$(sa_package_version)"; then
    : # (the system's package is newer, and was installed: said above)
elif [ "$sa_do" = new ] && [ -n "$(sa_perl_version)" ]; then
    warn "$(sa_ours) could not be installed: it is the system's"
    warn "package for now, $(sa_perl_version | cut -d ' ' -f 1). The next upgrade puts Maia's in its place."
elif [ "$sa_do" = again ] && [ -n "$(sa_perl_version)" ]; then
    warn "$(sa_ours) could not be installed again: it is the system's"
    warn "package for now, $(sa_perl_version | cut -d ' ' -f 1). The next upgrade puts Maia's in its place."
elif [ "$sa_do" = again ] || [ "$sa_do" = new ]; then
    warn "SpamAssassin is missing: neither Maia's nor the system's package could be"
    warn "installed, and maiad does not start without it. Run the upgrade again once"
    warn "this host can download them."
elif [ -n "$sa_do" ] && ! sa_package_ahead "$(sa_package_version)"; then
    warn "$(sa_ours) could not be installed: SpamAssassin is as it was."
elif [ "$sa_lock_stays" = 1 ]; then
    warn "SpamAssassin is still $(sa_theirs "$sa_from"): its package is $(sa_lock_called)."
    warn "A line UPGRADE_UNLOCK in installer.tmpl lets the upgrade unlock it, and put"
    warn "$(sa_ours) in its place."
fi
txr_left
say_web_left
filter_left
size_left
clamd_socket_left
signatures_left
clamd_left
firewall_left
imap_left
names_left
names_differ
exchange_left
netbsd_postfix_left
sa_left
rules_left
cron_left
channels_left
[ "$enable_change" = enable ] && echo "maiad is set to start at boot now."
[ "$enable_change" = disable ] && echo "maiad is no longer set to start at boot."
if [ "$from_package" = 1 ]; then
    if [ "$pkg_gone" = 1 ]; then
        echo "The maia package was no longer installed: what it left is in $backup/files."
    else
        echo "$pkg_label was removed: it is saved as $(ls "$backup"/maia-*.pkg)."
    fi
    echo "The configuration is in $conf_dir; links are left at $pkg_old_conf and $pkg_old_share."
    echo "Maia is updated from now on by running the installer of a newer source tree."
fi
conf_left
echo "Replaced: $count_replaced files; new: $count_new (listed in $backup)."
if [ "$count_old" -gt 0 ]; then
    echo "Files of the web interface that this version no longer has, moved to the backup"
    echo "folder: $count_old (listed in $backup/moved.txt)."
fi
[ "$count_tightened" -gt 0 ] && echo "Made mode 640, as every account could read them: $count_tightened configuration files."
if [ -s "$backup/packages-removed.txt" ]; then
    echo
    warn "pkg install removed these packages, which its dry run had not shown:"
    sed 's/^/  /' "$backup/packages-removed.txt"
fi
if [ -s "$backup/kept.txt" ]; then
    echo
    warn "Kept as they are, with this version beside them as .pkgnew:"
    sed 's/^/  /' "$backup/kept.txt"
    echo "The differences are in $backup/diffs. Merge what you want of the"
    echo ".pkgnew into each file, then delete the .pkgnew."
fi
if [ -s "$tmp/web-old-kept" ] 2>/dev/null; then
    echo
    warn "These theme files in $web_path were changed here, and this version no longer has them:"
    sed 's/^/  /' "$tmp/web-old-kept"
    echo "They were left there. Once you have what you want of your changes in this"
    echo "version's files, they can be deleted."
fi
if [ -s "$tmp/web-extra" ] 2>/dev/null; then
    echo
    warn "These files in $web_path are not part of this version; they were left there:"
    sed 's/^/  /' "$tmp/web-extra"
fi
[ -f "$backup/database.sql" ] || [ -f "$backup/database.pgdump" ] && echo "The database dump: $(ls "$backup"/database.*)"
check_left
echo
echo "To undo the upgrade: sh $backup/rollback.sh"
# last, so that it is not missed
own_says
[ "$answers" = no ] && exit 1
exit 0
