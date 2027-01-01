# conf-update.sh: the site's own configuration files, maiad.conf, maia.conf and
# config.php, brought up to date by an upgrade (upgrade/conf-update.pl, which
# lists what there is to do and does it): a setting that is new in this version
# is added, with the text that explains it, and one that has no effect any more
# is commented out. What the site set stays as it is. Read by maia-upgrade.sh
# and check.sh, from the top of the source tree.
#
# conf_do: 1 to do it (what a person answered; unattended, unless
# installer.tmpl has UPGRADE_CONF=no). A file that is brought up to date so gets
# no .pkgnew beside it: nothing is left to merge. The settings that it has
# otherwise than this version sets them on a new host are named at the end.
conf_do=1

# conf_kind FILE: which of the three it is, wherever it is and whatever an
# earlier Maia called it
conf_kind() {
    case "$(basename "$1")" in
    config.php) echo config.php ;;
    maia.conf) echo maia.conf ;;
    *) echo maiad.conf ;;
    esac
}
# conf_reads KIND FILE: the program that reads it can; else what it says, with
# status 1. (maiad.conf without maiad: its own words, D_BOUNCE and the like, and
# its functions are no errors)
conf_reads() {
    case "$1" in
    maiad.conf)
        { echo 'no strict; no warnings; sub new_RE; sub read_hash; sub read_array;'
          echo "# line 1 \"$2\""
          sed 's/^[[:space:]]*use strict[^;]*;//' "$2"; } >"$tmp/conf-maiad.pl"
        perl -c "$tmp/conf-maiad.pl" 2>&1
        ;;
    config.php) if php_cli; then "$php_bin" -l "$2" 2>&1; else echo "PHP's command line is not here"; return 1; fi ;;
    *) case "$2" in /*) perl -c "$2" 2>&1 ;; *) perl -c "./$2" 2>&1 ;; esac ;;
    esac
}
# conf_look FILE...: what there is to do in each that is there, in
# $tmp/conf-list: FILE, what (add, out or set), the setting and the words for
# it, with tabs between
conf_look() {
    : >"$tmp/conf-list"
    for _f in "$@"; do
        [ -n "$_f" ] && [ -f "$_f" ] || continue
        _k=$(conf_kind "$_f")
        perl upgrade/merge-site-settings.pl "$cfg_tpl/$_k.tmpl" "$_f" >"$tmp/conf-this" 2>/dev/null \
            && perl upgrade/conf-update.pl list "$_k" "$tmp/conf-this" "$_f" 2>/dev/null \
            | awk -v f="$_f" '{ print f "\t" $0 }' >>"$tmp/conf-list"
    done
}
# conf_names FILE WHAT: the settings of that list, as "$a, $b and $c"
conf_names() {
    awk -F '\t' -v f="$1" -v w="$2" '$1 == f && $2 == w { n[++i] = $3 }
        END { for (j = 1; j <= i; j++) printf "%s%s", (j == 1 ? "" : j == i ? " and " : ", "), n[j] }' "$tmp/conf-list"
}
# conf_say: all of it, for a question
conf_say() {
    cut -f 1 "$tmp/conf-list" | uniq | while IFS= read -r _f; do
        echo "$_f"
        awk -F '\t' -v f="$_f" '
            $1 != f { next }
            $2 == "add" { print "  - adds " $3 ": " $4 }
            $2 == "set" { print "  - " $3 " says " $4 }
            $2 == "out" { if (!($4 in n)) why[++i] = $4; n[$4] = n[$4] (n[$4] == "" ? "" : ", ") $3 }
            END { for (j = 1; j <= i; j++) print "  - comments out " n[why[j]] ": " why[j] }' "$tmp/conf-list" \
            | while IFS= read -r _l; do printf '%s\n' "$_l" | fold -s -w 74 | sed -e 's/ *$//' -e '2,$s/^/    /'; done
    done
}
# conf_plan: the same in a few words, for what the upgrade does
conf_plan() {
    if [ "$conf_do" = 0 ]; then
        echo "  - configuration files are not changed: where this version's defaults differ,"
        echo "    its version goes beside them as <file>.pkgnew"
        return
    fi
    if [ ! -s "$tmp/conf-list" ]; then
        echo "  - configuration files are not changed: they have all of this version's settings"
        return
    fi
    echo "  - configuration files are brought up to date; what this host set in them stays:"
    cut -f 1 "$tmp/conf-list" | uniq | while IFS= read -r _f; do
        _a=$(conf_names "$_f" add); _o=$(conf_names "$_f" out); _s=$(conf_names "$_f" set)
        printf '%s\n' "$(basename "$_f"): ${_a:+$_a added; }${_o:+$_o commented out; }${_s:+$_s set to this version}" \
            | sed 's/; $//' | fold -s -w 74 | sed -e 's/ *$//' -e 's/^/    /'
    done
}

# config TEMPLATE TARGET: the file, brought up to date; or, where that is not
# wanted or does not work, this version's beside it as .pkgnew, made for this
# host, where it differs
config() {
    [ -f "$2" ] || return 0
    _k=$(conf_kind "$2")
    perl upgrade/merge-site-settings.pl "$1" "$2" >"$tmp/config" || return 1
    if [ "$conf_do" = 0 ]; then
        cmp -s "$tmp/config" "$2" || pkgnew "$tmp/config" "$2"
        return 0
    fi
    if ! perl upgrade/conf-update.pl make "$_k" "$tmp/config" "$2" "$(date +%Y-%m-%d)" >"$tmp/config-made"; then
        pkgnew "$tmp/config" "$2"
        return 0
    fi
    if ! cmp -s "$tmp/config-made" "$2"; then
        if ! _err=$(conf_reads "$_k" "$tmp/config-made"); then
            warn "$2 could not be brought up to date, and is as it was:"
            printf '%s\n' "$_err" | head -n 2 | sed 's/^/  /'
            pkgnew "$tmp/config" "$2"
            return 0
        fi
        # (what was done, for the last words: by the file as it was before)
        conf_look "$2"
        cat "$tmp/conf-list" >>"$tmp/conf-done"
        program "$tmp/config-made" "$2"
    fi
    # nothing is left to merge: a .pkgnew of an earlier upgrade goes
    if [ -e "$2.pkgnew" ]; then
        keep_copy "$2.pkgnew" && echo "$2.pkgnew" >>"$backup/replaced.txt" && rm -f "$2.pkgnew"
    fi
    cp "$tmp/config" "$tmp/conf-tmpl-$_k"
    echo "$2" >>"$tmp/conf-kept"
}

# conf_left: at the end, what was brought up to date, and what this host has
# otherwise than a new one (with the difference in the backup folder)
conf_left() {
    if [ -s "$tmp/conf-done" ]; then
        mv "$tmp/conf-done" "$tmp/conf-list"
        echo "Configuration files brought up to date (as they were: $backup/files):"
        conf_plan | sed -e 1d -e 's/^  //'
    fi
    [ -s "$tmp/conf-kept" ] || return 0
    : >"$tmp/conf-own"
    while IFS= read -r _f; do
        _k=$(conf_kind "$_f")
        cmp -s "$tmp/conf-tmpl-$_k" "$_f" && continue
        mkdir -p "$backup/diffs$(dirname "$_f")"
        diff -u "$_f" "$tmp/conf-tmpl-$_k" >"$backup/diffs$_f.diff"
        _n=$(perl upgrade/conf-update.pl differs "$_k" "$tmp/conf-tmpl-$_k" "$_f" 2>/dev/null | awk '{ s = s (NR == 1 ? "" : ", ") $0 } END { print s }')
        [ -z "$_n" ] || printf '%s\n' "$_f: $_n" | fold -s -w 76 | sed -e 's/ *$//' -e 's/^/  /' >>"$tmp/conf-own"
    done <"$tmp/conf-kept"
    [ -s "$tmp/conf-own" ] || return 0
    echo "These settings are not as this version sets them on a new host, and stay as this"
    echo "host has them (the differences are in $backup/diffs):"
    cat "$tmp/conf-own"
}
