# debian-13-web-only.sh: the packages installers/debian-13-web-only.sh installs, moved here from
# it so that upgrade/maia-upgrade.sh can install them too, when something
# this version needs is missing on a host it upgrades. A link that is
# there already is left as it is.
#
#   install_web_packages       PHP, its modules, Smarty, the PEAR modules and
#                              HTML Purifier, for the web interface
#
# Read from the top of the source tree, after installer-lib.sh, with
# linux/scripts in PATH.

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
  # mcrypt: the web interface decrypts quarantined mail that maiad stored
  # encrypted ($key_file) with it
  apt-get install -y php-mcrypt

  apt-get install -y smarty3
  [ -e /usr/share/php/Smarty ] || ln -s /usr/share/php/smarty3/ /usr/share/php/Smarty

  stage "Installing the PEAR modules"

  # with Composer, from files/composer/composer.lock; when that can not be
  # done, from files/pear, without the network (pear_modules, in
  # installer-lib.sh)
  pear_modules Mail_mimeDecode Pager Net_Socket Net_SMTP Auth_SASL Log-1.13.3 Numbers_Roman Numbers_Words-0.18.2

  # install html purifier separately -
  tar -C /var -xvf files/htmlpurifier-4.18.0.tar.gz
  [ -e /var/htmlpurifier ] || ln -s /var/htmlpurifier-4.18.0 /var/htmlpurifier
  chown -R root:root /var/htmlpurifier*

}
