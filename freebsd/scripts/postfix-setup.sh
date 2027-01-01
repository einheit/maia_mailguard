# the messages, installer.tmpl's settings, and Postfix's part of them
. ./freebsd/scripts/installer-lib.sh

# A host that has the web interface alone (PARTS=web in installer.tmpl;
# has_part): no maiad is there to hand mail to, so there is no
# content_filter, and Postfix listens on this host only, for the mail it
# sends. The web interface sends its own mail through 127.0.0.1:10025 (its
# smtp_server and smtp_port), which the installer adds to master.cf.
web_only=0
has_part scan || web_only=1

echo
if [ $web_only = 1 ]; then
  echo "setting up postfix to send the web interface's mail"
else
  echo "setting up postfix for maia spam/virus filtering"
fi
echo

cp /usr/local/etc/postfix/main.cf /usr/local/etc/postfix/main.cf-save-$$
cp /usr/local/etc/postfix/master.cf /usr/local/etc/postfix/master.cf-save-$$

# master.cf gets its maia entries from the installer, after this script

# Postfix looks local recipients up in the aliases database, which a
# fresh system does not have yet; without it mail for local addresses is
# deferred with "Temporary lookup failure"
[ -f /etc/aliases.db ] || postalias /etc/aliases

if [ $web_only = 1 ]; then
  postconf -e inet_interfaces=loopback-only
  postconf -X content_filter
else
  postconf -e inet_interfaces=all
  postconf -e content_filter=maia:[127.0.0.1]:10024
  # messages of up to 25 MB, as maiad takes (installer-lib.sh)
  pf_message_size postconf
fi

# need to add headers to the emails from maia
# due to failure of pear mail to add message-id
postconf -e always_add_missing_headers=yes


hostname=$(sed -n 's/^FQDN=//p' installer.tmpl | head -n 1)
domain=$(sed -n 's/^DOMAIN=//p' installer.tmpl | head -n 1)
postconf -e myhostname=${hostname}
postconf -e mydomain=${domain}

# a relayhost for outgoing mail, if installer.tmpl names one (RELAY)
relayhost=$(tmpl RELAY)
[ -n "$relayhost" ] && postconf -e "relayhost=$relayhost"

# where filtered mail goes (DELIVERY in installer.tmpl): the domains Postfix
# takes mail for, and each one's transport, from Maia's maia_domains table,
# with this host's mail domain in it. The installer installed the Postfix
# that has lookups in Maia's database, postfix-mysql or postfix-pgsql.
if [ $web_only = 0 ] && [ "$(delivery)" != none ]; then
  stage "Mail for $(mail_domain): Postfix takes it from Maia's database"
  { pf_maia_routing postconf /usr/local/etc/postfix \
      && maia_domain_route /usr/local/share/maia-mailguard/scripts/maiadbtool.pl; } || needs_attention
fi
# mailboxes on this host (DELIVERY=local): the certificate, Postfix's
# delivery to ~/Maildir and its submission port, and Dovecot
if [ $web_only = 0 ] && [ "$(delivery)" = local ]; then
  mailboxes_setup postconf /usr/local/etc/postfix/master.cf || needs_attention
fi

# the calling script needs to restart postfix after this returns
# (what stopped it has ended it above)
exit 0
