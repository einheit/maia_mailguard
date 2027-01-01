#!/bin/bash
#
# postfix-setup.sh: Postfix set up for Maia, from installer.tmpl. It hands
# mail to maiad on 127.0.0.1:10024 (content_filter) and takes it back on
# 127.0.0.1:10025 (linux/etc/master.cf-append).
#
#   postfix-setup.sh --web-only
#
# for a host that has the web interface alone (PARTS=web in installer.tmpl;
# has_part, installer-lib.sh): no maiad is there to hand mail to, so there is no
# content_filter, and Postfix listens on this host only, for the mail it
# sends. The web interface sends its own mail through 127.0.0.1:10025 (its
# smtp_server and smtp_port), which is kept.

web_only=0
[ "${1:-}" = --web-only ] && web_only=1

echo
if [ $web_only = 1 ]; then
  echo "setting up postfix to send the web interface's mail"
else
  echo "setting up postfix for maia spam/virus filtering"
fi
echo

OS='linux'

# the messages, installer.tmpl's settings, and Postfix's part of them
. ./linux/scripts/installer-lib.sh

cp /etc/postfix/main.cf /etc/postfix/main.cf-save-$$
cp /etc/postfix/master.cf /etc/postfix/master.cf-save-$$

# Maia's services, once: linux/etc/master.cf-append begins with "# begin
# maia config" (the BSDs' with "# begin_maia_config"). The check looked for
# maia_config before, which that line does not have, so each run of an
# installer added them again, and Postfix warned of duplicate entries.
if ! grep -q -E '^# begin[ _]maia[ _]config' /etc/postfix/master.cf; then
    cp -a /etc/postfix/master.cf /etc/postfix/master.cf-save-$$
    cat ${OS}/etc/master.cf-append >> /etc/postfix/master.cf
fi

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

if [ $web_only = 0 ]; then
  # Postfix's lookups in Maia's database, of its type: postfix-mysql or
  # postfix-pgsql, by the same names on Debian, Ubuntu, the RHEL family
  # and Arch
  pf_lookups=postfix-$(db_type)
  if command -v apt-get >/dev/null 2>&1; then
    apt-get install -y "$pf_lookups"
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y "$pf_lookups"
  elif command -v yum >/dev/null 2>&1; then
    yum install -y "$pf_lookups"
  elif command -v pacman >/dev/null 2>&1; then
    pacman -S --noconfirm --needed "$pf_lookups"
  fi
  # where filtered mail goes (DELIVERY in installer.tmpl): the domains
  # Postfix takes mail for, and each one's transport, from Maia's
  # maia_domains table, with this host's mail domain in it
  if [ "$(delivery)" != none ]; then
    stage "Mail for $(mail_domain): Postfix takes it from Maia's database"
    { pf_maia_routing postconf /etc/postfix \
        && maia_domain_route /var/lib/maia/scripts/maiadbtool.pl; } || needs_attention
  fi
  # mailboxes on this host (DELIVERY=local): the certificate, Postfix's
  # delivery to ~/Maildir and its submission port, and Dovecot
  if [ "$(delivery)" = local ]; then
    mailboxes_setup postconf /etc/postfix/master.cf || needs_attention
  fi
fi

# the calling script needs to restart postfix after this returns
# (what stopped it has ended it above)
exit 0
