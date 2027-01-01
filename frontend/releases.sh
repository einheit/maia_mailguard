# frontend/releases.sh: which release of which system this host runs, and
# the releases Maia's installers no longer cover. Read by
# ./install, by the installers (release_check, installer-lib.sh) and by
# frontend/release-note.sh, from the top of the source tree.
#
# A release that its publisher no longer supports gets no security fixes,
# and its packages leave the mirrors: an install fails partway, or leaves a
# mail server on the internet that nobody mends. A new install stops there,
# with the reason, before anything is changed.
#
# release_here sets:
#
#   rel_id, rel_ver     ID and VERSION_ID from /etc/os-release (debian, 13),
#                       or from /etc/redhat-release or uname on a system
#                       without that file
#   rel_major           the version's first number
#   rel_name            the system's name, for someone to read
#   rel_state           past      its publisher's support has ended
#                       old       too old for this version of Maia
#                       (empty)   neither of these
#   rel_ended           when its support ended, where that is worth saying
#   rel_go              what to run Maia on instead
#
# When a release's support ends, it gets a line in release_state, and its
# installer moves to installers/obsolete/.

release_here() {
  rel_id=; rel_ver=; rel_name=
  # (MAIA_OS_RELEASE: another file in its place, for the tests)
  _osr=${MAIA_OS_RELEASE:-/etc/os-release}
  if [ -r "$_osr" ]; then
    rel_id=$(. "$_osr"; echo "${ID:-}")
    rel_ver=$(. "$_osr"; echo "${VERSION_ID:-}")
    rel_name=$(. "$_osr"; echo "${PRETTY_NAME:-}")
  fi
  # (CentOS and RHEL 6 are from before /etc/os-release. MAIA_REDHAT_RELEASE:
  # another file, for the tests)
  _rhr=${MAIA_REDHAT_RELEASE:-/etc/redhat-release}
  if [ -z "$rel_id" ] && [ -r "$_rhr" ]; then
    rel_name=$(head -n 1 "$_rhr")
    case "$rel_name" in
    CentOS*) rel_id=centos ;;
    "Red Hat Enterprise"*) rel_id=rhel ;;
    esac
    rel_ver=$(echo "$rel_name" | sed 's/^[^0-9]*//; s/[^0-9.].*//')
  fi
  if [ -z "$rel_id" ]; then
    rel_id=$(uname -s | tr '[:upper:]' '[:lower:]')
    rel_ver=$(uname -r)
    rel_name="$(uname -s) $rel_ver"
  fi
  rel_major=${rel_ver%%[.-]*}
  [ -n "$rel_name" ] || rel_name="$rel_id $rel_ver"
  release_state
}

release_state() {
  rel_state=; rel_ended=; rel_go=
  case "$rel_id" in
  debian)
    rel_go="Debian 12 or 13"
    case "$rel_major" in
    [1-9]) rel_state=past ;;
    10) rel_state=past; rel_ended="on 30 June 2024" ;;
    11) rel_state=past; rel_ended="on 31 August 2026" ;;
    esac
    ;;
  ubuntu)
    # (22.04 is supported until 2027 and has no installer: ./install says so.
    # A release between two LTS ones is supported for nine months.)
    rel_go="Ubuntu 24.04 or 26.04"
    case "$rel_ver" in
    18.04) rel_state=past; rel_ended="in May 2023" ;;
    20.04) rel_state=past; rel_ended="in May 2025" ;;
    [4-9].* | 1[0-9].* | 2[01].* | 22.10 | 23.* | 24.10 | 25.*) rel_state=past ;;
    esac
    ;;
  centos)
    rel_go="CentOS Stream 10, or Rocky Linux or AlmaLinux 9 or 10"
    case "$rel_major" in
    [1-6]) rel_state=past ;;
    7) rel_state=past; rel_ended="on 30 June 2024" ;;
    8)
      rel_state=past
      case "$rel_name" in
      *Stream*) rel_ended="on 31 May 2024" ;;
      *) rel_ended="on 31 December 2021" ;;
      esac
      ;;
    esac
    ;;
  rhel | rocky | almalinux | ol)
    case "$rel_id" in
    rhel) rel_go="Red Hat Enterprise Linux 9 or 10" ;;
    rocky) rel_go="Rocky Linux 9 or 10" ;;
    almalinux) rel_go="AlmaLinux 9 or 10" ;;
    ol) rel_go="Red Hat Enterprise Linux, Rocky Linux or AlmaLinux 9 or 10" ;;
    esac
    case "$rel_major" in
    [1-6]) rel_state=past ;;
    7) rel_state=past; [ "$rel_id" != rhel ] || rel_ended="on 30 June 2024" ;;
    8) rel_state=old ;;
    esac
    ;;
  fedora)
    rel_go="Fedora 44 or 45"
    case "$rel_major" in
    43) rel_state=past; rel_ended="on 2 December 2026" ;;
    [1-9] | [1-3][0-9] | 4[0-2]) rel_state=past ;;
    esac
    ;;
  opensuse-leap)
    rel_go="another system that Maia has an installer for, such as Debian 13 or Rocky Linux 10"
    case "$rel_major" in
    15) rel_state=past; rel_ended="on 30 April 2026" ;;
    42) rel_state=past ;;
    esac
    ;;
  freebsd)
    rel_go="FreeBSD 14 or 15"
    case "$rel_major" in
    [1-9] | 1[0-2]) rel_state=past ;;
    13) rel_state=past; rel_ended="on 30 April 2026" ;;
    esac
    ;;
  openbsd)
    rel_go="OpenBSD 7.9 or 8.0"
    case "$rel_ver" in
    [1-6].* | 7.[0-8]) rel_state=past ;;
    esac
    ;;
  netbsd)
    rel_go="NetBSD 10 or 11"
    case "$rel_major" in
    [1-8]) rel_state=past ;;
    9) rel_state=past; rel_ended="in August 2026" ;;
    esac
    ;;
  esac
}

# release_text WHAT: what there is to say of this release, for someone who
# came to install Maia here (WHAT is install), or to upgrade the one that is
# here (upgrade). Nothing for a release that is as it should be.
release_text() {
  _ended="has reached the end of its support${rel_ended:+ ($rel_ended)}"
  case "$rel_state:$1" in
  past:install)
    cat <<EOT
$rel_name is too old to install Maia Mailguard on. It $_ended: it no longer gets the regular security fixes, which a mail server needs, and its packages cannot always be had any longer, so an install can fail partway.

Upgrade this system to a release that is still supported, or use another host, and run the installer there. For Maia: $rel_go.
EOT
    ;;
  past:upgrade)
    cat <<EOT
$rel_name $_ended: it no longer gets the regular security fixes, and its packages cannot always be had any longer.

The Maia Mailguard on this host can be upgraded still, but what this version needs and this host does not have may not install. Upgrade the system soon, to a release that is still supported. For Maia: $rel_go.
EOT
    ;;
  old:*)
    cat <<EOT
$rel_name is too old for this version of Maia Mailguard, which has no installer for it.

Upgrade this system, or use another host, and run the installer there. For Maia: $rel_go.
EOT
    ;;
  esac
}

# release_say WHAT: that text, as plain text
release_say() { release_text "$1" | fold -s -w 76 | sed 's/[[:space:]]*$//'; }
