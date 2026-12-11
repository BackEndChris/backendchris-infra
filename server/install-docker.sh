#!/usr/bin/env bash
# Milestone 0.5: install Docker Engine and apply the log and network
# settings in server/docker/ (docs/decisions/0006).
#
# Run only from a root-owned clone:
#   sudo -H bash /srv/infra/server/install-docker.sh
#
# All checks run before the first change. A failure stops the script and
# nothing is rolled back; after fixing the cause it is safe to run it again.
# It does not touch SSH or the firewall, and never adds anyone to the docker
# group. The report is also written to $LOG (no secrets in it).

set -Eeuo pipefail

SELF_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
CONF_DIR="$SELF_DIR/docker"
ETC=/etc
LOG_DIR=/var/log
LOG=$LOG_DIR/backendchris-install-docker.log
ADMIN_USER=deploy
TRUST_UID=0   # owner the script and its files must have
TRUST_TOP=/   # parent directories are checked up to here
KEY_URL=https://download.docker.com/linux/ubuntu/gpg
KEY_FPR=9DC858229FC7DD38854AE2D88D81803C0EBFCD88
PACKAGES=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
CONFLICTS=(docker.io docker-doc docker-compose docker-compose-v2 podman-docker containerd runc)
TEST_IMAGE=caddy:2.11.9-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0
MIN_FREE_KB=$((8 * 1024 * 1024))
STEP="starting"

die() { echo "STOP: $*" >&2; exit 1; }
step() { STEP="$*"; echo; echo "== $*"; }
ok() { echo "ok    $*"; }

# Where each file from server/docker/ is installed, and its mode.
targets() {
  cat <<LIST
journald-retention.conf  $ETC/systemd/journald.conf.d/50-retention.conf 644
journal-vacuum.service   $ETC/systemd/system/journal-vacuum.service     644
journal-vacuum.timer     $ETC/systemd/system/journal-vacuum.timer       644
rsyslog-containers.conf  $ETC/rsyslog.d/20-containers.conf              644
daemon.json              $ETC/docker/daemon.json                        644
LIST
}
put() { # <file in server/docker>: copy it to its target, root-owned
  local src dst mode
  read -r src dst mode < <(targets | awk -v f="$1" '$1 == f')
  install -D -o root -g root -m "$mode" "$CONF_DIR/$src" "$dst"
}

# The path and every directory above it belong to root and are writable by
# nobody else, so the unprivileged account cannot change or replace them.
trusted_path() {
  local p owner mode
  p="$(readlink -f "$1")" || die "cannot resolve $1"
  while :; do
    owner="$(stat -c %u "$p")" || die "cannot stat $p"
    mode="$(stat -c %a "$p")" || die "cannot stat $p"
    [ "$owner" = "$TRUST_UID" ] || die "$p is not owned by root"
    [ $((8#$mode & 8#022)) -eq 0 ] || die "$p is writable by group or others"
    if [ "$p" = "$TRUST_TOP" ] || [ "$p" = / ]; then break; fi
    p="$(dirname "$p")"
  done
}
trusted_tree() {
  local bad
  bad="$(find "$1" ! -type l \( ! -uid "$TRUST_UID" -o -perm /022 \) -print -quit)" || die "cannot scan $1"
  [ -z "$bad" ] || die "$bad is not root-owned, or is writable by group or others"
}

# None of our ranges may overlap a route or gateway the server already has.
# Docker's own bridges are left out, so the script can be run again.
check_routes() {
  local routes
  routes="$(ip -4 route show table main)" || die "could not read the routes"
  [ -n "$routes" ] || die "no routes found"
  ROUTES="$routes" python3 - <<'PY' || die "a planned Docker range overlaps an existing route"
import ipaddress, os, re, sys

planned = [ipaddress.ip_network(n) for n in ("10.200.0.0/16", "10.201.0.0/24", "172.30.0.0/24")]
bad = False
for line in os.environ["ROUTES"].splitlines():
    words = line.split()
    if not words or re.search(r"\bdev (docker0|br-[0-9a-f]+)\b", line):
        continue
    found = [] if words[0] == "default" else [words[0]]
    if "via" in words:
        found.append(words[words.index("via") + 1])
    for item in found:
        net = ipaddress.ip_network(item, strict=False)
        for want in planned:
            if net.overlaps(want):
                print(f"overlap: {want} with route '{line}'", file=sys.stderr)
                bad = True
sys.exit(1 if bad else 0)
PY
}

installed() { [ "$(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null || true)" = installed ]; }
nobody_in_docker_group() {
  local entry members rc=0
  members="$(id -nG "$ADMIN_USER")" || die "no user $ADMIN_USER"
  ! grep -qw docker <<<"$members" || die "$ADMIN_USER is in the docker group (not approved)"
  entry="$(getent group docker)" || rc=$?
  [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ] || die "could not look up the docker group" # 2: no such group
  [ -z "${entry##*:}" ] || die "the docker group has members: ${entry##*:}"
}
ssh_policy() { sshd -T | sort; }
# TCP only: time sync and DNS open short-lived UDP ports, which would look like changes.
public_listeners() { ss -Hltn | awk '{print $4}' | { grep -Ev '^(127\.|\[::1\])' || true; } | sort; }

preflight() {
  step "checks (nothing is changed yet)"
  [ "$(id -u)" -eq 0 ] || die "run with sudo -H"
  local c
  for c in curl gpg python3 ip ss sshd sudo rsyslogd logger systemd-analyze apt-get dpkg-query; do
    command -v "$c" >/dev/null || die "required command missing: $c"
  done
  grep -qx 'VERSION_CODENAME=noble' "$ETC/os-release" || die "expected Ubuntu 24.04"
  [ "$(dpkg --print-architecture)" = amd64 ] || die "expected amd64"
  trusted_path "${BASH_SOURCE[0]}"
  trusted_tree "$(dirname "$SELF_DIR")"
  local src dst mode p audit
  while read -r src dst mode; do
    [ -f "$CONF_DIR/$src" ] || die "missing $CONF_DIR/$src"
    [ ! -e "$dst" ] || cmp -s "$CONF_DIR/$src" "$dst" || die "$dst exists with other content; look at it first"
  done < <(targets)
  # An interrupted install leaves dpkg half-done. Repair is left to a person.
  audit="$(dpkg --audit)" || die "dpkg --audit failed"
  [ -z "$audit" ] || die "dpkg has unfinished packages. Run: sudo dpkg --configure -a
then: sudo apt-get install --reinstall <each package named by: sudo dpkg --audit>
and run this script again. Details:
$audit"
  for p in "${CONFLICTS[@]}"; do
    ! installed "$p" || die "package $p is installed; remove it first (not done automatically)"
  done
  nobody_in_docker_group
  [ "$(df --output=avail -k / | tail -n 1 | tr -d ' ')" -ge "$MIN_FREE_KB" ] || die "less than 8 GB free on /"
  check_routes
  systemctl is-active --quiet rsyslog || die "rsyslog is not running"
  # Commands under sudo must read root's settings, not the caller's: Docker, for
  # one, loads plugins from $HOME/.docker. Ubuntu does this by default.
  [ "$(HOME=/nonexistent sudo -n sh -c 'echo "$HOME"')" = /root ] || die "sudo keeps the caller's HOME"
  SSH_BEFORE="$(ssh_policy)" || die "sshd -T failed"
  [ -n "$SSH_BEFORE" ] || die "sshd -T printed nothing"
  LISTEN_BEFORE="$(public_listeners)" || die "could not list listeners"
  ok "all checks passed"
}

configure_host() {
  step "journal limits and daily cleanup"
  put journald-retention.conf
  put journal-vacuum.service
  put journal-vacuum.timer
  systemctl daemon-reload
  systemctl restart systemd-journald
  systemctl enable --now journal-vacuum.timer

  step "keep container output out of /var/log text files"
  put rsyslog-containers.conf
  rsyslogd -N1 >/dev/null 2>&1 || { rm -f "$ETC/rsyslog.d/20-containers.conf"; die "rsyslog rejects the filter; removed"; }
  systemctl restart rsyslog
}

install_docker() {
  step "Docker settings (in place before Docker first starts)"
  put daemon.json

  step "Docker's apt repository"
  local tmp got
  tmp="$(mktemp -d)"
  curl -fsSL --proto '=https' "$KEY_URL" -o "$tmp/docker.asc"
  got="$(gpg --homedir "$tmp" --show-keys --with-colons "$tmp/docker.asc" 2>/dev/null |
    awk -F: '$1 == "pub" { p++ } $1 == "fpr" && !f { f = $10 } END { print p ":" f }')"
  [ "$got" = "1:$KEY_FPR" ] || die "unexpected Docker signing key ($got)"
  install -D -o root -g root -m 644 "$tmp/docker.asc" "$ETC/apt/keyrings/docker.asc"
  rm -rf "$tmp"
  echo "deb [arch=amd64 signed-by=$ETC/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu noble stable" \
    >"$ETC/apt/sources.list.d/docker.list"
  chmod 644 "$ETC/apt/sources.list.d/docker.list"

  step "packages"
  export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l # list, don't restart other services
  apt-get -o DPkg::Lock::Timeout=300 update
  apt-get -o DPkg::Lock::Timeout=300 install -y "${PACKAGES[@]}"
  systemctl enable --now containerd docker
  docker info >/dev/null || die "Docker is not answering (see: journalctl -u docker)"
}

check_log_routing() {
  # The markers are never printed: this script's own output goes to /var/log.
  local mark control found rc=0
  mark="bc-logtest-$(date +%s)-$RANDOM$RANDOM"
  control="bc-control-$(date +%s)-$RANDOM$RANDOM"
  docker run --rm --name logtest "$TEST_IMAGE" echo "$mark" >/dev/null
  logger -t bc-install-test "$control"
  journalctl --sync
  sleep 5
  journalctl -t ctr-logtest --no-pager | grep -F "$mark" >/dev/null || die "container output is not in the journal"
  grep -qF "$control" "$LOG_DIR/syslog" || die "rsyslog is not receiving journal messages"
  found="$(grep -rlF --exclude-dir=journal "$mark" "$LOG_DIR")" || rc=$?
  [ -z "$found" ] || die "container output was also written to: $found"
  [ "$rc" -eq 1 ] || die "could not search $LOG_DIR"
  ok "container output is in the journal only; other messages still reach syslog"
}

verify() {
  step "verify"
  [ "$(docker info -f '{{.LoggingDriver}}')" = journald ] || die "log driver is not journald"
  ok "log driver journald"
  local compose subnet bridge cfg line
  compose="$(docker compose version --short)"
  [ "$(printf '2.20.0\n%s\n' "${compose#v}" | sort -V | head -n 1)" = 2.20.0 ] || die "Compose $compose is older than 2.20"
  ok "Compose $compose"
  bridge="$(docker network inspect -f '{{(index .IPAM.Config 0).Subnet}}' bridge)"
  case "$bridge" in 10.201.0.0/24 | 10.201.0.1/24) ;; *) die "default bridge is $bridge, expected 10.201.0.0/24" ;; esac
  docker network rm bc-probe >/dev/null 2>&1 || true
  docker network create bc-probe >/dev/null
  subnet="$(docker network inspect -f '{{(index .IPAM.Config 0).Subnet}}' bc-probe)"
  docker network rm bc-probe >/dev/null
  case "$subnet" in 10.200.*/24) ok "default bridge $bridge, new networks e.g. $subnet" ;; *) die "new network got $subnet" ;; esac
  check_routes
  ok "no overlap with existing routes"

  cfg="$(systemd-analyze cat-config systemd/journald.conf)"
  for line in MaxRetentionSec=14day MaxFileSec=1day SystemMaxUse=500M; do
    [ "$(grep "^${line%%=*}=" <<<"$cfg" | tail -n 1)" = "$line" ] || die "journald: $line is not in effect"
  done
  journalctl -b -u systemd-journald --no-pager | grep -F 'System Journal' | tail -n 1 | grep -F 'max 500.0M' >/dev/null ||
    die "journald does not report a 500M limit"
  ok "journal: 14 days, daily files, 500M"
  systemctl is-enabled --quiet journal-vacuum.timer && systemctl is-active --quiet journal-vacuum.timer ||
    die "cleanup timer is not enabled and active"
  systemctl start journal-vacuum.service || die "cleanup service failed"
  ok "cleanup timer active, cleanup run succeeded"
  check_log_routing

  nobody_in_docker_group
  ok "$ADMIN_USER is not in the docker group"
  [ "$(ssh_policy)" = "$SSH_BEFORE" ] || die "the effective SSH settings changed"
  ok "SSH settings unchanged"
  [ "$(public_listeners)" = "$LISTEN_BEFORE" ] || die "public listening ports changed: $(public_listeners)"
  ok "no new public listening ports"
}

report() {
  step "resource use after installation"
  dpkg-query -W -f='${Package} ${Version}\n' "${PACKAGES[@]}"
  df -h / | tail -n 1
  free -m
  du -sh /var/lib/docker /var/lib/containerd
  echo "memory (bytes): docker $(systemctl show docker -p MemoryCurrent --value), containerd $(systemctl show containerd -p MemoryCurrent --value)"
  docker system df
  journalctl --disk-usage
  echo
  echo "DONE. Long-term retention is NOT verified: check the oldest journal entry after 15 days."
}

main() {
  export HOME=/root PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
  umask 022
  [ "$(id -u)" -eq 0 ] || die "run with sudo -H"
  trap '' HUP PIPE # a dropped SSH session must not stop apt half-way
  [ -e "$LOG" ] || install -m 644 /dev/null "$LOG"
  exec > >(tee -a "$LOG") 2>&1
  trap 'echo "STOP: failed during: $STEP (line $LINENO). Nothing was rolled back." >&2' ERR
  date -u +'%FT%TZ install-docker.sh'
  preflight
  configure_host
  install_docker
  verify
  report
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then main "$@"; fi
