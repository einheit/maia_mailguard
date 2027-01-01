# maiad-answers.sh: whether maiad answers. Read by frontend/sa-channels.sh and
# upgrade/maia-upgrade.sh.

# maiad_answers PORT [HOST [SECONDS]]: maiad greets there within that time (as
# it comes: this host, 90 seconds; MAIAD_WAIT is for tests). It is a while until it
# has read SpamAssassin's rules.
maiad_answers() {
  perl -MIO::Socket::INET -e '
    my ($port, $host, $wait) = @ARGV;
    for (my $n = 0; $n < $wait; $n++) {
      my $s = IO::Socket::INET->new(PeerAddr => $host, PeerPort => $port, Timeout => 5);
      if ($s) {
        my $greeting = eval { local $SIG{ALRM} = sub { die "\n" }; alarm($wait); my $g = <$s>; alarm(0); $g };
        print $s "QUIT\r\n";
        exit 0 if defined $greeting && $greeting =~ /^220/;
      }
      sleep 1;
    }
    exit 1;' "$1" "${2:-127.0.0.1}" "${3:-${MAIAD_WAIT:-90}}"
}

# maiad_address MAIAD_CONF: the host and the port that maiad listens on, by its
# configuration, with a space between
maiad_address() {
  _ap=$(sed -n 's/^[[:space:]]*\$inet_socket_port[[:space:]]*=[^0-9#]*\([0-9][0-9]*\).*/\1/p' "$1" 2>/dev/null | tail -n 1)
  _ab=$(sed -n "s/^[[:space:]]*\\\$inet_socket_bind[[:space:]]*=[[:space:]]*['\"]\\([0-9.]*\\)['\"].*/\\1/p" "$1" 2>/dev/null | tail -n 1)
  case "$_ab" in '' | 0.0.0.0) _ab=127.0.0.1 ;; esac
  echo "$_ab ${_ap:-10024}"
}
