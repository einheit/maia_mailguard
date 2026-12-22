# web-packages.sh: the packages the web interface needs on FreeBSD: PHP 8.3
# and its modules, the PEAR modules (with Composer, and FreeBSD's packages of
# them), Smarty and HTML Purifier. Read by the
# FreeBSD installers, and by upgrade/maia-upgrade.sh when something the web
# interface needs is missing, after installer-lib.sh and with
# freebsd/scripts in PATH:
#
#   . ./freebsd/scripts/web-packages.sh
#   install_web_packages
#
# And what looks Apache's configuration over for the web interface, which
# the installers and the upgrade call: apache_checks, apache_other_alias and
# apache_answers, at the end.
#
# A link that is there already is left as it is.

install_web_packages() {
  stage "Installing the PHP modules"
  pkg install -y php83 php83-bcmath php83-ctype php83-filter php83-gd php83-iconv \
    php83-mbstring php83-mysqli php83-pdo php83-pdo_mysql \
    php83-pdo_pgsql php83-pdo_sqlite php83-pear php83-pear-Auth_SASL \
    php83-pear-Mail php83-pear-Mail_Mime php83-pear-Mail_mimeDecode \
    php83-pear-Math_BigInteger php83-pear-Net_POP3 \
    php83-pear-Net_SMTP php83-pear-Net_Socket php83-pear-Numbers_Roman \
    php83-pear-Numbers_Words php83-pear-Pager \
    php83-pgsql php83-phar php83-posix php83-session php83-simplexml php83-sockets \
    php83-sqlite3 php83-tokenizer php83-xml php83-zlib smarty3-php83

  # mcrypt, in a pkg call of its own: pkg installs nothing when one name of
  # a list is missing, and a missing mcrypt must not leave PHP uninstalled.
  # FreeBSD renamed the package from php83-pecl-mcrypt to php83-mcrypt in
  # November 2026; package sets from before that still have the old name.
  pkg install -y php83-mcrypt || pkg install -y php83-pecl-mcrypt || \
    warn "no mcrypt package found: Maia runs without it"

  # link Smarty
  [ -e /usr/local/share/php/Smarty ] || ln -s /usr/local/share/smarty3-php83/ /usr/local/share/php/Smarty

  # FreeBSD's packages of the PEAR modules, above, with Log 1.13.3 from
  # files/pear, without the network (pear_shipped, in installer-lib.sh), and
  # Maia's copies of Mail_mimeDecode and Net_IMAP (maia_copies): what the
  # web interface uses when Composer's modules are not there
  pear_shipped Log-1.13.3
  maia_copies /usr/local/share/pear
  supply-mcrypt.sh /usr/local/share/pear

  # the PEAR modules the web interface loads, with Composer, from
  # files/composer/composer.lock (composer_modules, in installer-lib.sh)
  stage "Installing the PEAR modules with Composer"
  composer_modules \
    || composer_fallback "FreeBSD's packages of the PEAR modules are used instead"

  # htmlpurifier -
  tar -C /var -xf files/htmlpurifier-4.18.0.tar.gz
  [ -e /var/htmlpurifier ] || ln -s /var/htmlpurifier-4.18.0 /var/htmlpurifier
  chown -R root:wheel /var/htmlpurifier*
}

# apache_checks [HTTPD_CONF]: Apache's configuration, looked over once the
# installer's files are in /usr/local/etc/apache24/Includes: httpd.conf has
# to read that folder (the line is there as the package comes), or neither
# PHP (php.conf) nor the web interface's address (maia.conf) is set up;
# Apache has to take the configuration (httpd -t); and no other Alias should
# name /maia. It warns, and changes nothing.
apache_checks() {
  _hc=${1:-/usr/local/etc/apache24/httpd.conf}
  _bad=0
  if ! grep -q -E '^[[:space:]]*Include(Optional)?[[:space:]]+"?(/usr/local/)?etc/apache24/Includes/\*\.conf"?[[:space:]]*$' "$_hc" 2>/dev/null; then
    warn "$_hc does not read Apache's Includes folder: the line"
    warn "  Include etc/apache24/Includes/*.conf"
    warn "is missing there, or commented out. PHP (php.conf) and Maia's address, /maia/"
    warn "(maia.conf), are set up in that folder: neither works without the line."
    warn "Put it back at the end of $_hc, then: service apache24 restart"
    _bad=1
  fi
  if [ -x /usr/local/sbin/httpd ] && ! _ht=$(/usr/local/sbin/httpd -t -f "$_hc" 2>&1); then
    warn "Apache does not take its configuration (httpd -t), and will not start with it:"
    echo "$_ht" | grep -v '^AH00558' | tail -n 5 | sed 's/^/  /'
    _bad=1
  fi
  _oa=$(apache_other_alias)
  if [ -n "$_oa" ] && [ -f /usr/local/etc/apache24/Includes/maia.conf ]; then
    warn "/maia is an Alias in $(echo $_oa) too, beside Includes/maia.conf: the"
    warn "one Apache reads first counts. Leave one of them."
    _bad=1
  fi
  return "$_bad"
}

# apache_other_alias: the files of Apache's configuration, other than the
# installer's Includes/maia.conf, that have an Alias for /maia
apache_other_alias() {
  grep -l -i -E '^[[:space:]]*Alias[[:space:]]+"?/maia/?"?[[:space:]]' \
    /usr/local/etc/apache24/httpd.conf /usr/local/etc/apache24/Includes/*.conf 2>/dev/null \
    | grep -v -x /usr/local/etc/apache24/Includes/maia.conf || true
}

# apache_answers: once the services are started, the web interface's login
# page fetched from this host, when Apache is set to start: a virtual host,
# a redirect or a rewrite of the site's own can be in its way, which only a
# request shows. It warns, and changes nothing.
apache_answers() {
  grep -q -i '^apache24_enable="*yes' /etc/rc.conf 2>/dev/null || return 0
  _n=0
  until fetch -q -o - http://127.0.0.1/maia/login.php 2>/dev/null | grep -q 'id="loginform"'; do
    if [ "$_n" -ge 15 ]; then
      warn "http://127.0.0.1/maia/login.php, fetched from this host, is not Maia's login"
      warn "page: $(fetch -q -o /dev/null http://127.0.0.1/maia/login.php 2>&1 | tail -n 1)"
      warn "If Apache answers at another address or port here, try http://HOST/maia/ in a"
      warn "browser. Else a redirect, a rewrite or a virtual host of this site's own may"
      warn "be in its way: Maia's are in /usr/local/etc/apache24/Includes (maia.conf, php.conf)"
      return 1
    fi
    sleep 1
    _n=$((_n + 1))
  done
  return 0
}
