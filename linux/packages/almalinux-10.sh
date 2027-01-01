# almalinux-10.sh: the packages installers/almalinux-10.sh installs, moved here from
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

# (sa_no_package)
. ./frontend/sa-pin.sh
# (mail_dmarc_install)
. ./frontend/mail-dmarc.sh

install_scanner_packages() {
  stage "Installing the Perl modules"
  # continue with install
  yum install -y telnet
  yum install -y file
  yum install -y tar
  yum install -y perl-DBI 
  # (not beside SpamAssassin's own release, where that is installed in the
  # package's place: frontend/sa-source.sh)
  sa_no_package || yum install -y spamassassin
  # gpg, with which sa-update checks the rules it fetches, and Encode::Detect:
  # that package brings both, but Maia's SpamAssassin needs them without it
  yum install -y gnupg2 perl-Encode-Detect
  yum install -y perl-Archive-Zip
  yum install -y perl-Convert-UUlib
  yum install -y perl-DBD-MySQL perl-DBD-Pg
  yum install -y perl-Net-Server
  yum install -y perl-Net-DNS-Nameserver
  yum install -y perl-Text-CSV
  yum install -y perl-Net-CIDR-Lite
  yum install -y perl-LDAP
  yum install -y perl-Unix-Syslog
  yum install -y perl-Razor-Agent
  #yum install -y perl-Template-Toolkit
  yum install -y perl-CPAN 
  # for SpamAssassin's optional RelayCountry plugin, which reads MaxMind's
  # GeoIP2 (GeoLite2) databases with it
  yum install -y perl-GeoIP2
  #yum install -y perl-forks
  #yum install -y perl-Data-UUID
  #yum install -y perl-Convert-TNEF
  #yum install -y perl-Digest-SHA1

  # needed for cpanm
  yum install -y perl-LWP-Protocol-https

  stage "Installing Perl modules from CPAN"
  #
  # non-interactive cpan installs
  #
  yum install -y perl-App-cpanminus

  cpan_modules \
    Convert::TNEF \
    Convert::UUlib \
    Data::UUID \
    Digest::SHA1 \
    forks \
    IO::Socket::INET6 \
    IO::Stringy \
    IP::Country::Fast \
    MIME::Parser \
    Template \
    Crypt::Blowfish

  # for SpamAssassin's DMARC checks
  mail_dmarc_install


  # maia antivirus 
}

install_web_packages() {
  stage "Installing the PHP modules"
  yum install -y php
  yum install -y php-pdo
  yum install -y php-gd
  yum install -y php-process
  yum install -y php-xml
  yum install -y php-mbstring
  yum install -y php-mysqlnd
  yum install -y php-pgsql
  yum install -y php-bcmath
  yum install -y php-devel
  yum install -y php-pear
  # yum install -y php-Smarty
  # smarty missing from rocky 10; fall back to manual install
  tar -C /tmp -xzvf files/smarty-3.1.34.tar.gz
  mv /tmp/smarty-3.1.34/libs /usr/share/php/Smarty

  stage "Installing the PEAR modules"

  # with Composer, from files/composer/composer.lock; when that can not be
  # done, from files/pear, without the network (pear_modules, in
  # installer-lib.sh)
  pear_modules Auth_SASL Log-1.13.3 Mail_Mime Mail_mimeDecode Net_Socket Net_SMTP Pager Net_POP3 Numbers_Roman Numbers_Words-0.18.2

  # install html purifier separately -
  tar -C /var -xvf files/htmlpurifier-4.18.0.tar.gz
  [ -e /var/htmlpurifier ] || ln -s /var/htmlpurifier-4.18.0 /var/htmlpurifier

  stage "Supplying mcrypt"
  supply-mcrypt.sh /usr/share/pear
}
