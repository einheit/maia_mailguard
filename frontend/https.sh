# https.sh: HTTPS for the web interface, on port 443 of the web server that the
# installer set up. Read by the installers, from the top of the source tree,
# after installer-lib.sh and frontend/firewall.sh, once Postfix is set up and
# the web server runs:
#
#   https_setup      sets it up, and sets web_scheme to https or http
#   https_summary    says so, with the certificate, among the last words
#
# The certificate is the one for mail (tls_setup, installer-lib.sh): Maia's own
# in its configuration folder's tls/, signed by itself until a real one takes
# its place; what TLS_CERT and TLS_KEY in installer.tmpl name; or Postfix's,
# where the host has one of its own. So one certificate, put in one place, does
# for all of them.
#
# The settings go in a file of their own, https_file; the web server's
# configuration is not changed but for what reads it. http://HOST/maia/ stays,
# as browsers do not trust a certificate that is signed by itself: the file has
# the lines that send everyone on to https, to be turned on once there is a
# real one.
#
# A web server that has HTTPS already, by settings that are not Maia's, is left
# as it is. WEB_HTTPS=no in installer.tmpl leaves all of this out.
web_scheme=http
https_is=
https_mark="# Written by Maia's installer (frontend/https.sh)"

# https_os: which web server this is, by its settings' layout
https_os() {
  case "$(uname -s)" in
  FreeBSD) echo freebsd ;;
  OpenBSD) echo openbsd ;;
  NetBSD) echo netbsd ;;
  *)
    if [ -d /etc/apache2/sites-available ]; then echo debian
    elif command -v pacman >/dev/null 2>&1; then echo arch
    else echo rhel; fi
    ;;
  esac
}
# https_paths: https_file, and how the web server is checked and restarted
# (https_again: as it is said; https_go, below: as it is done here)
https_paths() {
  https_on=$(https_os)
  case "$https_on" in
  debian) https_file=/etc/apache2/sites-available/maia-ssl.conf; https_test="apache2ctl configtest"; https_again="systemctl restart apache2" ;;
  rhel) https_file=/etc/httpd/conf.d/maia-ssl.conf; https_test="httpd -t"; https_again="systemctl restart httpd" ;;
  arch) https_file=/etc/httpd/conf/conf.d/maia-ssl.conf; https_test="httpd -t"; https_again="systemctl restart httpd" ;;
  freebsd) https_file=/usr/local/etc/apache24/Includes/maia-ssl.conf; https_test="/usr/local/sbin/httpd -t"; https_again="service apache24 restart" ;;
  netbsd) https_file=/usr/pkg/etc/httpd/maia-ssl.conf; https_test="/usr/pkg/sbin/httpd -t"; https_again="/etc/rc.d/apache restart" ;;
  openbsd) https_file=/etc/httpd-maia-https.conf; https_test="httpd -n"; https_again="rcctl restart httpd" ;;
  esac
}
# https_unit NAME: restarts Apache, the service NAME of systemd's, and shows
# why when it does not start
https_unit() {
  # (systemd refuses a service that was started five times in ten seconds)
  systemctl reset-failed "$1" >/dev/null 2>&1
  systemctl restart "$1" && return 0
  journalctl --no-pager -q -o cat -u "$1" -n 12 2>/dev/null | grep -e 'AH[0-9]' -e '[Ee]rror' | tail -n 3
  return 1
}
# https_apache: restarts Debian's and Ubuntu's Apache. It is systemd's service:
# "apachectl restart" starts one that does not run (after rescue mode, or in a
# container that starts no services) without systemd, which then says that it is
# not there, and cannot start its own beside it. One that runs like that is
# stopped first.
https_apache() {
  _hp=/run/apache2/apache2.pid
  if [ ! -d /run/systemd/system ]; then
    # (one that was started a moment ago is known by this file: without it, a
    # second one is started beside it, and fails)
    _w=0
    until [ -s "$_hp" ] || ! pgrep -x apache2 >/dev/null 2>&1 || [ "$_w" -ge 15 ]; do sleep 1; _w=$((_w + 1)); done
    apache2ctl restart
    return
  fi
  if ! systemctl is-active -q apache2 2>/dev/null && pgrep -x apache2 >/dev/null 2>&1; then
    apache2ctl stop >/dev/null 2>&1
    _w=0
    while pgrep -x apache2 >/dev/null 2>&1 && [ "$_w" -lt 30 ]; do sleep 1; _w=$((_w + 1)); done
  fi
  https_unit apache2
}
# https_go: restarts the web server, and shows why when it does not start
https_go() {
  case "$https_on" in
  debian) https_apache ;;
  rhel | arch) https_unit httpd ;;
  freebsd | netbsd)
    # (it was started a moment ago, and its rc.d script knows it by this file:
    # without it, a second one is started beside the first, and fails)
    _w=0
    until [ -s /var/run/httpd.pid ] || [ "$_w" -ge 15 ]; do sleep 1; _w=$((_w + 1)); done
    # (--foreground: FreeBSD's timeout otherwise waits for the daemon that
    # was started as well, and ends it when the time is up)
    timeout --foreground 120 $https_again
    ;;
  *) timeout --foreground 120 $https_again ;;
  esac
}
# https_why FILE: why the web server does not start, or has no HTTPS: what
# its restart said, in FILE, and what its error logs have since. (Apache's
# word on the host's name, AH00557 and AH00558, is no reason.)
https_why() {
  grep -v -e AH00557 -e AH00558 -e 'sanity check' "$1" | head -n 5
  for _l in /var/log/apache2/error.log /var/log/httpd/error_log /var/log/httpd/ssl_error_log /var/log/httpd-error.log; do
    if [ ! -f "$_l" ] || [ "$1.before" -nt "$_l" ]; then continue; fi
    tail -n 12 "$_l" | grep -E '[:[](emerg|alert|crit|error)\]' | grep -v -e AH00557 -e AH00558 | tail -n 3
  done
}
# https_modules: LoadModule lines for the modules that are not loaded yet
https_modules() {
  for _m in socache_shmcb ssl; do
    echo "<IfModule !${_m}_module>"
    echo "    LoadModule ${_m}_module $1/mod_$_m.so"
    echo "</IfModule>"
  done
}
# https_conf NAME: the settings, for the web interface's NAME
https_conf() {
  echo "$https_mark"
  echo "# HTTPS for this web server, and so for Maia Mailguard at"
  echo "# https://$1/maia/."
  echo "#"
  echo "# The certificate and its key are those of Postfix and Dovecot. To have"
  echo "# others here, change the two paths, and restart the web server:"
  echo "#   $https_again"
  if [ "$https_on" = openbsd ]; then
    cat <<OPENBSD
#
# /etc/httpd.conf reads this file, by the line
#   include "$https_file"

server "maia-https" {
	listen on * tls port 443
	tls {
		certificate "$(tls_cert)"
		key "$(tls_key)"
	}

	location "/maia/*.php" {
		root "/"
		fastcgi socket "/run/php-fpm.sock"
	}
	location "/maia/*" {
		root "/"
		directory index "index.php"
	}
}

# To send everyone who comes by http on to https, once there is a certificate
# that browsers trust, put this in the server of /etc/httpd.conf that listens on
# port 80, before its other locations:
#
#	location match "^/maia/" {
#		block return 301 "https://\$HTTP_HOST\$REQUEST_URI"
#	}
OPENBSD
    return 0
  fi
  echo
  case "$https_on" in
  arch) https_modules modules ;;
  freebsd) https_modules libexec/apache24 ;;
  netbsd) https_modules lib/httpd ;;
  esac
  # (Debian's ports.conf and mod_ssl's own ssl.conf of the RHEL family listen)
  case "$https_on" in arch | freebsd | netbsd) echo "Listen 443" ;; esac
  # (nor have these a cache of TLS sessions of their own)
  case "$https_on" in
  arch) echo 'SSLSessionCache "shmcb:/run/httpd/ssl_scache(512000)"' ;;
  freebsd | netbsd) echo 'SSLSessionCache "shmcb:/var/run/ssl_scache(512000)"' ;;
  esac
  echo
  echo "<VirtualHost _default_:443>"
  echo "    ServerName $1"
  [ "$https_on" != debian ] || echo "    DocumentRoot /var/www/html"
  echo "    SSLEngine on"
  echo "    SSLProtocol all -SSLv3 -TLSv1 -TLSv1.1"
  # (the system's own choice of ciphers: update-crypto-policies)
  [ "$https_on" != rhel ] || echo "    SSLCipherSuite PROFILE=SYSTEM"
  echo "    SSLCertificateFile \"$(tls_cert)\""
  echo "    SSLCertificateKeyFile \"$(tls_key)\""
  echo "</VirtualHost>"
  cat <<REDIRECT

# To send everyone who comes by http on to https, once there is a certificate
# that browsers trust, take the # away from these five lines:
#<LocationMatch "^/maia(/|\$)">
#    <If "%{HTTPS} != 'on'">
#        RedirectMatch permanent "^/maia(.*)\$" "https://$1/maia\$1"
#    </If>
#</LocationMatch>
REDIRECT
}
# https_answers: port 443 of this host answers with TLS. (A port that is open is
# not enough: Debian's Apache listens there as soon as mod_ssl is on, and
# speaks plain http when no site has HTTPS. For 10 seconds at most: openssl
# waits for ever on a server that takes the connection and says nothing, as
# OpenBSD's httpd can while it restarts.)
https_answers() {
  timeout 10 openssl s_client -connect 127.0.0.1:443 </dev/null 2>/dev/null | grep -q 'BEGIN CERTIFICATE'
}
# https_stock: what answers there is mod_ssl as the RHEL family's package has
# it, with a certificate that it made itself: no settings of the site's own
https_stock() {
  [ "$https_on" = rhel ] && rpm -q mod_ssl >/dev/null 2>&1 || return 1
  rpm -V mod_ssl 2>/dev/null | grep -q 'conf\.d/ssl\.conf' && return 1
  ! grep -l -i '^[[:space:]]*SSLEngine[[:space:]]*on' /etc/httpd/conf/httpd.conf /etc/httpd/conf.d/*.conf 2>/dev/null \
    | grep -v '/conf\.d/ssl\.conf$' | grep -q .
}
# https_ours: the settings in https_file are Maia's
https_ours() { [ -f "$https_file" ] && grep -q "^$https_mark" "$https_file"; }
# https_off: they go again
https_off() {
  case "$https_on" in
  debian)
    a2dissite -q maia-ssl >/dev/null 2>&1
    # (nothing else has HTTPS: port 443 closes again)
    grep -r -q -s '^[[:space:]]*SSLEngine[[:space:]]*[Oo]n' /etc/apache2/sites-enabled/ /etc/apache2/conf-enabled/ \
      || a2dismod -q ssl >/dev/null 2>&1
    ;;
  netbsd) https_include /usr/pkg/etc/httpd/httpd.conf "" ;;
  openbsd) https_include /etc/httpd.conf "" ;;
  # (its ssl.conf would stay in the way)
  rhel) [ "${_hi:-0}" = 0 ] || yum remove -y mod_ssl >/dev/null 2>&1 ;;
  esac
  rm -f "$https_file"
}
# https_include CONF LINE: LINE is the last of CONF, with nothing left of the
# one of before; or, with none, it goes
https_include() {
  [ -f "$1" ] || return 0
  grep -v -e '^Include etc/httpd/maia-ssl\.conf$' -e '^include "/etc/httpd-maia-https\.conf"$' "$1" >"$1.maia-new"
  [ -z "$2" ] || echo "$2" >>"$1.maia-new"
  cmp -s "$1.maia-new" "$1" || cat "$1.maia-new" >"$1"
  rm -f "$1.maia-new"
}

https_setup() {
  web_scheme=http; https_is=
  has_part web || return 0
  stage "HTTPS for the web interface"
  https_paths
  if [ "$(tmpl WEB_HTTPS)" = no ]; then
    https_is=no
    echo "It is left out (WEB_HTTPS=no in installer.tmpl): the web interface has http alone."
    return 0
  fi
  if ! https_ours && https_answers && ! https_stock; then
    https_is=own
    web_scheme=https
    ok "this host's web server has HTTPS already, by settings of its own: they are left as they are"
    return 0
  fi
  # Postfix's certificate, where the host has one of its own
  _hp=$(pf_postconf_path)
  _hc=
  [ -z "$_hp" ] || _hc=$(pf_own_cert "$_hp")
  case "$_hc" in
  "" | chain\ *) ;;
  *)
    maia_tls_cert=$(echo "$_hc" | sed -n 1p)
    maia_tls_key=$(echo "$_hc" | sed -n 2p)
    # (one file can hold both)
    [ -n "$maia_tls_key" ] || maia_tls_key=$maia_tls_cert
    ;;
  esac
  if ! tls_setup; then
    https_is=failed
    fail "the web interface has no HTTPS, for want of a certificate: http alone"
    return 0
  fi
  _hn=$(tmpl WEBSRV)
  [ -n "$_hn" ] || _hn=$(tmpl FQDN)
  _he=$(mktemp /tmp/maia-https.XXXXXX) || return 0
  _hi=0
  # what it takes, by system
  case "$https_on" in
  debian) a2enmod -q ssl >"$_he" 2>&1 ;;
  rhel)
    if ! rpm -q mod_ssl >/dev/null 2>&1; then yum install -y mod_ssl && _hi=1; fi
    # (the certificate that mod_ssl's own ssl.conf names: this makes it, as
    # httpd's next start would)
    [ -s /etc/pki/tls/certs/localhost.crt ] || systemctl start httpd-init.service >/dev/null 2>&1
    ;;
  esac
  https_conf "$_hn" >"$https_file"
  chmod 644 "$https_file"
  case "$https_on" in
  debian) a2ensite -q maia-ssl >>"$_he" 2>&1 ;;
  arch)
    mkdir -p /etc/httpd/conf/conf.d
    grep -q '^[[:space:]]*IncludeOptional[[:space:]]*conf/conf\.d/\*\.conf' /etc/httpd/conf/httpd.conf \
      || echo 'IncludeOptional conf/conf.d/*.conf' >>/etc/httpd/conf/httpd.conf
    ;;
  netbsd) https_include /usr/pkg/etc/httpd/httpd.conf 'Include etc/httpd/maia-ssl.conf' ;;
  openbsd) https_include /etc/httpd.conf 'include "/etc/httpd-maia-https.conf"' ;;
  esac
  _hg=0
  touch "$_he.before"
  if $https_test >"$_he" 2>&1 </dev/null; then
    https_go >"$_he" 2>&1 </dev/null
    _n=0
    until https_answers || [ "$_n" -ge 20 ]; do sleep 1; _n=$((_n + 1)); done
    https_answers && _hg=1
  fi
  if [ "$_hg" = 1 ]; then
    https_is=maia
    web_scheme=https
    ok "https://$_hn/maia/ is there, beside http ($https_file)"
  else
    # (the web server has to work without it, as before)
    https_is=failed
    fail "HTTPS could not be set up, and the web interface has http alone:"
    https_why "$_he" | sed 's/^/  /'
    cp "$https_file" "$https_file.failed"
    https_off
    https_go >/dev/null 2>&1 </dev/null
    echo "The settings that did not work are in $https_file.failed."
  fi
  rm -f "$_he" "$_he.before"
  return 0
}

https_summary() {
  has_part web || return 0
  _hn=$(tmpl WEBSRV)
  [ -n "$_hn" ] || _hn=$(tmpl FQDN)
  case "$https_is" in
  maia)
    stage "HTTPS for the web interface"
    echo "Passwords are typed there: use https://$_hn/maia/. http works too."
    if [ "$(delivery)" = local ] && has_part scan; then
      echo "Its certificate is the one for mail, above: put a real one in that place, and"
      echo "restart the web server, too: $https_again"
      ! tls_self_signed || echo "Until then, browsers do not trust it unless you say so."
      echo "$https_file has the lines that send everyone"
      echo "who comes by http on to https, for then."
      return 0
    fi
    if tls_self_signed; then
      echo "Its certificate is signed by itself, and browsers do not trust it until you"
      echo "say so. Put one for $_hn from a certificate authority"
      echo "(Let's Encrypt, for one), and its key, here:"
    else
      echo "Its certificate and key:"
    fi
    echo "  certificate: $(tls_cert)"
    echo "  key:         $(tls_key)"
    echo "and restart the web server: $https_again"
    echo "$https_file has the paths, and the lines that"
    echo "send everyone who comes by http on to https."
    ;;
  own)
    stage "HTTPS for the web interface"
    echo "This host's web server had HTTPS already: it is as it was. See that it serves"
    echo "https://$_hn/maia/, as the passwords are typed there."
    ;;
  failed)
    stage "HTTPS for the web interface"
    echo "It could not be set up (above): passwords go to http://$_hn/maia/"
    echo "as they are typed, for anyone on the way to read."
    ;;
  esac
  return 0
}
