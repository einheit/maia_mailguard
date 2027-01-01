#!/bin/sh
# patient.sh PROGRAM ARG...: the system's package program, for the installers.
# While an install goes on, frontend/patient/PROGRAM/PROGRAM is what its name
# finds (install_begins, frontend/unfinished.sh), and runs this, which
#
#   - waits, for a quarter of an hour at most, while another program has the
#     packages (unattended upgrades, which a new host starts by itself): apt-get
#     and pacman stop at once then, and the install would go on without
#     what they were to bring
#   - tries once more when it fails, as a mirror can be out for a moment; and
#     finishes what an install that was interrupted left half done (dpkg), or
#     takes away the lock that it left (pacman)
#   - writes down what failed twice, for the install's last words
#
# What changes no packages goes to the program as it is.
set -u
name=$1
shift
# the program itself, and a PATH without its stand-ins
path= real=
_ifs=$IFS
IFS=:
for _d in $PATH; do
    case "$_d" in */frontend/patient/*) continue ;; esac
    path=$path${path:+:}$_d
    if [ -z "$real" ] && [ -x "$_d/$name" ]; then real=$_d/$name; fi
done
IFS=$_ifs
PATH=$path
export PATH
if [ -z "$real" ]; then echo "$name: not found" >&2; exit 127; fi

changes=0
case "$name" in
apt-get | yum | dnf | pkg)
    for _a in "$@"; do
        case "$_a" in
        install | reinstall | update | upgrade | remove) changes=1 ;;
        -n | -s | --dry-run | --simulate | --assumeno) changes=0; break ;;
        esac
    done
    ;;
pacman) case "${1:-}" in -S | -Sy | -Syu | -Su | -Syy | -Syyu) changes=1 ;; esac ;;
pkg_add) changes=1 ;;
esac
[ "$changes" = 1 ] || exec "$real" "$@"

pacman_lock=${MAIA_PACMAN_LOCK:-/var/lib/pacman/db.lck}
# held: the files that say another program has the packages, and which one
# has them (/proc/locks: its fifth field is the process, its sixth the file)
held() {
    case "$name" in
    apt-get)
        for _f in /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/lib/apt/lists/lock /var/cache/apt/archives/lock; do
            _i=$(stat -c %i "$_f" 2>/dev/null) || continue
            awk -v i="$_i" '{ n = split($6, a, ":"); if (a[n] == i) { print $5; f = 1; exit } } END { exit !f }' /proc/locks 2>/dev/null && return 0
        done
        return 1
        ;;
    pacman)
        # (whoever holds it has it open: pacman, or what installs with its
        # library)
        [ -e "$pacman_lock" ] && find /proc/[0-9]*/fd -lname "$pacman_lock" 2>/dev/null | awk -F/ '{ print $3; f = 1; exit } END { exit !f }'
        ;;
    *) return 1 ;;
    esac
}
wait_for_it() {
    _pid=$(held) || return 0
    _who=$(ps -p "$_pid" -o comm= 2>/dev/null)
    echo "Another program installs packages on this host now${_who:+ ($_who)}: waiting for it, 15 minutes at most"
    _n=0
    while [ "$_n" -lt "${MAIA_PATIENCE:-900}" ] && held >/dev/null; do sleep 3; _n=$((_n + 3)); done
    if held >/dev/null; then echo "It still does: $name is tried all the same"; else echo "It is done, after $_n seconds"; fi
}
# left_lock: pacman's lock is a file that is there, and pacman refuses to work
# for as long as it is. One that was killed, or that a power cut ended, leaves
# it behind.
left_lock() {
    [ -e "$pacman_lock" ] && [ -d /proc/self/fd ] || return 0
    if held >/dev/null; then return 0; fi
    echo "$pacman_lock is left of a pacman that no longer runs, an install that was cut off: it is removed"
    rm -f "$pacman_lock"
}
go() {
    wait_for_it
    [ "$name" != pacman ] || left_lock
    case "$name" in
    # (for one that comes just now)
    apt-get) "$real" -o "DPkg::Lock::Timeout=${MAIA_PATIENCE:-900}" "$@" ;;
    pkg) LOCK_WAIT=1 LOCK_RETRIES=${MAIA_PATIENCE:-900} "$real" "$@" ;;
    *) "$real" "$@" ;;
    esac
}

go "$@"
st=$?
# (130, 143: it was stopped)
case "$st" in 0 | 130 | 143) exit "$st" ;; esac
# a package that there is not is not there a moment later either
again=1
case "$name" in
apt-get) case " $* " in *" update "*) ;; *) "$real" -s "$@" >/dev/null 2>&1 </dev/null || again=0 ;; esac ;;
yum | dnf) if "$real" --assumeno "$@" </dev/null 2>&1 | grep -q -i -e 'unable to find a match' -e 'no match for argument'; then again=0; fi ;;
pkg) if [ "$1" = install ]; then ( shift; "$real" install -n "$@" ) </dev/null 2>&1 | grep -q 'No packages available' && again=0; fi ;;
esac
if [ "$again" = 1 ]; then
    echo "$name did not do it (status $st): once more, in ten seconds"
    sleep "${MAIA_PAUSE:-10}"
    if [ "$name" = apt-get ]; then
        # (what an install that was interrupted left half done; and packages
        # that a mirror has newer ones of by now)
        if [ -n "$(dpkg --audit 2>/dev/null)" ] || [ -n "$(ls -A /var/lib/dpkg/updates 2>/dev/null)" ]; then dpkg --configure -a </dev/null; fi
        "$real" update >/dev/null 2>&1 </dev/null
    fi
    go "$@"
    st=$?
fi
if [ "$st" != 0 ] && [ -f "${MAIA_INSTALL_RECORD:-}" ]; then
    echo "PACKAGES=$name $*" >>"$MAIA_INSTALL_RECORD"
fi
exit "$st"
