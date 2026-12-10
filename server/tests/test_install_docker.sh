#!/usr/bin/env bash
# Failure handling of server/install-docker.sh, without a server or Docker.
# The script is sourced and its functions run against stubbed commands. This
# does NOT show that the installation works: only a real Ubuntu 24.04 system can.
#
# Run on Linux (needs bash, coreutils, find, awk, python3), for example:
#   docker run --rm -v "$PWD:/repo:ro" python:3.13-slim bash /repo/server/tests/test_install_docker.sh

set -u
umask 022
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../install-docker.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STUBS="$WORK/stubs"; mkdir -p "$STUBS"
ME="$(command id -u)"
REAL_INSTALL="$(command -v install)"

stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$STUBS/$1"; chmod +x "$STUBS/$1"; }
stub id        'case "$1" in -u) echo "${T_UID-0}";; -nG) echo "$T_GROUPS";; esac'
stub getent    '[ -n "${T_GETENT-}" ] && { echo "$T_GETENT"; exit 0; }; exit "${T_GETENT_RC-2}"'
stub dpkg      'echo amd64'
stub dpkg-query '[ "${!#}" = "${T_PKG-none}" ] && echo installed || exit 1'
stub df        'printf "Avail\n%s\n" "$T_DF"'
stub ip        'printf "%s\n" "$T_ROUTES"'
stub systemctl '[ "$1" = is-active ] || echo "systemctl $*" >>"$CALLS"'
stub visudo    'case "$*" in *-cqf*) exit 0;; esac; [ "${T_VISUDO-}" = FAIL ] && exit 1; [ "${T_VISUDO-}" = FAIL_AFTER ] && [ -e "$ETC/sudoers.d/50-set-home" ] && exit 1; exit 0'
stub sudo      'echo /root'
stub sshd      'echo "permitrootlogin no"'
stub ss        'echo "LISTEN 0 4096 0.0.0.0:22 0.0.0.0:*"'
stub rsyslogd  'exit "${T_RSYSLOGD_RC-0}"'
stub curl      'for a in "$@"; do out="$a"; done; echo key >"$out"'
stub gpg       'printf "pub:-:4096:1:X:\nfpr:::::::::%s:\n" "$T_FPR"'
stub systemd-analyze ':'
stub apt-get   'echo "apt-get $*" >>"$CALLS"'
stub logger    'echo "${!#}" >>"$LOG_DIR/syslog"'
stub journalctl 'case "$*" in *ctr-logtest*) cat "$JOURNAL" 2>/dev/null;; esac'
stub sleep     ':'
stub docker    'case "$1" in run) echo "${!#}" >"$JOURNAL"; [ "${T_LEAK-}" = 1 ] && echo "${!#}" >>"$LOG_DIR/user.log"; exit 0;; esac'
# install: drop -o/-g so the tests also run without root.
stub install   "a=(); while [ \$# -gt 0 ]; do case \"\$1\" in -o|-g) shift 2;; *) a+=(\"\$1\"); shift;; esac; done; exec $REAL_INSTALL \"\${a[@]}\""

good_env() {
  R="$WORK/root"; rm -rf "$R"
  mkdir -p "$R/etc/sudoers.d" "$R/etc/apt/sources.list.d" "$R/etc/rsyslog.d" "$R/var/log" "$R/repo/server"
  cp "$SCRIPT" "$R/repo/server/"; cp -r "$HERE/../docker" "$R/repo/server/docker"
  chmod -R go-w "$R"
  echo 'VERSION_CODENAME=noble' >"$R/etc/os-release"
  : >"$R/var/log/syslog"
  export ETC="$R/etc" LOG_DIR="$R/var/log" CALLS="$WORK/calls" JOURNAL="$WORK/journal"
  : >"$CALLS"; rm -f "$JOURNAL"
  export T_UID=0 T_GROUPS='deploy sudo users' T_GETENT='' T_GETENT_RC=2 T_PKG=none T_DF=30000000
  export T_ROUTES=$'default via 172.31.1.1 dev eth0\n172.31.1.1 dev eth0 scope link\n185.12.64.1 via 172.31.1.1 dev eth0'
  export T_VISUDO='' T_RSYSLOGD_RC=0 T_FPR=9DC858229FC7DD38854AE2D88D81803C0EBFCD88 T_LEAK=0
}

# in_script <command>: source the script from the test tree and run the command
in_script() {
  PATH="$STUBS:$PATH" bash -c '
    source "$1/repo/server/install-docker.sh"
    ETC="$2" LOG_DIR="$3" LOG="$3/report.log" TRUST_UID="$4" TRUST_TOP="$1"
    eval "$5"' _ "$R" "$ETC" "$LOG_DIR" "$ME" "$1" 2>&1
}
PASSED=0; FAILED=0
# case_ "<name>" "<command>" "<expected text>" <expected exit code: 0 or 1>
case_() {
  local name="$1" out rc=0
  out="$(in_script "$2")" || rc=1
  if [ "$rc" = "$4" ] && grep -qF -- "$3" <<<"$out"; then echo "ok    $name"; PASSED=$((PASSED + 1))
  else echo "FAIL  $name (exit $rc)"; sed 's/^/        /' <<<"$out"; FAILED=$((FAILED + 1)); fi
}
expect() { # <name> <test command...>
  local name="$1"; shift
  if "$@"; then echo "ok    $name"; PASSED=$((PASSED + 1)); else echo "FAIL  $name"; FAILED=$((FAILED + 1)); fi
}

good_env; case_ "healthy server passes the checks"      preflight "all checks passed" 0
expect    "the checks change nothing" test ! -s "$CALLS" -a ! -e "$ETC/sudoers.d/50-set-home" -a ! -e "$ETC/docker"
good_env; T_UID=1000;                 case_ "not root"                preflight "run with sudo" 1
good_env; chmod g+w "$R/repo/server/install-docker.sh"
                                      case_ "script writable by group" preflight "is writable by group or others" 1
good_env; chmod o+w "$R/repo";        case_ "parent directory writable" preflight "is writable by group or others" 1
good_env; chmod g+w "$R/repo/server/docker/daemon.json"
                                      case_ "config file writable"    preflight "writable by group or others" 1
good_env; case_ "file owned by someone else"          'TRUST_UID=12345; preflight' "is not owned by root" 1
good_env; mkdir "$ETC/docker"; echo '{}' >"$ETC/docker/daemon.json"
                                      case_ "foreign daemon.json"     preflight "exists with other content" 1
good_env; T_PKG=docker.io;            case_ "conflicting package"     preflight "package docker.io is installed" 1
good_env; T_GROUPS='deploy sudo docker'; case_ "deploy in docker group" preflight "is in the docker group" 1
good_env; T_GETENT='docker:x:988:eve'; case_ "docker group has a member" preflight "has members: eve" 1
good_env; T_GETENT_RC=1;              case_ "group lookup fails"      preflight "could not look up the docker group" 1
good_env; T_DF=1000000;               case_ "disk nearly full"        preflight "less than 8 GB free" 1
good_env; T_ROUTES+=$'\n10.200.5.0/24 dev eth1'; case_ "route inside the pool"   preflight "overlaps an existing route" 1
good_env; T_ROUTES+=$'\n10.0.0.0/8 dev eth1';    case_ "wider route over the pool" preflight "overlaps an existing route" 1
good_env; T_ROUTES=$'default via 172.30.0.1 dev eth0'; case_ "gateway inside web" preflight "overlaps an existing route" 1
good_env; T_ROUTES+=$'\n10.201.0.0/24 dev docker0\n172.30.0.0/24 dev br-0a1b2c3d4e5f'
                                      case_ "Docker's own bridges (second run)" preflight "all checks passed" 0
good_env; T_ROUTES='';                case_ "no routes"               preflight "no routes found" 1
good_env; T_VISUDO=FAIL;              case_ "sudo config already broken" preflight "does not validate" 1
good_env; T_VISUDO=FAIL_AFTER;        case_ "sudo drop-in rejected"   configure_host "file removed" 1
expect    "rejected sudo drop-in is gone" test ! -e "$ETC/sudoers.d/50-set-home"
good_env; T_RSYSLOGD_RC=1;            case_ "rsyslog rejects filter"  configure_host "rsyslog rejects the filter" 1
expect    "rejected filter is gone" test ! -e "$ETC/rsyslog.d/20-containers.conf"
good_env; T_FPR=0000000000000000000000000000000000000000
                                      case_ "wrong Docker signing key" install_docker "unexpected Docker signing key" 1
expect    "wrong key: no repository, no packages" test ! -e "$ETC/apt/sources.list.d/docker.list" -a ! -s "$CALLS"
good_env; case_ "log routing correct"                 check_log_routing "in the journal only" 0
good_env; T_LEAK=1;                   case_ "container output reaches a text file" check_log_routing "was also written to" 1
good_env; case_ "log folder cannot be searched"       'grep() { [ "$1" = -rlF ] && return 2; command grep "$@"; }; check_log_routing' "could not search" 1

echo
echo "$PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
