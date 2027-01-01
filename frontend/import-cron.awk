# import-cron.awk: whether, and when, an old host of Maia's sent the mail that
# people get from its maintenance jobs, for ./install --import.
#
#   awk -f frontend/import-cron.awk EXPORT/cron
#
# EXPORT/cron is maia-export's: "on" or "off", the file, the line of it. Prints
# "digests=on|off" and "reminders=TIME|off", TIME being a crontab's five fields.
# A host where neither was ever set up says off for both. (From
# maiamailguard-docker's setup/import-cron.awk.)
BEGIN { FS = "\t"; digests = "off"; reminders = "off" }
# time_of LINE: its first five fields, or those that @daily and the like stand
# for; "" when it has none
function time_of(line,    f, n, i, t) {
    n = split(line, f, /[ \t]+/)
    if (f[1] == "@hourly") return "9 * * * *"
    if (f[1] == "@daily" || f[1] == "@midnight") return "9 21 * * *"
    if (f[1] == "@weekly") return "9 21 * * 1"
    if (f[1] == "@monthly") return "9 21 1 * *"
    if (n < 6) return ""
    for (i = 1; i <= 5; i++) {
        if (f[i] !~ /^[0-9*]/ && !(i >= 4 && f[i] ~ /^[A-Za-z]/)) return ""
        if (f[i] !~ /^[A-Za-z0-9*,\/-]+$/) return ""
        t = t (i > 1 ? " " : "") f[i]
    }
    return t
}
{
    line = $0; sub(/^[^\t]*\t[^\t]*\t/, "", line)
    # A script of the site's own: the line before this one started it.
    inner = ($2 ~ /, which it runs$/)
    if (!inner) outer = time_of(line)
    if ($1 != "on") next
    t = inner ? outer : time_of(line)
    if ($2 ~ /cron\.daily\//) t = "9 21 * * *"
    if ($2 ~ /cron\.weekly\//) t = "9 21 * * 1"
    # (Maia 1.0.0 wrote _ for -)
    gsub(/_/, "-", line)
    if (index(line, "send-quarantine-digests")) digests = "on"
    if (index(line, "send-quarantine-reminders") && reminders == "off") reminders = t == "" ? "9 21 * * 1" : t
}
END { print "digests=" digests; print "reminders=" reminders }
