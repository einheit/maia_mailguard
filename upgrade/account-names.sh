# account-names.sh: accounts named after the part of their address before the @,
# where the web interface goes by the whole address or is to: whether an upgrade
# offers to rename them (maiadbtool.pl --migrate-account-names; see
# docs/account-names.txt), doing it, and what --check says of them. Read by
# maia-upgrade.sh and check.sh, from the top of the source tree.
#
# Only a host whose web interface is in use has the question: the config.php
# that logs people in says what an account has to be named after.
#
# names_do: 1 to do it (what a person answered; unattended, where installer.tmpl
# has MIGRATE_ACCOUNT_NAMES=yes)
names_do=0
names_done=

# names_tool TOOL TYPE ARGUMENT...: maiadbtool.pl, with the login settings of
# the config.php that was looked at, but for $address_rewriting_type
names_tool() {
    _nt=$1 _ny=$2; shift 2
    perl "$_nt" "$@" --auth-method="$names_method" --routing-domain="$names_routing" --address-rewriting-type="$_ny"
}
# names_look TOOL CONFIG_PHP: names_kind says how it stands, and names_short,
# names_all and the lines in $tmp/names (maiadbtool.pl's --for-scripts) say of
# how many and which:
#   whole     logins go by the whole address, and accounts have short names:
#             a login finds them all the same
#   short     logins go by the part before the @, and accounts are named so
#   internal  Maia checks the passwords itself, and accounts have short names
#   undone    accounts were given their whole address, and logins undo it
# or it is empty: there is nothing to say of them, or they could not be read.
names_look() {
    names_kind=; names_short=0; names_all=0; names_type=0
    : >"$tmp/names"
    [ -f "$1" ] && [ -f "$2" ] || return 0
    names_method=$(setting "$2" auth_method | tr 'A-Z' 'a-z')
    names_routing=$(setting "$2" routing_domain)
    names_type=$(setting "$2" address_rewriting_type)
    case "$names_method$names_routing" in imap* | pop3) _by=address ;; internal*) _by=internal ;; *) return 0 ;; esac
    # (as though all was set for it: what could be done)
    names_tool "$1" 4 --check-account-names --for-scripts >"$tmp/names" 2>/dev/null </dev/null
    names_all=$(sed -n 's/^accounts	//p' "$tmp/names")
    [ -n "$names_all" ] || { names_all=0; : >"$tmp/names"; return 0; }
    names_short=$(sed -n 's/^short	//p' "$tmp/names")
    _kept=$(sed -n 's/^kept	//p' "$tmp/names")
    case "$_by$names_type" in
    internal*) [ "$names_short" = 0 ] || names_kind=internal ;;
    address4) [ "$names_short" = 0 ] || names_kind=whole ;;
    address0) if [ "${_kept:-0}" != 0 ]; then names_kind=undone; elif [ "$names_short" != 0 ]; then names_kind=short; fi ;;
    esac
    return 0
}
names_count() { grep -c "^$1	" "$tmp/names"; }
# names_some WHAT: up to 6 of the accounts with that line, one a line, as
# "  bob: robert.jones@example.com"
names_some() {
    awk -F '\t' -v w="$1" '$1 == w { n++; if (n <= 6) print "  " $3 ($4 == "" ? "" : ": " $4) }
        END { if (n > 6) print "  and " n - 6 " more (maiadbtool.pl --check-account-names lists them)" }' "$tmp/names"
}
# names_of: "3 of the 12 accounts here are", with the right words
names_of() {
    if [ "$names_short" = "$names_all" ]; then
        [ "$names_all" = 1 ] && echo "The account here is" || echo "The $names_all accounts here are"
    elif [ "$names_short" = 1 ]; then echo "1 of the $names_all accounts here is"
    else echo "$names_short of the $names_all accounts here are"; fi
}

# names_finding: what was found and what goes with it, for the question
names_finding() {
    _ex=$(awk -F '\t' '$1 == "migrate" { print $3 "|" $4; exit }' "$tmp/names")
    _old=${_ex%%|*} _new=${_ex#*|}
    {
        echo "$(names_of) named after the part of the address before the @: $_old, for $_new."
        case "$names_kind" in
        whole)
            echo "Logins here go by the whole address (\$address_rewriting_type is 4 in config.php), and find these accounts by it. New ones are named with it."
            ;;
        *)
            echo "They can be named with the whole address, as Maia names the accounts that it makes when mail comes in. Then the same name in two domains is two accounts, and not one."
            ;;
        esac
    } | fold -s -w 76 | sed 's/ *$//'
    echo
    case "$names_kind" in
    whole)
        echo "The upgrade can name these so too: nothing changes for the people. Another"
        echo "host that uses this database and has \$address_rewriting_type = 0 gives an"
        echo "account its short name again at a login: set it to 4 there as well. This"
        echo "host's maia.conf gets it, if it has another."
        ;;
    short | undone)
        echo "What goes with it:"
        echo "- The mail server is asked for the whole address at a login, not for the part"
        echo "  before the @: it has to take that. Try it first, with a mail program."
        echo "- \$address_rewriting_type becomes 4 in config.php and maia.conf here. Every"
        echo "  other host that uses this database needs that too: a login through one that"
        echo "  still has 0 gives the account its short name again."
        ;;
    internal)
        echo "What goes with it: whoever logs in with the short name now logs in with the"
        echo "whole address from then on. Tell them first. (The address works already.)"
        ;;
    esac
    if [ "$(names_count differs)" != 0 ]; then
        echo
        echo "These log in with another name than before, not only a longer one:"
        names_some differs
    fi
    if [ "$(names_count cannot)" != 0 ]; then
        echo
        echo "These keep their short names, as they have no address of their own, or"
        echo "another account has that name. A person has to look at them:"
        names_some cannot
    fi
    echo
    echo "The old names are kept in the database (docs/account-names.txt)."
}

# names_ask CONFIG_PHP: before anything is changed: whether to
names_ask() {
    if [ "$UNATTENDED" = 1 ]; then
        case "$(tmpl MIGRATE_ACCOUNT_NAMES)" in
        yes) ;;
        '' | no) return 0 ;;
        *) fail "installer.tmpl: MIGRATE_ACCOUNT_NAMES=$(tmpl MIGRATE_ACCOUNT_NAMES), where it can be yes or no"; fail "nothing was changed"; exit 1 ;;
        esac
    fi
    names_look "$dbtool" "$1"
    if [ -z "$names_kind" ] || [ "$(names_count migrate)" = 0 ]; then return 0; fi
    if [ "$UNATTENDED" = 1 ]; then names_do=1; return 0; fi
    stage "The names of the accounts"
    names_finding >"$tmp/finding"
    _nd=no
    [ "$names_kind" = whole ] && _nd=yes
    question "$_nd" "The names of the accounts" "Name them with their whole addresses?" && names_do=1
    return 0
}
# names_plan: the same in a few words, for what the upgrade does
names_plan() {
    [ "$names_do" = 1 ] || return 0
    echo "  - accounts get their whole address for a name, joe@example.com and not joe: $(names_count migrate)"
    case "$names_kind" in short | undone)
        echo "    (\$address_rewriting_type becomes 4 in config.php and maia.conf)" ;;
    esac
}

# names_type_set FILE: $address_rewriting_type is 4 in it; status 1 where it is
# not set there on a line of its own
names_type_set() {
    grep -q '^[[:space:]]*\$address_rewriting_type[[:space:]]*=[[:space:]]*["'\'']\{0,1\}[0-9]["'\'']\{0,1\}[[:space:]]*;' "$1" || return 1
    perl -pe 's/^(\s*\$address_rewriting_type\s*=\s*)["\x27]?\d["\x27]?(\s*;)/${1}4$2/' "$1" >"$tmp/names-conf"
    cmp -s "$tmp/names-conf" "$1" || program "$tmp/names-conf" "$1"
}
# names_migrate TOOL CONFIG_PHP MAIA_CONF: does it, once this version's files
# are in place. If the accounts cannot be renamed, the two files are as they
# were; names_done is empty then.
names_migrate() {
    [ "$names_do" = 1 ] || return 0
    stage "Naming the accounts with their whole addresses"
    make_backup
    cp "$2" "$tmp/names-config.php" && cp "$3" "$tmp/names-maia.conf" || return 1
    if [ "$names_kind" != internal ] && { ! names_type_set "$2" || ! names_type_set "$3"; }; then
        put "$tmp/names-config.php" "$2"; put "$tmp/names-maia.conf" "$3"
        warn "\$address_rewriting_type is not set in $2 or $3 the way it"
        warn "was shipped: the accounts keep their names. docs/account-names.txt says how to go on"
        return 1
    fi
    names_tool "$1" 4 --migrate-account-names >"$tmp/names-said" 2>&1 </dev/null
    _ns=$?
    sed -e 's/^ *[0-9-]* [0-9:]* .*\[maiadbtool\] //' "$tmp/names-said" >"$backup/account-names.txt"
    if [ "$_ns" != 0 ]; then
        put "$tmp/names-config.php" "$2"; put "$tmp/names-maia.conf" "$3"
        sed 's/^/  /' "$backup/account-names.txt" | tail -n 4
        warn "the accounts keep their names"
        return 1
    fi
    names_done=$(grep -c '^Renamed: ' "$backup/account-names.txt")
    ok "accounts named with their whole address: $names_done (listed in $backup/account-names.txt)"
    # (rollback.sh gives them back, before the files are as they were; not
    # where logins went by the whole address before: the earlier version may
    # not find an account by it that has the short name)
    if [ "$names_kind" != whole ]; then
        cp "$1" "$backup/maiadbtool.pl"
        cat >"$backup/account-names.sh" <<BACK
#!/bin/sh
# gives the accounts the names that they had before the upgrade
perl ./maiadbtool.pl --restore-account-names --auth-method='$names_method' --routing-domain='$names_routing' --address-rewriting-type=${names_type:-0}
BACK
    fi
    return 0
}

# names_left: what is not right as they are, for the upgrade's end and for --check
# (its warn lines say what is wrong, the others what helps). names_with is the
# maiadbtool.pl to ask, names_conf the config.php of the web interface in use,
# and names_maia maia.conf.
names_with=; names_conf=; names_maia=
names_left() {
    [ -n "$names_conf" ] || return 0
    names_look "$names_with" "$names_conf"
    case "$names_kind" in
    undone)
        echo
        warn "accounts were named with their whole addresses, and \$address_rewriting_type is"
        warn "0 in config.php: each login gives the account its short name again"
        echo "Set it to 4 there and in maia.conf, and run maiadbtool.pl --migrate-account-names"
        echo "once more; or give all of them their old names, with --restore-account-names"
        echo "(docs/account-names.txt)."
        ;;
    esac
    return 0
}
# names_noted: what can be better, after names_left, in one line
names_noted() {
    [ "$names_kind" = whole ] || return 0
    echo "$(names_of) named after the part of the address before the @; logins find them by the whole address. ./install offers to name them with it, as new ones are (docs/account-names.txt)"
}
# names_differ: the same, for accounts that maiadbtool.pl adds: they would be
# named in another way than logins go by
names_differ() {
    [ -f "$names_conf" ] && [ -f "$names_maia" ] || return 0
    for _nf in "$names_conf" "$names_maia"; do
        case "$(setting "$_nf" auth_method | tr 'A-Z' 'a-z')$(setting "$_nf" routing_domain)" in imap* | pop3) ;; *) return 0 ;; esac
    done
    _a=$(setting "$names_conf" address_rewriting_type); _b=$(setting "$names_maia" address_rewriting_type)
    [ "${_a:-0}" = "${_b:-0}" ] && return 0
    echo
    warn "\$address_rewriting_type is ${_a:-0} in config.php and ${_b:-0} in maia.conf: an account"
    warn "that maiadbtool.pl adds has another name than its first login looks for"
    echo "Set it in maia.conf to what config.php has."
}
