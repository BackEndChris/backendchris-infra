#!/usr/bin/env bash
# Tests for server/verify.sh, without a real server.
#
# Every outside command verify.sh calls (sshd, systemctl, apt-config,
# timedatectl, docker, git, ss, dig, curl, id) is replaced by a small stub
# whose answers each test case sets through T_* variables. The cases check
# that a healthy server prints only PASS, and that each kind of problem,
# including a command that fails or is missing, prints FAIL rather than PASS.
#
# Run on Linux (needs bash, coreutils, grep, awk), for example:
#   docker run --rm -v "$PWD:/repo:ro" debian:stable-slim bash /repo/server/tests/test_verify.sh
# The local run for milestone 0.1 used postgres:18 (Debian 13), already on the machine.

set -u
umask 022
HERE="$(cd "$(dirname "$0")" && pwd)"
VERIFY="$HERE/../verify.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STUBS="$WORK/stubs"; mkdir -p "$STUBS"

stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$STUBS/$1"; chmod +x "$STUBS/$1"; }

stub passwd      '[ "${T_PASSWD-}" = FAIL ] && exit 1; echo "$2 ${T_PASSWD:-L} 2026-12-13 0 99999 7 -1"'
stub id          'case "$1" in -u) echo 0;; -nG) [ "$2" = backup-pull ] && { echo "$T_BK_GROUPS"; exit 0; }; [ "${T_GROUPS-}" = FAIL ] && exit 1; echo "$T_GROUPS";; esac'
stub sudo        'echo "$T_SUDO_HOME"'
stub getent      '[ "${T_GETENT-}" = FAIL ] && exit 2; echo "$T_GETENT"'
stub df          '[ "${T_DF-}" = FAIL ] && exit 1; printf "Avail\n%s\n" "$T_DF"'
stub sshd        '[ "${T_SSHD-}" = FAIL ] && exit 255; printf "%s\n" "$T_SSHD"'
stub systemctl   'case " ${T_SYSTEMCTL_FAIL-} " in *" $1:$2 "*) exit 1;; esac; echo ok'
stub apt-config  '[ "${T_APT-}" = FAIL ] && exit 1; printf "%s\n" "$T_APT"'
stub timedatectl 'case "$*" in *NTPSynchronized*) echo "${T_NTP-yes}" ;; *) echo "$T_TZ" ;; esac'
stub docker '
case "$1 $2" in
  "network inspect") [ "${T_NO_NETWORK-}" = 1 ] && exit 1; echo "[{}]";;
  "volume inspect")  [ "${T_NO_VOLUME-}" = 1 ] && exit 1; echo "[{}]";;
  exec*) [ "${T_NETSTAT-}" = FAIL ] && exit 1; printf "%s\n" "$T_NETSTAT";;
  inspect*)
    [ "${T_NO_CADDY-}" = 1 ] && { echo "No such object" >&2; exit 1; }
    case "$3" in *Config.Env*) printf "%s\n" "$T_ENV";; *Config.Image*) echo "$T_IMAGE";; *SecurityOpt*) echo "$T_HARDENING";; *Health*) echo "$T_CADDY_HEALTH";; *Networks*) echo "$T_CADDY_IP";; esac;;
  *) exit 1;;
esac'
stub git         '[ "${T_GIT-}" = FAIL ] && { echo "fatal: detected dubious ownership" >&2; exit 128; }; printf "%s\n" "$T_GIT"'
stub ss          '[ "${T_SS-}" = FAIL ] && exit 1; printf "%s\n" "$T_SS"'
stub curl '
for a in "$@"; do last="$a"; done
case "$*" in
  *--resolve*) exit "$T_DROP_RC";;
  *"%{http_code}"*) case "$*" in */impressum|*/datenschutz) printf "%s" "$T_LEGAL_CODE";; *) printf "%s" "$T_HTTP_CODE";; esac;;
  *"-sI http://"*)  printf "HTTP/1.1 308 Permanent Redirect\r\nLocation: https://%s/\r\n" "$T_DOMAIN";;
  *"-sI https://www."*) printf "HTTP/2 301\r\nlocation: https://%s/\r\n" "$T_DOMAIN";;
  *"-sI https://"*) printf "HTTP/2 200\r\nstrict-transport-security: max-age=31536000\r\n";;
esac'
if [ "${NO_DIG_STUB-}" != 1 ]; then
  stub dig '[ "${T_DIG-}" = FAIL ] && exit 9; case "$2" in A) printf "%s" "$T_A";; AAAA) case "$3" in www.*) printf "%s" "$T_AAAA_WWW";; *) printf "%s" "$T_AAAA";; esac;; esac'
fi

# A healthy server.
GOOD_SS='udp UNCONN 0 0 127.0.0.53%lo:53 0.0.0.0:*
udp UNCONN 0 0 172.31.1.100%eth0:68 0.0.0.0:*
udp UNCONN 0 0 [fe80::1]%eth0:546 [::]:*
udp UNCONN 0 0 0.0.0.0:443 0.0.0.0:*
tcp LISTEN 0 4096 0.0.0.0:22 0.0.0.0:*
tcp LISTEN 0 4096 [::]:22 [::]:*
tcp LISTEN 0 4096 0.0.0.0:80 0.0.0.0:*
tcp LISTEN 0 4096 0.0.0.0:443 0.0.0.0:*'
good_env() {
  export T_DOMAIN=example.test
  MODE_ARG=''
  export T_ENV=$'SITE_MODE=public\nDOMAIN=example.test' T_DROP_RC=52
  export T_SSHD=$'permitrootlogin no\npasswordauthentication no\nkbdinteractiveauthentication no'
  export T_SYSTEMCTL_FAIL='' T_TZ=Etc/UTC T_NO_NETWORK=0 T_NO_VOLUME=0 T_NO_CADDY=0
  export T_APT=$'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";'
  export T_CADDY_HEALTH=healthy T_CADDY_IP=172.30.0.2
  T_IMAGE="$(grep -oE 'caddy:[0-9.]+-alpine@sha256:[0-9a-f]{64}' "$HERE/../../caddy/compose.yml")"; export T_IMAGE
  export T_HARDENING='["no-new-privileges:true"] ["ALL"] ["CAP_NET_BIND_SERVICE"]'
  export T_NETSTAT='tcp 0 0 127.0.0.1:2019 0.0.0.0:* LISTEN'
  export T_GIT=$'README.md\ncaddy/.env.example\ncaddy/compose.yml'
  export T_SS="$GOOD_SS" T_HTTP_CODE=200 T_LEGAL_CODE=200
  LEGAL="$WORK/legal"; rm -rf "$LEGAL"; mkdir -p "$LEGAL/public"; chmod 700 "$LEGAL"
  echo 'NAME=x' >"$LEGAL/identity.env"; chmod 600 "$LEGAL/identity.env"
  echo '<p>x</p>' >"$LEGAL/public/impressum.html"; echo '<p>x</p>' >"$LEGAL/public/datenschutz.html"
  export T_DIG='' T_A=203.0.113.7 T_AAAA='' T_AAAA_WWW=''
  INFRA="$WORK/infra"; rm -rf "$INFRA"; mkdir -p "$INFRA/caddy"
  cp "$HERE/../../caddy/compose.yml" "$INFRA/caddy/compose.yml"
  echo 'DOMAIN=example.test' > "$INFRA/caddy/.env"; chmod 600 "$INFRA/caddy/.env"
  export T_GROUPS='deploy sudo users' T_GETENT='docker:x:988:' T_DF=30000000 T_SUDO_HOME=/root
  mkdir -p "$INFRA/server"; cp -r "$HERE/../docker" "$INFRA/server/docker"
  ETC="$WORK/etc"; rm -rf "$ETC"
  rm -rf "${WORK:?}/bk" # no backup job unless a case installs one
  mkdir -p "$ETC/docker" "$ETC/systemd/journald.conf.d" "$ETC/systemd/system" "$ETC/rsyslog.d"
  cp "$HERE/../docker/daemon.json" "$ETC/docker/daemon.json"
  cp "$HERE/../docker/journald-retention.conf" "$ETC/systemd/journald.conf.d/50-retention.conf"
  cp "$HERE/../docker/journal-vacuum.service" "$HERE/../docker/journal-vacuum.timer" "$ETC/systemd/system/"
  cp "$HERE/../docker/rsyslog-containers.conf" "$ETC/rsyslog.d/20-containers.conf"
  chmod -R go-w "$INFRA"
}

PASSED=0; FAILED=0
run_verify() { BACKUP_SPOOL="$WORK/bk/spool" BACKUP_HOME="$WORK/bk/home" BACKUP_LIB="$WORK/bk/lib" INFRA_DIR="$INFRA" ETC_DIR="$ETC" TRUST_UID="$(command id -u)" LEGAL_BASE="$LEGAL" PATH="$STUBS:$PATH" bash "$VERIFY" "$T_DOMAIN" $MODE_ARG 2>&1; }
# case "<name>" "<expected FAIL line, or empty for none>" <expected exit code>
case_() {
  local name="$1" expect="$2" code="$3" out rc
  out="$(run_verify)"; rc=$?
  local ok=1
  [ "$rc" -eq "$code" ] || ok=0
  if [ -z "$expect" ]; then grep -q '^FAIL' <<<"$out" && ok=0
  else grep -qF "FAIL  $expect" <<<"$out" || ok=0; fi
  if [ "$ok" = 1 ]; then echo "ok    $name"; PASSED=$((PASSED + 1))
  else echo "FAIL  $name (exit $rc, wanted $code)"; sed 's/^/        /' <<<"$out"; FAILED=$((FAILED + 1)); fi
}

good_env;                                     case_ "healthy server: all PASS"                 ""  0
good_env; T_SSHD=FAIL;                        case_ "sshd -T fails"                            "could not read the SSH server config" 1
good_env; T_SSHD=$'permitrootlogin yes\npasswordauthentication no\nkbdinteractiveauthentication no'
                                              case_ "root login allowed"                       "root login disabled" 1
good_env; T_APT='APT::Periodic::Unattended-Upgrade "0";'
                                              case_ "unattended upgrades switched off in APT"  "daily unattended upgrades configured" 1
good_env; T_APT=FAIL;                         case_ "apt-config fails"                         "daily unattended upgrades configured" 1
good_env; T_SYSTEMCTL_FAIL='is-active:docker'; case_ "docker not running"                       "docker running" 1
good_env; T_NO_CADDY=1;                       case_ "caddy container missing"                  "caddy container healthy" 6
good_env; T_CADDY_IP=172.30.0.129;            case_ "caddy lost its reserved address"          "caddy has the trusted address 172.30.0.2" 1
good_env; chmod 644 "$INFRA/caddy/.env";      case_ ".env readable by others"                  "caddy/.env is mode 600" 1
good_env; T_GIT=FAIL;                         case_ "git fails (not a repo / dubious ownership)" "no .env tracked by git" 1
good_env; T_GIT=$'README.md\ncaddy/.env';     case_ ".env tracked by git"                      "no .env tracked by git" 1
good_env; T_SS=FAIL;                          case_ "ss fails"                                 "could not list listening ports" 1
good_env; T_SS='';                            case_ "ss prints nothing"                        "could not list listening ports" 1
good_env; T_SS="$GOOD_SS"$'\ntcp LISTEN 0 4096 0.0.0.0:5432 0.0.0.0:*'
                                              case_ "database port published"                  "unexpected listening ports: 0.0.0.0:5432" 1
good_env; T_SS="$GOOD_SS"$'\ntcp LISTEN 0 4096 [::]:443 [::]:*'
                                              case_ "web port listening on IPv6"               "web ports listening on IPv6: [::]:443" 1
good_env; T_AAAA=2001:db8::1;                 case_ "AAAA record published"                    "no AAAA record for" 1
good_env; T_AAAA_WWW=2001:db8::1;             case_ "AAAA record on www"                       "no AAAA record for" 1
good_env; T_A='';                             case_ "no A record"                              "an A record exists" 1
good_env; T_DIG=FAIL;                         case_ "dig fails"                                "no AAAA record for" 2
good_env; export T_NTP=no;                    case_ "clock not synchronised"                   "clock is synchronised" 1
unset T_NTP
good_env; T_HTTP_CODE=502;                    case_ "site answers 502"                         "https://example.test answers 200" 1

good_env; echo '{}' > "$ETC/docker/daemon.json";   case_ "daemon.json differs"        "Docker daemon.json matches the repo" 1
good_env; rm "$ETC/systemd/journald.conf.d/50-retention.conf"
                                              case_ "journal retention file missing"           "journal retention matches the repo" 1
good_env; rm "$ETC/rsyslog.d/20-containers.conf"
                                              case_ "container log filter missing"             "container log filter matches the repo" 1
good_env; T_SUDO_HOME=/nonexistent;           case_ "sudo keeps the caller's HOME"           "sudo does not keep the caller's HOME" 1
good_env; T_SYSTEMCTL_FAIL='is-active:journal-vacuum.timer'
                                              case_ "cleanup timer inactive"                   "journal cleanup timer active" 1
good_env; T_GROUPS='deploy sudo docker';      case_ "deploy in the docker group"               "deploy is not in the docker group" 1
good_env; T_GROUPS=FAIL;                      case_ "id fails"                                 "deploy is not in the docker group" 1
good_env; T_GETENT='docker:x:988:someone';    case_ "docker group has a member"                "docker group has no members" 1
good_env; T_GETENT=FAIL;                      case_ "getent fails"                             "docker group has no members" 1
good_env; chmod g+w "$INFRA/server/docker/daemon.json"
                                              case_ "repo file writable by group"              "$INFRA and its parent are root-owned" 1
good_env; T_DF=1000000;                       case_ "disk nearly full"                         "at least 8 GB free on /" 1
good_env; T_DF=FAIL;                          case_ "df fails"                                 "at least 8 GB free on /" 1

good_env; T_IMAGE=caddy:2.10.2-alpine;        case_ "caddy runs another image"      "caddy runs the version and digest pinned" 1
good_env; T_HARDENING='null null null';       case_ "caddy not hardened"                       "caddy has no-new-privileges" 1
good_env; T_HARDENING='["no-new-privileges:true"] ["ALL"] ["CAP_NET_BIND_SERVICE","CAP_SYS_ADMIN"]'
                                              case_ "caddy has an extra capability"            "caddy has no-new-privileges" 1
good_env; T_NETSTAT='tcp 0 0 :::2019 :::* LISTEN'
                                              case_ "admin API on all addresses"               "caddy admin API listens on loopback only" 1
good_env; T_NETSTAT='';                       case_ "no admin listener found"                  "caddy admin API listens on loopback only" 1
good_env; T_NETSTAT=FAIL;                     case_ "netstat fails"                            "caddy admin API listens on loopback only" 1

good_env; chmod 644 "$LEGAL/identity.env";    case_ "legal details readable by others"      "legal folder and details are private" 1
good_env; rm "$LEGAL/public/datenschutz.html"; case_ "privacy page missing"                    "legal pages rendered" 3
good_env; echo '{{NAME}}' >"$LEGAL/public/impressum.html"
                                              case_ "placeholder left in a page"               "legal pages rendered" 1
good_env; T_LEGAL_CODE=404;                   case_ "legal pages not served"                   "https://example.test/impressum answers 200" 2

# Private qualification (--private), and public mode refusing its leftovers.
private_env() {
  good_env
  MODE_ARG=--private
  export T_ENV=$'SITE_MODE=private\nOWNER_IP=198.51.100.7' T_A=''
  mkdir -p "$LEGAL/private-test"
  for p in impressum datenschutz; do echo '<p>PRIVATE-TEST</p>' >"$LEGAL/private-test/$p.html"; done
}
private_env;                                  case_ "private: healthy server, all PASS"        ""  0
private_env; rm "$LEGAL/identity.env";        case_ "private: no identity.env needed"          ""  0
private_env; T_ENV='OWNER_IP=198.51.100.7';   case_ "private: SITE_MODE unset is private"      ""  0
private_env; T_ENV=$'SITE_MODE=public\nOWNER_IP=198.51.100.7'
                                              case_ "private: caddy is public"                 "caddy is in private mode" 1
private_env; T_ENV=$'SITE_MODE=private\nOWNER_IP=0.0.0.0/0'
                                              case_ "private: address range instead of one"    "caddy is in private mode" 1
private_env; T_ENV='SITE_MODE=private';       case_ "private: no owner address"                "caddy is in private mode" 1
private_env; T_A=203.0.113.7;                 case_ "private: DNS record already published"    "no public A or AAAA record" 1
private_env; T_DIG=FAIL;                      case_ "private: dig fails"                       "no public A or AAAA record" 1
private_env; T_DROP_RC=0;                     case_ "private: a stranger gets an answer"       "caddy drops a client" 1
private_env; T_DROP_RC=7;                     case_ "private: caddy not listening"             "caddy drops a client" 1
private_env; T_ENV=$'OWNER_IP=198.51.100.7\nLEGAL_PAGES=real'
                                              case_ "private: caddy set to the real pages"     "caddy serves the fictional pages" 1
private_env; echo '<p>real</p>' >"$LEGAL/private-test/impressum.html"
                                              case_ "private: test page without the marker"    "caddy serves the fictional pages" 1
private_env; rm "$LEGAL/private-test/datenschutz.html"
                                              case_ "private: test page missing"               "legal pages rendered" 2
private_env; : >"$LEGAL/published"; T_A=203.0.113.7
                                              case_ "private after publication: records stay"   ""  0
private_env; : >"$LEGAL/published"; T_A=203.0.113.7; T_AAAA=2001:db8::1
                                              case_ "private after publication: AAAA record"    "no AAAA record for" 1
good_env; T_ENV='SITE_MODE=private';          case_ "public: caddy still private"              "caddy is in public mode" 1
good_env; echo 'PRIVATE-TEST' >"$LEGAL/public/impressum.html"
                                              case_ "public: fictional page left behind"       "legal pages are not the fictional" 1
good_env; T_ENV=$'SITE_MODE=public\nFRONT=portfolio'
                                              case_ "public app with the placeholder notice"   "privacy notice describes the app" 1
good_env; T_ENV=$'SITE_MODE=public\nFRONT=portfolio'; echo '<meta name="bc-notice" content="app">' >"$LEGAL/public/datenschutz.html"
                                              case_ "public app with the app notice"           ""  0
good_env; echo '[PLACEHOLDER] text' >"$LEGAL/public/datenschutz.html"
                                              case_ "public: app placeholder left in a page"   "legal pages hold no [PLACEHOLDER]" 1
good_env; rm "$LEGAL/public/impressum.html"; case_ "public: page missing fails the marker check" "legal pages hold no [PLACEHOLDER]" 3
good_env; rm "$LEGAL/identity.env";           case_ "public: identity.env missing"             "legal folder and details are private" 1

# ---- backups (checked once any part of the job is installed)
backup_env() {
  good_env
  export T_BK_GROUPS=backup-pull T_PASSWD=L
  BK="$WORK/bk"; rm -rf "${BK:?}"; mkdir -p "$BK/spool" "$BK/home/.ssh" "$BK/lib" "$INFRA/backups/server" "$ETC/backchris-backup"
  cp "$HERE/../../backups/server/"* "$INFRA/backups/server/"; chmod -R go-w "$INFRA"
  cp "$INFRA/backups/server/backchris-backup.service" "$INFRA/backups/server/backchris-backup.timer" "$ETC/systemd/system/"
  cp "$INFRA/backups/server/backup-serve.sh" "$BK/lib/backup-serve"
  printf 'age1%s\nage1%s\n' "$(printf 'q%.0s' {1..58})" "$(printf 'p%.0s' {1..58})" >"$ETC/backchris-backup/recipients"
  echo "restrict,command=\"$BK/lib/backup-serve\" ssh-ed25519 AAAA pc" >"$BK/home/.ssh/authorized_keys"
  chmod 644 "$BK/home/.ssh/authorized_keys"; chmod 755 "$BK/home"; chmod 750 "$BK/spool"
  echo 'result=ok' >"$BK/spool/status"; touch "$BK/spool/bc-backup-20260101T000000Z.tar.age"
}
good_env; rm -rf "${WORK:?}/bk"
if run_verify | grep -q '^DEFERRED  backups are not installed'; then echo "ok    backups not installed: deferred, not passed"; PASSED=$((PASSED + 1))
else echo "FAIL  backups not installed: deferred"; FAILED=$((FAILED + 1)); fi
backup_env;                                   case_ "backups: healthy installation, all PASS"  ""  0
backup_env; echo x >>"$ETC/systemd/system/backchris-backup.service"
                                              case_ "backup unit differs"                      "backup service matches the repo" 1
backup_env; rm "$ETC/systemd/system/backchris-backup.timer"
                                              case_ "backup timer file removed"                "backup timer matches the repo" 1
backup_env; rm "$BK/lib/backup-serve";        case_ "forced command missing"                   "backup-pull forced command matches" 1
backup_env; T_SYSTEMCTL_FAIL='is-enabled:backchris-backup.timer'
                                              case_ "backup timer disabled"                    "backup timer enabled" 1
backup_env; T_SYSTEMCTL_FAIL='is-active:backchris-backup.timer'
                                              case_ "backup timer inactive"                    "backup timer active" 1
backup_env; head -n 1 "$ETC/backchris-backup/recipients" >"$WORK/one"; cp "$WORK/one" "$ETC/backchris-backup/recipients"
                                              case_ "only one recipient"                       "backups are encrypted to two" 1
backup_env; cat "$WORK/one" "$WORK/one" >"$ETC/backchris-backup/recipients"
                                              case_ "the same recipient twice"                 "backups are encrypted to two" 1
backup_env; echo 'ssh-ed25519 BBBB extra' >>"$BK/home/.ssh/authorized_keys"
                                              case_ "a second, unrestricted key"               "backup-pull has one restricted" 1
backup_env; echo 'ssh-ed25519 AAAA pc' >"$BK/home/.ssh/authorized_keys"
                                              case_ "key without the restriction"              "backup-pull has one restricted" 1
backup_env; chmod 775 "$BK/home";             case_ "account home writable"                    "backup-pull has one restricted" 1
backup_env; T_BK_GROUPS='backup-pull sudo';   case_ "backup-pull gained a group"               "backup-pull is in no other group" 1
backup_env; T_PASSWD=P;                       case_ "backup-pull has a password"               "backup-pull has no password" 1
backup_env; T_PASSWD=FAIL;                    case_ "passwd fails"                             "backup-pull has no password" 1
backup_env; chmod 770 "$BK/spool";            case_ "spool writable by the group"              "backup spool is not writable" 1
backup_env; echo 'result=failed' >"$BK/spool/status"
                                              case_ "last backup failed"                       "last backup run succeeded" 1
backup_env; rm "$BK/spool/status";            case_ "no status file"                           "last backup run succeeded" 1
backup_env; touch -d '2 days ago' "$BK"/spool/*.tar.age
                                              case_ "newest backup too old"                    "newest backup is under 26 hours" 1
backup_env; rm "$BK"/spool/*.tar.age;         case_ "no backup at all"                         "newest backup is under 26 hours" 1

if ! command -v dig >/dev/null 2>&1; then
  rm -f "$STUBS/dig"
  good_env;                                   case_ "dig not installed"                        "dig not installed" 1
fi

echo
echo "$PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
