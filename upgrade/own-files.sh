# own-files.sh: files of the site's own in the folders of an earlier Maia
# that the upgrade moves (upgrade/linux-legacy.sh, upgrade/freebsd-package.sh):
# a script beside Maia's scripts, a list that maiad.conf reads beside it. Read
# by maia-upgrade.sh.
#
# Such a folder goes, and a link to this version's is left in its place. So
# what is in it and is not Maia's is carried over to the new place, where its
# old path leads by that link, and the upgrade's last words name each one:
# written for an earlier Maia, it has to be run by hand once, and watched.
#
# And a folder that is not Maia's alone is not moved at all: /usr/local/bin,
# say, where someone put Maia's scripts. The upgrade stops before it changes
# anything, and says why (own_refuse). That is one that
#
#   - belongs to the system, or is where programs are looked for (PATH);
#   - has none of Maia's files in it;
#   - or has more files of others than of Maia's.

# own_ours KIND: the names of Maia's files in a folder of that KIND, of this
# version and of earlier ones, one a line
own_ours() {
    case "$1" in
    scripts)
        printf '%s\n' configtest.pl detectvba.pl expire-quarantine-cache.pl generate-key.pl load-sa-rules.pl \
            maiadbtool.pl process-quarantine.pl resend.pl rspamd-compare-report.pl send-quarantine-digests.pl \
            send-quarantine-reminders.pl stats-snapshot.pl postfix-setup.sh process-changes.sh get-info.sh \
            maia-grants.sh fixup-Mail_mimeDecode.sh inline-edit.sh master.cf-append grants-with-pw grants-sans-pw
        ( cd maia_scripts 2>/dev/null && ls )
        ;;
    templates) printf '%s\n' digest.tpl digest-text.tpl newuser.tpl reminder.tpl ;;
    conf) printf '%s\n' maia.conf maiad.conf templates/digest.tpl templates/digest-text.tpl templates/newuser.tpl templates/reminder.tpl ;;
    # (the package's: its scripts, a link to its templates, its SQL files)
    share)
        own_ours scripts | sed 's|^|scripts/|'
        own_ours templates | sed 's|^|templates/|'
        ;;
    web)
        sed -n 's|^[0-9a-f]* php/||p' upgrade/shipped-checksums.txt
        ( cd php && find . -type f ) | sed 's|^\./||'
        echo config.php
        ;;
    esac | sort -u
}

# own_split KIND DIR [LIST]: the files in DIR, in $tmp/own-ours and
# $tmp/own-theirs. A copy that someone or something kept of one of Maia's
# (.bak, .orig, .dist...) is Maia's. LIST: paths that are Maia's too, whole
# ones (what a package owns).
own_split() {
    own_ours "$1" >"$tmp/own-names"
    ( cd "$2" && find . \( -type f -o -type l \) ! -path '*/compiled/*' ) 2>/dev/null | sed 's|^\./||' | sort >"$tmp/own-all"
    : >"$tmp/own-ours"; : >"$tmp/own-theirs"
    awk -v dir="$2" -v ours="$tmp/own-ours" -v theirs="$tmp/own-theirs" -v packed="${3:-/dev/null}" -v kind="$1" '
        FILENAME == packed { pkg[$0] = 1; next }
        FILENAME != "-" && !last { name[$0] = 1; next }
        {
            n = $0
            while (sub(/(\.pkgnew|\.pkgsave|\.orig|\.bak|\.old|\.dist|\.sample|\.rej|-save-[0-9]+|~)$/, "", n)) { }
            mine = (n in name) || ((dir "/" $0) in pkg) || ((dir "/" n) in pkg)
            # (any mail template of the site is kept as Maia\047s are)
            if (kind == "templates" && n !~ /\// && n ~ /\.tpl$/) mine = 1
            print >(mine ? ours : theirs)
        }' "${3:-/dev/null}" "$tmp/own-names" last=1 - <"$tmp/own-all"
}

# own_system DIR: DIR is one of the system's, or one where programs are looked for
own_system() {
    case "$1" in
    / | /bin | /sbin | /lib | /lib64 | /boot | /dev | /proc | /run | /sys | /mnt | /media | /root | /home | /home/* | /opt | /srv \
        | /usr | /usr/bin | /usr/sbin | /usr/lib | /usr/lib64 | /usr/libexec | /usr/share | /usr/home | /usr/home/* \
        | /usr/local | /usr/local/bin | /usr/local/sbin | /usr/local/lib | /usr/local/libexec | /usr/local/share | /usr/local/etc | /usr/local/www \
        | /etc | /etc/cron* | /etc/init.d | /etc/mail | /etc/postfix | /etc/amavis | /etc/default | /etc/sysconfig | /etc/systemd* \
        | /tmp | /var | /var/lib | /var/spool | /var/spool/* | /var/log | /var/tmp | /var/run | /var/cache | /var/mail \
        | /var/www | /var/www/html | /var/www/htdocs | /srv/www | /srv/www/htdocs)
        # (a folder in one account's own, under /home, is not)
        case "$1" in /home/*/* | /usr/home/*/* | /var/spool/*/*) ;; *) return 0 ;; esac
        ;;
    esac
    case ":$PATH:" in *":$1:"*) return 0 ;; esac
    return 1
}

# own_some FILE N: the first N names in FILE, in a line
own_some() {
    awk -v most="$2" 'NR <= most { s = s (NR == 1 ? "" : ", ") $0 } END { if (NR > most) s = s " and " NR - most " more"; print s }' "$1"
}

# own_check KIND DIR WHAT WHERE NEW: DIR, which is WHAT (the scripts' folder;
# WHERE says who named it), is Maia's alone, or as good as; its files of the site's own
# are left in $tmp/own-KIND. Else it says why the upgrade stops, and stops:
# DIR would have become a link to NEW.
own_check() {
    # (as it is, where it is: without "/./", or a link in its path)
    _od=$2
    case "$_od" in /) ;; *) _od=$(cd "$(dirname "$2")" 2>/dev/null && pwd -P)/$(basename "$2"); _od=/${_od#"${_od%%[!/]*}"} ;; esac
    own_split "$1" "$2"
    cp "$tmp/own-theirs" "$tmp/own-$1"
    # (a link goes alone, and what it leads to stays)
    [ -L "$2" ] && return 0
    _om=$(wc -l <"$tmp/own-ours" | tr -d ' '); _ot=$(wc -l <"$tmp/own-theirs" | tr -d ' ')
    # (Maia as a whole site: the web server's own folder, with nothing else in it)
    if [ "$1$_ot" = web0 ]; then return 0; fi
    if own_system "$_od"; then _oy="It is one of the system's folders, or one where programs are looked for."
    elif [ "$_om" = 0 ]; then _oy="It has none of Maia's files in it."
    elif [ "$_ot" -gt "$_om" ]; then _oy="It has $_ot files that are not Maia's, and $_om that are."
    else return 0; fi
    {
        printf '%sTHE UPGRADE STOPPED ITSELF: %s is not Maia%ss alone%s\n' "$c_bold" "$2" "'" "$c_off"
        echo
        echo "It is $3$4."
        echo "$_oy"
        [ "$_ot" = 0 ] || own_some "$tmp/own-theirs" 6 | sed 's/^/In it, and not Maia'\''s: /' | fold -s -w 68
        echo
        echo "The upgrade moves that whole folder to its backup folder, and leaves a"
        echo "link to $5 in its place: all that is not"
        echo "Maia's in it would be gone from where other programs look for it. So it"
        echo "stopped. Nothing was changed."
        echo
        echo "What helps: give Maia a folder of its own there, and name that instead."
        case "$1" in
        scripts | templates)
            # (one that is not there yet)
            for _on in "/var/amavisd/maia/$1" "/var/maia/$1" "/var/maia-old/$1"; do [ -e "$_on" ] || break; done
            echo "For instance:"
            echo
            echo "  mkdir -p $_on"
            if [ "$_om" != 0 ]; then
                echo "  cd $2"
                { printf '  mv'; while IFS= read -r _of; do printf ' %s' "$_of"; done <"$tmp/own-ours"; printf ' %s/\n' "$_on"; } | fold -s -w 66 | sed -e '$!s/ *$/ \\/' -e '2,$s/^/      /'
            fi
            echo
            if [ "$1" = scripts ]; then
                echo "then \$script_dir in ${lg_maia_conf:-maia.conf}, and the crontab's lines, name that folder."
            else
                echo "then \$template_dir in ${lg_maia_conf:-maia.conf} names that folder."
            fi
            ;;
        web) echo "The web interface needs one that has nothing else in it." ;;
        esac
        echo "Then run this again."
    } | banner
    exit 1
}

# own_carry KIND FROM TO OLD: the files that $tmp/own-KIND lists, from the copy
# of the old folder in FROM to TO, this version's place; OLD: where they were
own_carry() {
    [ -s "$tmp/own-$1" ] || return 0
    while IFS= read -r _of <&4; do
        if [ -e "$3/$_of" ] || [ -L "$3/$_of" ]; then
            echo "$2/$_of" >>"$tmp/own-left"
            continue
        fi
        make_dirs "$(dirname "$3/$_of")"
        if ! cp -Pp "$2/$_of" "$3/$_of"; then
            rm -f "$3/$_of"
            fail "$4/$_of, which is not Maia's, could not be carried over to $3$(room_says "$3")"
            exit 1
        fi
        echo "$3/$_of" >>"$backup/new.txt"
        echo "$1|$3/$_of|$4/$_of" >>"$tmp/own-carried"
    done 4<"$tmp/own-$1"
    ok "$(wc -l <"$tmp/own-$1" | tr -d ' ') of your own files in $4 are carried over to $3"
}

# own_announce KIND OLD NEW: for what the upgrade does: which ones
own_announce() {
    [ -s "$tmp/own-$1" ] || return 0
    echo "  - files of your own in $2, carried over to $3:"
    own_some "$tmp/own-$1" 8 | fold -s -w 68 | sed 's/^/      /'
}

# own_says: the upgrade's last words about them, where they cannot be missed
own_says() {
    [ -s "$tmp/own-carried" ] || [ -s "$tmp/own-left" ] || return 0
    job_files >"$tmp/own-jobs"
    {
        if [ -s "$tmp/own-carried" ]; then
            printf '%sYOUR OWN FILES WERE FOUND: TRY EACH ONE BY HAND, AND WATCH IT%s\n' "$c_bold" "$c_off"
            echo
            echo "They are not Maia's, and were in folders that moved. They were carried"
            echo "over as they are, and their old paths still lead to them. But they were"
            echo "made for an earlier Maia: its database, its settings and what its own"
            echo "scripts do can be different now. Run each one by hand, and watch what it"
            echo "does, before you leave it to run by itself:"
            while IFS='|' read -r _ok _on _oo <&4; do
                echo
                echo "$_on"
                echo "   (was $_oo)"
                _ow=; _or=
                while IFS='|' read -r _jw _jf <&5; do
                    _jl=$(grep -v '^[[:space:]]*#' "$_jf" 2>/dev/null | grep -F -e "$_oo" -e "$_on" | head -n 1)
                    [ -n "$_jl" ] || continue
                    [ -n "$_ow" ] || { _ow=$_jw; echo "   run by $_jw:"; echo "     $_jl"; }
                done 5<"$tmp/own-jobs"
                for _oc in "$conf_dir/maiad.conf" "$conf_dir/maia.conf"; do
                    if grep -v '^[[:space:]]*#' "$_oc" 2>/dev/null | grep -q -F -e "$_oo" -e "$_on" -e "/$(basename "$_on")"; then
                        echo "   named in $_oc: see that Maia still goes by it"
                    fi
                done
                if [ "$_ok" != conf ] && [ "$_ok" != templates ] && [ -x "$_on" ]; then
                    # (as the account whose crontab it is in, or else as Maia's)
                    case "$_ow" in
                    */crontabs/* | */cron/tabs/* | /var/spool/cron/*) _or=${_ow##*/} ;;
                    esac
                    [ -n "$_or" ] || _or=${daemon_user:-root}
                    if [ "$_or" = root ]; then echo "   try it: $_on"
                    # (FreeBSD's su has another -s; with -m it takes the shell of whoever runs it)
                    elif [ "$OS" = freebsd ]; then echo "   try it: su -m $_or -c '$_on'"
                    else echo "   try it: su -s /bin/sh $_or -c '$_on'"; fi
                fi
            done 4<"$tmp/own-carried"
        fi
        if [ -s "$tmp/own-left" ]; then
            [ ! -s "$tmp/own-carried" ] || echo
            echo "These have the name of a file of this version's, and stay in the backup"
            echo "folder:"
            sed 's/^/  /' "$tmp/own-left"
        fi
        if [ -s "$backup/web-not-carried.txt" ]; then
            echo
            echo "The web interface's old folder has files that this version does not have."
            echo "They were not carried over, as the web server would run what is old:"
            echo "$backup/web-not-carried.txt lists them."
        fi
    } | banner
}
