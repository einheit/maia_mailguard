# scanner-packages.sh: the packages maiad and Maia's scripts need on FreeBSD:
# the Perl modules, SpamAssassin, the programs maiad unpacks mail with, and
# ClamAV. Read by the FreeBSD installers, and by upgrade/maia-upgrade.sh for
# an install from the old maia package, after installer-lib.sh:
#
#   . ./freebsd/scripts/scanner-packages.sh
#   install_scanner_packages
#
# Both database drivers are installed, so maiad and the scripts work with a
# MySQL, MariaDB or PostgreSQL database; no database server is.

# (sa_no_package)
. ./frontend/sa-pin.sh
# (mail_dmarc_install)
. ./frontend/mail-dmarc.sh

install_scanner_packages() {
  stage "Installing the Perl modules and SpamAssassin"
  pkg install -y p5-Template-Toolkit p5-Archive-Zip \
    p5-Convert-TNEF p5-Convert-UUlib \
    p5-Crypt-Blowfish p5-Crypt-OpenSSL-RSA p5-DBI p5-DBD-mysql p5-DBD-Pg \
    p5-Data-Dumper-Concise p5-Data-UUID p5-DateTime \
    p5-Digest-SHA1 p5-GeoIP2 p5-IO-Multiplex \
    p5-IO-Socket-INET6 p5-IO-Socket-SSL p5-IP-Country \
    p5-LWP-Protocol-https p5-Locale-gettext \
    p5-MIME-Base64 p5-MIME-Tools p5-Mail-DKIM p5-Mail-SPF \
    p5-NetAddr-IP p5-Net-SSLeay p5-Net-Server p5-NetAddr-IP \
    p5-Net-CIDR-Lite p5-Net-DNS p5-forks p5-Unix-Syslog \
    p5-Text-CSV razor-agents p5-App-cpanminus
  # (not beside SpamAssassin's own release, where that is installed in the
  # package's place: frontend/sa-source.sh)
  sa_no_package || pkg install -y spamassassin
  # gpg, with which sa-update checks the rules it fetches, and Encode::Detect:
  # that package brings both, but Maia's SpamAssassin needs them without it
  pkg install -y gnupg p5-Encode-Detect
  # for SpamAssassin's DMARC checks
  mail_dmarc_install
  # and its Razor checks, with razor-agents (frontend/sa-plugins.sh)
  sa_razor_on

  # needed for maiadbtool
  cpan_modules Net/LDAP/LDIF.pm

  # (a host with the maintenance jobs and no scanner has Maia's scripts, and
  # needs no more than the above: has_part, installer-lib.sh)
  has_part scan || return 0
  stage "Installing maiad's helper programs"
  # (Not lha: 7-Zip unpacks LHA archives, as maiad prefers)
  pkg install -y arc arj lzop nomarch rar unrar \
   unarj zoo unzoo cabextract ripole rpm2cpio
  # 7-Zip: maiad unpacks 7z, xz, lzma, zst and ISO files with it ($sevenzip)
  pkg install -y 7-zip || warn "7-Zip not found"

  stage "Installing ClamAV"
  pkg install -y clamav
  # the virus signatures, unless ClamAV has them already
  if ! ls /var/db/clamav/main.c[vl]d >/dev/null 2>&1; then
    quietly "ClamAV's signatures (freshclam)" freshclam
  fi
  sigtool -V
}
