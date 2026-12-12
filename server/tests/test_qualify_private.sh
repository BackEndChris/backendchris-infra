#!/usr/bin/env bash
# Tests for server/qualify-private.sh against a fake checkout and stubbed
# docker, ss and helper scripts. They show that the script refuses unsafe input
# and stops on every failure. They do NOT show that Docker or Caddy work on the
# server: only the live run does. Run on Linux with git, for example:
#   docker run --rm -v "$PWD:/repo:ro" postgres:18 bash /repo/server/tests/test_qualify_private.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../qualify-private.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STUBS="$WORK/stubs"; mkdir -p "$STUBS"
PASSED=0; FAILED=0
t() { local name="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "ok    $name"; PASSED=$((PASSED + 1)); else echo "FAIL  $name"; FAILED=$((FAILED + 1)); fi; }
stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" >"$STUBS/$1"; chmod +x "$STUBS/$1"; }

stub sleep   'exit 0'
stub id      'echo "${T_UID-0}"'
stub openssl 'echo "sha256 Fingerprint=AA:BB"'
stub ss      'printf "%s" "${T_SS-}"'
stub docker  '
[ "$1" = inspect ] && { echo "${T_HEALTH-healthy}"; exit 0; }
echo "docker $*" >>"$CALLS"
if [ "$1" = run ]; then # plain docker run: validation container, no network, so no address clash
  case " $* " in *" --network none "*) ;; *) echo "validation must use --network none" >&2; exit 1 ;; esac
  for a in "$@"; do case "$a" in --env-file) grab=1 ;; *) [ "${grab-0}" = 1 ] && { cp "$a" "$CALLS.envfile"; grab=0; } ;; esac; done
  exit "${T_VALIDATE_RC-0}"
fi
[ "$1" = compose ] || exit 1
shift
case "$1" in
  version) exit "${T_NOCOMPOSE-0}" ;;
  config) echo "caddy:test-image@sha256:abc"; exit 0 ;;
  ps) if [ "$2" = -q ]; then echo cid123; else [ -e "$RUNNING" ] && echo caddy; fi; exit 0 ;;
  # A compose one-off container would take the fixed address the running Caddy holds.
  run) if [ -e "$RUNNING" ]; then echo "Error response from daemon: failed to set up container networking: Address already in use" >&2; exit 1; fi
       exit "${T_VALIDATE_RC-0}" ;;
  up) [ "${T_NOSTART-0}" = 1 ] || : >"$RUNNING"; exit "${T_UP_RC-0}" ;;
  logs) echo "gate says no"; exit 0 ;;
  exec) printf "%s\n" "${T_CERT-}"; exit 0 ;;
esac'

fresh() {
  I="$WORK/infra"; H="$WORK/home"; CALLS="$WORK/calls"; RUNNING="$WORK/running"
  rm -rf "$I" "$H" "$CALLS" "$RUNNING"; mkdir -p "$I/server" "$I/caddy" "$H"
  : >"$CALLS"
  printf '.env\n' >"$I/.gitignore" # as in the real repository
  printf '#!/usr/bin/env bash\necho "render $*" >>"$CALLS"\nexit "${T_RENDER_RC-0}"\n' >"$I/server/render-legal.sh"
  printf '#!/usr/bin/env bash\necho "verify $*" >>"$CALLS"\nexit "${T_VERIFY_RC-0}"\n' >"$I/server/verify.sh"
  : >"$I/caddy/compose.yml"; : >"$I/caddy/Caddyfile"
  printf 'DOMAIN=qual.test\nACME_EMAIL=you@example.com\nSITE_MODE=private\nOWNER_IP=203.0.113.10\n' >"$I/caddy/.env.example"
  git -C "$I" init -q && git -C "$I" add -A &&
    git -C "$I" -c user.name=t -c user.email=t@example.com commit -qm base
  GOOD="$(git -C "$I" rev-parse HEAD)"
  T_CERT=$'-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----'
  export CALLS RUNNING T_CERT
  unset T_HEALTH T_SS T_NOCOMPOSE T_VALIDATE_RC T_NOSTART T_UP_RC T_RENDER_RC T_VERIFY_RC
}
run() { INFRA_DIR="$I" QUAL_SKIP_ROOT=1 QUAL_WAIT=2 QUAL_HEALTH_WAIT=2 QUAL_CERT_HOME="$H" PATH="$STUBS:$PATH" bash "$SCRIPT" "$@"; }
good() { run --owner-ip 198.51.100.23 --commit "$GOOD"; }
exit_is() { local want="$1" rc=0; shift; "$@" >/dev/null 2>&1 || rc=$?; [ "$rc" = "$want" ]; }
called() { grep -q "$1" "$CALLS"; }
not_started() { ! called "docker compose up"; }

fresh
t "complete run succeeds"                         exit_is 0 good
t "renders only the fictional pages"              called "render --private-test"
t ".env is mode 600"                              test "$(stat -c %a "$I/caddy/.env")" = 600
t ".env holds private mode and the address"       bash -c "grep -qx SITE_MODE=private '$I/caddy/.env' && grep -qx OWNER_IP=198.51.100.23 '$I/caddy/.env'"
t "caddy was validated, then started"             bash -c "grep -n 'docker run' '$CALLS' | head -1 | cut -d: -f1 | { read a; grep -n 'compose up' '$CALLS' | head -1 | cut -d: -f1 | { read b; [ \"\$a\" -lt \"\$b\" ]; }; }"
t "verify.sh ran in private mode"                 called "verify qual.test --private"
t "certificate exported, mode 644"                test "$(stat -c %a "$H/bc-qual-root.crt")" = 644
t "no temporary file left in home"                bash -c "[ -z \"\$(ls -A '$H' | grep -v '^bc-qual-root.crt$')\" ]"

fresh; good >/dev/null 2>&1; : >"$CALLS"
t "re-run succeeds while caddy runs"              exit_is 0 run --owner-ip 203.0.113.7 --commit "$GOOD"
t "re-run validated without a compose one-off"    bash -c "! grep -q 'compose run' '$CALLS'; grep -q '^docker run .*--network none' '$CALLS'"
t "re-run validated the NEW address"              grep -qx OWNER_IP=203.0.113.7 "$CALLS.envfile"
t "re-run updates the address"                    grep -qx OWNER_IP=203.0.113.7 "$I/caddy/.env"
t "re-run keeps the other lines"                  grep -qx DOMAIN=qual.test "$I/caddy/.env"

fresh; t "no commit is refused"                   exit_is 1 run --owner-ip 198.51.100.23
t "nothing started"                               not_started
t "short commit is refused"                       exit_is 1 run --owner-ip 198.51.100.23 --commit abc1234
t "other commit is refused"                       exit_is 1 run --owner-ip 198.51.100.23 --commit 0000000000000000000000000000000000000000
t "unknown option is refused"                     exit_is 1 run --owner-ip 198.51.100.23 --commit "$GOOD" --public
t "missing owner address is refused"              exit_is 1 run --commit "$GOOD"
for ip in 0.0.0.0 127.0.0.1 10.1.2.3 192.168.1.5 172.20.0.1 999.1.1.1 1.2.3 1.2.3.4.5 198.51.100.23/32 ::1 "198.51.100.23,8.8.8.8" a.b.c.d; do
  fresh; t "address '$ip' is refused"             exit_is 1 run --owner-ip "$ip" --commit "$GOOD"
  t "  and nothing was started"                   not_started
done
fresh; echo x >"$I/server/verify.sh"; t "local change to the checkout is refused" exit_is 1 good
t "  and nothing was started"                     not_started
fresh; touch "$I/untracked"; t "untracked file is refused" exit_is 1 good
fresh; rm "$I/caddy/Caddyfile"; t "missing file is refused" exit_is 1 good
fresh; T_NOCOMPOSE=1; export T_NOCOMPOSE; t "missing docker compose is refused" exit_is 1 good
fresh; printf 'SITE_MODE=public\n' >"$I/caddy/.env"; git -C "$I" status >/dev/null
t "public-mode .env is refused"                   exit_is 1 good
t "  and nothing was started"                     not_started
fresh; T_SS='LISTEN 0 4096 0.0.0.0:443 0.0.0.0:*'; export T_SS
t "port 443 in use is refused"                    exit_is 1 good
t "  and nothing was started"                     not_started
fresh; T_SS='LISTEN 0 4096 0.0.0.0:80 0.0.0.0:*'; export T_SS
t "port 80 in use is refused"                     exit_is 1 good
fresh; T_RENDER_RC=1; export T_RENDER_RC
t "failed page rendering stops"                   exit_is 1 good
t "  and nothing was started"                     not_started
t "  and no .env was written"                     test ! -e "$I/caddy/.env"
fresh; T_VALIDATE_RC=1; export T_VALIDATE_RC
t "invalid Caddyfile stops"                       exit_is 1 good
t "  and nothing was started"                     not_started
t "  and the new address was not installed"         bash -c "! grep -qx OWNER_IP=198.51.100.23 '$I/caddy/.env'"
fresh; good >/dev/null 2>&1; cp "$I/caddy/.env" "$WORK/env.before"; T_VALIDATE_RC=1; export T_VALIDATE_RC; : >"$CALLS"
t "invalid Caddyfile on re-run stops"             exit_is 1 run --owner-ip 203.0.113.7 --commit "$GOOD"
t "  and the live .env keeps the old address"      cmp -s "$WORK/env.before" "$I/caddy/.env"
t "  and caddy was not recreated"                  not_started
t "  and no candidate file is left"                bash -c "[ -z \"\$(ls -A '$I/caddy' | grep candidate)\" ]"
fresh; T_UP_RC=1; export T_UP_RC
t "failed compose up stops"                       exit_is 1 good
t "  and verify.sh did not run"                   bash -c "! grep -q '^verify' '$CALLS'"
fresh; T_NOSTART=1; export T_NOSTART
t "caddy that never runs stops"                   exit_is 1 good
t "  and verify.sh did not run"                   bash -c "! grep -q '^verify' '$CALLS'"
t "  and the log was shown"                       grep -q 'compose logs' "$CALLS"
fresh; T_HEALTH=starting; export T_HEALTH
t "caddy that never turns healthy stops"          exit_is 1 good
t "  and verify.sh did not run"                   bash -c "! grep -q '^verify' '$CALLS'"
fresh; T_HEALTH=unhealthy; export T_HEALTH
t "an unhealthy caddy stops"                      exit_is 1 good
t "  and the log was shown"                       grep -q 'compose logs' "$CALLS"
fresh; T_VERIFY_RC=3; export T_VERIFY_RC
t "a failing verify.sh fails the run"             exit_is 3 good
t "  but the certificate is still exported"       test -f "$H/bc-qual-root.crt"
fresh; T_CERT=$'-----BEGIN PRIVATE KEY-----\nxx\n-----END PRIVATE KEY-----'; export T_CERT
t "an export that holds a key is refused"         exit_is 1 good
t "  and no file is left"                         bash -c "[ -z \"\$(ls -A '$H')\" ]"
fresh; T_CERT="not a cert"; export T_CERT
t "an export that is no certificate is refused"   exit_is 1 good
fresh; t "no home to export to fails"             exit_is 1 env INFRA_DIR="$I" QUAL_SKIP_ROOT=1 QUAL_WAIT=2 QUAL_HEALTH_WAIT=2 QUAL_CERT_HOME="$WORK/nohome" PATH="$STUBS:$PATH" bash "$SCRIPT" --owner-ip 198.51.100.23 --commit "$GOOD"
fresh; t "refuses to run without root"            exit_is 1 env T_UID=1000 INFRA_DIR="$I" QUAL_CERT_HOME="$H" PATH="$STUBS:$PATH" bash "$SCRIPT" --owner-ip 198.51.100.23 --commit "$GOOD"

echo
echo "passed: $PASSED  failed: $FAILED"
[ "$FAILED" = 0 ]
