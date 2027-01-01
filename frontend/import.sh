# frontend/import.sh: the settings of an earlier Maia Mailguard, as maia-export
# packed them on its hosts, for a new install (./install --import, docs/
# import.txt). Read by frontend/questions.sh, by get-info.sh for an unattended
# install, and by what puts them in place later, from the top of the source
# tree. It needs installer-lib.sh's functions.
#
# What was exported is read as text: nothing in it is run. An export is a file
# that somebody brought here, so it is unpacked with care.
#
# It is kept, for root alone, in import_home until the install is done with it
# and somebody deletes it:
#
#   HOST/            what was exported there: manifest, maiad.conf or
#                    amavisd.conf, maia.conf, config.php, postfix/,
#                    spamassassin/, templates/, cron, database
#   HOST/archive     the export file's path, where it has a dump of the database
#   ssh-logins       the old hosts that were reached over ssh, and how
#                    (frontend/import-ssh.sh)
#   used             which host's each part is: "filter HOST", a tab between;
#                    filter, maia, web, postfix, spamassassin, templates, cron,
#                    database
#   domains          DOMAIN, ROUTE, NOTE: of all its mail servers together
#   text             what their Postfix had that is not taken over
import_home=${MAIA_IMPORT_HOME:-/var/backups/maia-import}
import_tab=$(printf '\t')
import_in=
. ./frontend/import-ssh.sh

# import_wanted: this install takes over an earlier Maia (installer.tmpl)
import_wanted() { [ -n "$(tmpl IMPORT)" ] && [ -f "$import_home/used" ]; }

# import_fact HOST NAME: from its manifest
import_fact() { sed -n "s/^$2$import_tab//p" "$import_in/$1/manifest" 2>/dev/null | head -n 1; }
# import_db HOST NAME: how its database was reached
import_db() { sed -n "s/^$2$import_tab//p" "$import_in/$1/database" 2>/dev/null | head -n 1; }
# import_of ROLE: the host whose files count for it, or nothing
import_of() { sed -n "s/^$1$import_tab//p" "$import_in/used" 2>/dev/null | head -n 1; }
# import_setting FILE NAME: a plain value that a line of Perl or PHP gives it
import_setting() {
    sed -n "s/^[ $import_tab]*\\\$$2[ $import_tab]*=[ $import_tab]*[\"']\\{0,1\\}\\([^\"';]*\\)[\"']\\{0,1\\}[ $import_tab]*;.*/\\1/p" "$1" 2>/dev/null | tail -n 1
}
# import_filter HOST: its scanner's configuration, under either name
import_filter() {
    for _if in maiad.conf amavisd.conf; do
        if [ -f "$import_in/$1/$_if" ]; then echo "$import_in/$1/$_if"; return 0; fi
    done
    return 1
}
# import_file ROLE HOST: its file or folder for that, if it has one
import_file() {
    case "$1" in
    filter) import_filter "$2"; return ;;
    maia) _if=maia.conf ;;
    web) _if=config.php ;;
    postfix) _if=postfix/postconf-n ;;
    *) _if=$1 ;;
    esac
    [ -e "$import_in/$2/$_if" ] && echo "$import_in/$2/$_if"
}
# import_parts_words PARTS: scan,mx in words
import_parts_words() {
    _iw=
    for _ip in $(echo "$1" | tr ',' ' '); do
        case "$_ip" in
        scan) _ip="scanner" ;;
        mx) _ip="mail server" ;;
        web) _ip="web interface" ;;
        cron) _ip="maintenance jobs" ;;
        esac
        _iw="$_iw${_iw:+, }$_ip"
    done
    printf '%s' "$_iw"
}

# import_done: the temporary folder goes, and the connections to old hosts
import_done() {
    [ "${import_kept:-0}" = 1 ] || import_ssh_close
    if [ -n "$import_in" ] && [ "$import_in" != "$import_home" ] && [ -d "$import_in" ]; then rm -rf "${import_in:?}"; fi
}

# import_extract FILE DIR LIST: the names in LIST, from FILE, into DIR, for root
# alone. LIST has all but the dump of the database.
import_extract() (
    umask 077
    _file=$1 _dir=$2 _list=$3
    set --
    if [ "$(uname -s)" = OpenBSD ]; then
        # (its tar did not take the files by their names; one whose name a
        # substitution takes away, it leaves out)
        set -- -s '#^.*/database\.sql\.gz$##'
    else
        while IFS= read -r _n; do set -- "$@" "$_n"; done <"$_list"
    fi
    cd "$_dir" || exit 1
    gzip -dc <"$_file" | tar -x -f - "$@" || exit 1
    chown -R 0:0 . 2>/dev/null
    chmod -R go-rwx .
)
# import_unpack FILE: into import_in/HOST. Only a file of maia-export's own
# making: one folder at its top, plain files and folders in it, and no way out
# of it. Status 1 with $problem.
import_unpack() {
    _names=$import_in/.names
    if ! gzip -dc <"$1" 2>/dev/null | tar tf - >"$_names" 2>/dev/null || [ ! -s "$_names" ]; then
        problem="$1 is not a file that maia-export wrote: it cannot be unpacked."
        return 1
    fi
    _top=$(sed -n '1s,/.*,,p' "$_names")
    [ -n "$_top" ] || _top=$(sed -n 1p "$_names")
    _host=${_top#maia-export-}
    # (every name in that folder, none with ".." in it, and nothing but plain
    # files and folders)
    if [ "$_host" = "$_top" ] || ! import_host_ok "$_host" || awk -v top="$_top" '
            { sub(/\/$/, "") }
            $0 != top && index($0, top "/") != 1 { bad = 1 }
            ("/" $0 "/") ~ /\/\.\.\// { bad = 1 }
            END { exit !bad }' "$_names" \
        || gzip -dc <"$1" | tar tvf - 2>/dev/null | grep -v '^[-d]' >/dev/null; then
        problem="$1 is not a file that maia-export wrote: it holds something else."
        return 1
    fi
    _to=$import_in/.unpack
    rm -rf "${_to:?}"
    mkdir "$_to" || { problem="$import_in cannot be written to."; return 1; }
    # (without the dump, which can be large: it is taken out when it is needed)
    grep -v -e '/$' -e '/database\.sql\.gz$' "$_names" >"$_names.take"
    if ! import_extract "$1" "$_to" "$_names.take" 2>"$_names.said" || [ ! -f "$_to/$_top/manifest" ]; then
        problem="$1 could not be unpacked in ${TMPDIR:-/tmp}: $(tail -n 1 "$_names.said")"
        return 1
    fi
    if grep '/database\.sql\.gz$' "$_names" >/dev/null; then printf '%s\n' "$1" >"$_to/$_top/archive"; fi
    import_take "$_to/$_top" "$_host" "$1"
}
# import_host_ok NAME: a name that maia-export gives a host
import_host_ok() {
    case "$1" in
    "" | *[!A-Za-z0-9.-]* | .* | -*) return 1 ;;
    esac
}
# import_take FOLDER HOST FROM: that host's, beside the others. Of two exports
# of one host, the later one counts.
import_take() {
    if [ -n "$(find "$1" ! -type f ! -type d)" ]; then
        problem="$3 is not what maia-export wrote: it holds something else."
        return 1
    fi
    _format=$(sed -n "s/^format$import_tab//p" "$1/manifest" | head -n 1)
    if [ "$_format" != 1 ]; then
        problem="$3 was written by a newer maia-export than this Maia Mailguard knows (format ${_format:-unknown}). A newer Maia Mailguard reads it."
        return 1
    fi
    if [ -d "$import_in/$2" ]; then
        _was=$(import_fact "$2" date)
        _is=$(sed -n "s/^date$import_tab//p" "$1/manifest" | head -n 1)
        if [ "$(printf '%s\n%s\n' "$_was" "$_is" | sort | tail -n 1)" = "$_was" ]; then
            import_twice="$import_twice $2"
            return 0
        fi
        rm -rf "${import_in:?}/$2"
        import_twice="$import_twice $2"
    fi
    mv "$1" "$import_in/$2" || { problem="$import_in cannot be written to."; return 1; }
}

# import_sources TEXT: what somebody typed, or a line of installer.tmpl, as
# import_open takes it, in sources: a path, or logins on the old hosts and paths,
# with spaces between. Status 1 with $problem.
import_sources() {
    sources= problem=
    case "$1" in
    *@* | ssh://*) [ ! -e "$1" ] || set -- "$1" "" ;;
    *) set -- "$1" "" ;;
    esac
    # shellcheck disable=SC2086
    if [ "$#" = 1 ]; then
        set -f
        set -- $1
        set +f
    fi
    for _sw in "$@"; do
        [ -n "$_sw" ] || continue
        case "$_sw" in
        ssh://*) ;;
        /*) ;;
        *@*) if [ -e "${MAIA_INSTALL_FROM:-$PWD}/$_sw" ]; then _sw=${MAIA_INSTALL_FROM:-$PWD}/$_sw; else _sw=ssh://$_sw; fi ;;
        *) _sw=${MAIA_INSTALL_FROM:-$PWD}/$_sw ;;
        esac
        case "$_sw" in
        ssh://*) import_ssh_login "$_sw" || return 1 ;;
        *) [ -e "$_sw" ] || { problem="There is no $_sw."; return 1; } ;;
        esac
        sources="$sources${sources:+
}$_sw"
    done
    [ -n "$sources" ]
}

# import_open SOURCES: the exports in these, a line each: a file of maia-export's,
# a folder with such files, or ssh://USER@HOST, an old host that it is run on
# (frontend/import-ssh.sh). They are unpacked into a folder of their own.
# import_hosts are the hosts then. Where one over ssh does not work, somebody who
# is there is asked again for that one alone. Status 1 with $problem.
import_open() {
    import_hosts= import_twice=
    import_in=$(mktemp -d "${TMPDIR:-/tmp}/maia-import.XXXXXX") || { problem="No temporary folder could be made."; return 1; }
    printf '%s\n' "$1" >"$import_in/.paths"
    _more=0
    [ "$(grep -c . "$import_in/.paths")" -le 1 ] || _more=1
    while IFS= read -r _path <&3; do
        [ -n "$_path" ] || continue
        case "$_path" in ssh://*)
            import_ssh_each import_ssh_fetch "$_path" "$_more" || [ "$?" = 2 ] || return 1
            continue
            ;;
        esac
        if [ -f "$_path" ]; then
            import_unpack "$_path" || return 1
            continue
        fi
        _some=0
        for _f in "$_path"/maia-export-*.tar.gz; do
            [ -f "$_f" ] || continue
            _some=1
            import_unpack "$_f" || return 1
        done
        # (unpacked already: by an install that did not finish)
        for _f in "$_path"/*/manifest "$_path"/manifest; do
            [ -f "$_f" ] || continue
            _f=${_f%/manifest}
            _h=$(sed -n "s/^host$import_tab//p" "$_f/manifest" | head -n 1)
            import_host_ok "$_h" || continue
            _some=1
            rm -rf "$import_in/.unpack"
            mkdir "$import_in/.unpack" && cp -R "$_f" "$import_in/.unpack/it" || { problem="$_f could not be read."; return 1; }
            import_take "$import_in/.unpack/it" "$_h" "$_f" || return 1
        done
        # (and how their hosts were reached)
        if [ "$_path" = "$import_home" ]; then import_ssh_known "$_path/ssh-logins" open
        else import_ssh_known "$_path/ssh-logins"; fi
        if [ "$_some" = 0 ]; then
            problem="There is no file of maia-export's in $_path (maia-export-HOST-DATE.tar.gz). Run maia-export on each of the old hosts, and put what it writes there."
            return 1
        fi
    done 3<"$import_in/.paths"
    rm -rf "$import_in/.unpack" "$import_in"/.names* "$import_in/.paths"
    for _f in "$import_in"/*/manifest; do
        [ -f "$_f" ] || continue
        _h=${_f%/manifest}
        import_hosts="$import_hosts${import_hosts:+ }${_h##*/}"
    done
    [ -n "$import_hosts" ] || { problem="There was nothing to import."; return 1; }
    chmod 700 "$import_in"
}

# import_differ: the hosts that have the same part of Maia, set up differently
import_differ() {
    _differ=
    for _role in filter maia web postfix spamassassin templates; do
        _first= _firsth=
        for _h in $import_hosts; do
            _this=$(import_file "$_role" "$_h") || continue
            if [ -z "$_first" ]; then _first=$_this _firsth=$_h; continue; fi
            [ "$_role" = postfix ] && _this=${_this%/*} && _that=${_first%/*} || _that=$_first
            diff -r "$_that" "$_this" >/dev/null 2>&1 && continue
            for _d in "$_firsth" "$_h"; do
                case " $_differ " in *" $_d "*) ;; *) _differ="$_differ${_differ:+ }$_d" ;; esac
            done
        done
    done
    echo "$_differ"
}
# import_use FIRST: which host's each part is: FIRST's, where it has the part,
# and else the next one's. The database's details are one host's, whole: that
# of a part that is in use, the scripts' first.
import_use() {
    _order=$1
    for _h in $import_hosts; do [ "$_h" = "$1" ] || _order="$_order $_h"; done
    : >"$import_in/used"
    for _role in filter maia web postfix spamassassin templates cron; do
        for _h in $_order; do
            import_file "$_role" "$_h" >/dev/null || continue
            printf '%s\t%s\n' "$_role" "$_h" >>"$import_in/used"
            break
        done
    done
    for _h in $(import_of maia) $(import_of filter) $(import_of web) $_order; do
        [ -n "$(import_db "$_h" type)" ] || continue
        printf 'database\t%s\n' "$_h" >>"$import_in/used"
        break
    done
    import_postfix "$_order"
}
# import_postfix HOSTS: the domains of all mail servers, the first one's route
# for each, and what else they had
import_postfix() {
    : >"$import_in/domains.all"
    : >"$import_in/text"
    for _h in $1; do
        [ -f "$import_in/$_h/postfix/postconf-n" ] || continue
        _o=$import_in/.postfix
        rm -rf "${_o:?}"
        mkdir "$_o"
        LC_ALL=C awk -f ./frontend/import-postfix.awk -v base="$import_in/$_h/postfix" -v out="$_o" -v host="$_h" </dev/null
        [ ! -f "$_o/domains" ] || cat "$_o/domains" >>"$import_in/domains.all"
        if [ -s "$_o/text" ]; then { echo "$_h:"; cat "$_o/text"; } >>"$import_in/text"; fi
        rm -rf "${_o:?}"
    done
    awk -F '\t' '!seen[$1]++' "$import_in/domains.all" >"$import_in/domains"
    rm -f "$import_in/domains.all"
    [ -s "$import_in/domains" ] || rm -f "$import_in/domains"
    [ -s "$import_in/text" ] || rm -f "$import_in/text"
}

# import_db_is HOST: the database it used, in short: NAME on SERVER
import_db_is() {
    [ -n "$1" ] && [ -n "$(import_db "$1" type)" ] || return 0
    _ds=$(import_db "$1" host)
    case "$_ds" in "" | localhost | 127.* | ::1 | /*) _ds=$1 ;; esac
    echo "$(import_db "$1" name) on $_ds"
}
# import_answers: what the old hosts say to the installer's questions, as
# proposals; empty where they say nothing
import_answers() {
    imp_layout= imp_websrv= imp_weburl= imp_maildomain= imp_delivery= imp_nexthop= imp_domains=0
    imp_dbtype= imp_dbserver= imp_dbport= imp_dbname= imp_dbuser= imp_dbpass= imp_dbhere=0 imp_dump= imp_pool= imp_mxname=
    # the parts: those of the old host by this one's name, or of all together
    _all=
    for _h in $import_hosts; do
        _p=$(import_fact "$_h" parts)
        case "$(hostname 2>/dev/null)" in "$_h" | "${_h%%.*}") _all=$_p; break ;; esac
        _all="$_all${_all:+,}$_p"
    done
    case ",$_all," in
    *,web,*) case ",$_all," in *,mx,* | *,scan,*) imp_layout=all ;; *) imp_layout=web ;; esac ;;
    *,mx,* | *,scan,*) imp_layout=mxscan ;;
    esac
    # the mail server's name
    _h=$(import_of postfix)
    [ -z "$_h" ] || imp_mxname=$(sed -n 's/^myhostname = //p' "$import_in/$_h/postfix/postconf-n" | head -n 1)
    ok_fqdn "$imp_mxname" 2>/dev/null || imp_mxname=$_h
    # the web interface's address
    _h=$(import_of maia)
    [ -z "$_h" ] || imp_weburl=$(import_setting "$import_in/$_h/maia.conf" base_url)
    imp_websrv=$(printf '%s\n' "$imp_weburl" | sed -n 's,^https\{0,1\}://\([A-Za-z0-9.-]*\).*,\1,p')
    case "$imp_websrv" in *.*) ;; *) imp_websrv= ;; esac
    # (as Maia came, never filled in)
    [ "$imp_websrv" != example.com ] || imp_websrv= imp_weburl=
    # the mail domain: maiad's own, where Postfix took mail for it, or else the
    # first that went to another server
    _h=$(import_of filter)
    _my=
    [ -z "$_h" ] || _my=$(import_setting "$(import_filter "$_h")" mydomain | tr 'A-Z' 'a-z')
    if [ -f "$import_in/domains" ]; then
        imp_domains=$(wc -l <"$import_in/domains" | tr -d ' ')
        if [ -n "$_my" ] && awk -F '\t' -v d="$_my" '$1 == d { f = 1 } END { exit !f }' "$import_in/domains"; then imp_maildomain=$_my
        else imp_maildomain=$(awk -F '\t' '$2 ~ /^smtp:/ && !f { print $1; f = 1 }' "$import_in/domains"); fi
        [ -n "$imp_maildomain" ] || imp_maildomain=$(sed -n '1s/	.*//p' "$import_in/domains")
        _r=$(awk -F '\t' -v d="$imp_maildomain" '$1 == d { print $2; exit }' "$import_in/domains")
        case "$_r" in
        here) imp_delivery=local ;;
        smtp:*)
            imp_delivery=server
            imp_nexthop=$(printf '%s\n' "$_r" | sed -e 's/^smtp://' -e 's/[][]//g' -e 's/:25$//')
            # (an address of IPv6 is no answer here)
            case "$imp_nexthop" in *:*:*) imp_nexthop= ;; esac
            ;;
        esac
    fi
    [ -n "$imp_maildomain" ] || imp_maildomain=$_my
    # a scanner on another host, or several behind one name
    for _h in $import_hosts; do
        _p=$(sed -n "s/^filter_host$import_tab//p" "$import_in/$_h/manifest" | awk -F '\t' '$3 == "other" { printf "%s%s", (n++ ? ", " : ""), $2 }')
        [ -z "$_p" ] || imp_pool="$imp_pool${imp_pool:+; }$_h handed mail to $_p"
    done
    # the database, and hosts that name another one than it
    _h=$(import_of database)
    imp_dbother=
    _is=$(import_db_is "$_h")
    for _d in $import_hosts; do
        _p=$(import_db_is "$_d")
        [ -z "$_p" ] || [ "$_p" = "$_is" ] || imp_dbother="$imp_dbother${imp_dbother:+, }$_d ($_p)"
    done
    [ -z "$imp_dbother" ] || imp_dbother="$_h used the database $_is, and others another one: $imp_dbother"
    if [ -n "$_h" ]; then
        imp_dbtype=$(import_db "$_h" type)
        imp_dbserver=$(import_db "$_h" host)
        imp_dbport=$(import_db "$_h" port)
        imp_dbname=$(import_db "$_h" name)
        imp_dbuser=$(import_db "$_h" user)
        imp_dbpass=$(import_db "$_h" password)
        # ("localhost" is the old host)
        case "$imp_dbserver" in
        "" | localhost | 127.* | ::1 | /*) imp_dbserver=$_h imp_dbhere=1 ;;
        esac
        case "$imp_dbtype:$imp_dbport" in mysql:3306 | pgsql:5432) imp_dbport= ;; esac
        case "$imp_dbtype" in mysql | pgsql) ;; *) imp_dbtype= ;; esac
        # a dump of it, in whichever export
        for _d in $_h $import_hosts; do
            if [ -s "$import_in/$_d/archive" ]; then imp_dump=$_d; break; fi
        done
    fi
}

# import_unattended: an unattended install takes the exports that installer.tmpl
# names (IMPORT=, a file or a folder), or the option --import. Where two hosts
# have a part set up differently, IMPORT_FIRST= names the one that counts.
import_unattended() {
    _src=$(tmpl IMPORT)
    if [ -n "${MAIA_INSTALL_IMPORT:-}" ]; then
        _src=$MAIA_INSTALL_IMPORT
        tmpl_set IMPORT "$import_home"
    elif [ -n "$_src" ] && [ ! -e "$_src" ] && import_sources "$_src"; then
        # (logins on the old hosts)
        _src=$sources
        tmpl_set IMPORT "$import_home"
    fi
    [ -n "$_src" ] || return 0
    # (an install that is started again: they are there)
    [ "$_src" = "$import_home" ] && [ -f "$import_home/used" ] && return 0
    trap import_done EXIT
    import_open "$_src" || { fail "installer.tmpl: IMPORT: $problem"; return 1; }
    _first=$(tmpl IMPORT_FIRST)
    _differ=$(import_differ)
    case " $import_hosts " in
    *" $_first "*) ;;
    *)
        if [ -n "$_first" ]; then
            fail "installer.tmpl: IMPORT_FIRST=$_first is none of the exported hosts: $import_hosts"
            return 1
        fi
        _first=${import_hosts%% *}
        for _h in $_differ; do
            if [ "$(hostname 2>/dev/null)" = "$_h" ]; then _first=$_h _differ=; fi
        done
        if [ -n "$_differ" ]; then
            fail "installer.tmpl: these old hosts have the same part of Maia, set up differently:"
            fail "$_differ. Add a line IMPORT_FIRST= with the one that counts."
            return 1
        fi
        ;;
    esac
    import_use "$_first"
    import_old_facts "" || true
    if [ "$(tmpl IMPORT_DB)" = copy ] && [ "$(tmpl IMPORT_DB_FROM)" != dump ]; then _stay=$(import_ssh_for_db); else _stay=; fi
    import_keep "$_stay" || { fail "$import_home cannot be written"; return 1; }
    trap - EXIT
    ok "read what was exported on $(echo "$import_hosts" | sed 's/ /, /g')"
}

# import_old_facts SERVER: how the old database is reached, for the copy
# (import_in/old-database): SERVER, or else as its host said it, "localhost"
# being that host
import_old_facts() {
    _h=$(import_of database)
    [ -n "$_h" ] || return 1
    # (on the old host itself: by that host's name. One that was typed is meant)
    _os=${1:-$(import_db "$_h" host)}
    [ -n "${1:-}" ] || case "$_os" in "" | localhost | 127.* | ::1 | /*) _os=$_h ;; esac
    # (and as that host itself reaches it, for the way through ssh)
    _ot=$(import_db "$_h" host)
    case "$_ot" in "" | localhost | 127.* | ::1 | /*) _ot=127.0.0.1 ;; esac
    (
        umask 077
        for _n in type host port name user password there; do
            case "$_n" in host) _ov=$_os ;; there) _ov=$_ot ;; *) _ov=$(import_db "$_h" "$_n") ;; esac
            printf '%s\t%s\n' "$_n" "$_ov"
        done >"$import_in/old-database"
    )
}

# import_port_closed HOST PORT: nothing takes a connection there. Status 1 where
# something does, and where this host has nothing to find out with.
import_port_closed() {
    if perl -MIO::Socket::INET -e 1 2>/dev/null; then
        perl -MIO::Socket::INET -e '
            my $s = IO::Socket::INET->new(PeerAddr => $ARGV[0], PeerPort => $ARGV[1], Proto => "tcp", Timeout => 8);
            exit($s || $ARGV[0] =~ /:/ ? 1 : 0);' "$1" "$2" 2>/dev/null
        return
    fi
    command -v nc >/dev/null 2>&1 || return 1
    ! nc -z -w 8 "$1" "$2" >/dev/null 2>&1 </dev/null
}
# import_how_text: what lets a new host in, as maia-export wrote it on the
# database's own host, for a question
import_how_text() {
    for _d in $import_hosts; do
        [ -f "$import_in/$_d/database-access.txt" ] || continue
        printf '

'
        cat "$import_in/$_d/database-access.txt"
        return 0
    done
    printf '

maia-export says what to change there, when it is run on that server.'
}

# import_keep: from the temporary folder to the one that stays. An earlier
# import's is replaced: it was made from files as well.
import_keep() {
    (
        umask 077
        mkdir -p "${import_home%/*}" && rm -rf "${import_home:?}" && cp -R "$import_in" "$import_home" && chmod -R go-rwx "$import_home"
    ) || return 1
    # (one connection stays, where the old database is copied through it)
    import_ssh_close "${1:-}"
    import_kept=1
    import_done
    import_in=$import_home
}

# --------------------------------------------------------------------------
# Putting it in place
# --------------------------------------------------------------------------
# What was taken over and what was not is written down as the install goes on,
# in import_home/report.txt; import_said has its short form, for the end.
import_report=$import_home/report.txt
import_note() { printf '%s\n' "$*" >>"$import_report"; }

# import_known: the values that this version's own files have, and the settings
# it knows, beside frontend/import-defaults.txt, in a file
import_known() {
    {
        LC_ALL=C awk -f ./frontend/import-conf.awk -v mode=maiad-vars files/maiad
        LC_ALL=C awk -f ./frontend/import-conf.awk -v mode=defaults -v with_knows=1 role=web php/config.php.dist
    } >"$1"
}
# import_conf_ok KIND FILE: the program that reads it can. For maiad.conf: it
# runs under "use strict", and a setting that maiad does not declare stops it.
# (config.php only where PHP is here already)
import_conf_ok() {
    case "$1" in
    maiad.conf)
        {
            echo "use strict 'vars'; no warnings;"
            echo "use vars qw($(sed -n "s/^K${import_tab}maiad$import_tab//p" "$import_home/.known" | tr '\n' ' '));"
            echo 'sub new_RE; sub read_hash; sub read_array; sub read_text; sub read_l10n_templates; sub ll;'
            echo "# line 1 \"$2\""
            sed 's/^[[:space:]]*use strict[^;]*;//' "$2"
        } >"$import_home/.check"
        perl -c "$import_home/.check" >"$import_home/.said" 2>&1
        ;;
    maia.conf) perl -c "$2" >"$import_home/.said" 2>&1 ;;
    *) ! command -v php >/dev/null 2>&1 || php -l "$2" >"$import_home/.said" 2>&1 ;;
    esac
}

# import_confs: maiad.conf, maia.conf and config.php, as process-changes.sh has
# just written them in the folder the installer runs in, get what the old site
# had set. It is run again when they are written again.
import_confs() {
    import_wanted || return 0
    import_in=$import_home
    : >"$import_report"
    chmod 600 "$import_report"
    : >"$import_home/taken"
    rm -f "$import_home/key" "$import_home/key-missing"
    import_known "$import_home/.known"
    _mailboxes=0
    [ "$(delivery)" != local ] || _mailboxes=1
    for _k in maiad.conf maia.conf config.php; do
        [ -f "$_k" ] || continue
        case "$_k" in
        maiad.conf) _role=filter _awkrole=maiad ;;
        maia.conf) _role=maia _awkrole=maia ;;
        *) _role=web _awkrole=web ;;
        esac
        _h=$(import_of "$_role")
        [ -n "$_h" ] || continue
        _old=$(import_file "$_role" "$_h") || continue
        _o=$import_home/.$_k
        rm -rf "${_o:?}"
        mkdir -p "$_o"
        LC_ALL=C awk -f ./frontend/import-conf.awk -v out="$_o" -v defaults="./frontend/import-defaults.txt $import_home/.known" \
            -v mailboxes="$_mailboxes" role="$_awkrole" "$_old"
        : >>"$_o/left"
        [ -f "$_o/settings" ] || : >"$_o/settings"
        import_conf "$_k" "$_o" "$_h" || return 1
        import_key_file "$_k" "$_h" "$(sed -n "s/^key_file$import_tab//p" "$_o/facts" 2>/dev/null | tail -n 1)"
        import_conf_report "$_k" "$_o" "$_h" "$_old"
        rm -rf "${_o:?}"
    done
    rm -f "$import_home/.known" "$import_home/.check" "$import_home/.said"
}
# import_conf KIND FOLDER HOST: the settings in FOLDER go into the file KIND here.
# Where the file cannot be read with all of them, each is tried by itself.
import_conf() {
    [ -s "$2/settings" ] || return 0
    cp "$2/left" "$2/left.before"
    if ! perl ./frontend/import-conf.pl "$1" "$1" "$2/settings" "$3" "$2/left" >"$2/new"; then
        fail "the settings of $3's $1 could not be taken over"
        return 1
    fi
    _skip=
    if ! import_conf_ok "$1" "$2/new"; then
        _skip=$(sed -n "s/^=\\([^$import_tab]*\\)$import_tab.*/\\1/p" "$2/settings" | sort -u | tr '\n' ' ')
        for _n in $_skip; do
            _try=
            for _m in $_skip; do [ "$_m" = "$_n" ] || _try="$_try $_m"; done
            # shellcheck disable=SC2086
            if perl ./frontend/import-conf.pl "$1" "$1" "$2/settings" "$3" /dev/null $_try >"$2/new" && import_conf_ok "$1" "$2/new"; then _skip=$_try; fi
        done
        cp "$2/left.before" "$2/left"
        # shellcheck disable=SC2086
        perl ./frontend/import-conf.pl "$1" "$1" "$2/settings" "$3" "$2/left" $_skip >"$2/new" || return 1
        for _n in $_skip; do printf '%s\t\tthis version cannot read it as it was written\t\n' "$_n" >>"$2/left"; done
    fi
    # (what is taken over: all that was not left out)
    sed -n "s/^=\\([^$import_tab]*\\)$import_tab.*/\\1/p" "$2/settings" | awk '!seen[$0]++' >"$2/names"
    for _n in $_skip $(awk -F '\t' '$3 ~ /^names a file/ { print $1 }' "$2/left"); do
        grep -v -x -F -e "$_n" "$2/names" >"$2/names.new"
        mv "$2/names.new" "$2/names"
    done
    cat "$2/new" >"$1"
}
# import_conf_report KIND FOLDER HOST OLD: for the report, and the end's words
import_conf_report() {
    _v=$(sed -n "s/^version$import_tab//p" "$2/facts" 2>/dev/null | tail -n 1)
    import_note "$1, from $3's $(basename "$4")${_v:+ (Maia Mailguard $_v)}"
    import_note ""
    if [ -s "$2/names" ]; then
        import_note "  Taken over: $(tr '\n' ' ' <"$2/names" | sed -e 's/ $//' -e 's/ /, /g')" | fold -s -w 78
        printf '%s\t%s\n' "$1" "$(tr '\n' ' ' <"$2/names" | sed -e 's/ $//' -e 's/ /, /g')" >>"$import_home/taken"
    else
        import_note "  It had no settings of its own that this version takes over."
    fi
    if [ -s "$2/left" ]; then
        import_note "  Left out:"
        awk -F '\t' '{ printf "    %-26s %s%s%s\n", $1, ($2 != "" ? "(line " $2 ") " : ""), $3, ($4 != "" ? ". It was: " $4 : "") }' "$2/left" >>"$import_report"
    fi
    if [ -s "$2/same" ]; then import_note "  As Maia has it, and so left to this version's own: $(wc -l <"$2/same" | tr -d ' ') settings"; fi
    import_note ""
}

# import_key_file KIND HOST PATH: the key of mail that is stored encrypted, which
# the old file named: the new one names it in Maia's configuration folder here,
# where import_key puts it
import_key_file() {
    [ -n "$3" ] || return 0
    _kn=$(basename "$3")
    _key=
    for _d in "$2" $(cd "$import_home" && ls); do
        if [ -f "$import_home/$_d/$_kn" ]; then _key=$import_home/$_d/$_kn; break; fi
    done
    if [ -z "$_key" ]; then
        printf '%s\t%s\n' "$2" "$3" >"$import_home/key-missing"
        import_note "$1: \$key_file: the key of the mail that is stored encrypted, $3 on $2, is NOT in what was exported. That mail cannot be read without it, and new mail is not encrypted."
        return 0
    fi
    # (maiad does not start with one that is not as generate-key.pl makes them)
    if ! perl -e 'open(my $f, "<", $ARGV[0]) or exit 1; binmode $f; my $k = ""; sysread($f, $k, 64); exit($k =~ /\A[^\0]{56}(?:\r?\n)?\z/s ? 0 : 1)' "$_key"; then
        printf '%s\t%s\tunfit\n' "$2" "$3" >"$import_home/key-missing"
        import_note "$1: \$key_file: $3 on $2, the key of the mail that is stored encrypted, is not 56 bytes long, as maiad needs it, or has a byte of zero in it. maiad would not start with it, so it is not named here: that mail cannot be read, and new mail is not encrypted. The file is $_key."
        return 0
    fi
    printf '%s\n' "$_key" >"$import_home/key"
    _kp=$(maia_conf_dir)/$_kn _km=$2 perl -i -0777 -p -e '
        my $line = "\$key_file = \x27$ENV{_kp}\x27;";
        s/^(\s*)\$key_file\s*=.*$/$1# (from $ENV{_km})\n$1$line/m
          or s/^(1;\s*)\z/# (from $ENV{_km}) the key of mail that is stored encrypted\n$line\n\n$1/m
          or $_ .= "$line\n";' "$1"
}

# import_before_maiad: what has to be there before maiad starts: the key, and
# the mail templates. The accounts, the folders and Maia's configuration are.
import_before_maiad() {
    import_wanted || return 0
    import_in=$import_home
    # (the account, and SpamAssassin's folder: cron_account, cron_sa)
    [ -n "${cron_account:-}" ] || cron_values
    stage "What the old hosts had: the mail templates and the key"
    if [ -s "$import_home/key" ]; then
        _key=$(cat "$import_home/key")
        _to=$(maia_conf_dir)/$(basename "$_key")
        if cp "$_key" "$_to" && chown "$cron_account:$(id -gn "$cron_account")" "$_to" && chmod 440 "$_to"; then
            ok "the key of the mail that is stored encrypted is $_to"
            import_note "The key of the mail that is stored encrypted: $_to"
            import_note ""
        else
            fail "the key of the mail that is stored encrypted could not be put at $_to"
        fi
    elif grep "unfit$" "$import_home/key-missing" >/dev/null 2>&1; then
        warn "The old Maia Mailguard named a key for stored mail that maiad cannot use"
        warn "($(cut -f 1,2 "$import_home/key-missing" | sed 's/	/: /')): it is not 56 bytes long, or has a byte of zero"
        warn "in it. It is not named here. Mail that was stored encrypted cannot be read."
    elif [ -f "$import_home/key-missing" ]; then
        warn "The old Maia Mailguard stored mail encrypted, and its key is not in what was"
        warn "exported ($(sed 's/	/: /' "$import_home/key-missing")). Without it, that mail cannot be read. Copy it"
        warn "to this host, and name it in maiad.conf and maia.conf (\$key_file) and in the"
        warn "web interface's system settings."
    fi
    import_templates
    import_db_install
    import_db_settings
}
# import_templates: those that the old site had changed, in place of Maia's. An
# old one of Maia's own is not taken for that (upgrade/shipped-checksums.txt).
import_templates() {
    _h=$(import_of templates)
    _td=$(import_setting "$(maia_conf_dir)/maia.conf" template_dir)
    _td=${_td%/}
    if [ -z "$_h" ] || [ -z "$_td" ] || [ ! -d "$_td" ]; then return 0; fi
    _took= _keptown=0
    for _f in "$import_home/$_h"/templates/*.tpl; do
        [ -f "$_f" ] || continue
        _n=$(basename "$_f")
        if [ ! -f "maia_templates/$_n" ]; then
            import_note "Mail template $_n: left out, as Maia uses none of that name"
            continue
        fi
        _sum=$(import_sum "$_f")
        if [ -n "$_sum" ] && grep "^$_sum maia_templates/" upgrade/shipped-checksums.txt >/dev/null; then continue; fi
        # (the digest's links are made otherwise since Maia Mailguard 1.05)
        if [ "$_n" = digest.tpl ] && ! { grep euid "$_f" && grep 'subject *| *html' "$_f"; } >/dev/null; then
            cp "$_f" "$_td/$_n.$_h" && chmod 644 "$_td/$_n.$_h"
            import_note "Mail template $_n: changed by the old site, but made from an older version, whose links do not work any more. It is beside this version's, as $_td/$_n.$_h: make your changes in the new one."
            _keptown=1
            continue
        fi
        cp "$_td/$_n" "$_td/$_n.pkgnew" && cat "$_f" >"$_td/$_n" || continue
        _took="$_took${_took:+, }$_n"
    done
    if [ -n "$_took" ]; then
        ok "mail templates that the old site had changed: $_took"
        import_note "Mail templates taken over: $_took. This version's own is beside each, as NAME.pkgnew."
        printf 'templates\t%s\n' "$_took" >>"$import_home/taken"
    elif [ "$_keptown" = 0 ]; then
        ok "the old site had changed no mail template"
    fi
    if [ "$_keptown" = 1 ]; then warn "the old site's digest.tpl is made from an older version: it is beside this version's, as $_td/digest.tpl.$_h"; fi
    import_note ""
}
# import_sum FILE: its SHA-256
import_sum() {
    { sha256sum "$1" 2>/dev/null || sha256 -q "$1" 2>/dev/null || cksum -a sha256 -q "$1" 2>/dev/null || shasum -a 256 "$1" 2>/dev/null || openssl dgst -r -sha256 "$1" 2>/dev/null; } | sed 's/[ 	].*//' | head -n 1
}

# import_finish: what comes last, once all of Maia is here: SpamAssassin's files,
# the times of the mail that people get, the domains, and the key for the web
# interface. maiad is started again with it.
import_finish() {
    import_wanted || return 0
    import_in=$import_home
    [ -n "${cron_account:-}" ] || cron_values
    if wants_scripts; then import_sa_files; fi
    if has_part mx && [ "$(tmpl IMPORT_DOMAINS)" = yes ]; then import_domains; fi
    import_key_web
    if [ -s "$import_home/text" ]; then
        {
            echo "Postfix is set up as on any new host. What the old one had beyond that, and this"
            echo "one has not (the maps are in $import_home/HOST/postfix/files):"
            echo
            cat "$import_home/text"
        } >>"$import_report"
    fi
    if has_part scan; then sh -c "$cron_restart" >/dev/null 2>&1; fi
}
# import_sa_files: the old SpamAssassin folder's, made ready for this one's
import_sa_files() {
    _h=$(import_of spamassassin)
    [ -n "$_h" ] || return 0
    stage "What the old hosts had: SpamAssassin's files"
    rm -rf "$import_home/spamassassin.new"
    import_note "SpamAssassin's files, from $_h:"
    import_note ""
    behind "Reading them with this host's SpamAssassin" import_sa_run "$import_home/$_h/spamassassin"
    _st=$?
    if [ "$_st" = 1 ]; then
        warn "they could not be read, and none is taken over: $(tail -n 1 "$import_home/.said")"
        import_note "  They could not be read, and none is taken over."
        import_note ""
        return 0
    fi
    cat "$import_home/.sa-report" >>"$import_report"
    import_note ""
    _took=
    while IFS= read -r _n; do
        [ -f "$import_home/spamassassin.new/$_n" ] || continue
        if [ -f "$cron_sa/$_n" ]; then cp -p "$cron_sa/$_n" "$cron_sa/$_n.before-import"; fi
        cat "$import_home/spamassassin.new/$_n" >"$cron_sa/$_n" && chmod 644 "$cron_sa/$_n" && _took="$_took${_took:+, }$_n"
    done <"$import_home/.sa-files"
    if [ -n "$_took" ]; then
        ok "taken over, in $cron_sa: $_took"
        printf "SpamAssassin's files\t%s\n" "$_took" >>"$import_home/taken"
        [ "$_st" = 0 ] || warn "SpamAssassin has something to say of them: see $import_report"
    else
        ok "they had nothing that this SpamAssassin does not have itself"
    fi
    rm -rf "$import_home/spamassassin.new" "$import_home/.sa-files" "$import_home/.sa-report" "$import_home/.said"
}
import_sa_run() {
    PATH=$cron_path:$PATH perl ./frontend/import-sa.pl --etc "$cron_sa" --out "$import_home/spamassassin.new" \
        --report "$import_home/.sa-report" "$1" >"$import_home/.sa-files" 2>"$import_home/.said"
}
# What is said in the crontab above the lines that wait (import_cron)
import_held_words() {
    cat <<'X'
# Held back until the new hosts take over from the old ones, as people would
# get them from both: ./install --import-db turns them on. By hand: without
# "#held: " in front, they are sent.
X
    [ -z "${1:-}" ] || echo "$import_held_unknown"
}
import_held_unknown="# (No old host's export says whether they were sent.)"
# import_same_database: this Maia goes on with the old one's own database
import_same_database() {
    case "$(tmpl IMPORT_DB)" in
    keep) return 0 ;;
    copy | later | done) return 1 ;;
    esac
    # (a host that joins: by the database that it was told)
    _sd=$(import_of database)
    [ -n "$_sd" ] && [ "$(tmpl DBNAME)" = "$(import_db "$_sd" name)" ] || return 1
    _ss=$(import_db "$_sd" host)
    case "$_ss" in "" | localhost | 127.* | ::1 | /*) _ss=$_sd ;; esac
    [ "$(tmpl DBSERVER | tr '[:upper:]' '[:lower:]')" = "$(echo "$_ss" | tr '[:upper:]' '[:lower:]')" ]
}
# import_cron: digests and reminders go out if they did, and the reminders when
# they did. The jobs that keep Maia in order run at this version's times. With
# a database of its own beside the old one's, both wait until the new hosts take
# over: the old hosts send them until then. (cron_install runs it, at once after
# the jobs are set up.)
import_cron() {
    import_wanted || return 0
    [ "${cron_state:-}" = added ] || return 0
    import_in=$import_home
    _h=$(import_of cron)
    _dg=unknown _rm=unknown _hold=1
    if [ -n "$_h" ]; then
        _cr=$(awk -f ./frontend/import-cron.awk "$import_home/$_h/cron")
        _dg=$(echo "$_cr" | sed -n 's/^digests=//p')
        _rm=$(echo "$_cr" | sed -n 's/^reminders=//p')
    fi
    if import_same_database; then _hold=0; fi
    [ "$_hold$_dg" != 0unknown ] || return 0
    cron_lines "$cron_account" >"$import_home/.cron"
    if [ "$_dg" = unknown ]; then import_held_words unknown; else import_held_words; fi >"$import_home/.held"
    _dg=$_dg _rm=$_rm _hn=$_h _hold=$_hold _words=$import_home/.held perl -p -e '
        if ($ENV{_dg} eq "off") { s/^(\d.*send-quarantine-digests\.pl)/# ($ENV{_hn} sent no digests: without the # in front, they are sent)\n#$1/ }
        if ($ENV{_rm} ne "off" && ($ENV{_rm} ne "unknown" || $ENV{_hold})) {
            s/^#(\S+ \S+ \S+ \S+ \S+)(\t.*send-quarantine-reminders\.pl)/($ENV{_rm} eq "unknown" ? $1 : $ENV{_rm}) . $2/e;
        }
        if ($ENV{_hold} && /^[^#].*send-quarantine-(?:digests|reminders)\.pl/) {
            my $w = "";
            if (!$told++) { open(my $f, "<", $ENV{_words}) or die; local $/; $w = <$f> }
            $_ = $w . "#held: " . $_;
        }' "$import_home/.cron" >"$import_home/.cron.new"
    if [ "$_dg" = unknown ]; then _w="which of the two the old site sent, no export says"
    else
        if [ "$_dg" = off ]; then _w="it sent no digests, and none are sent"; else _w="digests are sent, as each account asks for them"; fi
        if [ "$_rm" = off ]; then _w="$_w; it sent no reminders, and none are sent"; else _w="$_w; the reminder of what waits in the quarantine is sent when it was, $_rm"; fi
        _w="as on $_h: $_w"
    fi
    if [ "$_hold" = 1 ] && [ "$_dg$_rm" != offoff ]; then
        _w="$_w. Not yet: they wait until the new hosts take over (./install --import-db)"
    fi
    if crontab -u "$cron_account" "$import_home/.cron.new"; then
        ok "digests and reminders of the quarantine, $_w"
        import_note "Digests and reminders of the quarantine, $_w."
        import_note ""
    else
        warn "the crontab of $cron_account could not be changed. Digests of the quarantine are sent"
        warn "from here too: take send-quarantine-digests.pl out until the new hosts take over"
    fi
    rm -f "$import_home/.cron" "$import_home/.cron.new" "$import_home/.held"
}
# import_mail_held [unknown]: digests or reminders wait in this host's crontab;
# with "unknown", and no export says which of them the old site sent
import_mail_held() {
    if [ -n "${1:-}" ]; then cron_lines "$cron_account" | grep -x -F -e "$import_held_unknown" >/dev/null
    else cron_lines "$cron_account" | grep '^#held: ' >/dev/null; fi
}
# import_mail_on DIGESTS REMINDERS: those that wait are sent from now on ("yes"),
# or stay in the crontab with a # in front
import_mail_on() {
    _mt=$(mktemp /tmp/maia-crontab.XXXXXX) || return 1
    cron_lines "$cron_account" >"$_mt"
    import_held_words unknown >"$_mt.words"
    grep -v -x -F -f "$_mt.words" "$_mt" | _dg=$1 _rm=$2 perl -p -e '
        s/^#held: (?=.*send-quarantine-digests)/$ENV{_dg} eq "yes" ? "" : "#"/e;
        s/^#held: (?=.*send-quarantine-reminders)/$ENV{_rm} eq "yes" ? "" : "#"/e;' >"$_mt.new"
    crontab -u "$cron_account" "$_mt.new"
    _ms=$?
    rm -f "$_mt" "$_mt.new" "$_mt.words"
    return "$_ms"
}
# import_domains [CONF [known]]: the domains of the old mail servers that Maia
# does not have, each with where its mail went; and that for one it has without.
# With "known", those that it has alone. CONF is maia.conf, else the one here.
import_domains() {
    _mc=${1:-maia.conf} _known=${2:-}
    [ -s "$import_home/domains" ] || return 0
    stage "What the old hosts had: the mail domains"
    _tool=$cron_scripts/maiadbtool.pl
    [ -x "$_tool" ] || return 0
    _added= _routed= _open= _other=
    while IFS="$import_tab" read -r _d _r _w; do
        # (read's fields: an empty route leaves the note in its place)
        _r=$(awk -F '\t' -v d="$_d" '$1 == d { print $2; exit }' "$import_home/domains")
        if [ "$_r" = here ]; then
            if [ "$(delivery)" = local ]; then _r=local:; else _r=; fi
        fi
        _have=$(maia_domain_has "$_mc" "$_d")
        case "$?:$_have" in
        0:= | 0:=:)
            if [ -n "$_r" ]; then
                if maia_domain_set "$_mc" "$_d" "$_r" >/dev/null; then _routed="$_routed${_routed:+, }$_d ($_r)"; fi
            else _open="$_open${_open:+, }$_d"; fi
            ;;
        0:=*)
            _have=${_have#=}
            # (when the old database is copied once more, that is as it should be)
            if [ -n "$_r" ] && [ "$_known" != known ] && ! route_same "$_have" "$_r"; then _other="$_other${_other:+, }$_d (to $_have in Maia, $_r on the old mail server)"; fi
            ;;
        2:*)
            [ "$_known" != known ] || continue
            if ! _out=$("$_tool" --add-domain "$_d" 2>&1 </dev/null); then
                warn "$_d could not be added: $_out"
                continue
            fi
            maia_domain_filter "$_mc" "$_d" </dev/null
            _added="$_added${_added:+, }$_d"
            if [ -n "$_r" ]; then maia_domain_set "$_mc" "$_d" "$_r" >/dev/null; else _open="$_open${_open:+, }$_d"; fi
            ;;
        *) warn "Maia's table of domains could not be read: $_have"; return 0 ;;
        esac
    done <"$import_home/domains"
    import_note "Mail domains:"
    if [ -n "$_added" ]; then ok "added to Maia's domains: $_added"; import_note "  Added: $_added"; fi
    if [ -n "$_routed" ]; then ok "their mail goes where it went: $_routed"; import_note "  They were in Maia without a transport, and have the old mail server's now: $_routed"; fi
    if [ -n "$_other" ]; then warn "left as Maia has them: $_other"; import_note "  Left as Maia has them: $_other"; fi
    if [ -n "$_open" ]; then
        warn "Postfix takes no mail for these until they have a transport, on the domain's"
        warn "page in the web interface: $_open"
        import_note "  Without a transport, which is for you to set: $_open"
    fi
    if [ -z "$_added$_routed$_other$_open" ]; then ok "Maia has all of them, with where their mail goes"; import_note "  Maia had all of them, with where their mail goes."; fi
    import_note ""
}
# import_key_web: the web interface reads the key too, where it says in the
# database that it is
import_key_web() {
    [ -s "$import_home/key" ] || return 0
    _to=$(maia_conf_dir)/$(basename "$(cat "$import_home/key")")
    if has_part web; then
        for _c in /var/www/html/maia/config.php /var/www/maia/config.php /srv/http/maia/config.php /usr/local/www/maia-mailguard/config.php; do
            [ -f "$_c" ] || continue
            _g=$(ls -l "$_c" | awk '{ print $4 }')
            if [ ! -f "$_to" ]; then
                cp "$(cat "$import_home/key")" "$_to" && chown root "$_to"
            fi
            chgrp "$_g" "$_to" && chmod 440 "$_to"
            break
        done
    fi
    if wants_scripts && [ -f maia.conf ]; then
        _err=$(perl -MDBI -e '
            our ($dsn, $username, $password);
            do "./maia.conf";
            my $dbh = DBI->connect($dsn, $username, $password, { PrintError => 0, RaiseError => 0 }) or do { print $DBI::errstr; exit 1 };
            defined $dbh->do("UPDATE maia_config SET key_file = ? WHERE id = 0", undef, $ARGV[0]) or do { print $dbh->errstr; exit 1 };' "$_to" 2>&1) \
            || warn "the key's place could not be set for the web interface ($_err): set it in its system settings, $_to"
    else
        import_note "The web interface reads the key where its system settings say: $_to"
    fi
}
# import_admins_look: the administrators of the old database, where this Maia
# has it or a copy: import_admin_names
import_admins_look() {
    import_admin_names=
    [ -f "$import_home/db-copied" ] || [ "$(tmpl IMPORT_DB)" = keep ] || return 0
    [ -f maia.conf ] || return 0
    import_admin_names=$(perl -MDBI -e '
        our ($dsn, $username, $password);
        do "./maia.conf";
        my $dbh = DBI->connect($dsn, $username, $password, { PrintError => 0, RaiseError => 0 }) or exit 1;
        my @n = map { $_->[0] } @{ $dbh->selectall_arrayref("SELECT user_name FROM maia_users WHERE user_level = \x27S\x27 ORDER BY id") || [] };
        splice(@n, 4, @n - 4, "...") if @n > 5;
        print join(", ", @n);' 2>/dev/null)
}
import_admins_there() { [ -n "${import_admin_names:-}" ]; }
# import_admins URL: for the end of the install, in place of how the first
# administrator registers. Status 1 where there is none yet.
import_admins() {
    import_admins_there || return 1
    echo "The accounts are those of the old Maia Mailguard, and its administrators are"
    echo "administrators here: $import_admin_names"
    echo "Log in at"
    echo "  ${1}login.php"
    if [ "$(delivery)" = local ]; then
        echo "with a mailbox's address and password: each needs an account on this host."
    fi
}
# import_words: for the end of the install: what was taken over
import_words() {
    import_wanted || return 0
    import_admins_look
    echo "This host took over the settings of $(cut -f 2 "$import_home/used" | sort -u | tr '\n' ' ' | sed -e 's/ $//' -e 's/ /, /g')."
    if [ -s "$import_home/taken" ]; then
        awk -F '\t' '{ print "  " $1 ": " $2 }' "$import_home/taken" | fold -s -w 76 | sed '/^  /!s/^/    /'
    fi
    if [ -f "$import_home/db-copied" ]; then
        echo
        echo "The old database was copied at $(cat "$import_home/db-copied"). The old hosts can work on"
        echo "until this one takes their place. What comes in there is in the old database"
        echo "alone: when you switch, stop them, and copy it again: ./install --import-db"
    elif [ -f "$import_home/db-failed" ]; then
        echo
        cat "$import_home/db-failed"
        echo "Put that right, then: ./install --import-db"
    elif [ "$(tmpl IMPORT_DB)" = later ] || { [ -z "$(tmpl IMPORT_DB)" ] && [ -s "$import_home/old-database" ] && grep -q -x -e DB_INSTALL -e 'DB_LOAD_TABLES=yes' installer.tmpl; }; then
        echo
        echo "The old database is not copied yet: ./install --import-db does it."
    fi
    if [ -f "$import_home/db-back" ]; then echo; cat "$import_home/db-back"; fi
    if has_part cron && import_mail_held; then
        echo
        echo "Digests and reminders of the quarantine are not sent from here until this host"
        echo "takes the old ones' place, or people would get them from both. ./install"
        echo "--import-db asks about it, and turns them on. If the old hosts are stopped"
        echo "for good already: crontab -u $cron_account -e, and take \"#held: \" off those lines."
        echo
    elif import_same_database; then
        echo
        echo "The old hosts work on the same database as this one. Stop Maia on them, and its"
        echo "maintenance jobs above all: or people get each digest and reminder twice."
        echo
    fi
    echo "What was left out, and why, is in $import_report: look it over."
    echo "$import_home holds passwords. Delete it, and the files of"
    echo "maia-export, once this host does all that it should."
    echo
}
