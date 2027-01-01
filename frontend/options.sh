# frontend/options.sh: the options of ./install and of each installer in
# installers/, read in one place. ./install reads this file itself; an
# installer reads it through installer_options (installer-lib.sh), from the
# top of the source tree:
#
#   . ./frontend/options.sh
#   options_read "$@" || exit 2
#
# An option that is a setting does what its environment variable does, and
# is exported, so that every script the installer runs has it:
#
#   --text          MAIA_INSTALL_PLAIN=1
#   --menus=NAME    MAIA_INSTALL_MENUS=NAME
#   --no-color      NO_COLOR=1
#   --unattended    MAIA_INSTALL_UNATTENDED=1
#   --verbose       MAIA_INSTALL_VERBOSE=1
#   --rescue        MAIA_INSTALL_RESCUE=1
#   --parts=LIST    MAIA_CHECK_PARTS=LIST (for --check)
#   --url=ADDRESS   MAIA_CHECK_URL=ADDRESS (for --check)
#   --mail=ADDRESS  MAIA_CHECK_MAIL=ADDRESS (for --check)
#   --sa-add-channel=NAME   MAIA_SA_CHANNELS=NAME (more than one: with a
#                   space between), on a host that has no Maia yet
#   --import FROM...  MAIA_INSTALL_IMPORT=FROM, a line each: whole paths, and
#                   ssh://USER@HOST for an old host (/JAIL behind it for a
#                   jail). A path that is not a whole one is looked for from
#                   MAIA_INSTALL_FROM, the folder ./install was called from
#
# An option that is something to do instead of installing is in opt_do:
# help, which (-n), show-roles, check, cron, import-save, import-db or
# sa-channels; else opt_do is install. --import-save FOLDER FROM... has the
# folder in opt_save, and the old hosts in opt_save_from, a line each.
# (sa-channels, on a host that has no Maia: options_do makes it install, with
# the channels as a setting.)

# options_usage [TOPIC]: the one line for an option that cannot be used
options_usage() {
    if [ -n "${1:-}" ]; then echo "More about it: ./install --help $1" >&2
    else echo "usage: ./install [options]     ./install --help lists them" >&2; fi
}

# options_help: the part of frontend/help.txt that is asked for, opt_topic
options_help() {
    if [ "${opt_topic:-}" = all ]; then
        awk '/^= / { if (on) printf "\n%s\n\n", "-----"; on = 1; next } on' frontend/help.txt
    else awk -v topic="= ${opt_topic:-main}" '/^= / { on = ($0 == topic); next } on' frontend/help.txt; fi
}
options_topics() { sed -n 's/^= //p' frontend/help.txt | grep -v -x main; echo all; }

# options_topic ARGS: is the help asked for? Then opt_topic is what about: what
# stands behind --help, as --help rescue and --help --rescue; or the thing to do
# that stands anywhere else, as --rescue --help; or main. Status 1 where no help
# is asked for; 2, having said so, where there is no such topic.
options_topic() {
    opt_topic=
    _tasked=0 _tnext=0
    for _o in "$@"; do
        _tthis=$_tnext _tnext=0
        case "$_o" in
        -h | --help) _tasked=1 _tnext=1; continue ;;
        --help=*) _tasked=1 _tthis=1 _o=${_o#--help=} ;;
        esac
        case "$_o" in
        --import | --import=* | --import-save | --import-save=* | --import-db) _tt=import ;;
        --check | --mail | --mail=* | --parts | --parts=* | --url | --url=*) _tt=check ;;
        --rescue) _tt=rescue ;;
        --cron) _tt=cron ;;
        --sa-add-channel* | --sa-remove-channel*) _tt=rules ;;
        *)
            # (an option that only says how things are shown is no topic, but
            # right behind --help)
            [ "$_tthis" = 1 ] || continue
            case "$_o" in
            --text | --menus* | --no-color | --no-colour | --verbose | --unattended | --show-roles | --showroles | -n) _tt=options ;;
            *) _tt=${_o#--} ;;
            esac
            if [ "$_tt" != main ] && ! options_topics | grep -x -F -e "$_tt" >/dev/null; then
                echo "--help has no topic '$_o'. It has: $(options_topics | tr '\n' ' ' | sed 's/ $//')" >&2
                return 2
            fi
            ;;
        esac
        if [ "$_tthis" = 1 ] || [ -z "$opt_topic" ]; then opt_topic=$_tt; fi
    done
    [ "$_tasked" = 1 ] || return 1
    [ -n "$opt_topic" ] || opt_topic=main
}

# options_read ARGS: 0 when every option could be used; 2, having said
# which could not, otherwise
options_read() {
    opt_do=install opt_channels_add= opt_channels_remove= opt_save= opt_save_from=
    _which=0 _roles=0 _cron=0 _check=0 _for_check= _imports=0 _importdb=0
    # (the help comes before all else, and whatever stands beside it)
    _ot=0
    options_topic "$@" || _ot=$?
    case "$_ot" in
    0) opt_do=help; return 0 ;;
    2) return 2 ;;
    esac
    # (./install has read them already, and the installer reads them again)
    case " $* " in *" --import "* | *" --import="*) MAIA_INSTALL_IMPORT= ;; esac
    for _o in "$@"; do
        # (what follows --import, up to the next option)
        # (1: --import, 3: --import-save, which has its folder first; and 2 and
        # 5 once they have one old host)
        case "$_imports:$_o" in
        [1-5]:-*) ;;
        [12]:*) options_import "$_o" || return 2; _imports=2; continue ;;
        3:*) options_save_to "$_o" || return 2; _imports=4; continue ;;
        [45]:*) options_save "$_o" || return 2; _imports=5; continue ;;
        esac
        case "$_imports" in [134]) break ;; esac
        _imports=0
        case "$_o" in
        --import) _imports=1 ;;
        --import-save) _imports=3 ;;
        --import-save=*) options_save_to "${_o#--import-save=}" || return 2; _imports=4 ;;
        --import-db) _importdb=1 ;;
        --import=*) options_import "${_o#--import=}" || return 2 ;;
        -n) _which=1 ;;
        --text) MAIA_INSTALL_PLAIN=1; export MAIA_INSTALL_PLAIN ;;
        --menus=*)
            case "${_o#--menus=}" in
            whiptail | dialog | bsddialog | cui) ;;
            *)
                echo "--menus takes whiptail, dialog, bsddialog or cui: not '${_o#--menus=}'" >&2
                options_usage options
                return 2
                ;;
            esac
            MAIA_INSTALL_MENUS=${_o#--menus=}; export MAIA_INSTALL_MENUS
            ;;
        --no-color | --no-colour)
            NO_COLOR=1; export NO_COLOR
            unset MAIA_COLOR
            ;;
        --unattended) MAIA_INSTALL_UNATTENDED=1; export MAIA_INSTALL_UNATTENDED ;;
        --verbose) MAIA_INSTALL_VERBOSE=1; export MAIA_INSTALL_VERBOSE ;;
        --show-roles | --showroles) _roles=1 ;;
        --cron) _cron=1 ;;
        --check) _check=1 ;;
        --parts=*)
            for _p in $(echo "${_o#--parts=}" | tr ',' ' '); do
                case "$_p" in
                scan | web | cron | mx | none) ;;
                *)
                    echo "--parts takes scan, web, cron and mx, with a comma between, or none: not '$_p'" >&2
                    options_usage check
                    return 2
                    ;;
                esac
            done
            MAIA_CHECK_PARTS=${_o#--parts=}; export MAIA_CHECK_PARTS
            _for_check=--parts
            ;;
        --url=*)
            case "${_o#--url=}" in
            http://?* | https://?*) ;;
            *)
                echo "--url takes the web interface's address, http://... or https://...: not '${_o#--url=}'" >&2
                options_usage check
                return 2
                ;;
            esac
            MAIA_CHECK_URL=${_o#--url=}; export MAIA_CHECK_URL
            _for_check=--url
            ;;
        --mail=*)
            case "${_o#--mail=}" in
            *[!A-Za-z0-9.@_+=-]* | *@*@* | @* | *@ | .* | -* | *@.* | *@-*) _ml=0 ;;
            *@*.*) _ml=1 ;;
            *) _ml=0 ;;
            esac
            if [ "$_ml" = 0 ]; then
                echo "--mail takes one address, NAME@DOMAIN: not '${_o#--mail=}'" >&2
                options_usage check
                return 2
            fi
            MAIA_CHECK_MAIL=${_o#--mail=}; export MAIA_CHECK_MAIL
            _for_check=--mail
            ;;
        --rescue) MAIA_INSTALL_RESCUE=1; export MAIA_INSTALL_RESCUE ;;
        --sa-add-channel=*)
            _ch=${_o#--sa-add-channel=}
            case "$_ch" in
            *[[:space:]]* | '') _chf= ;;
            */*) _chf=$_ch ;;
            *) _chf=files/sa-channels/$_ch.conf ;;
            esac
            if [ -z "$_chf" ] || [ ! -f "$_chf" ]; then
                echo "--sa-add-channel takes $(ls files/sa-channels | sed -n 's/\.conf$//p' | tr '\n' ' ' | sed 's/ $//; s/ /, /g'), or a publisher's channel file by its full path: not '$_ch'" >&2
                options_usage rules
                return 2
            fi
            opt_channels_add="$opt_channels_add $_ch"
            ;;
        --sa-remove-channel=?*) opt_channels_remove="$opt_channels_remove ${_o#--sa-remove-channel=}" ;;
        *)
            echo "unknown option: $_o" >&2
            options_usage
            return 2
            ;;
        esac
    done
    case "$_imports" in
    [34])
        options_save_usage
        return 2
        ;;
    esac
    if [ -n "$opt_save" ] && [ -n "${MAIA_INSTALL_IMPORT:-}" ]; then
        echo "--import-save only fetches: run ./install --import $opt_save after it" >&2
        options_usage import
        return 2
    fi
    if [ "$_imports" = 1 ]; then
        echo "--import takes the old hosts, as you@old-host, or the files that maia-export" >&2
        echo "wrote there, or the folder with them" >&2
        options_usage import
        return 2
    fi
    if [ -n "$_for_check" ] && [ "$_check" = 0 ]; then
        echo "$_for_check goes with --check" >&2
        options_usage check
        return 2
    fi
    # (one thing to do at a time: the one that changes least)
    if [ "$_which" = 1 ]; then opt_do=which
    elif [ "$_roles" = 1 ]; then opt_do=show-roles
    elif [ "$_check" = 1 ]; then opt_do=check
    elif [ "$_cron" = 1 ]; then opt_do=cron
    elif [ -n "$opt_save" ]; then opt_do=import-save
    elif [ "$_importdb" = 1 ]; then opt_do=import-db
    elif [ -n "$opt_channels_add$opt_channels_remove" ]; then opt_do=sa-channels
    fi
    return 0
}

# options_import FROM: one more to import: a whole path, or ssh://USER@HOST
options_import() {
    case "$1" in
    /* | ssh://?*) _ip=$1 ;;
    *) _ip=${MAIA_INSTALL_FROM:-$PWD}/$1 ;;
    esac
    # (a login on an old host: frontend/import-ssh.sh)
    case "$1" in ssh://?*) ;; ?*@?*) [ -e "$_ip" ] || _ip=ssh://$1 ;; esac
    case "$_ip" in
    ssh://*) _is=1 ;;
    *) if [ -f "$_ip" ] || [ -d "$_ip" ]; then _is=1; else _is=0; fi ;;
    esac
    if [ "$_is" = 0 ]; then
        echo "--import takes the old hosts, as you@old-host, or the files that maia-export" >&2
        echo "wrote there, or the folder with them: there is no '$1' here" >&2
        options_usage import
        return 2
    fi
    MAIA_INSTALL_IMPORT="${MAIA_INSTALL_IMPORT:-}${MAIA_INSTALL_IMPORT:+
}$_ip"
    export MAIA_INSTALL_IMPORT
}

# options_save_usage: what --import-save takes
options_save_usage() {
    echo "--import-save takes a folder first, and then the old hosts, as you@old-host, or" >&2
    echo "you@old-host/JAIL for a FreeBSD jail:" >&2
    echo "  ./install --import-save /root/exports you@web1 you@mx1" >&2
    options_usage import
}
# options_save_to FOLDER: where --import-save puts what it fetches
options_save_to() {
    case "$1" in
    "" | ssh://* | -*) options_save_usage; return 2 ;;
    /*) opt_save=$1 ;;
    *) opt_save=${MAIA_INSTALL_FROM:-$PWD}/$1 ;;
    esac
    if [ -d "$opt_save" ]; then return 0; fi
    # (a login, and no folder before it)
    case "$1" in *@*) options_save_usage; return 2 ;; esac
    if [ -e "$opt_save" ]; then
        echo "--import-save takes a folder first: $opt_save is none" >&2
        options_usage import
        return 2
    fi
}
# options_save LOGIN: one more old host to fetch from
options_save() {
    case "$1" in
    ssh://?*) _ip=$1 ;;
    /* | @*) _ip= ;;
    *@?*) _ip=ssh://$1 ;;
    *) _ip= ;;
    esac
    if [ -z "$_ip" ]; then
        echo "'$1' is no login on an old host" >&2
        options_save_usage
        return 2
    fi
    opt_save_from="$opt_save_from${opt_save_from:+
}$_ip"
}

# options_do: for show-roles, check, cron, import-save, import-db and
# sa-channels, which need no installer: done, and its status is theirs. (help and which are the caller's to do.)
# sa-channels on a host that has no Maia, or with --rescue, is an install
# with the channels: opt_do is install then, and the caller goes on.
options_do() {
    case "$opt_do" in
    show-roles)
        if sh ./upgrade/maia-upgrade.sh --installed; then
            echo "The roles found on this host:"
            echo
            sh ./upgrade/maia-upgrade.sh --show-roles
        else
            echo "No Maia Mailguard was found on this host: it has none of its roles."
        fi
        ;;
    check)
        if sh ./upgrade/maia-upgrade.sh --installed; then
            sh ./upgrade/maia-upgrade.sh --check
        else
            echo "No Maia Mailguard was found on this host: there is nothing to check." >&2
            return 3
        fi
        ;;
    cron) sh ./upgrade/maia-upgrade.sh --cron ;;
    import-save) sh ./frontend/import-save.sh "$opt_save" "$opt_save_from" ;;
    import-db) sh ./frontend/import-db-run.sh ;;
    sa-channels)
        if [ "${MAIA_INSTALL_RESCUE:-0}" != 1 ] && sh ./upgrade/maia-upgrade.sh --installed; then
            _chs=0
            # shellcheck disable=SC2086
            if [ -n "$opt_channels_remove" ]; then sh ./frontend/sa-channels.sh remove $opt_channels_remove || _chs=$?; fi
            # shellcheck disable=SC2086
            if [ -n "$opt_channels_add" ]; then sh ./frontend/sa-channels.sh add $opt_channels_add || _chs=$?; fi
            return "$_chs"
        fi
        if [ -z "$opt_channels_add" ]; then
            echo "No Maia Mailguard was found on this host: there is no channel to remove." >&2
            return 1
        fi
        MAIA_SA_CHANNELS=$opt_channels_add
        export MAIA_SA_CHANNELS
        opt_do=install
        ;;
    esac
}
