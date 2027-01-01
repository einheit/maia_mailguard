# import-conf.awk: reads the configuration files of an earlier Maia Mailguard,
# for ./install --import: maiad.conf (or amavisd.conf, as Maia 1.0 called it),
# maia.conf and the web interface's config.php, from Maia 1.0.x on. They are
# read as text, statement by statement; nothing in them is run. What the site
# set otherwise than Maia ever shipped it, and this version still knows, is
# for the new host's files (frontend/import-conf.pl puts it there).
#
#   awk -f import-conf.awk -v out=FOLDER -v defaults="FILE ..." role=ROLE FILE
#
# ROLE is maiad, maia or web, and FILE that file. Into FOLDER go:
#
#   settings  what is taken over: a line "=NAME<TAB>LINE<TAB>KIND", then the
#             setting as it was written, each line of it after a "|"
#   left      NAME<TAB>LINE<TAB>REASON<TAB>VALUE: what was left out, and why
#   same      NAME: settings with a value that Maia ships, or shipped
#   facts     KEY<TAB>VALUE: key_file, daemon_user, version, and max_servers
#
# defaults: import-defaults.txt, which has the values that the settings had in
# Maia's own files of every version; and what the next two print for this one.
#
#   awk -f import-conf.awk -v mode=defaults [-v with_knows=1] role=ROLE FILE
#       the values that FILE, one of Maia's own, gives (D lines); with
#       with_knows=1, the web interface's settings too (K lines)
#   awk -f import-conf.awk -v mode=maiad-vars maiad
#       the settings that this maiad declares (K lines)
#
# The reader is maiamailguard-docker's (setup/import.awk). It has to run under
# gawk, mawk, BusyBox's awk, and the one-true-awk of the BSDs.

BEGIN {
    ST_CODE = 0; ST_SQ = 1; ST_DQ = 2; ST_BLOCK = 3; ST_Q = 4; ST_POD = 5; ST_DOC = 6; ST_BT = 7
    if (mode == "") mode = "read"
    nfiles = 0
    load_defaults()
    load_rules()
}

# --------------------------------------------------------------------------
# The rules: what becomes of each setting.
#   asked          the installer sets it, from its questions
#   login          how people log in to the web interface: taken over, unless
#                  the mailboxes are on this host, whose logins they are then
#   key            the encryption key's file
#   leave REASON   left out
# Settings without a rule are taken over when they differ from what Maia ships
# (and, for maiad and the web interface, when these still know them).
# --------------------------------------------------------------------------
function rule(role, names, what,    n, a, i) {
    n = split(names, a, " ")
    for (i = 1; i <= n; i++) rules[role, a[i]] = what
}
function load_rules() {
    # maiad.conf
    rule("maiad", "@lookup_sql_dsn $mydomain $myhostname", "asked")
    rule("maiad", "$key_file", "key")
    rule("maiad", "$max_servers", "leave size")
    rule("maiad", "$daemon_user $daemon_group $daemon_chroot_dir", "leave account")
    rule("maiad", "$MYHOME $TEMPBASE $QUARANTINEDIR $db_home $helpers_home $pid_file $lock_file $unix_socketname $path", "leave path")
    rule("maiad", "$inet_socket_bind $inet_socket_port @inet_acl $daemonize", "leave listen")
    rule("maiad", "$forward_method $notify_method", "leave forward")
    rule("maiad", "$DO_SYSLOG $SYSLOG_LEVEL $LOGFILE $DEBUG", "leave log")
    rule("maiad", "$file $gzip $bzip2 $lzop $lha $arj $unarj $uncompress $unfreeze $unrar $zoo $pax $cpio $ar $rpm2cpio $cabextract $ripole $sevenzip $arc $dspam", "leave decoder")
    rule("maiad", "@av_scanners @av_scanners_backup", "leave virus")
    rule("maiad", "$enable_db $enable_global_cache", "leave cache")
    rule("maiad", "$X_HEADER_LINE $myproduct_name $myversion $myversion_id $myversion_id_numeric $myversion_date", "leave version")
    rule("maiad", "$sa_auto_whitelist", "leave awl")
    # maia.conf
    rule("maia", "$dsn $username $password $base_url", "asked")
    rule("maia", "$key_file", "key")
    rule("maia", "$auth_method $auth_imap_host $auth_imap_port $address_rewriting_type", "login")
    rule("maia", "$script_dir $sa_learn $pid_dir $log_dir $template_dir $local_cf_dir $system_rules_dir $user_rules_dir", "leave path")
    # config.php
    rule("web", "$maia_sql_dsn $maia_dbuser $maia_dbuser_pass $base_url", "asked")
    rule("web", "$auth_method $auth_imap_host $auth_imap_port $address_rewriting_type", "login")
    rule("web", "$maia_sql_connect_options", "leave dbopts")
    rule("web", "date_default_timezone_set()", "tz")
    rule("web", "$purifier_cache $smarty_path $smarty_dir $purifier_path $maia_lib_dir", "leave path")
    rule("web", "$loglevel $debuglevel $debug_popup", "leave log")

    reason["size"]     = "how many messages are scanned at once: that depends on the memory of this host"
    reason["account"]  = "the account that maiad ran as: this host has its own"
    reason["path"]     = "a place on the old host: this one has its own"
    reason["listen"]   = "where maiad listened, and who could connect: here it serves this host's Postfix"
    reason["forward"]  = "where scanned mail went: here it goes back to this host's Postfix"
    reason["log"]      = "where and how much was logged"
    reason["decoder"]  = "an unpacking program on the old host: this one has its own"
    reason["virus"]    = "the virus scanners: this host has ClamAV"
    reason["cache"]    = "maiad keeps no such cache any more"
    reason["version"]  = "the name and version in mail headers: maiad has its own"
    reason["awl"]      = "SpamAssassin's old record of senders: it keeps TxRep instead"
    reason["dbopts"]   = "options of the old database connection"
    reason["mailboxes"] = "people log in with the mailboxes of this host"
    reason["unknown"]  = "this maiad has no such setting, and would not start with it"
    reason["webgone"]  = "the web interface does not read it any more"
    reason["code"]     = "not a plain setting: add it by hand if it is still needed"
    reason["file"]     = "reads a file of the old host: bring that file along, and add the line with its new place"
    reason["module"]   = "loads a Perl module of the old host"
    reason["notvalue"] = "its value is worked out in code: set it by hand"
}

# --------------------------------------------------------------------------
# The defaults table
# --------------------------------------------------------------------------
function load_defaults(    files, i, m) {
    m = split(defaults, files, " ")
    for (i = 1; i <= m; i++) load_table(files[i])
}
function load_table(table,    line, f, n, v) {
    while ((getline line < table) > 0) {
        if (line ~ /^#/ || line == "") continue
        n = split(line, f, "\t")
        if (f[1] == "D" && n >= 4) {
            v = f[4]
            for (n = 5; n in f; n++) v = v "\t" f[n]
            dflt[f[2], f[3], v] = 1
            if (literal(v, f[2] == "web" ? "php" : "perl")) dflt_lit[f[2], f[3], lit] = 1
            dflt_any[f[2], f[3]] = 1
        } else if (f[1] == "K" && n >= 3) {
            knows[f[2], f[3]] = 1
            knows_any[f[2]] = 1
        }
    }
    close(table)
}

# --------------------------------------------------------------------------
# Reading: statements out of Perl and PHP, with their text as written (raw),
# their code without comments (code), and a form for comparing (norm: the
# code with its spacing taken out).
# --------------------------------------------------------------------------
FNR == 1 { start_file() }
{ if (!skip_file) scan_line($0) }
END {
    if (nfiles > 0) end_file()
}

function start_file(    base) {
    if (nfiles > 0) end_file()
    nfiles++
    base = FILENAME
    sub(/.*\//, "", base)
    cur_file = base
    if (role != "") cur_role = role
    else if (base ~ /^(maiad|amavisd)\.conf/) cur_role = "maiad"
    else if (base ~ /^maia\.conf/) cur_role = "maia"
    else if (base ~ /^config\.php/) cur_role = "web"
    else cur_role = ""
    role = ""
    lang = (cur_role == "web") ? "php" : "perl"
    skip_file = 0
    if (mode == "maiad-vars") { in_tags = 0; in_conf = 0; lang = "none"; return }
    if (cur_role == "") { skip_file = 1; return }
    st = ST_CODE; depth = 0; in_stmt = 0; ctrl = 0; pend = 0; stopped = 0
    in_php = (lang == "php") ? 0 : 1
    doc_term = ""; doc_next = ""; last_sig = ""; end_after_doc = 0
}

function end_file() {
    if (lang == "none") return
    if (!skip_file && in_stmt) end_stmt()
}

function add(c, kind) {
    # kind: "s" string or quoted text (kept in code and norm), "c" code,
    # "x" comment (raw only)
    raw = raw c
    if (kind == "x") {
        if (code !~ / $/) code = code " "
        return
    }
    code = code c
    if (kind == "s") {
        if (c ~ /^[ \t\r\n]+$/) {
            if (norm !~ / $/) norm = norm " "
        } else norm = norm c
        return
    }
    if (c ~ /^[ \t\r\n]+$/) { gap = 1; return }
    if (gap && norm ~ /[A-Za-z0-9_]$/ && c ~ /^[A-Za-z0-9_$@%]/) norm = norm " "
    norm = norm c
    gap = 0
    last_sig = c
}

function begin_stmt(rest) {
    in_stmt = 1; stmt_line = FNR; raw = ""; code = ""; norm = ""; gap = 0; pend = 0
    ctrl = (rest ~ /^(if|unless|foreach|for|while|until|switch|function|sub|try|else|elsif|elseif)([^A-Za-z0-9_]|$)/ \
            || rest ~ /^do[ \t]*\{/ || rest ~ /^\{/)
}

function end_stmt() {
    if (!in_stmt) return
    in_stmt = 0
    sub(/[ \t\r\n]+$/, "", raw)
    sub(/;$/, "", norm)
    statement(raw, code, norm, stmt_line)
    raw = ""; code = ""; norm = ""; ctrl = 0; pend = 0
}

function closing(d) {
    if (d == "(") return ")"
    if (d == "[") return "]"
    if (d == "{") return "}"
    if (d == "<") return ">"
    return d
}

function scan_line(line,    n, i, c, rest, t, m, d, w) {
    if (mode == "maiad-vars") { maiad_vars(line); return }
    # The settings config.php.dist shows switched off are settings too.
    if (mode == "defaults" && with_knows && cur_role == "web" && match(line, /^[ \t]*(\/\/|#)[ \t]*\$[A-Za-z_][A-Za-z0-9_]*[ \t]*=/)) {
        t = substr(line, 1, RLENGTH)
        sub(/^[^$]*/, "", t)
        sub(/[ \t]*=$/, "", t)
        print "K\tweb\t" t
    }
    if (stopped) return
    if (st == ST_POD) { if (line ~ /^=cut/) st = ST_CODE; return }
    if (st == ST_DOC) {
        t = line
        sub(/^[ \t]+/, "", t)
        if (t == doc_term || (lang == "php" && index(t, doc_term) == 1 && substr(t, length(doc_term) + 1, 1) !~ /[A-Za-z0-9_]/)) {
            # The closing line: in PHP, what follows the name is code.
            st = ST_CODE
            i = index(line, doc_term) + length(doc_term)
            add(substr(line, 1, i - 1), "s")
            line = substr(line, i)
            # A Perl statement whose ; came before its text ends here.
            if (end_after_doc) { end_after_doc = 0; end_stmt() }
            if (line == "") { if (in_stmt) add("\n", "c"); return }
        } else {
            add(line "\n", "s")
            return
        }
    } else if (lang == "perl" && st == ST_CODE && !in_stmt) {
        if (line ~ /^=[A-Za-z]/) { st = ST_POD; return }
        if (line ~ /^__(END|DATA)__/) { stopped = 1; return }
    }
    n = length(line)
    i = 1
    while (i <= n + 1) {
        c = (i <= n) ? substr(line, i, 1) : "\n"
        if (st == ST_SQ || st == ST_DQ || st == ST_BT) {
            if (c == "\\" && i < n) { add(c substr(line, i + 1, 1), "s"); i += 2; continue }
            add(c, "s")
            if ((st == ST_SQ && c == "'") || (st == ST_DQ && c == "\"") || (st == ST_BT && c == "`")) st = ST_CODE
            i++
            continue
        }
        if (st == ST_BLOCK) {
            if (c == "*" && substr(line, i + 1, 1) == "/") { if (in_stmt) add("*/", "x"); st = ST_CODE; i += 2; continue }
            if (in_stmt) add(c, "x")
            i++
            continue
        }
        if (st == ST_Q) {
            if (c == "\\" && i < n) { add(c substr(line, i + 1, 1), "s"); i += 2; continue }
            if (q_open != q_close && c == q_open) { q_nest++; add(c, "s"); i++; continue }
            if (c == q_close) {
                if (q_nest > 0) { q_nest--; add(c, "s"); i++; continue }
                add(c, "s")
                i++
                q_parts--
                if (q_parts > 0) {
                    if (q_open != q_close) {
                        while (substr(line, i, 1) ~ /[ \t]/) { add(substr(line, i, 1), "s"); i++ }
                        q_open = substr(line, i, 1)
                        q_close = closing(q_open)
                        add(q_open, "s")
                        i++
                    }
                    continue
                }
                while (substr(line, i, 1) ~ /[a-z]/) { add(substr(line, i, 1), "s"); i++ }
                st = ST_CODE
                continue
            }
            add(c, "s")
            i++
            continue
        }
        # ST_CODE
        if (!in_php) {
            if (substr(line, i, 5) == "<?php") { in_php = 1; i += 5; continue }
            if (substr(line, i, 2) == "<?") { in_php = 1; i += 2; continue }
            i++
            continue
        }
        if (c == "\n") {
            if (in_stmt) add("\n", "c")
            if (doc_next != "") { doc_term = doc_next; doc_next = ""; st = ST_DOC }
            i++
            continue
        }
        rest = substr(line, i)
        if (lang == "php" && substr(rest, 1, 2) == "?>") {
            if (in_stmt) end_stmt()
            in_php = 0
            i += 2
            continue
        }
        # Comments
        if ((c == "#" && !(lang == "perl" && i > 1 && substr(line, i - 1, 1) == "$")) \
                || (lang == "php" && substr(rest, 1, 2) == "//")) {
            if (in_stmt) add(rest, "x")
            i = n + 1
            continue
        }
        if (lang == "php" && substr(rest, 1, 2) == "/*") {
            if (in_stmt) add("/*", "x")
            st = ST_BLOCK
            i += 2
            continue
        }
        if (c ~ /[ \t\r]/) {
            if (in_stmt) add(c, "c")
            i++
            continue
        }
        # A control statement ends at its last }, unless an else follows.
        if (in_stmt && pend) {
            if (rest ~ /^(else|elsif|elseif|catch|finally)([^A-Za-z0-9_]|$)/) {
                pend = 0
            } else if (c == ";") {
                add(c, "c")
                end_stmt()
                i++
                continue
            } else {
                end_stmt()
            }
        }
        if (!in_stmt) begin_stmt(rest)
        # Quotes
        if (c == "'" || c == "\"" || c == "`") {
            if (lang == "perl" && i > 1 && substr(line, i - 1, 1) == "$") { add(c, "c"); i++; continue }
            st = (c == "'") ? ST_SQ : (c == "\"") ? ST_DQ : ST_BT
            add(c, "s")
            i++
            continue
        }
        # Perl's quote-like operators: q qq qw qr m s tr y
        if (lang == "perl" && c ~ /[qmsty]/ && (i == 1 || substr(line, i - 1, 1) !~ /[A-Za-z0-9_$@%&:>]/) \
                && match(rest, /^(qq|qw|qr|q|m|tr|s|y)[ \t]*/)) {
            m = RLENGTH
            w = substr(rest, 1, m)
            d = substr(rest, m + 1, 1)
            if (d != "" && d !~ /[]A-Za-z0-9_ \t,;=)}>]/ && !(w ~ /[ \t]$/ && d == "#")) {
                q_open = d
                q_close = closing(d)
                q_nest = 0
                q_parts = (w ~ /^(s|tr|y)[ \t]*$/) ? 2 : 1
                add(w d, "s")
                st = ST_Q
                i += m + 1
                continue
            }
        }
        # A regular expression after =~ or !~
        if (lang == "perl" && c == "/" && last_sig == "~") {
            q_open = "/"; q_close = "/"; q_nest = 0; q_parts = 1
            add(c, "s")
            st = ST_Q
            i++
            continue
        }
        # Here-documents: the text starts on the next line.
        if (c == "<" && substr(rest, 1, 2) == "<<") {
            if (lang == "php" && match(rest, /^<<<[ \t]*["']?[A-Za-z_][A-Za-z0-9_]*["']?/)) {
                t = substr(rest, 1, RLENGTH)
                add(t, "s")
                gsub(/^<<<[ \t]*|["']/, "", t)
                doc_next = t
                i += RLENGTH
                continue
            }
            if (lang == "perl" && match(rest, /^<<~?(["'][A-Za-z_][A-Za-z0-9_]*["']|[A-Za-z_][A-Za-z0-9_]*)/)) {
                t = substr(rest, 1, RLENGTH)
                add(t, "s")
                gsub(/^<<~?|["']/, "", t)
                doc_next = t
                i += RLENGTH
                continue
            }
        }
        if (c == "(" || c == "[" || c == "{") {
            depth++
            add(c, "c")
            i++
            continue
        }
        if (c == ")" || c == "]" || c == "}") {
            if (depth > 0) depth--
            add(c, "c")
            if (c == "}" && depth == 0 && ctrl) pend = 1
            i++
            continue
        }
        if (c == ";" && depth == 0) {
            add(c, "c")
            # A here-document's text, on the lines that follow, is part of it.
            if (doc_next != "") end_after_doc = 1
            else end_stmt()
            i++
            continue
        }
        add(c, "c")
        i++
    }
}

# maiad's own list of the settings maiad.conf may set: the variables in
# Amavis::Conf's %EXPORT_TAGS.
function maiad_vars(line,    t) {
    if (line ~ /^package Amavis::Conf;/) { in_conf = 1; return }
    if (line ~ /^package /) { in_conf = 0; return }
    if (!in_conf) return
    if (line ~ /%EXPORT_TAGS[ \t]*=[ \t]*\(/) { in_tags = 1; return }
    if (!in_tags) return
    if (line ~ /^[ \t]*\);/) { in_tags = 0; return }
    t = line
    sub(/#.*/, "", t)
    while (match(t, /[$@%][A-Za-z_][A-Za-z0-9_]*/)) {
        print "K\tmaiad\t" substr(t, RSTART, RLENGTH)
        t = substr(t, RSTART + RLENGTH)
    }
}

# --------------------------------------------------------------------------
# One statement: what it sets.
#   kind    assign ($x = ...), elem ($x{...} = ...), modify (push, .=, ...),
#           call (name(...)), use, value (a bare value such as 1;), other
#   name    the setting: $x, @x, %x; name() for a call
#   value   the code after =
# --------------------------------------------------------------------------
function parse(c,    s, r, nm) {
    s = c
    sub(/^[ \t\r\n]+/, "", s)
    kind = "other"; name = ""; value = ""
    if (match(s, /^[$@%][A-Za-z_][A-Za-z0-9_]*(::[A-Za-z_][A-Za-z0-9_]*)*/) && (lang == "perl" || substr(s, 1, 1) == "$")) {
        nm = substr(s, 1, RLENGTH)
        r = substr(s, RLENGTH + 1)
        sub(/^[ \t\r\n]+/, "", r)
        if (r ~ /^=([^=~>]|$)/) {
            kind = "assign"; name = nm; value = substr(r, 2)
        } else if (substr(nm, 1, 1) == "$" && r ~ /^(\{|\[|->)/) {
            kind = "elem"
            if (lang == "php") name = nm
            else name = (substr(r, 1, 1) == "[" ? "@" : "%") substr(nm, 2)
        } else if (r ~ /^(\.|\|\||&&|\/\/|\+|-|\*|\/|x)=/) {
            kind = "modify"; name = nm
        }
    } else if (lang == "perl" && match(s, /^(push|unshift)[ \t\r\n(]*[@$][A-Za-z_][A-Za-z0-9_]*/)) {
        kind = "modify"
        name = substr(s, 1, RLENGTH)
        sub(/^(push|unshift)[ \t\r\n(]*/, "", name)
        if (substr(name, 1, 1) == "$") name = "@" substr(name, 2)
    } else if (match(s, /^(use|no|require|require_once|include|include_once|do)([^A-Za-z0-9_]|$)/)) {
        kind = "use"; name = substr(s, 1, RLENGTH)
        sub(/[^A-Za-z_]$/, "", name)
    } else if (match(s, /^[A-Za-z_][A-Za-z0-9_:]*/)) {
        name = substr(s, 1, RLENGTH)
        r = substr(s, RLENGTH + 1)
        sub(/^[ \t\r\n]+/, "", r)
        if (name ~ /^(if|unless|foreach|for|while|until|switch|function|sub|try|else|elsif|elseif)$/) kind = "other"
        else { kind = "call"; name = name "()" }
    } else if (s ~ /^[0-9]/) {
        kind = "value"
    }
    sub(/[ \t\r\n]*;[ \t\r\n]*$/, "", value)
    sub(/^[ \t\r\n]+/, "", value)
    sub(/[ \t\r\n]+$/, "", value)
}

# literal(CODE, LANG): whether CODE is a plain value, which is then in lit:
# a string, a number, a sum or product of numbers, undef/null, true/false,
# or a list of strings (its items separated by spaces).
function literal(v, lg,    t, n, i, a, b, s, p, fac, items) {
    lit = ""
    t = v
    sub(/^[ \t\r\n]+/, "", t)
    sub(/[ \t\r\n;]+$/, "", t)
    if (t == "") return 0
    if (lg == "perl" && t == "undef") { lit = ""; lit_undef = 1; return 1 }
    lit_undef = 0
    if (lg == "php" && tolower(t) == "null") { lit = ""; lit_undef = 1; return 1 }
    if (lg == "php" && tolower(t) == "true") { lit = "1"; return 1 }
    if (lg == "php" && tolower(t) == "false") { lit = "0"; return 1 }
    if (string_value(t, lg)) { lit = sv; return 1 }
    if (t ~ /^[-+]?[0-9]+(\.[0-9]+)?([ \t]*[-+*][ \t]*[0-9]+(\.[0-9]+)?)*$/) {
        # Products first, then the sum.
        gsub(/[ \t]/, "", t)
        gsub(/-/, "+-", t)
        n = split(t, a, "+")
        s = 0
        for (i = 1; i <= n; i++) {
            if (a[i] == "") continue
            p = 1
            b = split(a[i], fac, "*")
            for (b = b; b >= 1; b--) p *= fac[b] + 0
            s += p
        }
        lit = s ""
        return 1
    }
    # Lists of strings: qw(...), ( 'a', 'b' ), [ 'a', 'b' ], array('a', 'b')
    if (lg == "perl" && match(t, /^qw[ \t]*[^A-Za-z0-9_ \t]/)) {
        b = substr(t, RLENGTH, 1)
        if (substr(t, length(t), 1) != closing(b)) return 0
        t = substr(t, RLENGTH + 1, length(t) - RLENGTH - 1)
        gsub(/[ \t\r\n]+/, " ", t)
        sub(/^ /, "", t)
        sub(/ $/, "", t)
        lit = t
        return 1
    }
    if (lg == "php") sub(/^array[ \t]*\(/, "(", t)
    if (t ~ /^\(.*\)$/ || t ~ /^\[.*\]$/) {
        t = substr(t, 2, length(t) - 2)
        items = ""
        while (1) {
            sub(/^[ \t\r\n]+/, "", t)
            if (t == "") break
            if (!match(t, /^('([^'\\]|\\.)*'|"([^"\\$@]|\\.)*")/)) return 0
            if (!string_value(substr(t, 1, RLENGTH), lg)) return 0
            items = items (items == "" ? "" : " ") sv
            t = substr(t, RLENGTH + 1)
            sub(/^[ \t\r\n]+/, "", t)
            if (t == "") break
            if (substr(t, 1, 1) != ",") return 0
            t = substr(t, 2)
        }
        lit = items
        return 1
    }
    return 0
}

# string_value(T, LANG): a quoted string with nothing worked out in it; its
# text is then in sv.
function string_value(t, lg,    q, body, out, i, c, n) {
    q = substr(t, 1, 1)
    if ((q != "'" && q != "\"") || length(t) < 2 || substr(t, length(t), 1) != q) return 0
    body = substr(t, 2, length(t) - 2)
    out = ""
    n = length(body)
    for (i = 1; i <= n; i++) {
        c = substr(body, i, 1)
        if (c == q) return 0
        if (q == "\"" && (c == "$" || (lg == "perl" && c == "@"))) return 0
        if (c == "\\" && i < n) {
            c = substr(body, ++i, 1)
            if (q == "\"") {
                if (c == "n") c = "\n"
                else if (c == "t") c = "\t"
            } else if (c != "\\" && c != "'") c = "\\" c
        }
        out = out c
    }
    sv = out
    return 1
}

# --------------------------------------------------------------------------
# Defaults mode: the table's lines
# --------------------------------------------------------------------------
function statement(r, c, nrm, ln) {
    parse(c)
    if (mode == "defaults") {
        if (kind == "assign" || kind == "elem")
            print "D\t" cur_role "\t" name "\t" (kind == "elem" ? nrm : value_norm(nrm))
        if (with_knows && cur_role == "web" && kind == "assign") print "K\tweb\t" name
        return
    }
    if (mode == "read") read_statement(r, c, nrm, ln)
}

# The norm of the value alone: what follows the first =.
function value_norm(nrm,    i) {
    i = index(nrm, "=")
    return i ? substr(nrm, i + 1) : nrm
}

# --------------------------------------------------------------------------
# Read mode
# --------------------------------------------------------------------------
# left LINE NAME WHY: the reason, and a plain value with it, for whoever looks
# into it later
function left(ln, nm, why,    v) {
    v = (kind == "assign" && literal(value, lang)) ? lit : ""
    gsub(/[\t\r\n]/, " ", v)
    print nm "\t" ln "\t" reason[why] "\t" v > (out "/left")
}
function fact(k, v) { print k "\t" v > (out "/facts") }

function is_default(nm, nrm,    vn) {
    vn = (kind == "elem") ? nrm : value_norm(nrm)
    if ((cur_role, nm, vn) in dflt) return 1
    if (kind == "assign" && literal(value, lang) && ((cur_role, nm, lit) in dflt_lit)) return 1
    return 0
}

function read_statement(r, c, nrm, ln,    what, nm) {
    nm = name
    call_code = c
    r_text = r
    # The header line and the closing "1;" of every maiad.conf and maia.conf
    if (kind == "use" && nm == "use" && c ~ /^[ \t\r\n]*use[ \t]+strict/) return
    if (kind == "value") return
    if (kind == "use") {
        if (nm == "use" || nm == "no") left(ln, first_word(c), "module")
        else left(ln, nm, "file")
        return
    }
    if (kind == "call") {
        if ((cur_role, nm) in rules) { what = rules[cur_role, nm]; apply(what, ln, nm); return }
        if (nm ~ /^read_(hash|array|text|l10n_templates)\(\)$/) left(ln, nm, "file")
        else left(ln, nm, "code")
        return
    }
    if (kind == "other") { left(ln, "(" first_word(c) ")", "code"); return }
    if (cur_role == "maiad" && nm == "$X_HEADER_LINE" && literal(value, lang) && lit ~ /^Maia Mailguard [0-9.]+[a-z0-9.-]*$/) {
        version = lit
        sub(/^Maia Mailguard /, "", version)
        fact("version", version)
    }
    if (cur_role == "maiad" && nm == "$daemon_user" && literal(value, lang)) fact("daemon_user", lit)
    if (cur_role == "maiad" && nm == "$MYHOME" && literal(value, lang)) myhome = lit
    if ((cur_role, nm) in rules) {
        what = rules[cur_role, nm]
        # (what is left out because of where it was: not worth a word where it
        # was as Maia shipped it)
        if (what ~ /^leave/ && is_default(nm, nrm)) { print nm > (out "/same"); return }
        if (what != "login") { apply(what, ln, nm); return }
        if (mailboxes == 1) { left(ln, nm, "mailboxes"); return }
    }
    # A setting of the site's, if it differs from Maia's
    if (is_default(nm, nrm)) { print nm > (out "/same"); return }
    if (!may_carry(nm)) { left(ln, nm, cur_role == "maiad" ? "unknown" : "webgone"); return }
    carry(r, ln, nm)
}

# Whether the new version reads the setting: maiad refuses one it does not
# know; the web interface ignores it. maia.conf may hold anything.
function may_carry(nm) {
    if (cur_role == "maiad" && knows_any["maiad"] && !(("maiad", nm) in knows)) return 0
    if (cur_role == "web" && knows_any["web"] && !(("web", nm) in knows)) return 0
    return 1
}

function first_word(c,    s) {
    s = c
    sub(/^[ \t\r\n]+/, "", s)
    if (match(s, /^[A-Za-z_][A-Za-z0-9_:]*/)) return substr(s, 1, RLENGTH)
    return substr(s, 1, 1)
}

function carry(r, ln, nm,    t) {
    t = r
    gsub(/\r/, "", t)
    gsub(/\n/, "\n|", t)
    print "=" nm "\t" ln "\t" kind "\n|" t > (out "/settings")
}

function apply(what, ln, nm,    w, n) {
    n = split(what, w, " ")
    if (w[1] == "asked") return
    if (w[1] == "leave") {
        if (w[2] == "size" && literal(value, lang)) fact("max_servers", lit)
        left(ln, nm, w[2])
        return
    }
    if (w[1] == "key") {
        if (literal(value, lang)) { if (lit != "") fact("key_file", lit) }
        # (as amavisd.conf had it: only the file's name matters)
        else if (match(value, /"\$MYHOME\/[A-Za-z0-9._\/-]+"/)) fact("key_file", (myhome != "" ? myhome : "$MYHOME") substr(value, RSTART + 8, RLENGTH - 9))
        else left(ln, nm, "notvalue")
        return
    }
    if (w[1] == "tz") {
        # (the example in Maia's own file says nothing of the site)
        if (match(value_of_call(), /^[ \t]*('[^']*'|"[^"$]*")[ \t]*$/) && string_value(trimmed(value_of_call()), lang)) {
            if (sv != "America/Los_Angeles") carry(r_text, ln, nm)
            else print nm > (out "/same")
        } else left(ln, nm, "notvalue")
    }
}

function trimmed(s) { sub(/^[ \t\r\n]+/, "", s); sub(/[ \t\r\n]+$/, "", s); return s }

# The argument of a call such as date_default_timezone_set('Europe/Berlin')
function value_of_call(    s) {
    s = call_code
    sub(/^[^(]*\(/, "", s)
    sub(/\)[ \t\r\n;]*$/, "", s)
    return s
}
