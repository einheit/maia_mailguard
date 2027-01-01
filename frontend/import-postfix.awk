# import-postfix.awk: what the Postfix of an old mail server of Maia's was set
# up to do, for ./install --import. It reads what maia-export packed:
# postconf-n, master.cf, and the maps under files/, with their old paths. Beside
# one that asks a database there is PATH.list, what it says of each domain.
#
#   awk -f frontend/import-postfix.awk -v base=EXPORT/postfix -v out=DIR
#       -v host=NAME </dev/null
#
# The installer sets Postfix up itself: these settings are not carried over.
# What it asks about, and what somebody has to decide on, goes to DIR:
#
#   domains   DOMAIN<TAB>ROUTE<TAB>NOTE: the domains it took mail for, with the
#             route each had, as Maia's Domain Transport is written ("" for
#             none; "here" when the mail was kept on the old host itself)
#   text      what else it had, for people: lines ready to be shown
#
# From maiamailguard-docker (setup/import-postfix.awk), without what is for its
# containers. It has to run under every awk that a system may have: gawk, mawk,
# BusyBox's, and the one-true-awk of the BSDs.
BEGIN {
    read_settings()
    if (!count) exit
    read_manifest()
    if (!("myhostname" in set)) set["myhostname"] = host
    if (!("mydomain" in set)) { d = expand("$myhostname"); sub(/^[^.]*\./, "", d); set["mydomain"] = d; implied["mydomain"] = 1 }
    if (!("mydestination" in set)) { set["mydestination"] = "$myhostname, localhost.$mydomain, localhost"; implied["mydestination"] = 1 }
    if (!("config_directory" in set)) { set["config_directory"] = "/etc/postfix"; implied["config_directory"] = 1 }
    myname = tolower(expand("$myhostname"))
    read_master()
    domains()
    blocklists()
    text()
    exit
}

function trim(s) { sub(/^[ \t\r]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }

# --- main.cf, as postconf -n said it --------------------------------------------
function read_settings(    line, at, name) {
    count = 0
    while ((getline line < (base "/postconf-n")) > 0) {
        if (line ~ /^[ \t]*(#|$)/) continue
        if (line ~ /^[ \t]/ && name != "") { set[name] = set[name] " " trim(line); continue }
        at = index(line, "=")
        if (!at) continue
        name = trim(substr(line, 1, at - 1))
        if (!(name in set)) order[++count] = name
        set[name] = trim(substr(line, at + 1))
    }
    close(base "/postconf-n")
}
# What maia-export could not pack, and why
function read_manifest(    line, f) {
    while ((getline line < (base "/../manifest")) > 0) if (split(line, f, "\t") >= 3 && f[1] == "left") {
        why_left[f[2]] = f[3]
        if (f[3] ~ /: (only its table is there|it is not there)/) missing[++n_missing] = f[2] " (" f[3] ")"
    }
    close(base "/../manifest")
}
# there FILE: 1 when it is there; an empty one is, too
function there(file,    line, got) { got = (getline line < file); close(file); return got >= 0 }
# not_read SETTING MAP: said at the end, with the reason.
function not_read(name, word,    path, why) {
    path = word; sub(/^[^\/]*/, "", path)
    why = (path in why_left) ? why_left[path] : ""
    sub(/^[a-z_]+: /, "", why)
    if (word ~ /^(proxy:)?(mysql|pgsql|ldap|sqlite):/)
        unread[++n_unread] = name " asks a database (" word "): " (why != "" ? why : "its domains are not in the export") ". Look them up there, and add those that Maia lacks, each with where its mail goes (Administration, Domains)."
    else unread[++n_unread] = name " = " word ": not taken" (why != "" ? "; " why : there(base "/files" path) ? ", as it is no list of domains" : ", as it is not in the export")
}
# $name, ${name} and $(name), put in place
function expand(s,    guard, name, before, after) {
    guard = 0
    while (match(s, /\$([A-Za-z0-9_]+|\{[A-Za-z0-9_]+\}|\([A-Za-z0-9_]+\))/) && guard++ < 60) {
        name = substr(s, RSTART + 1, RLENGTH - 1)
        before = substr(s, 1, RSTART - 1)
        after = substr(s, RSTART + RLENGTH)
        gsub(/[{}()]/, "", name)
        s = before (name in set ? set[name] : "") after
    }
    return s
}
function value(name) { return (name in set) ? expand(set[name]) : "" }

# --- master.cf -----------------------------------------------------------------------
function read_master(    line, entry) {
    entry = ""
    while ((getline line < (base "/master.cf")) > 0) {
        if (line ~ /^[ \t]*(#|$)/) continue
        if (line ~ /^[ \t]/) { entry = entry " " trim(line); continue }
        service(entry)
        entry = line
    }
    service(entry)
    close(base "/master.cf")
}
function service(entry,    f, n, i, name) {
    n = split(entry, f, /[ \t]+/)
    if (n < 8) return
    if (f[2] != "inet") command[f[1]] = f[8]
    if (f[2] == "inet" && f[8] == "smtpd") {
        name = f[1]
        if (name == "smtp" || name == "25" || name ~ /^[0-9.]+:(smtp|25)$/) return
        # The way back from the filter: the installer makes its own.
        if (name ~ /^(127\.|localhost:|\[::1\])/ || name ~ /(^|:)10025$/) return
        listeners = listeners (listeners == "" ? "" : ", ") name
    }
    if (f[8] == "pipe" && f[1] !~ /^(maildrop|uucp|ifmail|bsmtp|scalemail-backend|mailman|cyrus|old-cyrus|vmail)$/)
        pipes = pipes (pipes == "" ? "" : ", ") f[1]
}

# --- maps -----------------------------------------------------------------------------
# read_map WORD: reads TYPE:/PATH into keys[], vals[] (n_keys of them). 1 when
# it did, 0 when it is of a kind that has no list of keys, or not packed. One
# that asks a database is read from the list that maia-export made of it.
function read_map(word,    at, type, path, line, file, key, val, ok) {
    n_keys = 0
    at = index(word, ":")
    type = at ? substr(word, 1, at - 1) : ""
    path = at ? substr(word, at + 1) : word
    if (type == "proxy") return read_map(path)
    file = base "/files" path
    if (type ~ /^(mysql|pgsql)$/) {
        file = file ".list"
        if (there(file) && !((type, path) in from_sql)) { from_sql[type, path] = 1; sql_maps = sql_maps (sql_maps == "" ? "" : ", ") type ":" path }
    } else if (type != "" && type !~ /^(hash|btree|dbm|cdb|lmdb|sdbm|texthash)$/) return 0
    ok = there(file)
    while ((getline line < file) > 0) {
        if (line ~ /^[ \t]*(#|$)/) continue
        if (line ~ /^[ \t]/ && n_keys) { vals[n_keys] = vals[n_keys] " " trim(line); continue }
        line = trim(line)
        key = line; sub(/[ \t].*$/, "", key)
        val = trim(substr(line, length(key) + 1))
        n_keys++
        keys[n_keys] = tolower(key)
        vals[n_keys] = val
    }
    close(file)
    return ok
}

# --- the domains, and where each one's mail went ------------------------------------------
function domain_ok(d) { return d ~ /^[a-z0-9_-]+(\.[a-z0-9_-]+)+$/ && d !~ /^[0-9.]+$/ && d !~ /^localhost\./ && d != myname }
function add_domain(d, class) {
    d = tolower(d)
    if (d ~ /^\./) { if (!(d in dotted)) { dotted[d] = 1; dotted_list = dotted_list (dotted_list == "" ? "" : ", ") d }; return }
    if (!domain_ok(d) || (d in class_of)) return
    class_of[d] = class
    domain[++n_domains] = d
}
# A list such as relay_domains': names, files and maps
function domain_list(name, class,    w, n, i, k, v) {
    n = split(value(name), w, /[ \t,]+/)
    for (i = 1; i <= n; i++) {
        v = w[i]
        if (v == "" || v ~ /^!/) continue
        if (v ~ /[:\/]/) {
            if (read_map(v)) { for (k = 1; k <= n_keys; k++) add_domain(keys[k], class) }
            else if (v !~ /^static:/) not_read(name, v)
        } else add_domain(v, class)
    }
}
function domains(    i, k, n, w, d, p, t) {
    domain_list("relay_domains", "relay")
    domain_list("virtual_mailbox_domains", "kept")
    domain_list("mydestination", "kept")
    domain_list("virtual_alias_domains", "alias")
    # Old style: a key without @ in virtual_alias_maps makes a domain
    n = split(value("virtual_alias_maps"), w, /[ \t,]+/)
    for (i = 1; i <= n; i++) if (w[i] ~ /:\// && read_map(w[i])) for (k = 1; k <= n_keys; k++) if (keys[k] !~ /@/ && keys[k] ~ /\./) add_domain(keys[k], "alias")
    n = split(value("transport_maps"), w, /[ \t,]+/)
    for (i = 1; i <= n; i++) {
        if (w[i] == "") continue
        if (!read_map(w[i])) { not_read("transport_maps", w[i]); continue }
        for (k = 1; k <= n_keys; k++) {
            if (keys[k] in route) continue
            route[keys[k]] = vals[k]
            if (keys[k] ~ /@./) per_address = per_address (per_address == "" ? "" : ", ") keys[k]
            # (Often the list of domains itself, where relay_domains names no more)
            else if (keys[k] !~ /^[.*]/ && !("relay_domains" in set)) add_domain(keys[k], "relay")
        }
    }
    for (i = 1; i <= n_domains; i++) {
        d = domain[i]
        if (d in route) t = route[d]
        else {
            t = ""; p = d
            while (t == "" && index(p, ".")) { sub(/^[^.]*/, "", p); if (p in route) t = route[p]; sub(/^\./, "", p) }
            if (t == "" && ("*" in route)) t = route["*"]
        }
        if (t == "" && class_of[d] == "relay" && value("relay_transport") != "" && value("relay_transport") != "relay") t = value("relay_transport")
        if (t == "" && class_of[d] == "relay" && value("relayhost") != "") t = "smtp:" value("relayhost")
        went[d] = normal(t, class_of[d])
        print d "\t" went[d] "\t" note_of > (out "/domains")
    }
    if (n_domains) close(out "/domains")
}
# normal TRANSPORT CLASS: as Maia's Domain Transport is written; note_of says
# what that leaves out.
function normal(t, class,    at, name, hop, what, bare) {
    note_of = ""
    if (t == "" || t == ":") {
        if (class == "relay") { note_of = "by its MX record"; return "" }
        if (class == "alias") { note_of = "addresses passed on to others"; return "" }
        return "here"
    }
    at = index(t, ":")
    name = at ? substr(t, 1, at - 1) : t
    hop = at ? substr(t, at + 1) : ""
    what = (name == "") ? "smtp" : (name in command) ? command[name] : name
    if (name ~ /^(error|discard|retry)$/) { note_of = "refused or thrown away"; return "" }
    if (what != "smtp" && what != "lmtp" && what != "relay") return "here"
    if (hop ~ /^unix:/ || hop ~ /^\//) return "here"
    sub(/^inet:/, "", hop)
    if (hop == "") { note_of = "by its MX record"; return "" }
    bare = hop; sub(/^\[/, "", bare); sub(/\].*$/, "", bare); if (hop !~ /^\[/) sub(/:[0-9a-z]*$/, "", bare)
    if (bare == "localhost" || bare ~ /^127\./ || bare == "::1") return "here"
    return (what == "lmtp" ? "lmtp:" : "smtp:") hop
}

# --- DNS blocklists ------------------------------------------------------------------------
# closed NAME: a list that is no more, and what became of it. Some of these
# answer every question with "listed", which refuses all mail.
function closed(name) {
    if (name ~ /(^|\.)(njabl|ahbl)\.org$/) return "closed, and answers that every server is listed: it would refuse all mail"
    if (name ~ /(^|\.)(dsbl\.org|ordb\.org|blitzed\.org|sorbs\.net|csma\.biz|inps\.de|emailbasura\.org|spamcannibal\.org|webiron\.net|megarbl\.net|orbitrbl\.com|rfc-ignorant\.org|dul\.ru)$/ || name == "ix.dnsbl.manitu.net")
        return "closed"
    if (name ~ /(^|\.)mail-abuse\.(org|com)$/) return "only for its customers"
    return ""
}
function blocklists(    names, n, i, w, m, k, zone, bare) {
    n = split("smtpd_client_restrictions smtpd_helo_restrictions smtpd_sender_restrictions smtpd_relay_restrictions smtpd_recipient_restrictions smtpd_data_restrictions maps_rbl_domains", names, " ")
    for (i = 1; i <= n; i++) {
        m = split(value(names[i]), w, /[ \t,]+/)
        for (k = 1; k <= m; k++) {
            if (w[k] != "reject_rbl_client" && w[k] != "reject_rbl" && names[i] != "maps_rbl_domains") continue
            zone = names[i] == "maps_rbl_domains" ? w[k] : w[++k]
            bare = tolower(zone); sub(/=.*$/, "", bare); sub(/\.$/, "", bare)
            if (bare == "" || (bare in asked)) continue
            asked[bare] = 1
            if (closed(bare) != "") gone[++n_gone] = bare
            else lists = lists (lists == "" ? "" : ", ") bare
        }
    }
}

# --- the list for people --------------------------------------------------------------------------------
# folded START TEXT REST: START before the first line, REST before the others
function folded(start, s, rest,    f, n, i, line, all, empty) {
    n = split(s, f, " "); line = start; empty = 1; all = ""
    for (i = 1; i <= n; i++) {
        if (!empty && length(line) + length(f[i]) + 1 > 78) { all = all line "\n"; line = rest; empty = 1 }
        line = line (empty ? "" : " ") f[i]
        empty = 0
    }
    return all line
}
function item(s) { print folded("  - ", s, "    ") > (out "/text"); said++ }
function text(    i, n, w, nets, name, more) {
    if (sql_maps != "" && n_domains) item("its lists of domains were in a database that it asked (" sql_maps "): this host's Postfix asks Maia's own, and needs that one no more")
    if (dotted_list != "") item("whole branches of names (" dotted_list "): Maia takes the exact names in its list of domains only. Add the ones in use there.")
    if (per_address != "") item("routes for single addresses (" per_address "): Maia has one for a domain only")
    if (lists != "") item("blocklists that were asked about each sending server: " lists)
    for (i = 1; i <= n_gone; i++) item("the blocklist " gone[i] ": leave it out. It is " closed(gone[i]) ".")
    n = split(value("mynetworks"), w, /[ \t,]+/)
    for (i = 1; i <= n; i++) if (w[i] != "" && w[i] !~ /^(127\.|\[?::1)/) nets = nets (nets == "" ? "" : ", ") w[i]
    if (nets != "") item("mynetworks: " nets " could send mail out through this host")
    if (value("relayhost") != "") item("relayhost " value("relayhost"))
    if (value("smtpd_tls_cert_file") != "") item("a TLS certificate, " value("smtpd_tls_cert_file") ", which is not in the export")
    if (listeners != "") item("more ports that took mail: " listeners)
    if (pipes != "") item("services of its own in master.cf: " pipes)
    for (i = 1; i <= n_unread; i++) item(unread[i])
    for (i = 1; i <= count; i++) {
        name = order[i]
        if (known(name)) continue
        more = more (more == "" ? "" : ", ") name
    }
    if (more != "") item("other settings of its own: " more)
    for (i = 1; i <= n_missing; i++) item("not among its maps: " missing[i])
}
# Settings said above, or that the installer has a value of its own for, or that
# are about where this host kept things
function known(name) {
    return name ~ /_(directory|path|command|owner|group)$/ \
        || name ~ /^(myhostname|mydomain|myorigin|mydestination|mynetworks|mynetworks_style|relay_domains|relayhost|transport_maps|virtual_mailbox_domains|virtual_alias_domains|content_filter|alias_maps|alias_database|biff|append_dot_mydomain|inet_interfaces|inet_protocols|compatibility_level|default_privs|debug_peer_level|debug_peer_list|debugger_command|unknown_local_recipient_reject_code|smtpd_tls_cert_file|smtpd_tls_key_file|readme_directory|html_directory)$/
}
