# old-files.sh: the files of the web interface that an earlier version of
# Maia had and this one has not. Read by maia-upgrade.sh, which has replaced
# the files that this version does have by then ($tmp/web lists them).
#
# An old page left in a folder the web server serves can still be opened:
# old code, which nothing maintains. Such files move to the backup folder,
# and rollback.sh puts them back (it reads moved.txt there). Which files
# they are says upgrade/shipped-checksums.txt, which has every version of
# each file this version no longer has:
#
#   - a PHP file outside themes/ moves, changed here or not, as an upgrade
#     replaces the PHP files that this version has;
#   - any other file moves when it is as Maia shipped it. A theme's file that
#     was changed here stays, and is named at the end of the upgrade;
#   - a file Maia never had at its place is the site's own: it is not touched.
#
# A theme that this version does not have at all is not looked into: see
# removed_theme_ours, in maia-upgrade.sh.

count_old=0

# old_web_files DIR: DIR, the web interface's folder. The theme files that
# stay, as they were changed here, are in $tmp/web-old-kept afterwards.
old_web_files() {
    : >"$tmp/web-old-kept"
    sed -n 's|^[0-9a-f]* php/||p' upgrade/shipped-checksums.txt | sort -u >"$tmp/web-shipped"
    # (compiled/: what Smarty makes of the templates, which is cleared)
    ( cd "$1" && find . -type f ! -path '*/compiled/*' ) | sed 's|^\./||' | sort \
        | comm -23 - "$tmp/web" | comm -12 - "$tmp/web-shipped" >"$tmp/web-old"
    while read -r _old; do
        _ours=0
        grep -q -x -F "$(sha256_of "$1/$_old") php/$_old" upgrade/shipped-checksums.txt && _ours=1
        case "$_old" in
        config.php) continue ;;
        themes/*/*)
            _theme=${_old#themes/}
            [ -d "php/themes/${_theme%%/*}" ] || continue
            [ "$_ours" = 1 ] || { echo "$_old" >>"$tmp/web-old-kept"; continue; }
            ;;
        *.php) ;;
        *) [ "$_ours" = 1 ] || continue ;;
        esac
        old_move "$1/$_old" || continue
        count_old=$((count_old + 1))
        # this file's new version, which an earlier upgrade put beside it
        [ -f "$1/$_old.pkgnew" ] && old_move "$1/$_old.pkgnew"
        # its folder, and those above it, where this version has no such
        # folder and nothing is left in it
        _dir=$(dirname "$_old")
        while [ "$_dir" != . ] && [ ! -d "php/$_dir" ]; do
            _was="$(mode_of "$1/$_dir") $(owner_of "$1/$_dir") $1/$_dir"
            rmdir "$1/$_dir" 2>/dev/null || break
            # rollback.sh makes it again, with the owner and mode it had
            echo "$_was" >>"$backup/modes.txt"
            _dir=$(dirname "$_dir")
        done
    done <"$tmp/web-old"
}

# old_move FILE: FILE moves to the backup folder, for rollback.sh to put back
old_move() {
    make_backup
    mkdir -p "$backup/moved$(dirname "$1")" && mv "$1" "$backup/moved$1" || {
        warn "$1, from an earlier version, could not be moved: it is left there"
        return 1
    }
    echo "$1" >>"$backup/moved.txt"
}
