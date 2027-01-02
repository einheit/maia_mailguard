# check.sh: ./install --check: looks over this host's Maia Mailguard, and
# says what is right, what is not, and what helps. It changes nothing. Read
# by upgrade/maia-upgrade.sh (--check), once it has found what is here and
# what this host does for Maia. See docs/check.txt.
#
# Each line of the report is one of these:
#
#   ok        it is as it should be
#   warning   it works, or may, and wants a look
#   problem   it does not work
#   --        said, and neither: a part that is not in use, or something
#             that is not checked
#
# with what helps under a warning or a problem. The exit status is 0 when
# there is neither, 1 with a warning, 2 with a problem, and 3 when nothing
# could be checked: what Nagios and its kind go by, too.
#
# MAIA_CHECK_PARTS (--parts=): this host's roles, in place of those that were
# found. MAIA_CHECK_URL (--url=): the web interface's address.
# MAIA_CHECK_MAIL (--mail=): the address that three messages are sent to: the
# only thing of this that leaves something behind.
#
# upgrade/check.pl has the checks that are easier in Perl. The questions the
# upgrade asks itself are asked here with the same code: what this version
# needs (requirements.sh), the database's layout (maiadbtool.pl), TxRep
# (frontend/sa-sql.pl), what fetches the rules (frontend/sa-nightly.sh), and
# what it says at its end (left.sh).

ck_warns=0; ck_bads=0
ck_group=
# (the width of the terminal, when it shows this: between 60 and 110)
ck_wide=80
_cols=
if [ -t 1 ] || [ "${MAIA_INSTALL_TTY:-0}" = 1 ]; then _cols=$(stty size 2>/dev/null </dev/tty | awk '{ print $2 }'); fi
case "$_cols" in
'' | *[!0-9]*) ;;
*) if [ "$_cols" -gt 110 ]; then ck_wide=110; elif [ "$_cols" -ge 60 ]; then ck_wide=$_cols; fi ;;
esac

# the lines that ck_* print: a word, and the text, set in under itself
ck_put() {
    printf '%s\n' "$3" | fold -s -w "$((ck_wide - 13))" | sed 's/ *$//' | {
        _n=0
        while IFS= read -r _l; do
            if [ "$_n" = 0 ]; then printf '  %s%-8s%s  %s\n' "$1" "$2" "$c_off" "$_l"; else printf '            %s\n' "$_l"; fi
            _n=1
        done
    }
}
# (a part of the report: its name in the short list at the end, and its title)
ck_head() { ck_group=$1; stage "$2"; }
ck_ok() { ck_put "$c_ok" ok "$1"; }
ck_note() { ck_put "" -- "$1"; }
ck_warn() {
    ck_warns=$((ck_warns + 1))
    ck_put "$c_warn" warning "$1"
    echo "warning|$ck_group|$1" >>"$tmp/ck-again"
    if [ -n "${2:-}" ]; then ck_do "$2"; fi
}
ck_bad() {
    ck_bads=$((ck_bads + 1))
    ck_put "$c_fail" problem "$1"
    echo "problem|$ck_group|$1" >>"$tmp/ck-again"
    if [ -n "${2:-}" ]; then ck_do "$2"; fi
}
# (what helps, under the line before it)
ck_do() {
    printf '%s\n' "$1" | fold -s -w "$((ck_wide - 16))" | sed 's/ *$//' | {
        _n=0
        while IFS= read -r _l; do
            if [ "$_n" = 0 ]; then printf '            -> %s\n' "$_l"; else printf '               %s\n' "$_l"; fi
            _n=1
        done
    }
}
# ck_lines FILE: the lines that check.pl printed. ck_said: how many there
# were, but for the "do" ones.
ck_lines() {
    ck_said=0
    while IFS= read -r _line; do
        _text=${_line#* }
        case "$_line" in
        "ok "*) ck_ok "$_text" ;;
        "warn "*) ck_warn "$_text" ;;
        "bad "*) ck_bad "$_text" ;;
        "note "*) ck_note "$_text" ;;
        "do "*) ck_do "$_text"; continue ;;
        *) continue ;;
        esac
        ck_said=$((ck_said + 1))
    done <"$1"
}
# ck_pl LABEL ARG...: check.pl's lines, in $tmp/ck
ck_pl() {
    _label=$1
    shift
    behind "$_label" perl upgrade/check.pl "$@" >"$tmp/ck" 2>"$tmp/ck-err" || true
    if [ ! -s "$tmp/ck" ] && [ -s "$tmp/ck-err" ]; then
        echo "note this could not be checked: $(head -n 1 "$tmp/ck-err")" >"$tmp/ck"
    fi
}
# ck_left FUNCTION: what one of left.sh's functions says, as a warning: its
# "warning:" lines as one text, and the rest as what helps. Status 1 when it
# has nothing to say.
ck_left() {
    "$1" >"$tmp/ck-left" 2>&1
    _esc=$(printf '\033')
    sed "s/$_esc\\[[0-9;]*m//g" "$tmp/ck-left" | awk '
        function out() { if (s != "") print "do " s; s = "" }
        /^[ \t]*$/ { next }
        sub(/^warning: /, "") { if (said) { out(); said = 0; w = "" } w = (w == "" ? "" : w " ") $0; next }
        { if (!said) { print "warn " w; said = 1 } }
        /^  / { out(); sub(/^ +/, ""); print "do " $0; next }
        { s = (s == "" ? "" : s " ") $0 }
        END { if (!said && w != "") print "warn " w; out() }' >"$tmp/ck-left1"
    [ -s "$tmp/ck-left1" ] || return 1
    ck_lines "$tmp/ck-left1"
}
# ck_names FILE: the names in it, one a line, as "a, b, c and 4 more"
ck_names() {
    awk '{ if (NR <= 6) s = s (NR == 1 ? "" : ", ") $0 } END { print s (NR > 6 ? " and " NR - 6 " more" : "") }' "$1"
}
ck_count() { wc -l <"$1" | tr -d ' '; }
# ck_as COMMAND: run as Maia's account
ck_as() {
    if [ "$OS" = freebsd ] || [ "$OS" = netbsd ]; then
        su -m "$daemon_user" -c "$1"
    else
        su -s /bin/sh "$daemon_user" -c "$1"
    fi
}
# ck_end: what was found, once more in short, and the exit status
ck_end() {
    if [ "$ck_warns$ck_bads" = 00 ]; then
        echo
        printf '%sNothing is wrong with what was checked.%s\n' "$c_ok" "$c_off"
        exit 0
    fi
    _p="problems"; [ "$ck_bads" != 1 ] || _p=problem
    _w="warnings"; [ "$ck_warns" != 1 ] || _w=warning
    stage "What wants a look: $ck_bads $_p, $ck_warns $_w"
    for _k in problem warning; do
        [ "$_k" = problem ] && _c=$c_fail || _c=$c_warn
        sed -n "s/^$_k|//p" "$tmp/ck-again" | while IFS='|' read -r _g _t; do
            printf '  %s%-8s%s  %s\n' "$_c" "$_k" "$c_off" "$(printf '%s' "$_g: $_t" | awk -v w="$((ck_wide - 13))" '{ if (length($0) > w) { $0 = substr($0, 1, w - 3); sub(/ [^ ]*$/, ""); $0 = $0 "..." } print }')"
        done
    done
    echo
    echo "What helps is under each, above; docs/check.txt says more. Nothing was changed."
    [ "$ck_bads" = 0 ] || exit 2
    exit 1
}
: >"$tmp/ck-again"
. ./upgrade/services.sh
. ./upgrade/left.sh

# (the line of progress of a step that takes a while, on a terminal: behind,
# in installer-lib.sh, wants a log beside it)
if [ -t 1 ] && [ -z "${MAIA_INSTALL_LOG:-}" ]; then
    : >"$tmp/ck-log"
    MAIA_INSTALL_TTY=1; MAIA_INSTALL_LOG=$tmp/ck-log
fi

echo "Maia Mailguard on $(uname -n), looked over on $(date '+%Y-%m-%d at %H:%M'). Nothing is changed."
[ -z "${MAIA_CHECK_MAIL:-}" ] || echo "Three messages are sent, to $MAIA_CHECK_MAIL: what comes of them is below."
_ver() { sed -n 's/^ *\$myversion_id *= *["'\'']\([^"'\'']*\)["'\''].*/\1/p' "$1" 2>/dev/null | head -n 1; }
ck_version=$(_ver "$maiad_src")
echo "It is compared with this source tree, Maia Mailguard ${ck_version:-of unknown version}."

# ------------------------------------------------ what this host is for

if [ -n "${MAIA_CHECK_PARTS:-}" ]; then
    if roles_set "$MAIA_CHECK_PARTS"; then
        roles_by="you said"
    else
        ck_head Roles "What this host does for Maia"
        ck_bad "--parts=$MAIA_CHECK_PARTS: $roles_error" "./install installs what is missing here; --parts= takes scan, web, cron and mx"
    fi
elif [ "$UNATTENDED" != 1 ] && [ -t 0 ] && [ "${MAIA_INSTALL_TTY:-0}" = 1 ] \
        && [ $((here_scan + here_web + here_cron)) -gt 0 ]; then
    # (someone is there to say when it is not as it was found: with menus, the
    # upgrade's list to tick)
    roles_for=check; up_name="the check"
    up_menus_find
    roles_confirm
fi

ck_head Roles "What this host does for Maia"
# ck_role ROLE WHY HELP: a line of it
ck_role() {
    eval "_r=\$role_$1; _f=\$found_$1; _h=\$here_$1"
    if [ "$_h" = 0 ]; then
        ck_note "$1: $2"
    elif [ "$_r" = 1 ] && [ "$_f" = 1 ]; then
        ck_ok "$1: $2"
    elif [ "$_r" = 1 ]; then
        ck_bad "$1: this host is to do this, and does not: $2" "$3"
    else
        ck_note "$1, dormant: $2"
    fi
}
_do="start maiad, and set it to start at boot; if it does not stay up, the mail log says why"
if [ "$role_scan$found_scan$scan_running" = 110 ]; then ck_bad "scan: $why_scan" "$_do"; else ck_role scan "$why_scan" "$_do"; fi
ck_role web "$why_web" "docs/manual-install.txt has the web server's configuration; the installer writes one too"
ck_role cron "$why_cron" "./install --cron sets the jobs up"
if [ "$role_mx" = 1 ]; then
    case "$why_mx" in
    *"is not running now"*) ck_bad "mx: $why_mx" "start Postfix; what it says when it does not start is in the mail log" ;;
    *) ck_ok "mx: $why_mx" ;;
    esac
else
    ck_note "mx: $why_mx"
    if [ "$role_scan" = 1 ]; then
        case "$(setting "$scan_conf" inet_socket_bind)" in
        127.* | ::1 | localhost)
            ck_bad "maiad takes mail from this host alone (\$inet_socket_bind in maiad.conf), and Postfix here hands it none: no mail is scanned" \
                "docs/mail-routing.txt has Postfix's settings (content_filter)" ;;
        esac
    fi
fi
if [ -n "$db_file" ] && _db=$(db_describe "$db_file"); then ck_note "database: $_db, as $db_file says"; fi
ck_left filter_left || true

if [ "$from_package" = 1 ] || [ "$from_legacy" = 1 ]; then
    if [ "$from_package" = 1 ]; then _what="Maia 1.0.4, from the FreeBSD package"; else _what="laid out as before 1.05"; fi
    ck_warn "It is $_what: the rest of this check knows the layout of 1.05 and later alone" "./install upgrades it (docs/upgrade.txt)"
    ck_end
fi

ck_scan=0; [ "$has_scanner$role_scan" = 11 ] && ck_scan=1
ck_web=0; [ "$has_web$role_web" = 11 ] && ck_web=1
ck_cron=0; [ "$has_scripts$role_cron" = 11 ] && ck_cron=1
db_conf=$conf_dir/maia.conf
web_path=$web_dir
. ./upgrade/requirements.sh
packages_find
. ./frontend/sa-channels.sh
. ./frontend/sa-source.sh
sa_tmp=$tmp
cron_values

# -------------------------------------------------------- Maia's files

ck_head Files "Maia's files"
# ck_file SOURCE TARGET NAME [TREEPATH]: NAME goes to one of the lists: missing,
# older (an earlier version's; or changed here, where that cannot be told),
# or own (changed here: Maia never shipped it so)
ck_file() {
    if [ ! -e "$2" ]; then
        echo "$3" >>"$tmp/ck-missing"
    elif cmp -s "$1" "$2"; then
        :
    elif [ -n "${4:-}" ] && ! grep -q -x -F "$(sha256_of "$2") $4" upgrade/shipped-checksums.txt; then
        echo "$3" >>"$tmp/ck-own"
    else
        echo "$3" >>"$tmp/ck-older"
    fi
}
# ck_elder: this is an earlier version's install, whose files are not all
# there are now: maiad is another one, or ten files of a kind are
ck_elder=0
ck_files_new() { : >"$tmp/ck-missing"; : >"$tmp/ck-older"; : >"$tmp/ck-own"; }
# ck_files_say WHAT: what those lists have
ck_files_say() {
    [ "$(ck_count "$tmp/ck-older")" -lt 10 ] || ck_elder=1
    if [ -s "$tmp/ck-missing" ] && [ "$ck_elder" = 1 ]; then
        ck_warn "$1: $(ck_count "$tmp/ck-missing") of this version's are not here: $(ck_names "$tmp/ck-missing")" "./install brings what is new"
    elif [ -s "$tmp/ck-missing" ]; then
        ck_bad "$1: files are missing: $(ck_names "$tmp/ck-missing")" "./install puts them back"
    fi
    if [ -s "$tmp/ck-older" ]; then
        ck_warn "$1: $(ck_count "$tmp/ck-older") are not this version's, but an earlier one's, or changed here: $(ck_names "$tmp/ck-older")" \
            "./install upgrades them, and keeps what it replaces in /var/backups"
    fi
    if [ -s "$tmp/ck-own" ]; then
        ck_note "$1: changed on this host, and kept so by an upgrade: $(ck_names "$tmp/ck-own")"
    fi
    [ -s "$tmp/ck-missing" ] || [ -s "$tmp/ck-older" ] || ck_ok "$1: this version's"
}
if [ "$has_scanner" = 1 ]; then
    if [ ! -e "$maiad_bin" ]; then
        ck_elder=1
        ck_warn "maiad is $maiad_old, where it was before 1.0.6" "./install moves it to $maiad_bin"
    elif cmp -s "$maiad_src" "$maiad_bin"; then
        ck_ok "maiad: this version's, $maiad_bin"
    else
        ck_elder=1
        _v=$(_ver "$maiad_bin")
        [ "$_v" != "$ck_version" ] || _v=
        ck_warn "maiad ($maiad_bin) is not this version's: it is an earlier one's${_v:+ ($_v)}, or changed here" "./install upgrades it"
    fi
fi
if [ "$has_scripts" = 1 ]; then
    ck_files_new
    for f in "$scripts_src"/*; do
        [ -f "$f" ] && ck_file "$f" "$scripts_dir/$(basename "$f")" "$(basename "$f")"
    done
    ck_files_say "the scripts in $scripts_dir"
    ck_files_new
    for f in maia_templates/*; do
        [ -f "$f" ] && ck_file "$f" "$templates_dir/$(basename "$f")" "$(basename "$f")" "$f"
    done
    ck_files_say "the mail templates in $templates_dir"
fi
if [ "$has_web" = 1 ]; then
    ck_files_new
    ( cd php && find . -type f ) | sed 's|^\./||' | sort >"$tmp/web"
    while read -r f; do
        case "$f" in
        config.php) ;;
        themes/*) ck_file "php/$f" "$web_dir/$f" "$f" "php/$f" ;;
        *) ck_file "php/$f" "$web_dir/$f" "$f" ;;
        esac
    done <"$tmp/web"
    ck_files_say "the web interface in $web_dir"
    # what is there and is not this version's: an earlier one's, or no one's
    sed -n 's|^[0-9a-f]* php/||p' upgrade/shipped-checksums.txt | sort -u >"$tmp/web-shipped"
    ( cd "$web_dir" && find . -type f ! -path '*/compiled/*' ) | sed 's|^\./||' | sort | comm -23 - "$tmp/web" \
        | grep -v -x -e 'config\.php' -e '.*\.pkgnew' >"$tmp/ck-more"
    comm -12 "$tmp/ck-more" "$tmp/web-shipped" >"$tmp/ck-old"
    if [ -s "$tmp/ck-old" ]; then
        ck_warn "files of an earlier version are left in $web_dir: $(ck_names "$tmp/ck-old")" \
            "./install moves them to its backup folder: old pages that nothing maintains can still be opened"
    fi
    comm -23 "$tmp/ck-more" "$tmp/web-shipped" | grep '\.ph[a-z0-9]*$' >"$tmp/ck-strange"
    # (a theme of the site's own is one line)
    for _t in "$web_dir"/themes/*/; do
        _t=$(basename "$_t")
        [ ! -d "php/themes/$_t" ] && grep -q "^themes/$_t/" "$tmp/ck-strange" || continue
        ck_note "a theme that is not Maia's: themes/$_t"
        grep -v "^themes/$_t/" "$tmp/ck-strange" >"$tmp/ck-strange.new"
        mv "$tmp/ck-strange.new" "$tmp/ck-strange"
    done
    if [ -s "$tmp/ck-strange" ]; then
        ck_warn "PHP files in $web_dir that no version of Maia had: $(ck_names "$tmp/ck-strange")" \
            "if you did not put them there, look into it: the web server runs them for whoever asks"
    fi
fi
if [ -n "$web_left" ]; then
    ck_warn "the web interface in $web_left is from before 1.05" "./install upgrades it, or moves it away"
fi
# the .pkgnew files that wait to be merged
find "$conf_dir" "$templates_dir" "$sa_dir" $([ "$has_web" = 1 ] && echo "$web_dir") -name '*.pkgnew' -type f 2>/dev/null | sort -u >"$tmp/ck-pkgnew"
if [ -s "$tmp/ck-pkgnew" ]; then
    ck_warn "an upgrade left this version's file beside one that is yours, to be merged: $(ck_names "$tmp/ck-pkgnew")" \
        "diff the two, take over what you want, and delete the .pkgnew"
fi
# the files with the database password
: >"$tmp/ck-open"
for f in "$conf_dir/maiad.conf" "$conf_dir/maia.conf" "$web_dir/config.php"; do
    for _f in "$f" "$f.pkgnew"; do others_read "$_f" && echo "$_f" >>"$tmp/ck-open"; done
done
if [ -s "$tmp/ck-open" ]; then
    ck_warn "every account on this host can read the database password in $(ck_names "$tmp/ck-open")" \
        "./install makes them root's, mode 640, with the group that needs them"
else
    ck_ok "the files with the database password are not open to every account"
fi

# ---------------------------------------------------- its configuration

ck_head Configuration "Its configuration"
maiad_pid=
if [ "$has_scanner" = 1 ]; then
    maiad_pidfile=$(setting "$conf_dir/maiad.conf" pid_file)
    case "$maiad_pidfile" in /*) ;; *) maiad_pidfile=/var/run/maia/maiad.pid ;; esac
    maiad_pid=$(cat "$maiad_pidfile" 2>/dev/null)
    if [ -z "$maiad_pid" ] || ! kill -0 "$maiad_pid" 2>/dev/null; then maiad_pid=; fi
    if conf_reads maiad.conf "$conf_dir/maiad.conf" >"$tmp/ck-perl"; then
        ck_ok "maiad.conf can be read"
    else
        ck_bad "maiad.conf cannot be read: $(grep -v 'had compilation errors' "$tmp/ck-perl" | head -n 1)" "maiad does not start with it: correct that line"
    fi
    perl upgrade/check.pl settings "$cfg_tpl/maiad.conf.tmpl" "$conf_dir/maiad.conf" 2>/dev/null >"$tmp/ck-new"
    if grep -q -x '\$sevenzip' "$tmp/ck-new"; then
        ck_warn "maiad.conf has no \$sevenzip: maiad does not look into 7z, xz, ISO and other archives" "an upgrade adds it: run ./install (docs/sevenzip-decoder.txt says what it does)"
        grep -v -x '\$sevenzip' "$tmp/ck-new" >"$tmp/ck-new2"; mv "$tmp/ck-new2" "$tmp/ck-new"
    fi
    if [ -s "$tmp/ck-new" ]; then
        ck_note "this version's maiad.conf has settings that this host's does not name; what they do without a line is what counts: $(ck_names "$tmp/ck-new") ($cfg_tpl/maiad.conf.tmpl explains them)"
    fi
fi
if [ "$has_scripts" = 1 ]; then
    if perl -c "$conf_dir/maia.conf" >"$tmp/ck-perl" 2>&1; then
        ck_ok "maia.conf can be read"
    else
        ck_bad "maia.conf cannot be read: $(head -n 1 "$tmp/ck-perl")" "the maintenance jobs do not run with it: correct that line"
    fi
fi
if [ "$has_web" = 1 ] && php_cli; then
    if "$php_bin" -l "$web_dir/config.php" >"$tmp/ck-perl" 2>&1; then
        ck_ok "config.php can be read"
    else
        ck_bad "config.php cannot be read: $(grep -i 'error' "$tmp/ck-perl" | head -n 1)" "the web interface does not work with it: correct that line"
    fi
fi
# what an upgrade can bring up to date in the three (upgrade/conf-update.sh)
conf_look $([ "$has_scanner" = 1 ] && echo "$conf_dir/maiad.conf") $([ "$has_scripts" = 1 ] && echo "$conf_dir/maia.conf") \
    $([ "$has_web" = 1 ] && echo "$web_dir/config.php")
grep -v -F "$(printf 'add\t$sevenzip')" "$tmp/conf-list" >"$tmp/conf-list2"
mv "$tmp/conf-list2" "$tmp/conf-list"
if [ -s "$tmp/conf-list" ]; then
    ck_note "an upgrade (./install) can bring the configuration files up to date: $(conf_plan | sed -e 1d -e 's/^ *//' | tr '\n' ' ' | sed 's/ $//')"
fi
ck_left exchange_left || true
ck_left size_left || true

# --------------------------------------------------- what Maia needs

if [ $((has_scanner + has_scripts)) -gt 0 ] && [ $((ck_scan + ck_cron)) -gt 0 ]; then
    ck_head Modules "The programs and Perl modules it needs"
    scan_missing "$db_conf"
    while IFS= read -r _l; do
        ck_bad "$(echo "$_l" | sed 's/  */ /g; s/ : N\/A : /: /')" "./install installs what is missing"
    done <"$tmp/scan-missing"
    sed -n -e 's/^\([^:]*[^: ]\) *: .*UPGRADE RECOMMENDED \(.*\)/\1 is an old one \2/p' -e 's/^\([^:]*[^: ]\) *: WARNING *:* *\(.*\)/\1: \2/p' \
        -e 's/^\(sa-learn\) *: \(NOT FOUND.*\)/\1: \2/p' "$tmp/configtest-before" \
        | grep -v -e 'installed more than once' -e '^Message size limit' >"$tmp/ck-ct"
    while IFS= read -r _l; do ck_warn "$_l" "$scripts_dir/configtest.pl shows all of this check"; done <"$tmp/ck-ct"
    [ -s "$tmp/scan-missing" ] || [ -s "$tmp/ck-ct" ] || ck_ok "configtest.pl has nothing to complain about"
    # (Mail::DMARC is told of under SpamAssassin, below)
    grep 'NOT INSTALLED' "$tmp/configtest-before" | grep -v -e 'NOT INSTALLED (required' -e '^Mail::DMARC::' | sed 's/  *:.*//' >"$tmp/ck-ct"
    [ ! -s "$tmp/ck-ct" ] || ck_note "not installed, and optional: $(ck_names "$tmp/ck-ct")"
fi

# ---------------------------------------------------------- the database

ck_head Database "The database"
db_works=0
: >"$tmp/ck-where"
for _k in maia.conf maiad.conf; do
    [ -f "$conf_dir/$_k" ] || continue
    [ "$_k" = maia.conf ] || [ "$has_scanner" = 1 ] || continue
    ck_pl "The login of $_k" conf-db "$_k" "$conf_dir/$_k"
    [ "$_k" = maia.conf ] && grep -q '^ok ' "$tmp/ck" && db_works=1
    sed -n 's/^where //p' "$tmp/ck" >>"$tmp/ck-where"
    ck_lines "$tmp/ck"
done
if [ "$has_web" = 1 ] && php_cli; then
    # (as the web interface connects: PHP's own driver, and config.php run)
    behind "The login of config.php" "$php_bin" -d display_errors=0 -d log_errors=0 -r '
        @include $argv[1];
        $d = isset($maia_sql_dsn) ? $maia_sql_dsn : "";
        $p = array(); foreach (explode(";", preg_replace("/^\w+:/", "", $d)) as $i) { $x = explode("=", $i, 2); if (isset($x[1])) $p[strtolower($x[0])] = $x[1]; }
        $h = isset($p["host"]) ? $p["host"] : "localhost";
        $w = (isset($p["dbname"]) ? $p["dbname"] : "?") . " on " . $h . (strpos($d, "pgsql:") === 0 ? " (PostgreSQL)" : " (MySQL or MariaDB)");
        echo "where ", strtolower(preg_replace("/ on (127\.0\.0\.1|::1) /", " on localhost ", $w)), "\n";
        try {
            $o = array(PDO::ATTR_TIMEOUT => 20) + (isset($maia_sql_connect_options) && is_array($maia_sql_connect_options) ? $maia_sql_connect_options : array());
            new PDO($d, isset($maia_dbuser) ? $maia_dbuser : null, isset($maia_dbuser_pass) ? $maia_dbuser_pass : null, $o);
            echo "ok $argv[1]: $w, and its login works\n";
        } catch (Throwable $e) {
            echo "bad $argv[1]: $w: it cannot be used: ", preg_replace("/\s+/", " ", $e->getMessage()), "\n";
            echo strpos($e->getMessage(), "could not find driver") !== false
                ? "do PHP does not load its PDO driver for this database (php -m lists what it loads): the web interface stops at the next start of PHP, if it works now. ./install sets it up\n"
                : "do the web interface needs it: see that the server runs, and that \$maia_sql_dsn, \$maia_dbuser and \$maia_dbuser_pass there are right\n";
        }' "$web_dir/config.php" >"$tmp/ck" 2>/dev/null
    sed -n 's/^where //p' "$tmp/ck" >>"$tmp/ck-where"
    ck_lines "$tmp/ck"
    [ "$ck_said" != 0 ] || ck_warn "config.php's login could not be tried: $php_bin stopped at it" "$php_bin -r 'include \"$web_dir/config.php\";' shows why"
elif [ "$has_web" = 1 ]; then
    ck_note "config.php's login is not tried: PHP's command line is not installed here"
fi
sort -u "$tmp/ck-where" >"$tmp/ck-where2"
if [ "$(sed 's/ on .*//' "$tmp/ck-where2" | sort -u | wc -l)" -gt 1 ]; then
    ck_warn "the configuration files name different databases: $(ck_names "$tmp/ck-where2")" "all of a Maia Mailguard uses one: correct the file that names another"
elif [ "$(ck_count "$tmp/ck-where2")" -gt 1 ]; then
    ck_note "the configuration files name the database's server differently: $(ck_names "$tmp/ck-where2"). That is all right where it is the same one"
fi
if [ "$db_works" = 1 ]; then
    behind "Reading the database's layout" perl "$scripts_src/maiadbtool.pl" --check-layout >"$tmp/layout" 2>&1
    case $? in
    0) ck_ok "its layout is this version's" ;;
    2)
        if grep -q 'upgrade-layout would make these changes' "$tmp/layout"; then
            ck_bad "its layout is an earlier version's" "./install shows what is to change, and upgrades it, with a dump first"
        else
            ck_bad "its layout could not be read: $(sed 's/^ *[0-9-]* [0-9:]* .*\[maiadbtool\] //' "$tmp/layout" | grep . | head -n 1)" "$scripts_dir/maiadbtool.pl --check-layout shows more"
        fi
        ;;
    *) ck_bad "its layout is not one that Maia knows: $(sed 's/^ *[0-9-]* [0-9:]* .*\[maiadbtool\] //' "$tmp/layout" | grep . | head -n 1)" "$scripts_dir/maiadbtool.pl --check-layout shows more" ;;
    esac
    # what the accounts are named after, and what logins go by
    # (upgrade/account-names.sh)
    if [ "$ck_web" = 1 ] && [ -f "$web_dir/config.php" ]; then
        names_with=$scripts_src/maiadbtool.pl names_conf=$web_dir/config.php names_maia=$conf_dir/maia.conf
        if ! ck_left names_left && [ "$names_all" -gt 0 ]; then
            ck_ok "logins find the accounts by what they are named ($names_all)"
        fi
        _l=$(names_noted)
        [ -z "$_l" ] || ck_note "$_l"
        ck_left names_differ || true
    fi
    ck_pl "What the maintenance jobs left in the database" db "$db_conf" "$ck_cron"
    ck_lines "$tmp/ck"
    # the mail templates that the database names, where this host uses them: for
    # the reminders, and for new users' passwords, where Maia has its own logins
    _rj=0
    if [ "$ck_cron" = 1 ]; then
        while IFS='|' read -r _where _f; do
            if sed 's/^#held: //' "$_f" 2>/dev/null | grep -v '^[[:space:]]*#' | grep -F send-quarantine-reminders.pl >/dev/null; then _rj=1; fi
        done <<X
$(job_files)
X
    fi
    perl upgrade/check.pl templates "$db_conf" >"$tmp/ck-tpl" 2>/dev/null || : >"$tmp/ck-tpl"
    _tn=0
    while read -r _k _f; do
        case "$_k" in
        reminder) [ "$_rj" = 1 ] || continue; _w="the reminders of the quarantine cannot be sent" _t="E-mail reminder template file" ;;
        newuser) [ $((ck_scan + ck_web)) -gt 0 ] || continue; _w="new users are not mailed their password" _t="Template file for e-mail sent to new users" ;;
        *) continue ;;
        esac
        case "$_f" in
        '') _y="names no template for them" ;;
        /*)
            if [ ! -f "$_f" ]; then _y="names $_f for them, which is not there"
            else
                # (Maia's account reads it for all but the web interface)
                _y=
                case "$_f" in *[!A-Za-z0-9._/-]*) ;; *)
                    if [ $((ck_scan + ck_cron)) -gt 0 ] && ! ck_as "test -r '$_f'" >/dev/null 2>&1; then _y="names $_f for them, which $daemon_user may not read"; fi ;;
                esac
            fi ;;
        *) _y="names $_f for them, without the folder it is in" ;;
        esac
        if [ -n "$_y" ]; then ck_warn "$_w: Maia's configuration $_y" "in the web interface's System Configuration, \"$_t\" is to have the whole path, such as $templates_dir/$_k.tpl"
        else _tn=$((_tn + 1)); fi
    done <"$tmp/ck-tpl"
    [ "$_tn" = 0 ] || ck_ok "the mail templates that its settings name are there"
elif [ "$has_scripts" != 1 ]; then
    ck_note "its layout, and what the maintenance jobs do in it, are checked on a host that has Maia's scripts"
fi

# ------------------------------------------------------ SpamAssassin

rules_dir=
if [ $((ck_scan + ck_cron)) -gt 0 ]; then
    ck_head SpamAssassin "SpamAssassin"
    sa_has=$(sa_perl_version | cut -d ' ' -f 1)
    if [ -z "$sa_has" ]; then
        ck_bad "Perl finds none$( [ ! -f "$sa_marker" ] || echo ": the one the installer built was for an earlier Perl")" "./install installs it$( [ ! -f "$sa_marker" ] || echo " again")"
    elif sa_source_here; then
        case "$(sa_source_behind)" in
        '') ck_ok "$(sa_ours_here)" ;;
        tag) ck_warn "$(sa_ours_here) has the fixes that $(sa_full) has, and was built before its version said so" "./install offers to build it again" ;;
        *) ck_warn "$(sa_ours_here) is older than what this version of Maia brings, $(sa_full)" "./install builds and installs that" ;;
        esac
    elif ! sa_source_offered || sa_package_ahead "$sa_has"; then
        ck_ok "the system's, $sa_has"
    elif _sn=$(sa_package_needed_by | tr '\n' ' ' | sed 's/ $//') && [ -n "$_sn" ]; then
        ck_warn "the system's, $sa_has: it does not have the fixes that Maia's $(sa_full) has, and other packages need it ($_sn)" "$(sa_needed_way "$_sn")"
    else
        ck_warn "the system's, $sa_has: it does not have the fixes that Maia's $(sa_full) has" "./install offers to put Maia's in its place (docs/spamassassin-source.txt)"
    fi
    ck_left sa_left || true
    if [ -n "$sa_has" ]; then
        # (its settings and rules, read as maiad's account reads them)
        _sa=$(PATH=$cron_path:$PATH command -v spamassassin 2>/dev/null)
        _home=$(perl -e 'print((getpwnam(shift))[7] // "/")' "$daemon_user" 2>/dev/null)
        if [ -n "$_sa" ] && [ -n "$daemon_user" ]; then
            _st=0
            # (-D plugin: it names the plugins it loads, too)
            ( cd / && behind "SpamAssassin reads its settings and rules" ck_as "HOME='$_home' PATH='$cron_path:$PATH' timeout 180 '$_sa' -x -D plugin --lint" ) >"$tmp/ck-debug" 2>&1 || _st=$?
            grep -v -E '(^|\] )(dbg|info): ' "$tmp/ck-debug" >"$tmp/ck-lint"
            if [ "$_st" = 124 ]; then
                ck_warn "it did not finish reading its settings and rules in 180 seconds" "$_sa -D --lint shows where it waits"
            elif [ "$_st" = 0 ]; then
                ck_ok "it reads its settings and rules without a complaint (--lint)"
            else
                ck_warn "it complains of its settings or rules: $(grep -v 'issues detected' "$tmp/ck-lint" | sed -e 's/^[A-Z][a-z][a-z] .*\[[0-9]*\] //' -e 's/^warn: *//' -e 's/^error: *//' | grep . | head -n 1)" \
                    "$_sa --lint shows all of it; the files are in $sa_dir"
            fi
            if [ "$ck_scan" = 1 ] && mail_dmarc_off; then
                ck_warn "its DMARC plugin is off, as FreeBSD's package has it: mail is not checked against DMARC policies" "./install puts it on"
            fi
            if [ "$ck_scan" = 1 ] && sa_plugin_off Razor2 v310.pre; then
                ck_warn "its Razor plugin is off, as FreeBSD's package has it: Razor is not asked about mail" "./install puts it on"
            fi
            # a plugin that is loaded and does not find the Perl module it
            # needs checks nothing, and says so only with -D: --lint is fine
            for _x in DMARC=Mail::DMARC::PurePerl DKIM=Mail::DKIM SPF=Mail::SPF Razor2=Razor2::Client::Agent; do
                [ "$ck_scan" = 1 ] || break
                _m=${_x#*=}
                grep -q "loading Mail::SpamAssassin::Plugin::${_x%%=*} " "$tmp/ck-debug" || continue
                # (Razor on NetBSD is in the list of what Maia needs, above)
                grep -q "^$_m: NOT INSTALLED" "$tmp/scan-missing" && continue
                ( cd / && ck_as "HOME='$_home' PATH='$cron_path:$PATH' perl -M$_m -e 1" ) >/dev/null 2>&1 && continue
                _fix="install $_m, from the system's packages or from CPAN"
                [ "$_m" != Mail::DMARC::PurePerl ] || [ "$pk_scan" = 0 ] || _fix="./install installs it"
                ck_warn "its ${_x%%=*} plugin is loaded and checks nothing: Perl does not find $_m" "$_fix"
            done
        fi
        rules_dir=$(sa_rules_dir "${sa_has%%-*}")
        if [ -f "$rules_dir/updates_spamassassin_org.cf" ]; then
            :
        elif [ -n "$(sa_nightly_by any)" ] && [ -n "$(find "$conf_dir/maia.conf" -mtime -2 2>/dev/null)" ]; then
            # (an install of today or yesterday, with the system's package)
            ck_note "it has the rules of its release until the nightly job has brought the first newer ones"
        else
            ck_warn "it has the rules of its release, and never got newer ones ($rules_dir)" "sa-update fetches them; maiad reads them when it is restarted"
        fi
        # the channels that were added
        for _c in "$sa_dir"/maia-channels/*.conf; do
            [ -f "$_c" ] || continue
            _n=$(sed -n 's/^CHANNELURL=//p' "$_c" | head -n 1 | tr -d "\"' \t\r")
            _cf=$rules_dir/$(printf '%s' "$_n" | tr -c 'A-Za-z0-9-' '_').cf
            if [ -f "$_cf" ]; then
                ck_ok "the rules of the channel $(basename "$_c" .conf) ($_n) are here"
            else
                ck_warn "the rules of the channel $(basename "$_c" .conf) ($_n) are not here" "$sa_channels_updater fetches them, and says why where it cannot"
            fi
        done
        if [ -x "$sa_channels_updater" ]; then
            "$sa_channels_updater" --over 2>/dev/null </dev/null >"$tmp/ck-over"
            while IFS= read -r _l; do
                ck_warn "${_l% *} is read after the file of that name of the channel ${_l##* }: where both have a rule, the one in it counts, and the newer one does not" \
                    "./install --sa-add-channel=NAME, for that channel, offers to move it away"
            done <"$tmp/ck-over"
        fi
    fi
    # TxRep, in SQL (frontend/sa-sql.pl). Whether this SpamAssassin counts
    # right is tried only where it is not Maia's, which does: that writes,
    # and removes, a few records of its own.
    _count=
    sa_source_here && [ -z "$(sa_source_behind)" ] && _count=--no-count
    if [ -n "$sa_has" ] && [ "$db_works" = 1 ]; then
        # shellcheck disable=SC2086
        behind "TxRep, its record of senders" env PATH="$cron_path:$PATH" \
            perl frontend/sa-sql.pl look --dir "$sa_dir" --account "${daemon_user:-$cron_account}" --limit 30 $_count >"$tmp/txrep" 2>/dev/null
        txr() { sed -n "s/^$1=//p" "$tmp/txrep" | head -n 1; }
        if [ -n "$(txr late)" ]; then
            ck_warn "TxRep, its record of senders, did not answer within $(txr late) seconds: the database is busy, or another session holds its table"
        elif [ "$(txr txrep)" = sql ] && [ -n "$(txr rows)" ]; then
            _wrong=$(txr wrong)
            if [ -z "$_count" ] && [ -n "$(txr counts)" ] && [ "$(txr counts)" != right ]; then
                ck_warn "it counts wrong in TxRep, its record of senders: $(txr counts)" "./install offers what helps (docs/bayes-txrep-sql.txt)"
            fi
            if [ "${_wrong:-0}" -ge 5 ] 2>/dev/null; then
                ck_warn "TxRep, its record of senders, has $_wrong of $(txr rows) records with averages that no mail can have given" "./install offers to have it start over (docs/bayes-txrep-sql.txt)"
            else
                ck_ok "TxRep, its record of senders, has $(txr rows) records in the database$( [ "${_wrong:-0}" = 0 ] || echo ", $_wrong of them with averages that no mail can have given: a few can be senders listed by hand")"
            fi
        fi
    fi
fi

# ------------------------------------------------- the jobs that run

if [ $((ck_scan + ck_cron)) -gt 0 ]; then
    ck_head Jobs "The jobs that run by themselves"
    if [ "$OS" = linux ] && command -v systemctl >/dev/null 2>&1; then
        _crond=
        for _s in cron crond cronie; do systemctl -q is-active "$_s" 2>/dev/null && _crond=$_s; done
    else
        _crond=$(cat /var/run/cron.pid 2>/dev/null)
        if [ -z "$_crond" ] || ! kill -0 "$_crond" 2>/dev/null; then _crond=$(pgrep -x cron 2>/dev/null | head -n 1); fi
        [ -n "$_crond" ] || _crond=$(pgrep -x crond 2>/dev/null | head -n 1)
    fi
    [ "$ck_cron" = 0 ] || job_files >"$tmp/job-files"
    if [ "$ck_cron" = 1 ]; then
        # each script, and what runs it
        : >"$tmp/ck-none"; : >"$tmp/ck-jobs"
        for _j in process-quarantine.pl stats-snapshot.pl expire-quarantine-cache.pl load-sa-rules.pl send-quarantine-digests.pl; do
            : >"$tmp/ck-by"
            while IFS='|' read -r _where _f; do
                grep -v '^[[:space:]]*#' "$_f" 2>/dev/null | grep -F "$_j" | while IFS= read -r _l; do echo "$_where"; done >>"$tmp/ck-by"
            done <"$tmp/job-files"
            case "$(ck_count "$tmp/ck-by")" in
            0) echo "$_j" >>"$tmp/ck-none" ;;
            1) cat "$tmp/ck-by" >>"$tmp/ck-jobs" ;;
            *) cat "$tmp/ck-by" >>"$tmp/ck-jobs"
               sort -u "$tmp/ck-by" >"$tmp/ck-by2"
               ck_warn "$_j is run by more than one job: in $(ck_names "$tmp/ck-by2")" "one is enough: take the others out" ;;
            esac
        done
        # (a new host that has not taken the old ones' place yet: they wait,
        # frontend/import.sh)
        _held= _jn=five
        while IFS='|' read -r _where _f; do
            if grep '^#held: .*send-quarantine-' "$_f" >/dev/null 2>&1; then _held=$_where; fi
        done <"$tmp/job-files"
        if [ -n "$_held" ]; then
            if grep -x 'send-quarantine-digests.pl' "$tmp/ck-none" >/dev/null; then
                _jn=four
                grep -v -x 'send-quarantine-digests.pl' "$tmp/ck-none" >"$tmp/ck-none2"; mv "$tmp/ck-none2" "$tmp/ck-none"
            fi
            ck_note "digests and reminders of the quarantine wait until this host takes the old ones' place: ./install --import-db turns them on"
        elif grep -x 'send-quarantine-digests.pl' "$tmp/ck-none" >/dev/null; then
            # (off on purpose, as after an old site that sent none)
            _off=
            while IFS='|' read -r _where _f; do
                if grep '^#[0-9*].*send-quarantine-digests\.pl' "$_f" >/dev/null 2>&1; then _off=$_where; fi
            done <"$tmp/job-files"
            if [ -n "$_off" ]; then
                _jn=four
                grep -v -x 'send-quarantine-digests.pl' "$tmp/ck-none" >"$tmp/ck-none2"; mv "$tmp/ck-none2" "$tmp/ck-none"
                ck_note "no digests of the quarantine are sent: their line is commented out, in $_off"
            fi
        fi
        sort -u "$tmp/ck-jobs" >"$tmp/ck-by2"
        if [ -s "$tmp/ck-none" ]; then
            ck_warn "nothing runs $(ck_names "$tmp/ck-none") here" "docs/cronjob.txt has each job's line"
        else
            ck_ok "Maia's $_jn $([ "$_jn" = five ] || echo "other ")maintenance jobs are here: in $(ck_names "$tmp/ck-by2")"
        fi
        if [ -f "$cron_sa/10_maia_bayes.cf" ] || [ -f "$cron_sa/10_maia_txrep.cf" ]; then
            _n=0
            while IFS='|' read -r _where _f; do grep -v '^[[:space:]]*#' "$_f" 2>/dev/null | grep -q 'maiadbtool\.pl.*--expire-' && _n=1; done <"$tmp/job-files"
            [ "$_n" = 1 ] || ck_warn "nothing removes old Bayes data and senders from the database (maiadbtool.pl --expire-bayes --expire-txrep)" "docs/cronjob.txt has the line"
        fi
        # (their lock files' folder: maiad's start makes the usual one)
        _pd=$(perl -e 'our $pid_dir; do $ARGV[0]; print $pid_dir // "/var/run/maia"' "$db_conf" 2>/dev/null)
        if [ -n "$_pd" ] && [ -n "$daemon_user" ] && ! ck_as "test -w '$_pd'" >/dev/null 2>&1; then
            ck_bad "the jobs cannot write their lock files in $_pd: each stops at once" "the folder has to be there, and $daemon_user's; \$pid_dir in maia.conf can name another"
        fi
    fi
    # what fetches SpamAssassin's rules, on a host that has its use
    _by=$(sa_nightly_by any)
    _unread=
    [ "$ck_scan" = 0 ] || _unread=$(sa_reads_unread)
    if [ -z "$_by" ]; then
        ck_warn "nothing here fetches SpamAssassin's new rules: no job of cron's, and no timer" "sh frontend/sa-nightly.sh adds one"
    elif [ -n "$_unread" ]; then
        ck_warn "SpamAssassin's rules are fetched by $_unread, and maiad is not restarted then: it goes on with the old ones" "sh frontend/sa-nightly.sh adds a line that restarts it"
    else
        ck_ok "SpamAssassin's rules are fetched by $_by$( [ "$ck_scan" = 0 ] || echo ", and maiad is restarted for them")"
    fi
    if ls "$sa_dir"/maia-channels/*.conf >/dev/null 2>&1 && [ -n "$_by" ] && [ -z "$(sa_nightly_by maia)" ]; then
        ck_warn "the rules of the channels that were added are not updated: the job runs sa-update alone" "it is to run $sa_channels_updater in its place (docs/sa-channels.txt)"
    fi
    if [ -z "$_crond" ]; then
        if { [ "$ck_cron" = 1 ] && grep -q '^/' "$tmp/ck-jobs"; } || echo "$_by" | grep -q cron; then
            ck_bad "cron does not run: no job of its runs" "start it, and set it to start at boot"
        fi
    else
        ck_ok "cron runs"
    fi
    [ "$ck_cron" = 1 ] || ck_note "Maia's maintenance jobs are not this host's: one host alone runs them"
fi

# ------------------------------------- what is to run after a reboot, too

: >"$tmp/ck-services"
[ "$role_mx" = 0 ] || echo postfix >>"$tmp/ck-services"
[ "$ck_scan" = 0 ] || printf '%s\n' clamav-daemon clamd@scan clamd clamav_clamd >>"$tmp/ck-services"
[ "$ck_web" = 0 ] || { web_servers | cut -d '|' -f 1; printf '%s\n' php-fpm php_fpm php83_fpm php_fpm83; } >>"$tmp/ck-services"
if grep -q ' on localhost ' "$tmp/ck-where"; then
    printf '%s\n' mariadb mysql mysqld mysql-server postgresql pgsql >>"$tmp/ck-services"
fi
[ $((ck_scan + ck_cron)) = 0 ] || printf '%s\n' cron crond cronie >>"$tmp/ck-services"
echo dovecot >>"$tmp/ck-services"
# (one can have two names: Debian's MariaDB answers to mysql, too)
: >"$tmp/ck-up"
while IFS= read -r _s <&4; do
    service_runs "$_s" || continue
    [ "$OS" != linux ] || _s=$(systemctl show -p Id "$_s.service" 2>/dev/null | sed -n 's/^Id=\(.*\)\.service$/\1/p')
    [ -z "$_s" ] || grep -q -x -F -e "$_s" "$tmp/ck-up" || echo "$_s" >>"$tmp/ck-up"
done 4<"$tmp/ck-services"
if [ -s "$tmp/ck-up" ] || [ "$ck_scan" = 1 ]; then
    ck_head Services "What is to run after the next boot, too"
    : >"$tmp/ck-boots"
    while IFS= read -r _s <&4; do
        if service_boots "$_s"; then
            echo "$_s" >>"$tmp/ck-boots"
        else
            ck_warn "$_s runs, and is not set to start at boot: after the next one it does not" "$(service_turn_on "$_s")"
        fi
    done 4<"$tmp/ck-up"
    [ ! -s "$tmp/ck-boots" ] || ck_ok "set to start at boot: $(awk '{ s = s (NR == 1 ? "" : ", ") $0 } END { print s }' "$tmp/ck-boots")"
    # what fetches ClamAV's new signatures: its own service, or a job (how old
    # those are that clamd has is asked further down)
    if [ "$ck_scan" = 1 ] && ! ck_left signatures_left; then
        if [ -n "$sig_job" ]; then
            ck_ok "ClamAV's new signatures are fetched by a job: $sig_job"
        elif [ -n "$sig_service" ] && service_boots "$sig_service"; then
            ck_ok "$sig_service runs, which fetches ClamAV's new signatures"
        elif [ -n "$sig_service" ]; then
            ck_warn "$sig_service, which fetches ClamAV's new signatures, runs, and is not set to start at boot" "$(service_turn_on "$sig_service")"
        fi
    fi
fi

# ----------------------------------------------- the mail's way through

# ck_greets WHAT HOST PORT DO: something greets there as a mail server does
ck_greets() {
    if _a=$(behind "$1" perl upgrade/check.pl greet "$2" "$3" 30 '^220'); then
        ck_ok "$1 answers at $2:$3"
        return 0
    fi
    ck_bad "$1 does not answer at $2:$3: $_a" "$4"
    return 1
}
: >"$tmp/ck-mail"
[ "$db_works" = 0 ] || perl upgrade/check.pl mail-out "$db_conf" >"$tmp/ck-mail" 2>/dev/null
_smtp=$(sed -n 's/^smtp //p' "$tmp/ck-mail" | head -n 1)
_back=
if [ $((ck_scan + role_mx)) -gt 0 ] || { [ $((ck_web + ck_cron)) -gt 0 ] && [ -n "$_smtp" ]; }; then
    ck_head Mail "The mail's way through"
    if [ "$role_mx" = 1 ]; then
        _at=127.0.0.1
        _if=$(postconf -h inet_interfaces 2>/dev/null)
        case ",$(echo "$_if" | tr -d ' ')," in
        *,all,* | *localhost* | *,loopback-only,* | *127.0.0.1*) ;;
        *) _at=$(echo "$_if" | tr ', ' '\n\n' | grep . | head -n 1) ;;
        esac
        ck_greets "Postfix" "$_at" 25 "see that it runs, and its smtp line in master.cf; the mail log says why it does not"
    fi
    if [ "$ck_scan" = 1 ]; then
        _port=$(setting "$conf_dir/maiad.conf" inet_socket_port)
        case "$_port" in *[!0-9]* | '') _port=10024 ;; esac
        _at=$(setting "$conf_dir/maiad.conf" inet_socket_bind)
        case "$_at" in '' | 0.0.0.0 | *[!0-9.]*) _at=127.0.0.1 ;; esac
        ck_greets "maiad" "$_at" "$_port" "see that it runs; the mail log has what it says when it stops"
        # where it hands the mail back
        _back=$(setting "$conf_dir/maiad.conf" forward_method | sed -n 's/^smtp:\[\{0,1\}\([A-Za-z0-9.-]*\)\]\{0,1\}:\([0-9]*\)$/\1 \2/p')
        if [ -n "$_back" ]; then
            ck_greets "Postfix, where maiad hands the mail back," "${_back% *}" "${_back#* }" "master.cf has to have an smtpd there, without a content_filter (docs/mail-routing.txt)"
        fi
        if [ -n "$maiad_pid" ]; then
            # what it read when it started, against when that was: the time of
            # its pid file. (Not how long it runs, as ps has it: a clock that
            # was set since, as a virtual machine's is, would put it wrong.)
            perl -MFile::Find -e '
                my ($pid, $conf, $sa, $rules) = @ARGV;
                my $start = (stat($pid))[9] or exit;
                for ($conf, glob("$sa/*.cf $sa/*.pre")) { print "conf $_\n" if -f && (stat _)[9] > $start + 2 }
                # (when it was put there: a package gives its files the time
                # they were made at)
                my ($pm) = grep { -f } map { "$_/Mail/SpamAssassin.pm" } @INC;
                print "sa\n" if defined $pm && (stat($pm))[10] > $start + 2;
                my $n = 0;
                find({ no_chdir => 1, wanted => sub { return unless /\.cf$/; my $m = (stat)[9]; $n = $m if $m > $n } }, $rules) if $rules ne "" && -d $rules;
                # (a job looks for them each hour: not at once)
                print "rules\n" if $n > $start + 2 && time() - $n > 5400;' \
                "$maiad_pidfile" "$conf_dir/maiad.conf" "$sa_dir" "$rules_dir" >"$tmp/ck-since" 2>/dev/null
            if grep -q -x sa "$tmp/ck-since"; then
                ck_warn "SpamAssassin was installed or updated after maiad was started: maiad still runs the one it started with" "restart maiad"
            fi
            sed -n 's/^conf //p' "$tmp/ck-since" >"$tmp/ck-since2"
            if [ -s "$tmp/ck-since2" ]; then
                ck_warn "maiad was started before these were last changed, and reads them only then: $(ck_names "$tmp/ck-since2")" "restart maiad"
            fi
            if grep -q -x rules "$tmp/ck-since"; then
                ck_warn "maiad was started before SpamAssassin's newest rules came, and goes on with the old ones" "restart maiad; sh frontend/sa-nightly.sh has it done from then on, where nothing does"
            fi
            [ -s "$tmp/ck-since" ] || ck_ok "maiad has read its settings and SpamAssassin's rules as they are now"
        fi
    elif [ "$role_mx" = 1 ] && [ "$mx_local" = 0 ]; then
        # maiad is on another host
        sed 's/|.*//' "$tmp/filters" | sed -n 's/^[a-z-]*:\[\{0,1\}\([^]]*\)\]\{0,1\}:\([0-9]*\)$/\1 \2/p' | sort -u | head -n 3 >"$tmp/ck-filters"
        while read -r _h _p <&4; do
            ck_greets "maiad" "$_h" "$_p" "see that it runs there, listens on the network (\$inet_socket_bind), and takes this host's mail (@inet_acl)"
        done 4<"$tmp/ck-filters"
    fi
    if [ $((ck_web + ck_cron)) -gt 0 ] && [ -n "$_smtp" ] && [ "$(echo "$_smtp" | sed 's/^localhost /127.0.0.1 /')" != "$(echo "$_back" | sed 's/^localhost /127.0.0.1 /')" ]; then
        ck_greets "The mail server that Maia's own mail goes through" "${_smtp% *}" "${_smtp#* }" "it is set on the web interface's System Configuration page"
    fi
    # Maia's domains, which Postfix looks up in its database (pf_maia_routing,
    # installer-lib.sh), asked as Postfix asks. (Without an answer, postmap
    # tries again and again.)
    if [ "$role_mx" = 1 ]; then
        : >"$tmp/ck-maps"
        for _i in $(postconf -x -h mydestination relay_domains transport_maps 2>/dev/null | tr ',' ' ' | tr ' ' '\n' | grep '/maia-[a-z-]*\.cf$' | sort -u); do
            _st=0
            timeout 25 "${pf_sbin:+$pf_sbin/}postmap" -q maia-check.invalid "$_i" >"$tmp/ck-map" 2>&1 || _st=$?
            if [ "$_st" -gt 1 ] || [ -s "$tmp/ck-map" ]; then
                echo "$_i: $(grep . "$tmp/ck-map" | head -n 1 | sed 's/^postmap: //')" >>"$tmp/ck-maps"
                break
            fi
            echo ok >>"$tmp/ck-maps"
        done
        if grep -q -v -x ok "$tmp/ck-maps"; then
            ck_bad "Postfix cannot look up Maia's domains in its database, and puts mail off: $(grep -v -x ok "$tmp/ck-maps" | sed 's/: $/: no answer/')" "the mail log says why; the login is in that file"
        elif [ -s "$tmp/ck-maps" ]; then
            ck_ok "Postfix finds Maia's domains in its database"
        fi
        ${pf_sbin:+$pf_sbin/}postqueue -p >"$tmp/ck-queue" 2>/dev/null
        _n=$(sed -n 's/^-- .* in \([0-9]*\) Requests*\.*$/\1/p' "$tmp/ck-queue")
        if grep -q -e ':10024' -e "\\[127\\.0\\.0\\.1\\]:${_port:-10024}[^0-9]" "$tmp/ck-queue" 2>/dev/null; then
            ck_warn "mail waits in Postfix's queue, as maiad did not take it ($_n messages wait in all)" "postqueue -p shows why; once maiad answers, postqueue -f has Postfix try again"
        elif [ -n "$_n" ]; then
            ck_note "$_n $( [ "$_n" = 1 ] && echo 'message waits' || echo 'messages wait') in Postfix's queue (postqueue -p shows them, and why)"
        elif [ -s "$tmp/ck-queue" ]; then
            ck_ok "Postfix's queue is empty"
        fi
    fi
fi

# ---------------------------------------------------------- viruses

if [ "$ck_scan" = 1 ]; then
    ck_head Viruses "The virus scanner"
    ck_pl "Asking clamd" clamd "$conf_dir/maiad.conf"
    if grep -q -e '^warn maiad cannot reach' -e '^bad maiad cannot reach' "$tmp/ck" && ck_left clamd_socket_left; then
        :
    else
        ck_lines "$tmp/ck"
    fi
fi

# ---------------------------------------------- three messages, on request

# ck_takes DOMAIN: Postfix here takes mail for it from anyone. (From this host
# it takes mail for any domain, and would send it on to its own server.)
ck_takes() {
    for _p in mydestination relay_domains virtual_mailbox_domains virtual_alias_domains; do
        for _i in $(postconf -x -h "$_p" 2>/dev/null | tr ',' ' '); do
            case "$_i" in
            *:*) if timeout 25 "${pf_sbin:+$pf_sbin/}postmap" -q "$1" "$_i" >/dev/null 2>&1; then return 0; fi ;;
            /*) if grep -q -i -x -F -e "$1" "$_i" 2>/dev/null; then return 0; fi ;;
            *) if [ "$(echo "$_i" | tr '[:upper:]' '[:lower:]')" = "$1" ]; then return 0; fi ;;
            esac
        done
    done
    return 1
}
if [ -n "${MAIA_CHECK_MAIL:-}" ]; then
    ck_head Samples "Three messages, to $MAIA_CHECK_MAIL"
    _to=25
    if [ "$role_mx" != 1 ]; then
        _to=
        [ "$ck_scan" = 0 ] || _to=$_port
    fi
    if [ -z "$_to" ]; then
        ck_warn "this host neither takes mail nor scans it: nothing was sent" "run the check with --mail= on the host that Postfix hands mail to maiad on"
    elif _d=$(echo "${MAIA_CHECK_MAIL#*@}" | tr '[:upper:]' '[:lower:]') && ! { [ "$role_mx" = 1 ] && ck_takes "$_d"; } \
            && ! { [ "$db_works" = 1 ] && [ "$(perl upgrade/check.pl filters "$MAIA_CHECK_MAIL" "$db_conf" 2>/dev/null)" = yes ]; }; then
        ck_bad "this host takes no mail for $_d: nothing was sent, as it would go on to that domain's own server" "name an address of a domain that Maia filters mail for"
    else
        ck_note "a clean one, a sample of spam and a sample of a virus, harmless both, are sent through port $_to: the samples stay in that address's quarantine, and the clean one is delivered"
        _c=
        [ "$db_works" = 0 ] || _c=$db_conf
        ck_pl "What becomes of three messages" mail "$MAIA_CHECK_MAIL" "$_to" 180 "$_c" /var/log/maiad.log /var/log/maia/maiad.log /var/log/maillog /var/log/mail.log
        ck_lines "$tmp/ck"
    fi
fi

# ----------------------------------------------- mailboxes, on this host

if mailboxes_here; then _imap=1; else _imap=0; fi
if [ "$_imap" = 1 ] || { [ "$ck_web" = 1 ] && [ "$(setting "$web_dir/config.php" auth_method)" = imap ]; }; then
    ck_head Mailboxes "Mailboxes, and their logins"
    if [ "$_imap" = 1 ]; then
        if _a=$(perl upgrade/check.pl greet 127.0.0.1 143 20 '^\* (OK|PREAUTH)'); then
            ck_ok "Dovecot answers on the IMAP port, 143"
        elif _b=$(echo "a logout" | timeout 20 openssl s_client -quiet -connect 127.0.0.1:993 2>/dev/null) && echo "$_b" | grep -q '^\* OK'; then
            ck_ok "Dovecot answers on the IMAP port with TLS, 993"
        else
            ck_bad "Dovecot does not answer on the IMAP port, 143: $_a" "see that it runs; doveconf -n shows what is wrong with its settings"
        fi
    fi
    if [ "$ck_web" = 1 ] && [ "$(setting "$web_dir/config.php" auth_method)" = imap ]; then
        ck_left imap_left || ck_ok "the web interface reaches the IMAP server it checks logins against"
    fi
fi

# --------------------------------------------------- the web interface

web_at=
if [ "$ck_web" = 1 ]; then
    ck_head Web "The web interface"
    set --
    if [ -n "${MAIA_CHECK_URL:-}" ]; then
        case "$MAIA_CHECK_URL" in
        *.php | *.php\?*) set -- "$MAIA_CHECK_URL" ;;
        */) set -- "${MAIA_CHECK_URL}login.php" ;;
        *) set -- "$MAIA_CHECK_URL/login.php" ;;
        esac
    else
        set -- http://localhost/maia/login.php https://localhost/maia/login.php
        [ "$OS" = freebsd ] && set -- "$@" http://localhost/maia-mailguard/login.php
        _u=$(sed -n 's/^url //p' "$tmp/ck-mail" | head -n 1)
        case "$_u" in '') ;; *.php | *.php\?*) set -- "$@" "$_u" ;; */) set -- "$@" "${_u}login.php" ;; *) set -- "$@" "$_u/login.php" ;; esac
    fi
    ck_pl "Fetching its login page" web "$@"
    web_at=$(sed -n 's/^url //p' "$tmp/ck")
    ck_lines "$tmp/ck"
    # (docs/https.txt)
    if echo | timeout 20 openssl s_client -connect 127.0.0.1:443 2>/dev/null | grep -q 'BEGIN CERTIFICATE'; then
        ck_ok "the web server has HTTPS, on port 443"
    else
        ck_note "the web server has no HTTPS on port 443: passwords go to it as they are typed, unless a host in front of this one has it (docs/https.txt)"
    fi
    # what PHP needs: the page's own answer, or else PHP's command line
    if [ -z "$web_at" ] || grep -q -x 'configtest none' "$tmp/ck"; then
        if php_cli; then
            web_missing "$web_dir/config.php"
            while IFS= read -r _l; do ck_bad "the web interface needs $_l" "./install installs what is missing"; done <"$tmp/web-missing"
            [ -s "$tmp/web-missing" ] || ck_ok "PHP has what it needs, as far as PHP's command line shows"
        else
            ck_note "what PHP needs is not checked: PHP's command line is not installed here"
        fi
    fi
    # (Debian 13's installer added this repository until December 2026, for
    # PHP's mcrypt, which Debian 13 has itself. It has PHP's packages too,
    # with a newer PHP as the one that php-gd and the like stand for.)
    _sury=/etc/apt/sources.list.d/php.list
    if [ "$OS" = linux ] && grep -q '^deb \[signed-by=/usr/share/keyrings/debsuryorg-archive-keyring.gpg\] https://packages.sury.org/php/ trixie main$' "$_sury" 2>/dev/null; then
        case "$(dpkg-query -W -f '${Version}' php-common 2>/dev/null)" in
        '' | *sury*) ;;
        *)
            ck_warn "Maia's installer for Debian 13 once added the packages.sury.org repository. Nothing here needs it, and \"apt upgrade\" takes PHP from it, a newer one than Debian's, in place of what runs now" \
                "rm $_sury; apt-get update"
            ;;
        esac
    fi
    # (this version's themes: one that an earlier version had can have been
    # left without)
    for _t in "$web_dir"/themes/*/; do
        _t=$(basename "$_t")
        [ -d "$web_dir/themes/$_t/compiled" ] || [ ! -d "php/themes/$_t" ] || echo "themes/$_t/compiled"
    done >"$tmp/ck-compiled"
    [ ! -s "$tmp/ck-compiled" ] || ck_bad "folders that PHP writes to are missing: $(ck_names "$tmp/ck-compiled")" "./install makes them"
fi

# --------------------------------------------------------- the firewall

. ./frontend/firewall.sh
mkdir -p "$tmp/firewall"
fw_here "$role_mx" "$ck_web" "$( [ "$role_mx$_imap" = 11 ] && echo 1 || echo 0 )" "$tmp/firewall"
if [ -s "$tmp/firewall/ports" ]; then
    ck_head Firewall "The firewall"
    _fw=$fw_kind
    _name=${_fw%-boot}
    if [ -s "$tmp/firewall/out" ]; then
        _now="does not let these ports in, as far as its rules by name and number say"
        [ "$_fw" != firewalld-boot ] || _now="is off now, starts with the next boot, and does not let these ports in then"
        ck_warn "$_name $_now: $(awk -F'|' '{ s = s (NR == 1 ? "" : ", ") $1 " (" $3 ")" } END { print s }' "$tmp/firewall/out")" \
            "$(fw_how "$_fw" "$tmp/firewall/out" | awk '{ s = s (NR == 1 ? "" : "; ") $0 } END { print s }')"
    fi
    [ ! -s "$tmp/firewall/in" ] || ck_ok "$_name lets in: ports $(fw_list 1 ", " <"$tmp/firewall/in")"
    case "$_fw" in
    firewalld | firewalld-boot | ufw) ck_note "a firewall in front of this host (a router's, a cloud provider's) is not seen from here" ;;
    pf | npf | ipfw) ck_note "$_fw is on here, and its rules are not looked at. The network has to reach these ports: $(fw_list 1 ", " <"$tmp/firewall/ports")" ;;
    *) ck_note "no firewall that this knows of is on here. The network has to reach these ports, through any in front of this host too: $(fw_list 1 ", " <"$tmp/firewall/ports")" ;;
    esac
fi

# ------------------------------------------------------- certificates

: >"$tmp/ck-certs"
if [ "$role_mx" = 1 ]; then
    _c=$(postconf -h smtpd_tls_chain_files 2>/dev/null | tr ', ' '\n\n' | grep . | head -n 1)
    [ -n "$_c" ] || _c=$(postconf -h smtpd_tls_cert_file 2>/dev/null)
    [ -f "$_c" ] && echo "$_c|Postfix" >>"$tmp/ck-certs"
fi
if [ "$_imap" = 1 ] && command -v doveconf >/dev/null 2>&1; then
    _c=$(doveconf -h ssl_server_cert_file 2>/dev/null) || _c=$(doveconf -h ssl_cert 2>/dev/null | sed -n 's/^<//p')
    _c=$(echo "$_c" | head -n 1)
    [ -f "$_c" ] && echo "$_c|Dovecot" >>"$tmp/ck-certs"
fi
# (the web server's, as it shows it)
if [ "$ck_web" = 1 ] && command -v openssl >/dev/null 2>&1; then
    _h=localhost
    case "$web_at" in https://*) _h=${web_at#https://}; _h=${_h%%/*}; _h=${_h%%:*} ;; esac
    if [ "$_h" != localhost ] || perl -MIO::Socket::INET -e 'exit(IO::Socket::INET->new(PeerAddr => "127.0.0.1:443", Timeout => 5) ? 0 : 1)' 2>/dev/null; then
        timeout 20 openssl s_client -connect "$_h:443" -servername "$_h" </dev/null 2>/dev/null | openssl x509 >"$tmp/ck-web.pem" 2>/dev/null
        [ -s "$tmp/ck-web.pem" ] && echo "$tmp/ck-web.pem|the web server" >>"$tmp/ck-certs"
    fi
fi
if [ -s "$tmp/ck-certs" ] && command -v openssl >/dev/null 2>&1; then
    ck_head Certificates "Certificates"
    cut -d '|' -f 1 "$tmp/ck-certs" | awk '!s[$0]++' >"$tmp/ck-certs1"
    while IFS= read -r _c <&4; do
        _who=$(sed -n "s#^$_c|##p" "$tmp/ck-certs" | sort -u | tr '\n' ',' | sed 's/,$//; s/,/ and /g')
        case "$_c" in "$tmp"/*) _name="$_who's" ;; *) _name="$_who's, $_c," ;; esac
        _left=$(openssl x509 -noout -enddate -in "$_c" 2>/dev/null | perl upgrade/check.pl days)
        case "$_left" in
        '') ck_note "$_name could not be read" ;;
        -*) ck_bad "$_name has run out, ${_left#-} days ago" "renew it: other mail servers and programs refuse it, or warn of it" ;;
        *)
            if [ "$_left" -lt 15 ]; then
                ck_warn "$_name runs out in $_left days" "see that what renews it works (certbot, acme.sh)"
            else
                ck_ok "$_name is good for $_left more days"
            fi
            ;;
        esac
    done 4<"$tmp/ck-certs1"
fi

# ------------------------------------------- what the scoring leans on

if [ "$ck_scan" = 1 ] && [ -n "${sa_has:-}" ]; then
    ck_head Names "Names and blocklists"
    _skip=0
    grep -h -E '^[[:space:]]*(skip_rbl_checks[[:space:]]+1|dns_available[[:space:]]+no)' "$sa_dir"/*.cf >/dev/null 2>&1 && _skip=1
    grep -q '^[[:space:]]*\$sa_local_tests_only[[:space:]]*=[[:space:]]*1' "$conf_dir/maiad.conf" && _skip=1
    ck_pl "Asking the blocklists" dns "${sa_has%%-*}" "$rules_dir" "$_skip"
    ck_lines "$tmp/ck"
fi

# ----------------------------------------------------- room, and the log

ck_head Disks "Room on the disks"
_places="/var"
if [ "$has_scanner" = 1 ]; then
    _home=$(setting "$conf_dir/maiad.conf" MYHOME)
    _tb=$(setting "$conf_dir/maiad.conf" TEMPBASE | sed "s|[$]MYHOME|$_home|")
    _places="$_places ${_tb:-$_home/tmp}"
fi
[ "$role_mx" = 1 ] && _places="$_places $(postconf -h queue_directory 2>/dev/null)"
for _p in $_places /var/log /var/lib/mysql /var/lib/mariadb /var/lib/postgresql /var/db/mysql /var/db/postgres /var/mysql /var/postgresql /tmp; do
    [ -d "$_p" ] || continue
    # (its place of mounting, what is free there in kB, and how full it is)
    df -Pk "$_p" 2>/dev/null | awk -v p="$_p" 'NR == 2 { u = $5; sub(/%/, "", u); m = $6; for (i = 7; i <= NF; i++) m = m " " $i; print m "|" $4 "|" u "|" p }'
done | awk -F'|' '!s[$1]++' >"$tmp/ck-df"
_full=0
while IFS='|' read -r _m _free _used _p; do
    if [ "$_free" -lt 102400 ]; then
        _full=1
        ck_bad "$_m, which has $_p, is full: $((_free / 1024)) MB are free" "mail is refused, and the database stops, without room there"
    elif [ "$_free" -lt 1048576 ] || [ "$_used" -ge 95 ]; then
        _full=1
        ck_warn "$_m, which has $_p, is $_used% full: $((_free / 1024)) MB are free" "make room before it is"
    fi
done <"$tmp/ck-df"
[ "$_full" = 1 ] || ck_ok "there is room where the mail, the database and the logs are"

if [ "$ck_scan" = 1 ]; then
    ck_head Log "What maiad logged"
    ck_pl "Reading the log" log /var/log/maiad.log /var/log/maia/maiad.log /var/log/maillog /var/log/mail.log
    ck_lines "$tmp/ck"
fi

ck_end
