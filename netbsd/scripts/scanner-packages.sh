# scanner-packages.sh: the packages maiad and Maia's scripts need on
# NetBSD: the Perl modules, SpamAssassin, the programs maiad unpacks mail
# with, and ClamAV, from pkgsrc's binary packages. Read by
# installers/netbsd.sh, and by upgrade/maia-upgrade.sh when something maiad
# or the scripts need is missing, after installer-lib.sh:
#
#   . ./netbsd/scripts/scanner-packages.sh
#   install_scanner_packages
#
# NetBSD 10 and 11 have all of them, under the same names. Perl is pkgsrc's,
# /usr/pkg/bin/perl. Both database drivers are installed, so maiad and the
# scripts work with a MariaDB, MySQL or PostgreSQL database; no database
# server is. Net::LDAP::LDIF, which maiadbtool.pl needs, comes with
# p5-perl-ldap. Razor (Razor2::Client::Agent), for SpamAssassin's Razor
# checks, is not packaged: it is built from CPAN (install_razor), as
# DBD::mysql is.
#
# The MySQL driver is the exception. pkgsrc's p5-DBD-mysql is DBD::mysql 5,
# which works only with MySQL 8.0's client library, and that can not be
# installed beside MariaDB: pkgin removes MariaDB's client to make room for
# it. So p5-DBD-mysql is never installed here. DBD::mysql 4.052, the last
# version that works with MariaDB's client, is built from CPAN against it
# instead (install_mysql_driver). It needs the base system's compiler (the
# comp set). A newer Perl from pkgsrc needs it built again: configtest.pl
# then reports DBD::mysql missing, and running the installer again builds
# it.

. ./netbsd/scripts/packages-lib.sh
# (sa_no_package)
. ./frontend/sa-pin.sh
# (mail_dmarc_install)
. ./frontend/mail-dmarc.sh

install_scanner_packages() {
  stage "Installing the Perl modules and SpamAssassin"
  _sa=spamassassin
  # (not beside SpamAssassin's own release, where that is installed in the
  # package's place: frontend/sa-source.sh)
  if sa_no_package; then _sa=; fi
  # (gnupg2: sa-update checks the rules it fetches with gpg. That package
  # brings it, but Maia's SpamAssassin needs it without the package.)
  # shellcheck disable=SC2086
  pkgin_all $_sa gnupg2 \
    p5-Archive-Zip p5-Convert-TNEF p5-Convert-UUlib \
    p5-Crypt-Blowfish p5-Crypt-OpenSSL-RSA p5-DBI p5-DBD-postgresql \
    p5-Data-Dumper-Concise p5-Data-UUID p5-DateTime p5-Digest-SHA1 \
    p5-Encode-Detect p5-GeoIP2 p5-HTML-Parser p5-IO-Multiplex p5-IO-Socket-INET6 \
    p5-IO-Socket-SSL p5-IO-stringy p5-IP-Country p5-LWP-Protocol-https \
    p5-gettext p5-MIME-tools p5-Mail-DKIM p5-Mail-SPF p5-MailTools \
    p5-Net-CIDR-Lite p5-Net-DNS p5-Net-SSLeay p5-Net-Server p5-NetAddr-IP \
    p5-Template-Toolkit p5-Text-CSV p5-Unix-Syslog p5-forks p5-perl-ldap \
    || warn "configtest.pl lists what maiad and the scripts miss"

  install_mysql_driver || warn "configtest.pl lists what maiad and the scripts miss"
  install_razor || warn "configtest.pl lists what maiad and the scripts miss"
  # for SpamAssassin's DMARC checks
  mail_dmarc_install

  # (a host with the maintenance jobs and no scanner has Maia's scripts, and
  # needs no more than the above: has_part, installer-lib.sh)
  has_part scan || return 0
  stage "Installing maiad's helper programs"
  # 7-Zip: maiad unpacks 7z, xz, lzma, zst and ISO files with it ($sevenzip).
  # (Not rar: pkgsrc's is RARLAB's Linux program, which would bring Linux
  # emulation with it; unrar unpacks RAR archives. Not lha: its license
  # keeps its binary package off NetBSD's servers, and 7-Zip unpacks LHA
  # archives. Not ripole: pkgsrc has none; ClamAV reads the objects in Word
  # documents itself.)
  pkgin_all 7-zip arc arj cabextract lzop nomarch rpm2cpio \
    unarj unrar unzoo zoo

  stage "Installing ClamAV"
  pkgin_all clamav
}

# mysql_driver_sound: the DBD::mysql that is here is not one that NetBSD 11
# stops (nor is it where there is none). DBD::mysql 4.052 hands the first byte
# of every value it is given to isspace() as a signed char, so one that is not
# ASCII, as in an accented word or in Bayes's tokens, is a negative number.
# NetBSD 11's C library ends a program that does that, with a segmentation
# fault: maiad, or sa-learn. Built with characters unsigned, as they always
# are on some processors, it hands over what isspace() takes. The build
# below leaves a file that says so.
mysql_driver_sound() {
  [ "$(uname -r | sed 's/[^0-9].*//')" -ge 11 ] || return 0
  _dbd=$(perl -MDBD::mysql -e 'print $DBD::mysql::VERSION, " ", $INC{"DBD/mysql.pm"}' 2>/dev/null)
  case "$_dbd" in
  4.*) _dbd=${_dbd#* }; [ -f "${_dbd%.pm}/maia-unsigned-char" ] ;;
  *) return 0 ;;
  esac
}

# install_mysql_driver: DBD::mysql 4.052, built from CPAN against MariaDB's
# client library, unless a DBD::mysql that loads, and is sound, is here
# already
install_mysql_driver() {
  stage "Building Perl's MySQL driver, DBD::mysql 4.052, against MariaDB's client"
  if perl -MDBD::mysql -e 1 2>/dev/null; then
    if mysql_driver_sound; then
      ok "DBD::mysql $(perl -MDBD::mysql -e 'print $DBD::mysql::VERSION') is here already"
      return 0
    fi
    echo "The DBD::mysql that is here is built again: NetBSD 11 stops a program that uses"
    echo "it as it was built, at the first value that starts with a letter beyond ASCII."
  fi
  # (the client of the MariaDB release pkgsrc's other packages need:
  # pkgin_mariadb, packages-lib.sh)
  pkgin_mariadb mariadb-client || return 1
  pkgin_all p5-DBI p5-Devel-CheckLib p5-App-cpanminus || return 1
  if ! command -v cc >/dev/null 2>&1; then
    fail "there is no C compiler to build DBD::mysql with: the base system's"
    fail "comp set is not installed (sysinst can add it)"
    return 1
  fi
  # (its build asks mysql_config for the compiler's flags: it asks one that
  # adds -funsigned-char to them; mysql_driver_sound, above)
  _config=$(command -v mysql_config || command -v mariadb_config)
  _ask=$(mktemp -d /tmp/maia-mysql-config.XXXXXX) || return 1
  cat >"$_ask/mysql_config" <<CONFIG
#!/bin/sh
case "\$*" in
--cflags) echo "\$($_config --cflags) -funsigned-char" ;;
*) exec $_config "\$@" ;;
esac
CONFIG
  chmod 755 "$_ask" "$_ask/mysql_config"
  DBD_MYSQL_CONFIG=$_ask/mysql_config cpanm --verbose --reinstall --notest DBD::mysql@4.052 \
    >/tmp/dbd-mysql-build.log 2>&1 </dev/null &
  step_wait "DBD::mysql, built from CPAN" $!
  _built=$?
  rm -rf "${_ask:?}"
  if [ "$_built" = 0 ] && perl -MDBD::mysql -e 1 2>/dev/null; then
    ok "DBD::mysql 4.052 is built and installed"
    if grep -q -- '-c .*-funsigned-char' /tmp/dbd-mysql-build.log; then
      _dbd=$(perl -MDBD::mysql -e 'print $INC{"DBD/mysql.pm"}')
      echo "Built by Maia Mailguard's installer with -funsigned-char: see netbsd/scripts/scanner-packages.sh" \
        >"${_dbd%.pm}/maia-unsigned-char"
    else
      warn "it was built with characters signed: NetBSD 11 stops maiad at a value that starts beyond ASCII"
    fi
    rm -f /tmp/dbd-mysql-build.log
  else
    fail "DBD::mysql could not be built (it needs CPAN, on the Internet):"
    tail -n 15 /tmp/dbd-mysql-build.log
    return 1
  fi
}

# install_razor: Razor2::Client::Agent 2.88 (razor-agents), for
# SpamAssassin's Razor checks, built from CPAN with cpanm, as pkgsrc has no
# package of it, unless one that loads is here already. Like DBD::mysql, it
# needs the base system's compiler, and a newer Perl from pkgsrc needs it
# built again.
razor_dist=TODDR/Razor2-Client-Agent-2.88.tar.gz
install_razor() {
  stage "Building Razor (Razor2::Client::Agent 2.88) for SpamAssassin"
  if perl -MRazor2::Client::Agent -e 1 2>/dev/null; then
    ok "Razor2::Client::Agent $(perl -MRazor2::Client::Version -e 'print $Razor2::Client::Version::VERSION' 2>/dev/null) is here already"
    return 0
  fi
  pkgin_all p5-Digest-SHA1 p5-URI p5-App-cpanminus || return 1
  if ! command -v cc >/dev/null 2>&1; then
    fail "there is no C compiler to build Razor with: the base system's comp set"
    fail "is not installed (sysinst can add it)"
    return 1
  fi
  cpanm --notest "$razor_dist" >/tmp/razor-build.log 2>&1 </dev/null &
  if step_wait "Razor, built from CPAN" $! \
      && perl -MRazor2::Client::Agent -e 1 2>/dev/null; then
    ok "Razor2::Client::Agent 2.88 is built and installed"
    rm -f /tmp/razor-build.log
  else
    fail "Razor could not be built (it needs CPAN, on the Internet):"
    tail -n 15 /tmp/razor-build.log
    return 1
  fi
}
