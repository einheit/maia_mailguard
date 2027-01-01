# frontend/import-ssh.sh: the old hosts of an earlier Maia Mailguard, reached
# over ssh (./install --import USER@HOST, docs/import.txt). Read by
# frontend/import.sh.
#
# An old host is named by a login there: USER@HOST, or ssh://USER@HOST:PORT. A
# FreeBSD jail, which often has no ssh server, is named behind its host, by its
# name, its number or its host name: USER@HOST/JAIL. maia-export runs in that
# jail then, with jexec. No other jail is looked into: where the one that was
# named is not there, or has no Maia, those that run are listed, no more.
#
# maia-export is taken there, into a folder of that user's own, and run as
# root: with sudo, doas or su where the login is not root's. Its file comes
# back the same way, and the folder there is removed. What is asked for on the
# way, a password or whether the host's key is right, ssh, sudo and su ask for
# themselves, on the terminal: nothing here sees it.
#
# Where the installer was itself started with sudo or doas, ssh runs as the
# user who did so: the keys and the settings in ~/.ssh are theirs.
#
# One connection to each host serves for all of it, and stays open until the
# old database has been copied, which can go through it too. ssh-logins, in
# import_in and then in import_home, has a line for each, with tabs between:
#
#   HOST    the old host, as maia-export names it
#   LOGIN   the login, as it was given
#   HOW     "old" where the server knows only methods that ssh does not use
#           by itself any more, or "-"
#   DIR     the folder of the open connection, or "-"
#   LOCAL   for a jail: the address that its 127.0.0.1 is, seen from its host;
#           "none" where the host does not reach it, "?" where that is not
#           known yet, and "-" where the two are the same
#
# old-database (frontend/import-db.sh) has two lines more:
#
#   there    the old database's server, as the old host calls it
#   through  the old host that is gone through, where that is needed
ssh_dir= ssh_there= ssh_how= ssh_at= ssh_jail= ssh_jid= ssh_local=-

import_ssh_file() { if [ -n "$import_in" ]; then echo "$import_in/ssh-logins"; else echo "$import_home/ssh-logins"; fi; }
# import_ssh_batch: is there nobody who could be asked?
import_ssh_batch() { [ "${MAIA_INSTALL_UNATTENDED:-${UNATTENDED:-0}}" = 1 ] || ! ( : </dev/tty ) 2>/dev/null; }

# import_ssh_login LOGIN: read into ssh_user, ssh_host, ssh_port and ssh_jail,
# and ssh_name for people. Status 1, with $problem, where it is none.
import_ssh_login() {
    _sl=${1#ssh://}
    _sl=${_sl%/}
    ssh_name=$_sl ssh_user= ssh_port= ssh_jail= ssh_jid= ssh_local=-
    case "$_sl" in */*) ssh_jail=${_sl#*/} _sl=${_sl%%/*} ssh_local="?" ;; esac
    case "$_sl" in *@*) ssh_user=${_sl%@*} _sl=${_sl##*@} ;; esac
    case "$_sl" in
    *"]:"*) ssh_port=${_sl##*:} _sl=${_sl%:*} ;;
    *:*:*) ;;
    *:*) ssh_port=${_sl##*:} _sl=${_sl%:*} ;;
    esac
    ssh_host=$(printf '%s' "$_sl" | tr -d '][')
    problem="'$ssh_name' is not a login that ssh can use: name it as you@old-host, or ssh://you@old-host:PORT. A FreeBSD jail is named behind its host: you@old-host/JAIL."
    case "$ssh_host" in "" | -* | *[!A-Za-z0-9._:-]*) return 1 ;; esac
    case "$ssh_user" in -* | *[!A-Za-z0-9._@+-]*) return 1 ;; esac
    case "$ssh_port" in *[!0-9]*) return 1 ;; esac
    case "$ssh_jail" in -* | *[!A-Za-z0-9._-]*) return 1 ;; esac
    problem=
    # whose ssh it is
    ssh_as=
    if [ "$(id -u)" = 0 ]; then
        for _su in "${SUDO_USER:-}" "${DOAS_USER:-}"; do
            case "$_su" in "" | root | -* | *[!A-Za-z0-9._@+-]*) continue ;; esac
            if id "$_su" >/dev/null 2>&1; then ssh_as=$_su; break; fi
        done
    fi
}
# import_ssh OPTIONS [COMMAND]: ssh to that host, with more options (words
# without spaces). A command is read by the login's shell there, which can be
# csh: it is one word here, and "sh -c '...'" for all but the plainest.
import_ssh() {
    _xo=$1
    shift
    # (a server from before 2016 knows an RSA key's signature in its old form alone,
    # which ssh does not offer by itself any more. It is only used there.)
    # shellcheck disable=SC2086
    set -- ssh -a -x -o "ControlPath=$ssh_dir/c/s" -o ServerAliveInterval=30 -o PermitLocalCommand=no -o RemoteCommand=none \
        -o PubkeyAcceptedKeyTypes=+ssh-rsa \
        ${ssh_port:+-p "$ssh_port"} ${ssh_user:+-l "$ssh_user"} $ssh_how $_xo "$ssh_host" "$@"
    if [ -z "$ssh_as" ]; then
        "$@"
        return
    fi
    if [ -n "${SSH_AUTH_SOCK:-}" ]; then set -- env "SSH_AUTH_SOCK=$SSH_AUTH_SOCK" "$@"; fi
    if [ "$ssh_as" = "${SUDO_USER:-}" ] && command -v sudo >/dev/null 2>&1; then
        sudo -H -u "$ssh_as" "$@"
        return
    fi
    # (doas lets root become another only where doas.conf says so)
    for _xw in "$@"; do printf "'%s' " "$(printf '%s' "$_xw" | sed "s/'/'\\\\''/g")"; done >"$ssh_dir/run"
    chmod 644 "$ssh_dir/run"
    su "$ssh_as" -c "sh $ssh_dir/run"
}
# import_ssh_old: the options that let ssh talk to a server of about 2010, of
# those that the ssh here still has
import_ssh_old() {
    for _oq in "kex KexAlgorithms diffie-hellman-group14-sha1 diffie-hellman-group-exchange-sha1 diffie-hellman-group1-sha1" \
        "key HostKeyAlgorithms ssh-rsa ssh-dss" \
        "cipher Ciphers aes128-cbc 3des-cbc" "mac MACs hmac-sha1 hmac-md5"; do
        # shellcheck disable=SC2086
        set -- $_oq
        _ok=$1 _on=$2 _ol=
        shift 2
        for _oa in "$@"; do
            if ssh -Q "$_ok" 2>/dev/null | grep -x -e "$_oa" >/dev/null; then _ol="$_ol,$_oa"; fi
        done
        [ -z "$_ol" ] || printf ' -o %s=+%s' "$_on" "${_ol#,}"
    done
}
# import_ssh_open [old]: the connection. Status 1, with $problem.
import_ssh_open() {
    ssh_how=
    [ "${1:-}" != old ] || ssh_how=$(import_ssh_old)
    if ! command -v ssh >/dev/null 2>&1; then
        problem="There is no ssh on this host. Install it (the package openssh, openssh-client or openssh-clients), or bring the files of maia-export here yourself."
        return 1
    fi
    ssh_dir=$(mktemp -d /tmp/maia-ssh.XXXXXX) && chmod 711 "$ssh_dir" && mkdir "$ssh_dir/c" && chmod 700 "$ssh_dir/c" || { problem="No temporary folder could be made."; return 1; }
    [ -z "$ssh_as" ] || chown "$ssh_as" "$ssh_dir/c"
    _ob=
    if import_ssh_batch; then _ob="-o BatchMode=yes"; fi
    while :; do
        # (what it says goes into a file, also later, as of a port it may not forward)
        if import_ssh "$_ob -E $ssh_dir/c/log -o ClearAllForwardings=yes -o ConnectTimeout=30 -o ControlMaster=yes -o ControlPersist=4h" true </dev/null >/dev/null 2>"$ssh_dir/said" \
            && import_ssh "-O check" </dev/null >/dev/null 2>&1; then
            ssh_at=$(import_ssh_at "$ssh_name")
            return 0
        fi
        cat "$ssh_dir/c/log" >>"$ssh_dir/said" 2>/dev/null
        rm -f "$ssh_dir/c/log"
        _os=$(tr -d '\r' <"$ssh_dir/said" | grep . | tail -n 1)
        [ -z "$ssh_how" ] && grep -E 'no matching (host key type|key exchange method|cipher|MAC)' "$ssh_dir/said" >/dev/null || break
        if import_ssh_batch; then
            [ "${MAIA_IMPORT_OLD_SSH:-0}" = 1 ] || { _os="$_os (MAIA_IMPORT_OLD_SSH=1 allows such old methods for this connection)"; break; }
        else
            echo
            warn "$ssh_name has an old ssh server. It knows only methods that ssh does not use"
            warn "by itself any more, as they are weak: $(printf '%s\n' "$_os" | sed 's/.*[Tt]heir offer: //')"
            ask "Allow them, for this connection alone? [Y/n]"
            read -r _oa || _oa=n
            case "$_oa" in [Nn]*) _os="its old ssh server was not to be used"; break ;; esac
        fi
        ssh_how=$(import_ssh_old)
    done
    # (the last line says that it did not work, and one before it often why)
    grep -v -e 'Permanently added' -e '^[^A-Za-z]*$' "$ssh_dir/said" | sed '$d' | cut -c1-200 | sed 's/^/  /'
    _os=${_os%.}
    problem="No login on $ssh_name over ssh${ssh_as:+ (as $ssh_as here)}: ${_os:-it did not say why}."
    case "$_os" in
    *"ermission denied"*)
        [ "$ssh_user" != root ] || problem="$problem Many systems let nobody log in as root over ssh: name your own account there, and sudo, doas or su is used on it." ;;
    *"error in libcrypto"* | *"no matching"* | *"ad key types"* | *"rypto"*)
        problem="$problem This system may not allow what the old server needs at all. Bring the files of maia-export here yourself (docs/import.txt)." ;;
    esac
    rm -rf "${ssh_dir:?}"
    ssh_dir=
    return 1
}
# import_ssh_note HOST LOGIN: the connection that is open, for later
import_ssh_note() {
    _nf=$(import_ssh_file)
    if [ -f "$_nf" ]; then awk -F "$import_tab" -v h="$1" '$1 != h' "$_nf" >"$_nf.new"; else : >"$_nf.new"; fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$(if [ -n "$ssh_how" ]; then echo old; else echo -; fi)" "${ssh_dir:--}" "$ssh_local" >>"$_nf.new"
    chmod 600 "$_nf.new"
    mv -f "$_nf.new" "$_nf"
}
import_ssh_field() { awk -F "$import_tab" -v h="$1" -v n="$2" '$1 == h { v = $n } END { print v }' "$(import_ssh_file)" 2>/dev/null; }
import_ssh_hosts() { cut -f 1 "$(import_ssh_file)" 2>/dev/null; }
# import_ssh_use HOST: that old host's connection: the one that is open, or a new
# one. Status 1, with $problem.
import_ssh_use() {
    _ul=$(import_ssh_field "$1" 2)
    [ -n "$_ul" ] || { problem="No login is known for $1."; return 1; }
    import_ssh_login "$_ul" || return 1
    _uj=$(import_ssh_field "$1" 5)
    [ -z "$_uj" ] || ssh_local=$_uj
    ssh_dir=$(import_ssh_field "$1" 4) _uh=$(import_ssh_field "$1" 3) ssh_how=
    [ "$_uh" != old ] || ssh_how=$(import_ssh_old)
    if [ -n "$ssh_dir" ] && [ -d "$ssh_dir/c" ] && import_ssh "-O check" </dev/null >/dev/null 2>&1; then return 0; fi
    if import_ssh_ours "$ssh_dir"; then rm -rf "${ssh_dir:?}"; fi
    echo "Logging in on $(import_ssh_at "$ssh_name") with ssh."
    import_ssh_open "$_uh" || return 1
    import_ssh_note "$1" "$_ul"
}
# import_ssh_at LOGIN: the login itself, without a jail behind it
import_ssh_at() { _at=${1#ssh://}; echo "${_at%%/*}"; }
# import_ssh_ours DIR: is it a folder of a connection?
import_ssh_ours() { case "$1" in /tmp/maia-ssh.*/* | /tmp/maia-ssh.*..*) return 1 ;; /tmp/maia-ssh.*) return 0 ;; *) return 1 ;; esac; }
# import_ssh_end DIR: that connection ends. (Over its socket alone: the host's
# name does not matter)
import_ssh_end() {
    import_ssh_ours "$1" && [ -d "$1" ] || return 0
    if [ -S "$1/c/s" ]; then ssh -o "ControlPath=$1/c/s" -O exit "${ssh_host:-old-host}" </dev/null >/dev/null 2>&1; fi
    rm -rf "${1:?}"
}
# import_ssh_again: a connection with the login of ssh_name that is open already:
# for another jail of the same host, or after a jail's name that was wrong.
# Status 1 where there is none.
import_ssh_again() {
    _ab=$(import_ssh_at "$ssh_name")
    if [ -n "$ssh_dir" ] && [ "$ssh_at" = "$_ab" ] && import_ssh "-O check" </dev/null >/dev/null 2>&1; then return 0; fi
    # (one that came to nothing)
    if [ -n "$ssh_dir" ] && ! cut -f 4 "$(import_ssh_file)" 2>/dev/null | grep -x -F -e "$ssh_dir" >/dev/null; then import_ssh_end "$ssh_dir"; fi
    ssh_dir= ssh_how=
    for _ah in $(import_ssh_hosts); do
        [ "$(import_ssh_at "$(import_ssh_field "$_ah" 2)")" = "$_ab" ] || continue
        ssh_dir=$(import_ssh_field "$_ah" 4)
        [ "$(import_ssh_field "$_ah" 3)" != old ] || ssh_how=$(import_ssh_old)
        if import_ssh_ours "$ssh_dir" && import_ssh "-O check" </dev/null >/dev/null 2>&1; then ssh_at=$_ab; return 0; fi
        ssh_dir= ssh_how=
    done
    return 1
}
# import_ssh_known FILE [open]: the logins that FILE has (a folder with exports
# keeps them too, ./install --import-save), but for hosts that were reached now.
# "open": the connections it names can still be there.
import_ssh_known() {
    [ -s "$1" ] || return 0
    _kf=$(import_ssh_file)
    for _kh in $(cut -f 1 "$1"); do
        [ -z "$(import_ssh_field "$_kh" 2)" ] || continue
        awk -F "$import_tab" -v h="$_kh" -v open="${2:-}" '$1 == h { l = $2; w = $3; d = $4; j = $5 }
            END { printf "%s\t%s\t%s\t%s\t%s\n", h, l, (w == "" ? "-" : w), (open == "" || d == "" ? "-" : d), (j == "" ? "-" : j) }' "$1" >>"$_kf"
    done
    [ ! -f "$_kf" ] || chmod 600 "$_kf"
}
# import_ssh_close [HOST]: all connections, but for that host's
import_ssh_close() {
    if [ -n "$ssh_there" ] && [ -n "$ssh_dir" ]; then import_ssh "" "rm -rf $ssh_there" </dev/null >/dev/null 2>&1; fi
    ssh_there=
    for _cd in $(awk -F "$import_tab" -v h="${1:-}" '$1 != h { print $4 }' "$(import_ssh_file)" 2>/dev/null) "${ssh_dir:-}"; do
        [ -z "${1:-}" ] || [ "$_cd" != "$(import_ssh_field "$1" 4)" ] || continue
        import_ssh_end "$_cd"
    done
    ssh_dir=
}

# --------------------------------------------------------------------------
# The jails of a FreeBSD host
# --------------------------------------------------------------------------
# import_ssh_jls [JAIL]: what jls says on the host whose connection is open, in
# $ssh_dir/jails, a line each, with tabs between:
#
#   jail NUMBER NAME HOSTNAME IP4 ADDRESSES VNET    one that runs
#   set FILE COMMAND                                JAIL is set up in FILE;
#                                                   COMMAND starts it
#
# A jail has the name that jail.conf or rc.conf gives it. Before FreeBSD 8 it
# had none: rc.d/jail wrote its number into a file with that name. None of this
# needs root. Status 1 where that host has no jls.
import_ssh_jls() {
    { echo "want='${1:-}'"; cat <<'JLS'; } | import_ssh "" "sh -s" 2>/dev/null | LC_ALL=C tr -cd '\t\n -~' >"$ssh_dir/jails"
PATH=$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/sbin:/usr/bin:/bin
export PATH
command -v jls >/dev/null 2>&1 || exit 0
echo jls
by_file() {
    n=
    for f in /var/run/jail_*.id; do
        if [ -f "$f" ] && [ "$(cat "$f" 2>/dev/null)" = "$1" ]; then n=${f#/var/run/jail_}; n=${n%.id}; fi
    done
}
value() {
    v=$(jls -j "$1" "$2" 2>/dev/null)
    if [ "$v" = '""' ] || [ "$v" = - ]; then v=; fi
}
case "$(uname -r)" in
[1-7].*)
    jls | sed 1d | while read j ip host path; do
        by_file "$j"
        printf 'jail\t%s\t%s\t%s\tnew\t%s\t\n' "$j" "$n" "$host" "$ip"
    done
    ;;
*)
    for j in $(jls jid); do
        value "$j" name; name=$v
        if [ "$name" = "$j" ]; then by_file "$j"; name=$n; fi
        value "$j" host.hostname; host=$v
        value "$j" ip4; ip4=$v
        value "$j" ip4.addr; ip=$v
        value "$j" vnet
        printf 'jail\t%s\t%s\t%s\t%s\t%s\t%s\n' "$j" "$name" "$host" "$ip4" "$ip" "$v"
    done
    ;;
esac
[ -n "$want" ] || exit 0
start="service jail onestart $want"
[ -x /usr/sbin/service ] || start="/etc/rc.d/jail onestart $want"
t=$(printf '\t')
w=$(echo "$want" | sed 's/[.]/[.]/g')
# (in the names of rc.conf, all but letters and digits is _)
u=$(echo "$want" | sed 's/[^A-Za-z0-9]/_/g')
for f in /etc/jail.conf /etc/jail.conf.d/*.conf; do
    [ -r "$f" ] || continue
    if sed 's/#.*//' "$f" | grep -E "^[ $t]*[\"']?$w[\"']?[ $t]*([{]|\$)" >/dev/null; then printf 'set\t%s\t%s\n' "$f" "$start"; fi
done
for f in "/etc/jail.$want.conf"; do
    if [ -f "$f" ]; then printf 'set\t%s\t%s\n' "$f" "$start"; fi
done
for f in /etc/rc.conf /etc/rc.conf.local /etc/rc.conf.d/jail; do
    [ -r "$f" ] || continue
    if grep -E "^[ $t]*jail_($w|$u)_(rootdir|hostname|conf)=" "$f" >/dev/null; then printf 'set\t%s\t%s\n' "$f" "$start"; fi
done
JLS
    grep -x jls "$ssh_dir/jails" >/dev/null 2>&1
}
# import_ssh_running: the jails that run there, as lines for people
import_ssh_running() {
    awk -F "$import_tab" '
        $1 == "jail" { n++; j[n] = $2; m[n] = $3; h[n] = $4; if (length($2) > a) a = length($2); if (length($3) > b) b = length($3) }
        END {
            if (!n) { print "No jail runs there."; exit }
            print "Running there:"
            for (i = 1; i <= n; i++) {
                l = sprintf("  %" a "s  %-" (b ? b : 1) "s", j[i], m[i])
                if (h[i] != "") l = l "  (" h[i] ")"
                sub(/ +$/, "", l)
                print l
            }
        }' "$ssh_dir/jails"
}
# import_ssh_jail: the jail that the login names, among those that run: its number
# in ssh_jid, its name in ssh_jail and ssh_name, as the number is another one
# after each start; and ssh_local. Status 1, with $problem.
import_ssh_jail() {
    [ -n "$ssh_jail" ] || return 0
    _jo=$(import_ssh_at "$ssh_name")
    if ! import_ssh_jls "$ssh_jail"; then
        problem="$_jo is not a FreeBSD host with jails (it has no jls): name it without /$ssh_jail."
        return 1
    fi
    # (a name comes before a number, and a number before a host name)
    _jl=$(awk -F "$import_tab" -v w="$ssh_jail" '
        $1 != "jail" { next }
        ($3 "") == (w "") { name = $0 }
        ($2 "") == (w "") { number = $0 }
        tolower($4) == tolower(w) { host = $0; hosts++ }
        END { if (name != "") print name; else if (number != "") print number; else if (hosts == 1) print host; else if (hosts) print "several" }' "$ssh_dir/jails")
    if [ -z "$_jl" ]; then
        _js=$(sed -n "s/^set$import_tab//p" "$ssh_dir/jails" | head -n 1)
        if [ -n "$_js" ]; then
            problem="The jail \"$ssh_jail\" is set up on $_jo (${_js%%"$import_tab"*}), but does not run. Start it there: ${_js#*"$import_tab"}"
        else
            problem="There is no running jail \"$ssh_jail\" on $_jo. Is it started, and is that its right name or number? $(import_ssh_running)"
        fi
        return 1
    fi
    if [ "$_jl" = several ]; then
        problem="Several jails on $_jo have the host name $ssh_jail: give the jail's name or number. $(import_ssh_running)"
        return 1
    fi
    _jf() { printf '%s\n' "$_jl" | cut -f "$1"; }
    ssh_jid=$(_jf 2)
    case "$ssh_jid" in "" | *[!0-9]*) problem="jls on $_jo did not say what number the jail \"$ssh_jail\" has."; return 1 ;; esac
    _jn=$(_jf 3)
    case "$_jn" in "" | -* | *[!A-Za-z0-9._-]*) ;; *) ssh_jail=$_jn ;; esac
    ssh_name=$_jo/$ssh_jail
    # (one that has no host name is called by its own)
    ssh_called=
    [ -n "$(_jf 4)" ] || ssh_called=$ssh_jail
    # its 127.0.0.1 is the first address it has; or the host's own, where it has
    # the host's addresses; or, with a network of its own, nobody else's. (jls
    # says "disable" of ip4 for a jail that has addresses of its own)
    ssh_local=$(_jf 6)
    ssh_local=${ssh_local%%,*}
    case "$ssh_local" in *[!0-9.]*) ssh_local= ;; esac
    case "$(_jf 7):$(_jf 5)" in
    new:*) ssh_local=none ;;
    *:inherit) ssh_local=- ;;
    *) [ -n "$ssh_local" ] || ssh_local=none ;;
    esac
}
# import_ssh_nothing: $problem, where maia-export found nothing of Maia's
import_ssh_nothing() {
    if [ -n "$ssh_jail" ]; then
        problem="No Maia Mailguard was found in the jail \"$ssh_jail\" on $(import_ssh_at "$ssh_name"). Is that the right jail? $(import_ssh_running)"
    elif import_ssh_jls && grep "^jail$import_tab" "$ssh_dir/jails" >/dev/null; then
        case "$ssh_name" in *@*:*) _nl=ssh://$ssh_name ;; *@*) _nl=$ssh_name ;; *) _nl=ssh://$ssh_name ;; esac
        problem="No Maia Mailguard was found on $ssh_name itself. If it is in a jail there, name that too: $_nl/JAIL. $(import_ssh_running)"
    else
        problem="No Maia Mailguard was found on $ssh_name. Is that the right host?"
    fi
}

# --------------------------------------------------------------------------
# What an old host is set up with
# --------------------------------------------------------------------------
# import_ssh_run OPTIONS: what is run on the old host: maia-export with OPTIONS,
# as root, in the jail ssh_jid if there is one. It is for shells of about 2008,
# as maia-export is.
import_ssh_run() {
    if import_ssh_batch; then _rb=1; else _rb=0; fi
    echo "d=$ssh_there o='$1' batch=$_rb jail='$ssh_jid' name='$ssh_jail' called='${ssh_called:-}'"
    cat <<'RUN'
PATH=$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/sbin:/usr/bin:/bin:/usr/pkg/sbin:/usr/pkg/bin
export PATH
if [ "${1:-}" = go ]; then
    echo ran >"$d/ran"
    if [ -n "$jail" ]; then
        # (a folder in the jail, which does not see this one. It goes again,
        # however this ends)
        umask 077
        j=$(/usr/sbin/jexec "$jail" /bin/sh -c 'cd /; umask 077; for t in /var/tmp /tmp; do x=$t/maia-export.$$; if mkdir $x 2>/dev/null; then cat >$x/maia-export && echo $x; exit; fi; done' <"$d/maia-export" 2>"$d/why")
        if echo "$j" | grep -E '^(/var)?/tmp/maia-export[.][0-9]+$' >/dev/null; then
            trap '/usr/sbin/jexec "$jail" /bin/rm -rf "$j"' 0
            trap 'exit 1' 1 2 15
            [ -z "$called" ] || called="MAIA_EXPORT_HOST=$called; export MAIA_EXPORT_HOST;"
            /usr/sbin/jexec "$jail" /bin/sh -c "cd /; unset TMPDIR; $called sh $j/maia-export $o --out $j --owner 0" 2>"$d/why"
            st=$?
            f=$(/usr/sbin/jexec "$jail" /bin/ls "$j" 2>/dev/null | grep -E '^maia-export-[A-Za-z0-9.-]+[.]tar[.]gz$' | tail -n 1)
            if [ "$st" = 0 ] && [ -n "$f" ]; then
                if /usr/sbin/jexec "$jail" /bin/cat "$j/$f" 2>>"$d/why" >"$d/$f"; then chown "$2" "$d/$f"
                else rm -f "$d/$f"; echo "$f could not be brought out of the jail" >>"$d/why"; st=1; fi
            fi
        else
            echo "it could not be put into the jail: $(grep . "$d/why" | tail -n 1)" >>"$d/why"
            st=1
        fi
    else
        sh "$d/maia-export" $o --out "$d" --owner "$2" 2>"$d/why"
        st=$?
    fi
    cat "$d/why"
    chmod 644 "$d/why"
    [ "$st" != 3 ] || echo nothing >"$d/nothing"
    exit "$st"
fi
me=$(id -u)
[ "$me" != 0 ] || exec sh "$d/run" go 0
here=$(hostname 2>/dev/null || uname -n)
who=$(id -un 2>/dev/null || echo you)
if [ -n "$jail" ]; then echo "maia-export runs in the jail $name on $here, and it takes root there to start it."
else echo "maia-export has to be root on $here."; fi
echo "It only reads, and changes nothing there."
# (first what needs no password)
for how in sudo doas; do
    "$how" -n true >/dev/null 2>&1 </dev/null || continue
    "$how" sh "$d/run" go "$me"
    st=$?
    [ ! -f "$d/ran" ] || exit "$st"
done
# (sudo before 1.7, of 2008, cannot be told not to ask)
old=no
case "$(sudo -n true 2>&1 </dev/null)" in *[Uu]"sage:"*) old=yes ;; esac
if [ "$batch" = 1 ]; then
    [ "$old" = no ] || sudo sh "$d/run" go "$me" </dev/null
    exit
fi
for how in sudo doas su; do
    command -v "$how" >/dev/null 2>&1 || continue
    if [ "$how" = su ]; then
        echo "su asks for ROOT's password on $here:"
        su root -c "sh $d/run go $me"
    else
        # (doas says at once that it is not for this user; sudo only after a password)
        case "$("$how" -n true 2>&1 </dev/null)" in *"not enabled"* | *"not permitted"*) continue ;; esac
        if [ "$how$old" = sudoyes ]; then echo "sudo may ask for the password of $who on $here:"
        else echo "$how asks for the password of $who on $here:"; fi
        "$how" sh "$d/run" go "$me"
    fi
    st=$?
    [ ! -f "$d/ran" ] || exit "$st"
    echo "$how did not do it."
done
exit 1
RUN
}
# import_ssh_ask COMMAND: one that asks on the terminal. (By a file that is open
# on it already: OpenBSD's and NetBSD's ssh hear nothing that is typed to
# /dev/tty itself.)
import_ssh_ask() {
    if [ -t 0 ]; then import_ssh "-t -o LogLevel=ERROR" "$1"
    elif [ -t 1 ]; then import_ssh "-t -o LogLevel=ERROR" "$1" <&1
    elif [ -t 2 ]; then import_ssh "-t -o LogLevel=ERROR" "$1" <&2
    else import_ssh "-t -o LogLevel=ERROR" "$1" </dev/tty; fi
}
import_ssh_get() { import_ssh "" "cat $1" </dev/null >"$2" 2>"$ssh_dir/said"; }
# import_ssh_export WHERE OPTIONS: maia-export run on the host whose connection
# is open; its file in the folder WHERE, its path in ssh_got. Status 1, with
# $problem.
import_ssh_export() {
    ssh_got=
    [ -f maia-export ] || { problem="maia-export is not in this source tree."; return 1; }
    import_ssh_jail || return 1
    # (/var/tmp first, for a dump: /tmp is small on some)
    ssh_there=$(import_ssh "" "sh -c 'umask 077; for t in /var/tmp /tmp; do d=\$t/maia-export.\$\$; if mkdir \$d 2>/dev/null; then cat >\$d/maia-export && echo dir \$d; exit; fi; done'" <maia-export 2>"$ssh_dir/said" \
        | tr -d '\r' | sed -n -e 's,^dir \(/tmp/maia-export\.[0-9][0-9]*\)$,\1,p' -e 's,^dir \(/var/tmp/maia-export\.[0-9][0-9]*\)$,\1,p' | tail -n 1)
    if [ -z "$ssh_there" ] || ! import_ssh_run "$2" | import_ssh "" "cat >$ssh_there/run" 2>"$ssh_dir/said"; then
        problem="maia-export could not be put on $ssh_name: $(grep . "$ssh_dir/said" | tail -n 1)"
        [ -s "$ssh_dir/said" ] || problem="maia-export could not be put on $ssh_name: neither /var/tmp nor /tmp could be written to, or that login has no shell."
        return 1
    fi
    if import_ssh_batch; then
        import_ssh "" "sh $ssh_there/run" </dev/null 2>&1
    else
        import_ssh_ask "sh $ssh_there/run"
    fi
    _es=$?
    import_ssh "" "ls $ssh_there" </dev/null 2>/dev/null | tr -d '\r' >"$ssh_dir/there"
    _ef=$(grep -E '^maia-export-[A-Za-z0-9.-]+\.tar\.gz$' "$ssh_dir/there" | tail -n 1)
    if [ -z "$_ef" ]; then
        if grep -x nothing "$ssh_dir/there" >/dev/null; then import_ssh_nothing
        elif grep -x ran "$ssh_dir/there" >/dev/null; then
            _ew=$(import_ssh "" "cat $ssh_there/why" </dev/null 2>/dev/null | tr -d '\r' | grep . | tail -n 1)
            problem="maia-export wrote nothing on $ssh_name${_ew:+: ${_ew#maia-export: }}"
        else problem="maia-export could not be run as root on $ssh_name (status $_es). The account needs sudo or doas there, or root's password for su."; fi
    else
        ssh_got=$1/$_ef
        ( umask 077; : >"$ssh_got" )
        if ! behind "Fetching what it wrote" import_ssh_get "$ssh_there/$_ef" "$ssh_got"; then
            problem="$_ef could not be fetched from $ssh_name: $(grep . "$ssh_dir/said" | tail -n 1)"
        elif ! gzip -dc <"$ssh_got" >/dev/null 2>&1; then
            problem="$_ef did not arrive from $ssh_name as it is there. Does something in that login's shell setup (.bashrc, .cshrc) print a text?"
        else problem=; fi
        [ -z "$problem" ] || rm -f "$ssh_got"
    fi
    import_ssh "" "rm -rf $ssh_there" </dev/null >/dev/null 2>&1
    ssh_there=
    [ -z "$problem" ]
}
# import_ssh_connect LOGIN: the connection with it, said as what comes next.
# Status 1, with $problem.
import_ssh_connect() {
    import_ssh_login "$1" || return 1
    if [ -n "$ssh_jail" ]; then stage "The jail $ssh_jail on $(import_ssh_at "$ssh_name"), over ssh"
    else stage "The old host $ssh_name, over ssh"; fi
    import_ssh_again || import_ssh_open
}
# import_ssh_fetch LOGIN: one old host's settings, into import_in
import_ssh_fetch() {
    import_ssh_connect "$1" || return 1
    if import_ssh_batch; then _fo="--yes --no-dump"; else _fo=--no-dump; fi
    import_ssh_export "$import_in" "$_fo" || return 1
    import_unpack "$ssh_got" || return 1
    rm -f "$ssh_got"
    import_ssh_note "$_host" "$ssh_name"
    ok "fetched what $_host is set up with. Nothing was changed there, and nothing is left"
}
# import_ssh_each COMMAND LOGIN OTHERS: COMMAND LOGIN, for one old host. Where it
# does not work, somebody who is there is asked for the right login, as what
# was fetched from OTHERS (1, where there are more) is not to be fetched again.
# Status 2: this one is left out. 1: with $problem, it ends there.
import_ssh_each() {
    _each=$2
    until "$1" "$_each"; do
        if import_ssh_batch; then return 1; fi
        fail "$problem"
        echo
        if [ "$3" = 1 ]; then
            echo "Type its right login, or press Enter to try this one again. What the others"
            echo "gave is kept: \"skip\" goes on without this one, and \"stop\" ends it here."
        else echo "Type the right login, or press Enter to try this one again. \"stop\" ends it here."; fi
        while :; do
            ask "Login [${_each#ssh://}]:"
            read -r _eacha || return 1
            case "$_eacha" in
            "") ;;
            [Ss][Tt][Oo][Pp]) return 1 ;;
            [Ss][Kk][Ii][Pp]) if [ "$3" = 1 ]; then return 2; fi ;;
            esac
            if [ -z "$_eacha" ]; then break; fi
            if import_ssh_login "$_eacha"; then _each=ssh://$ssh_name; break; fi
            fail "$problem"
        done
    done
}
# import_ssh_dump HOST: a dump of the old database, made there and fetched. It
# goes beside import_home, as it can be large.
import_ssh_dump() {
    import_ssh_use "$1" || return 1
    echo "The dump is made on $ssh_name, and fetched. With a large quarantine that takes a while."
    mkdir -p "${import_home%/*}"
    # (the parts as they were said to be, the first time)
    _dp=$(sed -n "s/^parts$import_tab//p" "$import_in/$1/manifest" 2>/dev/null | head -n 1)
    import_ssh_export "${import_home%/*}" "--dump --yes${_dp:+ --parts $_dp}" || return 1
    mkdir -p "$import_in/$1"
    printf '%s\n' "$ssh_got" >"$import_in/$1/archive"
    rm -f "$import_in/database.sql.gz"
    ok "the dump is in $ssh_got: delete that once this host does all it should"
}

# --------------------------------------------------------------------------
# The old database, through an old host
# --------------------------------------------------------------------------
import_old_file() { echo "${import_old:-$import_in/old-database}"; }
import_old_value() { sed -n "s/^$1$import_tab//p" "$(import_old_file)" 2>/dev/null | head -n 1; }
# import_ssh_for_db: the old host that reaches the old database, among those
# with a login
import_ssh_for_db() {
    [ -s "$(import_ssh_file)" ] || return 1
    _dbh=$(sed -n "s/^database$import_tab//p" "$(dirname "$(import_ssh_file)")/used" 2>/dev/null | head -n 1)
    if [ -n "$_dbh" ] && [ -n "$(import_ssh_field "$_dbh" 2)" ]; then echo "$_dbh"; return 0; fi
    # (another one has nothing of a server that only answers its own host)
    case "$(import_old_value there)" in "" | 127.* | ::1) return 1 ;; esac
    import_ssh_hosts | head -n 1
}
import_through_off() {
    _tf=$(import_old_file)
    grep -v "^through$import_tab" "$_tf" >"$_tf.new"
    chmod 600 "$_tf.new"
    mv -f "$_tf.new" "$_tf"
}
import_through_on() {
    import_through_off
    printf 'through\t%s\n' "$1" >>"$(import_old_file)"
}
import_through_words() { echo "through ssh to $(import_ssh_field "$(import_old_value through)" 2)"; }
# import_through_far: the old database's server and port, as the ssh server of the
# open connection reaches them: _tt and _tp. What a jail calls 127.0.0.1 is
# another address for its host, whose own 127.0.0.1 can have another database.
# Status 1, with $problem.
import_through_far() {
    _tt=$(import_old_value there) _tp=$(import_old_value port)
    [ -n "$_tp" ] || case "$(import_old_value type)" in pgsql) _tp=5432 ;; *) _tp=3306 ;; esac
    case "$_tt" in
    localhost | 127.* | ::1)
        if [ "$ssh_local" = "?" ]; then
            import_ssh_jail || return 1
            import_ssh_note "$1" "$ssh_name"
        fi
        case "$ssh_local" in
        "" | -) ;;
        none)
            problem="the jail of $ssh_name has a network of its own, and its host does not reach the database at 127.0.0.1 in it"
            return 1
            ;;
        *) _tt=$ssh_local ;;
        esac
        ;;
    *:*) _tt="[$_tt]" ;;
    esac
    case "$_tt" in ::1) _tt="[::1]" ;; esac
}
# import_through: opens the way to the old database that old-database names, where
# it names one: import_port is its end on this host. Status 1, with $problem.
import_through() {
    import_port=
    _tv=$(import_old_value through)
    [ -n "$_tv" ] || return 0
    import_ssh_use "$_tv" || return 1
    import_through_far "$_tv" || return 1
    _tl=$((20000 + $$ % 20000)) _tn=0
    while [ "$_tn" -lt 20 ]; do
        if import_ssh "-O forward -L 127.0.0.1:$_tl:$_tt:$_tp" </dev/null >/dev/null 2>"$ssh_dir/said"; then
            import_port=$_tl
            return 0
        fi
        _tl=$((_tl + 7)) _tn=$((_tn + 1))
    done
    problem="no port on this host could be forwarded to $_tt:$_tp $(import_through_words): $(grep . "$ssh_dir/said" | tail -n 1)"
    return 1
}
# import_through_shut: is the server not reached from there either? Then $problem
# says why.
import_through_shut() {
    _tv=$(import_old_value through)
    import_ssh_use "$_tv" || return 0
    import_through_far "$_tv" || return 0
    if import_ssh "-W $_tt:$_tp" </dev/null >/dev/null 2>"$ssh_dir/said"; then return 1; fi
    # (why is what the connection itself was told: "channel 3: open failed: ...")
    _tw=$(sed -n 's/.*open failed: //p' "$ssh_dir/c/log" "$ssh_dir/said" 2>/dev/null | tr -d '\r' | tail -n 1)
    case "$_tw" in
    *rohibited*) problem="the ssh server of $ssh_name does not forward ports (AllowTcpForwarding in its sshd_config)" ;;
    *) problem="seen from $ssh_name, nothing answers on $_tt:$_tp either${_tw:+ (${_tw#connect failed: })}" ;;
    esac
    return 0
}
