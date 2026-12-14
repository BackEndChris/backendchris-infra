#!/usr/bin/env bash
# Checks that the server matches server/SETUP.md.
# Usage (on the server): sudo bash /srv/infra/server/verify.sh backendchris.dev [--private]
# --private is for private qualification: no public DNS, owner-only access,
# fictional legal pages. It does not replace the public checks.
# Every line should print PASS. Exit code is the number of failures.
#
# Every check is fail-closed: if a command is missing, errors or returns
# nothing it can judge, the check prints FAIL, never PASS.
#
# Paths can be overridden for testing (server/tests/test_verify.sh):
#   INFRA_DIR (default /srv/infra), ETC_DIR (default /etc),
#   TRUST_UID (default 0, the required owner of INFRA_DIR), LEGAL_BASE (default /srv/legal),
#   BACKUP_SPOOL, BACKUP_HOME, BACKUP_LIB

set -u

DOMAIN="${1:-}"
MODE=public
case "${2:-}" in
  "") ;;
  --private) MODE=private ;;
  *) echo "unknown option $2" >&2; exit 1 ;;
esac
INFRA_DIR="${INFRA_DIR:-/srv/infra}"
ETC_DIR="${ETC_DIR:-/etc}"
TRUST_UID="${TRUST_UID:-0}"
LEGAL_BASE="${LEGAL_BASE:-/srv/legal}"
ADMIN_USER=deploy
MIN_FREE_KB=$((8 * 1024 * 1024))
CADDY_CONTAINER=caddy-caddy-1
CADDY_IP=172.30.0.2
FAILS=0

pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; FAILS=$((FAILS + 1)); }
check() {
  # check "<description>" <command...>
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}

if [ "$(id -u)" -ne 0 ]; then
  echo "Run with sudo." >&2
  exit 1
fi
if [ -z "$DOMAIN" ]; then
  echo "Usage: sudo bash verify.sh <domain>" >&2
  exit 1
fi

echo "== SSH"
if SSHD="$(sshd -T 2>/dev/null)" && [ -n "$SSHD" ]; then
  check "root login disabled"           grep -qx 'permitrootlogin no' <<<"$SSHD"
  check "password login disabled"       grep -qx 'passwordauthentication no' <<<"$SSHD"
  check "keyboard-interactive disabled" grep -qx 'kbdinteractiveauthentication no' <<<"$SSHD"
else
  fail "could not read the SSH server config (sshd -T failed)"
fi

echo "== Updates and time"
check "unattended-upgrades service enabled" systemctl is-enabled unattended-upgrades
# The service being enabled is not enough: APT only runs it daily when
# APT::Periodic::Unattended-Upgrade is "1" (set by dpkg-reconfigure in SETUP step 5).
check "daily unattended upgrades configured" bash -c \
  'out="$(apt-config dump)" || exit 1; grep -qE "^APT::Periodic::Unattended-Upgrade \"1\";" <<<"$out"'
check "timezone is UTC" bash -c \
  'tz="$(timedatectl show -p Timezone --value)" || exit 1; [ "$tz" = "Etc/UTC" ] || [ "$tz" = "UTC" ]'

# One-time codes for the admin login allow 30 seconds of drift.
check "clock is synchronised (NTP)" bash -c \
  's="$(timedatectl show -p NTPSynchronized --value)" || exit 1; [ "$s" = yes ]'

echo "== Docker"
check "docker running"                systemctl is-active docker
# Each installed file must be exactly the one in the repo (docs/decisions/0006).
installed_as() { check "$1 matches the repo" cmp -s "$INFRA_DIR/server/docker/$2" "$ETC_DIR/$3"; }
installed_as "Docker daemon.json"     daemon.json             docker/daemon.json
installed_as "journal retention"      journald-retention.conf systemd/journald.conf.d/50-retention.conf
installed_as "journal cleanup service" journal-vacuum.service systemd/system/journal-vacuum.service
installed_as "journal cleanup timer"  journal-vacuum.timer    systemd/system/journal-vacuum.timer
installed_as "container log filter"   rsyslog-containers.conf rsyslog.d/20-containers.conf
check "journal cleanup timer enabled" systemctl is-enabled journal-vacuum.timer
check "journal cleanup timer active"  systemctl is-active journal-vacuum.timer
check "shared 'web' network exists"   docker network inspect web
check "caddy_data volume exists"      docker volume inspect caddy_data
check "caddy container healthy" bash -c \
  "s=\"\$(docker inspect -f '{{.State.Health.Status}}' $CADDY_CONTAINER)\" || exit 1; [ \"\$s\" = healthy ]"
check "caddy has the trusted address $CADDY_IP" bash -c \
  "a=\"\$(docker inspect -f '{{(index .NetworkSettings.Networks \"web\").IPAddress}}' $CADDY_CONTAINER)\" || exit 1; [ \"\$a\" = $CADDY_IP ]"

echo "== Privileges"
# Docker loads plugins from $HOME/.docker, so sudo must not keep the caller's HOME.
check "sudo does not keep the caller's HOME" bash -c \
  '[ "$(HOME=/nonexistent sudo -n sh -c "echo \$HOME")" = /root ]'
check "$ADMIN_USER is not in the docker group" bash -c \
  "g=\"\$(id -nG $ADMIN_USER)\" || exit 1; [ -n \"\$g\" ] && ! grep -qw docker <<<\"\$g\""
check "docker group has no members" bash -c \
  'e="$(getent group docker)" || exit 1; [ -n "$e" ] && [ -z "${e##*:}" ]'
# A file that someone other than root can change must never be run with sudo.
check "$INFRA_DIR and its parent are root-owned and not writable by others" bash -c \
  "bad=\"\$(find '$INFRA_DIR' ! -type l \\( ! -uid $TRUST_UID -o -perm /022 \\) -print -quit)\" || exit 1; [ -z \"\$bad\" ] || exit 1
   p=\"\$(stat -c '%u %a' '$INFRA_DIR/..')\" || exit 1; [ \"\${p%% *}\" = $TRUST_UID ] && [ \$((8#\${p##* } & 8#022)) -eq 0 ]"

echo "== Backups"
SPOOL="${BACKUP_SPOOL:-/var/backups/backendchris}"
BHOME="${BACKUP_HOME:-/var/lib/backup-pull}"
BLIB="${BACKUP_LIB:-/usr/local/lib/backchris}"
# Checked once any part of the backup job is there, so a half-removed installation fails.
if [ -e "$ETC_DIR/backchris-backup" ] || [ -e "$ETC_DIR/systemd/system/backchris-backup.timer" ] || [ -e "$BHOME" ]; then
  unit_as() { check "$1 matches the repo" cmp -s "$INFRA_DIR/backups/server/$2" "$3"; }
  unit_as "backup service" backchris-backup.service "$ETC_DIR/systemd/system/backchris-backup.service"
  unit_as "backup timer" backchris-backup.timer "$ETC_DIR/systemd/system/backchris-backup.timer"
  unit_as "backup-pull forced command" backup-serve.sh "$BLIB/backup-serve"
  check "backup timer enabled" systemctl is-enabled backchris-backup.timer
  check "backup timer active"  systemctl is-active backchris-backup.timer
  check "backups are encrypted to two different keys" bash -c \
    'n="$(grep -cE "^age1[0-9a-z]{58}$" "$1")" || exit 1; [ "$n" = 2 ] && [ "$(sort -u "$1" | grep -c .)" = 2 ]' _ "$ETC_DIR/backchris-backup/recipients"
  check "backup-pull has one restricted, forced-command key" bash -c \
    '[ "$(grep -c . "$1")" = 1 ] && grep -qE "^restrict,command=\"$2/backup-serve\" ssh-ed25519 " "$1" || exit 1
     [ "$(stat -c "%u %a" "$1")" = "$3 644" ] && [ "$(stat -c "%u %a" "$4")" = "$3 755" ]' \
    _ "$BHOME/.ssh/authorized_keys" "$BLIB" "$TRUST_UID" "$BHOME"
  check "backup-pull is in no other group" bash -c 'g="$(id -nG backup-pull)" || exit 1; [ "$g" = backup-pull ]'
  check "backup-pull has no password" bash -c 's="$(passwd -S backup-pull)" || exit 1; grep -q "^backup-pull L " <<<"$s"'
  check "backup spool is not writable by others" bash -c '[ "$(stat -c "%u %a" "$1")" = "$2 750" ]' _ "$SPOOL" "$TRUST_UID"
  check "last backup run succeeded" grep -qx 'result=ok' "$SPOOL/status"
  check "newest backup is under 26 hours old" bash -c \
    'n="$(find "$1" -maxdepth 1 -type f -name "bc-backup-*.tar.age" -mmin -1560 -print -quit)" || exit 1; [ -n "$n" ]' _ "$SPOOL"
else
  echo "DEFERRED  backups are not installed (backups/server/install.sh)"
fi

echo "== Disk"
check "at least 8 GB free on /" bash -c \
  "k=\"\$(df --output=avail -k / | tail -n 1 | tr -d ' ')\" || exit 1; [ \"\$k\" -ge $MIN_FREE_KB ]"

echo "== Caddy hardening"
check "caddy runs the version and digest pinned in compose.yml" bash -c \
  "p=\"\$(grep -oE 'caddy:[0-9.]+-alpine@sha256:[0-9a-f]{64}' '$INFRA_DIR/caddy/compose.yml')\" || exit 1
   i=\"\$(docker inspect -f '{{.Config.Image}}' $CADDY_CONTAINER)\" || exit 1; [ -n \"\$p\" ] && [ \"\$i\" = \"\$p\" ]"
check "caddy has no-new-privileges and only NET_BIND_SERVICE" bash -c \
  "h=\"\$(docker inspect -f '{{json .HostConfig.SecurityOpt}} {{json .HostConfig.CapDrop}} {{json .HostConfig.CapAdd}}' $CADDY_CONTAINER)\" || exit 1
   grep -qE '^\\[\"no-new-privileges(:true)?\"\\] \\[\"ALL\"\\] \\[\"(CAP_)?NET_BIND_SERVICE\"\\]\$' <<<\"\$h\""
check "caddy admin API listens on loopback only" bash -c \
  "n=\"\$(docker exec $CADDY_CONTAINER netstat -ltn)\" || exit 1; a=\"\$(awk '\$4 ~ /:2019\$/ {print \$4}' <<<\"\$n\")\"
   [ -n \"\$a\" ] && ! grep -qvE '^(127\\.0\\.0\\.1|::1):2019\$' <<<\"\$a\""

echo "== Access mode ($MODE)"
CADDY_ENV="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' $CADDY_CONTAINER 2>/dev/null)" || CADDY_ENV=""
export CADDY_ENV
if [ "$MODE" = private ]; then
  check "caddy is in private mode for exactly one address" bash -c '
    [ -n "$CADDY_ENV" ] || exit 1
    m="$(grep "^SITE_MODE=" <<<"$CADDY_ENV")"; [ -z "$m" ] || [ "$m" = SITE_MODE=private ] || exit 1
    ip="$(grep "^OWNER_IP=" <<<"$CADDY_ENV")"; ip="${ip#OWNER_IP=}"
    grep -qE "^([0-9]{1,3}\.){3}[0-9]{1,3}$" <<<"$ip" && [ "$ip" != 0.0.0.0 ]'
else
  check "caddy is in public mode" grep -qx 'SITE_MODE=public' <<<"$CADDY_ENV"
  # A running container keeps the pages it can read, whatever it was started with.
  check "privacy notice describes the app if the app is public" bash -c '
    [ -n "$CADDY_ENV" ] || exit 1
    grep -qx FRONT=portfolio <<<"$CADDY_ENV" || exit 0
    grep -q "name=\"bc-notice\" content=\"app\"" "$1"' _ "$LEGAL_BASE/public/datenschutz.html"
fi

echo "== Secrets"
ENV_FILE="$INFRA_DIR/caddy/.env"
check "caddy/.env exists"             test -f "$ENV_FILE"
check "caddy/.env is mode 600" bash -c \
  "m=\"\$(stat -c %a '$ENV_FILE')\" || exit 1; [ \"\$m\" = 600 ]"
# git must succeed: if the directory is not a repo, or git is missing or
# refuses (for example "dubious ownership"), this is a FAIL, not an empty list.
check "no .env tracked by git" bash -c \
  "files=\"\$(git -C '$INFRA_DIR' ls-files)\" || exit 1; ! grep -qE '(^|/)\.env$' <<<\"\$files\""

echo "== Legal pages"
# identity.env is not needed for private qualification, which uses fictional pages.
check "legal folder and details are private to root" bash -c \
  "d=\"\$(stat -c '%u %a' '$LEGAL_BASE')\" || exit 1; [ \"\$d\" = '$TRUST_UID 700' ] || exit 1
   [ '$MODE' = private ] && [ ! -e '$LEGAL_BASE/identity.env' ] && exit 0
   f=\"\$(stat -c '%u %a' '$LEGAL_BASE/identity.env')\" || exit 1; [ \"\$f\" = '$TRUST_UID 600' ]"
PAGE_DIR="$LEGAL_BASE/public"
[ "$MODE" = private ] && PAGE_DIR="$LEGAL_BASE/private-test"
# Fictional pages in private qualification, real ones in public: never mixed up.
if [ "$MODE" = private ]; then
  check "caddy serves the fictional pages (PRIVATE-TEST)" bash -c '
    [ -n "$CADDY_ENV" ] || exit 1
    v="$(grep "^LEGAL_PAGES=" <<<"$CADDY_ENV")"; [ -z "$v" ] || [ "$v" = LEGAL_PAGES=test ] || exit 1
    for p in impressum datenschutz; do grep -q PRIVATE-TEST "$1/$p.html" || exit 1; done' _ "$PAGE_DIR"
else
  # Two markers, two domains: PRIVATE-TEST is Caddy's fictional legal pages; [PLACEHOLDER] is the
  # app's fictional seed content. Neither may appear in the real pages. grep must exit 1 (no match),
  # so a missing file or a grep error is a FAIL.
  check "legal pages are not the fictional test pages" bash -c \
    "for p in impressum datenschutz; do grep -q PRIVATE-TEST '$PAGE_DIR/'\$p.html; [ \$? -eq 1 ] || exit 1; done"
  check "legal pages hold no [PLACEHOLDER] text" bash -c \
    "for p in impressum datenschutz; do grep -qF '[PLACEHOLDER]' '$PAGE_DIR/'\$p.html; [ \$? -eq 1 ] || exit 1; done"
fi
check "legal pages rendered with no placeholder" bash -c \
  "for p in impressum datenschutz; do f='$PAGE_DIR/'\$p.html; [ -s \"\$f\" ] || exit 1; grep -q '{{' \"\$f\"; [ \$? -eq 1 ] || exit 1; done"

echo "== Open ports (public listeners should be 22, 80, 443 only)"
if LISTENERS="$(ss -Hltnu 2>/dev/null)" && [ -n "$LISTENERS" ]; then
  UNEXPECTED="$(awk '{print $5}' <<<"$LISTENERS" \
    | grep -Ev '^(127\.|\[::1\]|\[::ffff:127\.)' \
    | grep -Ev ':(22|80|443)$' \
    | grep -Ev ':(68|546)$' \
    || true)"
  # 127.x and ::1 are local-only (for example the DNS resolver on 127.0.0.53).
  # 68 and 546 are the DHCP client the server uses to get its own address.
  if [ -z "$UNEXPECTED" ]; then pass "no unexpected listening ports"; else fail "unexpected listening ports: $(echo "$UNEXPECTED" | tr '\n' ' ')"; fi
  # v1 is IPv4-only in public (docs/decisions/0004, amendment). Web ports
  # must not listen on IPv6, or IPv6 visitors reach Caddy through Docker's
  # proxy and all share one client IP. SSH on IPv6 is fine.
  WEB6="$(awk '{print $5}' <<<"$LISTENERS" | grep -E '^(\[::\]|\*):(80|443)$' || true)"
  if [ -z "$WEB6" ]; then pass "web ports not listening on IPv6"; else fail "web ports listening on IPv6: $(echo "$WEB6" | tr '\n' ' ')"; fi
else
  fail "could not list listening ports (ss failed or printed nothing)"
fi

echo "== DNS"
if ! command -v dig >/dev/null 2>&1; then
  fail "dig not installed (sudo apt install -y bind9-dnsutils)"
elif [ "$MODE" = private ] && [ ! -e "$LEGAL_BASE/published" ]; then
  check "no public A or AAAA record for $DOMAIN or www.$DOMAIN" bash -c \
    "for n in '$DOMAIN' 'www.$DOMAIN'; do for t in A AAAA; do r=\"\$(dig +short \$t \$n)\" || exit 1; [ -z \"\$r\" ] || exit 1; done; done"
else
  # No AAAA record until IPv6 client identification has been verified
  # (docs/decisions/0004, amendment).
  # Also private mode after a public stage (server/go-public.sh): the records stay.
  check "an A record exists for $DOMAIN" bash -c \
    "a=\"\$(dig +short A '$DOMAIN')\" || exit 1; [ -n \"\$a\" ]"
  check "no AAAA record for $DOMAIN or www.$DOMAIN (IPv4-only v1)" bash -c \
    "a=\"\$(dig +short AAAA '$DOMAIN')\" || exit 1; w=\"\$(dig +short AAAA 'www.$DOMAIN')\" || exit 1; [ -z \"\$a\$w\" ]"
fi

echo "== HTTPS"
if [ "$MODE" = private ]; then
  # A request from this server does not come from OWNER_IP: Caddy must drop it
  # without answering (curl 52 or 56). Anything else, including Caddy being down, fails.
  check "caddy drops a client that is not the owner" bash -c \
    "curl -sk --http1.1 --max-time 10 -o /dev/null --resolve '$DOMAIN:443:127.0.0.1' 'https://$DOMAIN/'; c=\$?; [ \$c -eq 52 ] || [ \$c -eq 56 ]"
  echo "DEFERRED  public DNS, trusted certificate, redirects and headers from outside,"
  echo "DEFERRED  uptime monitoring and legal verification: required before public release"
else
  check "https://$DOMAIN answers 200"           bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' https://$DOMAIN)\" = 200 ]"
  for page in impressum datenschutz; do
    check "https://$DOMAIN/$page answers 200"   bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' https://$DOMAIN/$page)\" = 200 ]"
  done
  check "http redirects to https"               bash -c "curl -sI http://$DOMAIN | grep -qi '^location: https://$DOMAIN'"
  check "www redirects to main domain"          bash -c "curl -sI https://www.$DOMAIN | grep -qi '^location: https://$DOMAIN'"
  check "HSTS header present"                   bash -c "curl -sI https://$DOMAIN | grep -qi '^strict-transport-security'"
fi

echo
if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed."
elif [ "$MODE" = private ]; then echo "All private qualification checks passed. This is NOT public activation."
else echo "All checks passed."; fi
exit "$FAILS"
