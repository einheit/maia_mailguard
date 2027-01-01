# firewall.sh: the ports that the network has to reach on this host for Maia
# to work, and the firewall, if any, that may be in their way. Read from the
# top of the source tree, after installer-lib.sh, by the installers, which end
# with firewall_summary, by the upgrade, which names those that are closed
# (firewall_left in upgrade/left.sh), and by ./install --check
# (upgrade/check.sh).
#
# The installers turn no firewall on, and change no rules but firewalld's,
# where that runs already (the RHEL family has it): it is told the services it
# is to let in, which closes nothing. Any other firewall is the host's own. A
# wrong rule in one, or one that is turned on without a rule for the SSH port
# in use, locks its administrator out: so the ports are said, where they
# cannot be missed, with how to open them.

# fw_ports MX WEB MAILBOXES (1 or 0 each): the ports, a line for each:
# PORT|SERVICE|WHAT, SERVICE as firewalld names it
fw_ports() {
  [ "$1" = 0 ] || echo "25|smtp|mail from other mail servers"
  if [ "$2" != 0 ]; then
    echo "80|http|the web interface"
    if [ "${web_scheme:-}" = https ]; then echo "443|https|the web interface with HTTPS"
    else echo "443|https|the web interface with HTTPS, once that is set up"; fi
  fi
  if [ "$3" = 1 ]; then
    echo "587|smtp-submission|mail that mail programs send"
    echo "465|smtps|mail that mail programs send, with TLS from the start"
    echo "143|imap|mail programs reading their mail, with IMAP"
    echo "993|imaps|mail programs reading their mail, with IMAP and TLS"
    echo "110|pop3|mail programs reading their mail, with POP3"
    echo "995|pop3s|mail programs reading their mail, with POP3 and TLS"
  fi
  return 0
}
# fw_list FIELD SEPARATOR: that field (1 the port, 2 the service) of each line
# read, with SEPARATOR between them
fw_list() { cut -d '|' -f "$1" | awk -v s="$2" '{ l = l (NR == 1 ? "" : s) $0 } END { print l }'; }

# fw_answers PORT: something listens there on this host
fw_answers() {
  perl -MIO::Socket::INET -e 'exit(IO::Socket::INET->new(PeerAddr => "127.0.0.1", PeerPort => $ARGV[0], Timeout => 5) ? 0 : 1)' "$1" 2>/dev/null
}

# fw_what: the firewall of this host that this knows of:
#   firewalld      runs
#   firewalld-boot is off now, and set to start at boot
#   firewalld-off  is installed, and off
#   ufw, ufw-off   the same (Debian, Ubuntu, Arch)
#   pf, npf, ipfw  is on (FreeBSD, OpenBSD, NetBSD)
#   none
fw_what() {
  case "$(uname -s)" in
  Linux)
    if command -v firewall-cmd >/dev/null 2>&1; then
      if firewall-cmd --state >/dev/null 2>&1; then echo firewalld; return 0; fi
      if systemctl -q is-enabled firewalld 2>/dev/null; then echo firewalld-boot; return 0; fi
    fi
    if command -v ufw >/dev/null 2>&1; then
      if LC_ALL=C ufw status 2>/dev/null | grep -q '^Status: active'; then echo ufw; return 0; fi
      if ! command -v firewall-cmd >/dev/null 2>&1; then echo ufw-off; return 0; fi
    fi
    if command -v firewall-cmd >/dev/null 2>&1; then echo firewalld-off; else echo none; fi
    ;;
  NetBSD)
    if /etc/rc.d/npf status 2>/dev/null | grep -q -i 'filtering:[[:space:]]*active'; then echo npf; else echo none; fi
    ;;
  *)
    if pfctl -s info 2>/dev/null | grep -q '^Status: Enabled'; then echo pf
    elif [ "$(sysctl -n net.inet.ip.fw.enable 2>/dev/null)" = 1 ]; then echo ipfw
    else echo none; fi
    ;;
  esac
}

# fw_lets WHAT PORT SERVICE: the firewall WHAT lets it in, as far as its own
# rules by name or number say. Status 2 where this cannot tell.
fw_lets() {
  case "$1" in
  firewalld | firewalld-boot)
    if [ "$1" = firewalld ]; then
      _fc=firewall-cmd
      # (a line for each zone, and what is in it set in under it)
      _fz="$(firewall-cmd --get-active-zones 2>/dev/null | sed -n 's/^\([^[:space:]][^[:space:]]*\).*/\1/p') $(firewall-cmd --get-default-zone 2>/dev/null)"
    else
      _fc=firewall-offline-cmd
      _fz=$(firewall-offline-cmd --get-default-zone 2>/dev/null)
    fi
    for _z in $_fz; do
      if $_fc --zone="$_z" --query-service="$3" >/dev/null 2>&1; then return 0; fi
      if $_fc --zone="$_z" --query-port="$2/tcp" >/dev/null 2>&1; then return 0; fi
      if $_fc --zone="$_z" --list-all 2>/dev/null | grep -q '^[[:space:]]*target: ACCEPT'; then return 0; fi
    done
    return 1
    ;;
  ufw)
    LC_ALL=C ufw status verbose 2>/dev/null | grep -q '^Default: allow (incoming)' && return 0
    # (by its number, alone or among others; or by the name of a program's
    # profile, whose ports ufw gives)
    _fu=$(LC_ALL=C ufw status 2>/dev/null | awk '/^--/ { on = 1; next } on && /ALLOW|LIMIT/ { sub(/[[:space:]][[:space:]].*/, ""); sub(/ \(v6\)$/, ""); print }' | sort -u)
    echo "$_fu" | tr ',' '\n' | sed 's|/tcp$||' | grep -q -x -e "$2" -e Anywhere && return 0
    echo "$_fu" | grep '^[A-Z]' | while IFS= read -r _fa; do
      if LC_ALL=C ufw app info "$_fa" 2>/dev/null | sed -n '/^Ports\{0,1\}:/,$p' | tr -c '0-9/a-z\n' '\n' | sed 's|/tcp$||' | grep -q -x "$2"; then echo yes; fi
    done | grep -q yes && return 0
    return 1
    ;;
  esac
  return 2
}

# fw_how WHAT PORTS-FILE: how the ports in that file are opened in it, as
# commands or the line to add, one a line
fw_how() {
  _pt=$(fw_list 1 " " <"$2")
  _sv=$(fw_list 2 " " <"$2")
  case "$1" in
  firewalld)
    echo "firewall-cmd --permanent$(for _s in $_sv; do printf ' --add-service=%s' "$_s"; done)"
    echo "firewall-cmd$(for _s in $_sv; do printf ' --add-service=%s' "$_s"; done)"
    ;;
  firewalld-*) echo "firewall-offline-cmd$(for _s in $_sv; do printf ' --add-service=%s' "$_s"; done)" ;;
  ufw*) for _p in $_pt; do echo "ufw allow $_p/tcp"; done ;;
  pf) echo "pass in proto tcp to port { $_pt }" ;;
  npf) echo "pass stateful in final proto tcp to \$ext_if port { $(echo "$_pt" | sed 's/ /, /g') }" ;;
  ipfw) echo "ipfw add allow tcp from any to me $(echo "$_pt" | tr ' ' ',') in setup keep-state" ;;
  esac
}

# fw_how_lines WHAT PORTS-FILE: the same, set in; a long command goes on in the
# next line, as a shell takes it
fw_how_lines() {
  fw_how "$1" "$2" | fold -s -w 66 | awk '{ l = $0; sub(/ $/, " \\", l); print (c ? "      " : "  ") l; c = (l ~ /\\$/) }'
}

# fw_open PORTS-FILE: firewalld, which runs, lets them in, now and from the
# next boot on
fw_open() {
  while IFS='|' read -r _p _s _w; do
    if fw_lets firewalld "$_p" "$_s"; then continue; fi
    { firewall-cmd --permanent --add-service="$_s" && firewall-cmd --add-service="$_s"; } >/dev/null 2>&1 </dev/null
  done <"$1"
  return 0
}

# fw_here MX WEB MAILBOXES FOLDER: for a host that is set up already: the ports
# that its parts are reached on, in FOLDER/ports, a line each as fw_ports has
# them (but for 25 and 80, only those that something here answers on: the web
# interface may have no HTTPS, or nothing else); the ones of them that its
# firewall lets in, in FOLDER/in, and those that it does not, in FOLDER/out, as
# far as this can tell. $fw_kind is the firewall (fw_what).
fw_here() {
  fw_kind=none
  : >"$4/ports"; : >"$4/in"; : >"$4/out"
  fw_ports "$1" "$2" "$3" >"$4/ports0"
  [ -s "$4/ports0" ] || return 0
  if fw_answers 443; then _tls=1; else _tls=0; fi
  while IFS='|' read -r _p _s _w <&4; do
    case "$_p" in
    25) ;;
    80) [ "$_tls" = 0 ] || fw_answers 80 || continue ;;
    *) fw_answers "$_p" || continue ;;
    esac
    echo "$_p|$_s|${_w%, once that is set up}" >>"$4/ports"
  done 4<"$4/ports0"
  [ -s "$4/ports" ] || return 0
  fw_kind=$(fw_what)
  case "$fw_kind" in
  firewalld | firewalld-boot | ufw) ;;
  *) return 0 ;;
  esac
  while IFS='|' read -r _p _s _w <&4; do
    # (the web interface with HTTPS alone is as good)
    if fw_lets "$fw_kind" "$_p" "$_s" || { [ "$_p$_tls" = 801 ] && fw_lets "$fw_kind" 443 https; }; then
      echo "$_p|$_s|$_w" >>"$4/in"
    else
      echo "$_p|$_s|$_w" >>"$4/out"
    fi
  done 4<"$4/ports"
  return 0
}

# firewall_summary: for the installers, near their end. Where firewalld runs,
# it is told to let the ports of this host's parts in; elsewhere they are
# said, and that they are left to whoever runs this host.
firewall_summary() {
  _mx=0; _wb=0; _mb=0
  has_part scan && _mx=1
  has_part web && _wb=1
  [ "$_mx" = 1 ] && [ "$(delivery)" = local ] && _mb=1
  _fp=$(mktemp /tmp/maia-ports.XXXXXX) || return 0
  fw_ports "$_mx" "$_wb" "$_mb" >"$_fp"
  if [ ! -s "$_fp" ]; then rm -f "$_fp"; return 0; fi
  _fw=$(fw_what)
  [ "$_fw" != firewalld ] || fw_open "$_fp"
  # (those that it does not let in, as far as this can tell)
  while IFS='|' read -r _p _s _w; do
    fw_lets "$_fw" "$_p" "$_s" </dev/null || echo "$_p|$_s|$_w"
  done <"$_fp" >"$_fp.out"
  if [ ! -s "$_fp.out" ]; then
    stage "The firewall"
    ok "${_fw%-boot} on this host lets in what Maia needs: ports $(fw_list 1 ", " <"$_fp")"
    echo "A firewall in front of this host (a router's, a cloud provider's) has to let"
    echo "them in too: that one is yours to change."
    rm -f "$_fp" "$_fp.out"
    return 0
  fi
  {
    printf '%sOPEN THESE PORTS YOURSELF: the installer has not done it%s\n' "$c_bold" "$c_off"
    echo
    echo "Maia works only when the network can reach this host on them:"
    echo
    while IFS='|' read -r _p _s _w; do printf '  %3s/tcp   %s\n' "$_p" "$_w"; done <"$_fp"
    echo
    echo "Out of caution, the installer did not touch this host's firewall, and"
    echo "turned none on: a mistake there can lock you out of the host. Open them"
    echo "in the firewall here, if there is one, and in any in front of it (a"
    echo "router's, a cloud provider's security group)."
    echo
    case "$_fw" in
    firewalld) echo "firewalld runs here, and could not be told to let them in. By hand:" ;;
    firewalld-boot)
      echo "firewalld is off here now, but STARTS WITH THE NEXT BOOT, and closes"
      echo "these ports then. Before that:"
      ;;
    firewalld-off) echo "firewalld is installed here, and off. Before you turn it on:" ;;
    ufw) echo "ufw is on here:" ;;
    ufw-off) echo "ufw is installed here, and off. Before you turn it on:" ;;
    pf)
      echo "pf is on here. Its rules, in /etc/pf.conf, have to let them in, as this"
      echo "line does (then: pfctl -f /etc/pf.conf):"
      ;;
    npf)
      echo "npf is on here. Its rules, in /etc/npf.conf, have to let them in, as"
      echo "this line does (then: npfctl reload):"
      ;;
    ipfw) echo "ipfw is on here. Its rules have to let them in, as this one does:" ;;
    *) echo "No firewall that the installer knows of is on here now." ;;
    esac
    if [ "$_fw" != none ]; then
      echo
      fw_how_lines "$_fw" "$_fp.out"
    fi
    case "$_fw" in
    firewalld-* | ufw-off)
      echo
      echo "And see that it lets your SSH in, on the port you use, before it starts."
      ;;
    esac
  } | banner
  rm -f "$_fp" "$_fp.out"
}

# selinux_summary: for the RHEL family's installers, which make SELinux
# permissive (setenforce 0): that lasts until the next boot
selinux_summary() {
  command -v getenforce >/dev/null 2>&1 || return 0
  [ "$(getenforce 2>/dev/null)" != Disabled ] || return 0
  grep -q '^SELINUX=enforcing' /etc/selinux/config 2>/dev/null || return 0
  {
    printf '%sSELinux ENFORCES AGAIN AFTER THE NEXT BOOT%s\n' "$c_bold" "$c_off"
    echo
    echo "The installer made it permissive, which lasts until then. Maia brings no"
    echo "SELinux policy of its own: when it enforces, it may keep maiad, clamd or"
    echo "the web interface from working. Before this host is started again, either"
    echo "keep it permissive, with this line in /etc/selinux/config:"
    echo
    echo "  SELINUX=permissive"
    echo
    echo "or write a local policy for what is refused, for which"
    echo "linux/extras/fix-selinux-alerts.pl, in the source tree, helps."
  } | banner
}
