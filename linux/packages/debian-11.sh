# debian-11.sh: the packages installers/debian-11.sh installs, moved here from
# it so that upgrade/maia-upgrade.sh can install them too, when something
# this version needs is missing on a host it upgrades. A link that is
# there already is left as it is.
#
#   install_scanner_packages   the Perl modules maiad and the scripts need
#   install_web_packages       PHP, its modules, Smarty, the PEAR modules and
#                              HTML Purifier, for the web interface
#
# Read from the top of the source tree, after installer-lib.sh, with
# linux/scripts in PATH.

install_scanner_packages() {
  stage "Installing packages"
  apt-get install -y make gcc patch
  apt-get install -y curl wget telnet
  #
  apt-get install -y file
  apt-get install -y libarchive-zip-perl
  apt-get install -y libconvert-tnef-perl
  apt-get install -y libconvert-uulib-perl
  apt-get install -y libcrypt-openssl-rsa-perl
  apt-get install -y libdata-uuid-perl
  apt-get install -y libdbd-mysql-perl libdbd-pg-perl
  apt-get install -y libdbi-perl
  apt-get install -y libdigest-sha-perl
  apt-get install -y libencode-detect-perl
  apt-get install -y libforks-perl
  apt-get install -y libmail-dkim-perl
  apt-get install -y libnet-cidr-lite-perl
  apt-get install -y libnet-ldap-perl
  apt-get install -y libnet-server-perl
  apt-get install -y libtemplate-perl
  apt-get install -y libtext-csv-perl
  apt-get install -y libunix-syslog-perl
  # for SpamAssassin's optional RelayCountry plugin, which reads MaxMind's
  # GeoIP2 (GeoLite2) databases with it
  apt-get install -y libgeoip2-perl
  apt-get install -y razor
  apt-get install -y libmail-spf-perl
  apt-get install -y spamassassin
  stage "Installing Perl modules from CPAN"
  #
  #
  # non-interactive cpan installs
  #

  apt-get install -y cpanminus

  cpanm Digest::SHA1
  cpanm IP::Country::Fast
  cpanm LWP
  cpanm Net::LDAP::LDIF
  cpanm Crypt::Blowfish
  #cpanm Razor2::Client::Agent
}

install_web_packages() {
  stage "Installing the PHP modules"
  apt-get install -y libapache2-mod-php
  apt-get install -y php-mysql
  apt-get install -y php-pgsql
  apt-get install -y php-mbstring
  apt-get install -y php-bcmath
  apt-get install -y php-gd
  apt-get install -y php-xml
  apt-get install -y php-pear

  apt-get install -y smarty3
  [ -e /usr/share/php/Smarty ] || ln -s /usr/share/php/smarty3/ /usr/share/php/Smarty

  stage "Installing the PEAR modules"

  # with Composer, from files/composer/composer.lock; when that can not be
  # done, from files/pear, without the network (pear_modules, in
  # installer-lib.sh)
  pear_modules Mail_mimeDecode Pager Net_Socket Net_SMTP Auth_SASL Log-1.13.3 Net_POP3 Numbers_Roman Numbers_Words-0.18.2

  # install html purifier separately -
  tar -C /var -xvf files/htmlpurifier-4.18.0.tar.gz
  [ -e /var/htmlpurifier ] || ln -s /var/htmlpurifier-4.18.0 /var/htmlpurifier
  chown -R root:root /var/htmlpurifier*

  stage "Supplying mcrypt"
  # Debian 11 has no php-mcrypt package: phpseclib's replacement for it lets
  # the web interface decrypt mail that maiad stored encrypted ($key_file)
  supply-mcrypt.sh
}
