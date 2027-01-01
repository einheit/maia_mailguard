# scanner-packages.sh: the packages maiad and Maia's scripts need on
# OpenBSD: the Perl modules, SpamAssassin, the programs maiad unpacks mail
# with, and ClamAV. Read by installers/openbsd.sh, after installer-lib.sh:
#
#   . ./openbsd/scripts/scanner-packages.sh
#   install_scanner_packages
#
# OpenBSD 7.9 and 8.0 have all of them, under the same names, except 7-Zip
# (below). Perl itself is OpenBSD's own, /usr/bin/perl. Both database
# drivers are installed, so maiad and the scripts work with a MariaDB, MySQL
# or PostgreSQL database; no database server is.
#
# Not packaged for OpenBSD, so not installed: arj and unarj, nomarch, rar,
# unzoo. maiad unpacks those formats with what is: arc, zoo, and 7-Zip with
# its RAR support. Net::LDAP::LDIF, which maiadbtool.pl needs, comes with
# p5-ldap.

. ./openbsd/scripts/packages-lib.sh
# (sa_no_package)
. ./frontend/sa-pin.sh
# (mail_dmarc_install)
. ./frontend/mail-dmarc.sh

install_scanner_packages() {
  stage "Installing the Perl modules and SpamAssassin"
  _sa=p5-Mail-SpamAssassin
  # (not beside SpamAssassin's own release, where that is installed in the
  # package's place: frontend/sa-source.sh)
  if sa_no_package; then _sa=; fi
  # (gnupg, without a flavor: sa-update checks the rules it fetches with
  # gpg. That package brings it, and p5-Encode-Detect, but Maia's
  # SpamAssassin needs both without the package.)
  # shellcheck disable=SC2086
  pkg_add_all $_sa gnupg-- p5-Encode-Detect razor-agents \
    p5-Archive-Zip p5-Convert-TNEF p5-Convert-UUlib \
    p5-Crypt-Blowfish p5-Crypt-OpenSSL-RSA p5-DBI p5-DBD-mysql p5-DBD-Pg \
    p5-Data-Dumper-Concise p5-Data-UUID p5-DateTime p5-Digest-SHA1 \
    p5-GeoIP2 p5-HTML-Parser p5-IO-Multiplex p5-IO-Socket-INET6 \
    p5-IO-Socket-SSL p5-IO-stringy p5-IP-Country p5-LWP-Protocol-https \
    p5-Locale-gettext p5-MIME-tools p5-Mail-DKIM p5-Mail-SPF p5-Mail-Tools \
    p5-Net-CIDR-Lite p5-Net-DNS p5-Net-SSLeay p5-Net-Server p5-NetAddr-IP \
    p5-Template p5-Text-CSV p5-Unix-Syslog p5-forks p5-ldap \
    || warn "configtest.pl lists what maiad and the scripts miss"
  # for SpamAssassin's DMARC checks
  mail_dmarc_install

  # (a host with the maintenance jobs and no scanner has Maia's scripts, and
  # needs no more than the above: has_part, installer-lib.sh)
  has_part scan || return 0
  stage "Installing maiad's helper programs"
  # (Not lha: 7-Zip unpacks LHA archives, as maiad prefers)
  pkg_add_all arc cabextract lzop ripole rpm2cpio unrar zoo
  # 7-Zip, with its RAR support: maiad unpacks 7z, xz, lzma, zst, RAR and
  # ISO files with it ($sevenzip). It is 7zip on OpenBSD 8.0, p7zip on 7.9.
  if pkg_info -Q 7zip-rar 2>/dev/null | grep -q '^7zip-rar-'; then
    pkg_add_all 7zip-rar
  else
    pkg_add_all p7zip-rar
  fi

  stage "Installing ClamAV"
  pkg_add_all clamav
}
