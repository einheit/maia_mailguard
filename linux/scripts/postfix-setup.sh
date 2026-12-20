#!/bin/bash
#
# postfix-setup.sh: Postfix set up for Maia, from installer.tmpl. It hands
# mail to maiad on 127.0.0.1:10024 (content_filter) and takes it back on
# 127.0.0.1:10025 (linux/etc/master.cf-append).
#
#   postfix-setup.sh --web-only
#
# for a host that has the web interface alone (installers/
# debian-13-web-only.sh): no maiad is there to hand mail to, so there is no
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
  if [ -f ./linux/scripts/installer-lib.sh ]; then
    . ./linux/scripts/installer-lib.sh
    pf_message_size postconf
  fi
fi

# need to add headers to the emails from maia
# due to failure of pear mail to add message-id
postconf -e always_add_missing_headers=yes

#hostname=`grep HOST installer.tmpl | awk -F\= '{ print $2 }'`
hostname=`grep FQDN installer.tmpl | awk -F\= '{ print $2 }'`
domain=`grep DOMAIN installer.tmpl | awk -F\= '{ print $2 }'`
postconf -e myhostname=${hostname}
postconf -e mydomain=${domain}

# do we need to add a relayhost?
relayhost=`grep RELAY installer.tmpl | awk -F\= '{ print $2 }'`
addrelay=`echo $relayhost | wc -l`
[ $addrelay ] && postconf -e relayhost=$relayhost

# the calling script needs to restart postfix after this returns
