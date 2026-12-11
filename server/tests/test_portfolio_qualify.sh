#!/usr/bin/env bash
# Tests for server/portfolio-qualify.sh against a fake infra checkout, a fake portfolio
# repository and stubbed docker, ss, free, df and swapon. They show that the stages refuse
# unsafe input, stop at the first failure and detect each exposure problem. They do NOT show
# that Docker, the real portfolio scripts or Caddy work on the server: only the live run does.
# Runs as root or as an ordinary user on Linux with git, for example:
#   docker run --rm -v "$PWD:/repo:ro" ubuntu:24.04 bash -c \
#     'apt-get update -qq && apt-get install -y -qq git >/dev/null; bash /repo/server/tests/test_portfolio_qualify.sh'
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../portfolio-qualify.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STUBS="$WORK/stubs"; mkdir -p "$STUBS"
PASSED=0; FAILED=0
t() { local name="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "ok    $name"; PASSED=$((PASSED + 1)); else echo "FAIL  $name"; FAILED=$((FAILED + 1)); fi; }
stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" >"$STUBS/$1"; chmod +x "$STUBS/$1"; }

stub id      'echo "${T_UID-0}"'
stub openssl 'printf "%064d\n" "$RANDOM"'
stub swapon  '[ -n "${T_NOSWAP-}" ] || echo "/swapfile file 2G 0B -2"'
stub free    'printf "              total used free shared buff/cache available\nMem:           3900 800 1000 10 2000 %s\nSwap:          2047 100 %s\n" "${T_MEMAVAIL-2900}" "${T_SWAPFREE-1947}"'
stub df      'case "$*" in
  *"--output=avail -k"*) printf "Avail\n%s\n" "${T_DF_KB-30000000}" ;;
  *"used,avail"*) printf "Used Avail\n5000M 20000M\n" ;;
  *"--output=avail"*) if [ -e "$WORK/lowdisk" ]; then printf "Avail\n10M\n"; else printf "Avail\n%sM\n" "${T_DF_MB-20000}"; fi ;;
esac'
stub ss      'printf "%s\n" "${T_SS-LISTEN 0 4096 0.0.0.0:22 0.0.0.0:*
LISTEN 0 4096 0.0.0.0:80 0.0.0.0:*
LISTEN 0 4096 0.0.0.0:443 0.0.0.0:*
LISTEN 0 4096 127.0.0.53%lo:53 0.0.0.0:*}"'
stub docker '
echo "docker $*" >>"$CALLS"
case "$1" in
  stats) n=$(( $(cat "$WORK/statn" 2>/dev/null || echo 0) + 1 )); echo $n >"$WORK/statn"
         if [ $((n % 2)) = 0 ]; then echo "portfolio-app,1.5%,9.5MiB / 256MiB"; else echo "portfolio-app,1.5%,100MiB / 256MiB"; fi; echo "portfolio-portfolio-db-1,0.5%,0.2GiB / 512MiB"; exit 0 ;;
  port) printf "%s" "${T_PORTS-}"; exit 0 ;;
  image) case "$2" in inspect) [ -z "${T_NOIMAGE-}" ] || exit 1 ;; ls) echo "ghcr.io/backendchris/backendchris-portfolio:x 275MB" ;; esac; exit 0 ;;
  network) [ -z "${T_NONET-}" ] || exit 1
    case "$*" in *Internal*) echo "${T_INTERNAL-true}" ;; esac; exit 0 ;;
  compose)
    case "$2" in
      version) exit 0 ;;
      up) echo up >>"$WORK/caddy_up"
          if grep -q '^FRONT=portfolio' "$I/caddy/.env"; then echo 1 >"$WORK/front"; else : >"$WORK/front"; fi
          exit "${T_CADDY_UP_RC-0}" ;;
      ps) echo cid1; exit 0 ;;
    esac ;;
  exec)
    case "$*" in
      *"DROP DATABASE"*) echo "dropped" ;;
      *information_schema.tables*) [ -n "${T_FP_EMPTY-}" ] || echo projects ;;
      *string_agg*) if [ -e "$WORK/restored" ]; then echo "projects | ${T_ROWS-3} | ${T_FP_AFTER-hashA}"; else echo "projects | ${T_ROWS-3} | hashA"; fi ;;
      *pg_dump*) [ -n "${T_NOMARKER-}" ] || echo "row [PLACEHOLDER] text" ;;
      *pg_database_size*) echo "${T_DBMB-12}" ;;
      *portfolio_db_replaced_%*) printf "%s" "${T_REPLACED-}" ;;
      *wget*) exit "${T_WGET_RC-0}" ;;
    esac; exit 0 ;;
  inspect)
    fmt="$3"; name="$4"
    case "$fmt" in
      *Config.Env*) printf "SITE_MODE=%s\nOWNER_IP=%s\n" "${T_SITEMODE-private}" "${T_OWNER-198.51.100.23}"; [ ! -s "$WORK/front" ] || echo FRONT=portfolio ;;
      *"State.Status}} {{.State.Health"*) echo "${T_STATE-running healthy}" ;;
      *"State.Health.Status"*) echo "${T_CADDY_HEALTH-healthy}" ;;
      *State.Status*) echo running ;;
      *Networks*) if [ "$name" = portfolio-portfolio-db-1 ]; then echo "${T_DBNET-portfolio_backend }"; else echo "${T_APPNET-web portfolio_backend }"; fi ;;
      *Config.Image*) echo "ghcr.io/backendchris/backendchris-portfolio:$(cat "$WORK/image" 2>/dev/null)" ;;
    esac; exit 0 ;;
esac
exit 0'

fresh() {
  I="$WORK/infra"; P="$WORK/srv/portfolio"; R="$WORK/results"; REMOTE="$WORK/remote"
  CALLS="$WORK/calls"; export WORK CALLS I
  rm -rf "$I" "$WORK/srv" "$R" "$REMOTE" "$CALLS" "$WORK/image" "$WORK/front" "$WORK/caddy_up" "$WORK/lowdisk" "$WORK/restored" "$WORK/statn"; mkdir -p "$I/caddy" "$I/server" "$WORK/srv" "$REMOTE"
  : >"$CALLS"; chmod 755 "$WORK/srv"
  printf 'DOMAIN=qual.test\nSITE_MODE=private\nOWNER_IP=198.51.100.23\n' >"$I/caddy/.env"
  printf '#!/usr/bin/env bash\necho "verify $*" >>"$CALLS"\nexit "${T_VERIFY_RC-0}"\n' >"$I/server/verify.sh"
  printf '.env\n' >"$I/.gitignore"
  git -C "$I" init -q && git -C "$I" add -A && git -C "$I" -c user.name=t -c user.email=t@example.com commit -qm base
  INFRA="$(git -C "$I" rev-parse HEAD)"
  # fake portfolio remote with two commits
  git -C "$REMOTE" init -q; mkdir -p "$REMOTE/scripts" "$REMOTE/deploy"
  printf 'POSTGRES_PASSWORD=CHANGE-ME-a\nAPP_DB_PASSWORD=CHANGE-ME-b\nSITE_URL=https://example.test\n' >"$REMOTE/deploy/portfolio.env.example"
  : >"$REMOTE/compose.yml"; printf '.env\nstate/\nbackups/\n' >"$REMOTE/.gitignore"
  cat >"$REMOTE/scripts/build_image.sh" <<'B'
#!/usr/bin/env bash
echo "build-start $1" >>"$CALLS"
[ -z "${T_BUILD_DRAIN-}" ] || { touch "$WORK/lowdisk"; sleep 20; }
[ -z "${T_BUILD_FAIL-}" ] || exit 1
echo "build-end $1" >>"$CALLS"; echo image
B
  cat >"$REMOTE/scripts/deploy.sh" <<'D'
#!/usr/bin/env bash
cd "$(dirname "$0")/.."
echo "deploy $*" >>"$CALLS"
[ -z "${T_LEAK-}" ] || echo "$T_LEAK"
[ -z "${T_PLAIN_PW-}" ] || sed -n 's/^APP_DB_PASSWORD=//p' .env
mkdir -p state backups
cur="$(cat "$WORK/image" 2>/dev/null)"
case "$1" in
  --rollback) [ -n "${T_ROLLBACK_NOOP-}" ] || echo "$(cat state/previous)" >"$WORK/image" ;;
  --restore) : >"$WORK/restored" ;;
  *) [ "${T_FAIL_ON-}" != "$1" ] || { echo "$1 failed" >>state/history.log; exit "${T_DEPLOY_RC-1}"; }
     echo "$cur" >state/previous; echo "$1" >"$WORK/image"
     : >backups/b.dump ;;
esac
echo "ok $*" >>state/history.log
exit 0
D
  git -C "$REMOTE" add -A && git -C "$REMOTE" -c user.name=t -c user.email=t@example.com commit -qm old
  OLD="$(git -C "$REMOTE" rev-parse HEAD)"
  echo x >"$REMOTE/README"; git -C "$REMOTE" add -A && git -C "$REMOTE" -c user.name=t -c user.email=t@example.com commit -qm new
  NEW="$(git -C "$REMOTE" rev-parse HEAD)"
  unset T_UID T_NOSWAP T_DF_KB T_DF_MB T_SS T_PORTS T_NONET T_INTERNAL T_DBMB T_REPLACED T_WGET_RC T_SITEMODE T_OWNER \
    T_STATE T_CADDY_HEALTH T_DBNET T_APPNET T_VERIFY_RC T_BUILD_FAIL T_NOIMAGE T_ROLLBACK_NOOP T_FAIL_ON T_DEPLOY_RC T_CADDY_UP_RC T_MEMAVAIL T_SWAPFREE T_BUILD_DRAIN T_FP_EMPTY T_ROWS T_FP_AFTER T_NOMARKER T_LEAK T_PLAIN_PW QUAL_MIN_DISK_MB
}
run() { # run <stage> [args]
  local stage="$1"; shift
  INFRA_DIR="$I" PORTFOLIO_DIR="$P" PORTFOLIO_URL="$REMOTE" TRUST_UID="$(id -u)" QUAL_SKIP_ROOT=1 QUAL_RESULTS="$R" QUAL_INTERVAL=1 QUAL_GUARD_INTERVAL=1 \
    PATH="$STUBS:$PATH" bash "$SCRIPT" "$stage" --infra-commit "$INFRA" "$@"
}
prov() { run provision --portfolio-commit "$NEW" --old-commit "$OLD"; }
drill() { run drill --portfolio-commit "$NEW" --old-commit "$OLD"; }
exit_is() { local want="$1" rc=0; shift; "$@" >/dev/null 2>&1 || rc=$?; [ "$rc" = "$want" ]; }
called() { grep -q "$1" "$CALLS"; }
count() { grep -c "$1" "$CALLS"; }
provisioned() { fresh; prov >/dev/null 2>&1; : >"$CALLS"; }

# ---- refusals
fresh; t "no stage is refused"                       exit_is 1 bash "$SCRIPT"
fresh; t "unknown stage is refused"                  exit_is 1 run bogus
fresh; t "short infra commit is refused"             exit_is 1 env INFRA_DIR="$I" QUAL_SKIP_ROOT=1 QUAL_RESULTS="$R" PATH="$STUBS:$PATH" bash "$SCRIPT" check --infra-commit abc
fresh; t "other infra commit is refused"             exit_is 1 env INFRA_DIR="$I" QUAL_SKIP_ROOT=1 QUAL_RESULTS="$R" PATH="$STUBS:$PATH" bash "$SCRIPT" check --infra-commit 0000000000000000000000000000000000000000
fresh; touch "$I/untracked"; t "dirty infra checkout is refused" exit_is 1 run check
fresh; t "bad portfolio commit is refused"           exit_is 1 run provision --portfolio-commit nope --old-commit "$OLD"
fresh; t "same new and old commit is refused"        exit_is 1 run provision --portfolio-commit "$NEW" --old-commit "$NEW"
fresh; t "unknown option is refused"                 exit_is 1 run provision --public
fresh; t "refuses to run without root"               exit_is 1 env T_UID=1000 INFRA_DIR="$I" QUAL_RESULTS="$R" PATH="$STUBS:$PATH" bash "$SCRIPT" check --infra-commit "$INFRA"
fresh; T_NONET=1; export T_NONET; t "missing web network is refused" exit_is 1 prov
fresh; T_SITEMODE=public; export T_SITEMODE; t "caddy in public mode is refused" exit_is 1 prov
fresh; T_OWNER=203.0.113.9; export T_OWNER; t "caddy with another owner address is refused" exit_is 1 prov
fresh; T_DF_KB=1000; export T_DF_KB; t "low disk is refused"      exit_is 1 prov
t "  and nothing was cloned"                         test ! -e "$P"
fresh; T_NOSWAP=1; export T_NOSWAP; t "no swap is refused"        exit_is 1 prov

# ---- provision
fresh; t "provision succeeds"                        exit_is 0 prov
t "checkout is at the new commit"                    test "$(git -C "$P" rev-parse HEAD)" = "$NEW"
t "owned by the trusted user"                        test "$(stat -c %u "$P" "$P/.env" | sort -u)" = "$(id -u)"
t ".env is mode 600"                                 test "$(stat -c %a "$P/.env")" = 600
t "state and backups are mode 700"                   test "$(stat -c %a "$P/state" "$P/backups" | tr '\n' ' ')" = "700 700 "
t "passwords are generated 64-hex values"            bash -c "grep -qE '^POSTGRES_PASSWORD=[0-9]{64}\$' '$P/.env' && grep -qE '^APP_DB_PASSWORD=[0-9]{64}\$' '$P/.env'"
pw="$(sed -n 's/^POSTGRES_PASSWORD=//p' "$P/.env")"; pw2="$(sed -n 's/^APP_DB_PASSWORD=//p' "$P/.env")"
t "no password is written to the results"            bash -c "! grep -rqF -e '$pw' -e '$pw2' '$R'"
t "both images are built"                            bash -c "grep -q 'build-end $OLD' '$CALLS' && grep -q 'build-end $NEW' '$CALLS'"
t "measurements are summarised"                      grep -q "peak memory used" "$R"/provision-*.log
t "container peaks are reported"                     grep -q "container portfolio-app: peak memory 100 MB" "$R"/provision-*.log
t "no deployment happened yet"                       bash -c "! grep -q '^docker compose up' '$CALLS'; ! grep -q '^deploy' '$CALLS'"
pw="$(sed -n 's/^POSTGRES_PASSWORD=//p' "$P/.env")"; : >"$CALLS"
t "re-run succeeds"                                  exit_is 0 prov
t "re-run keeps the existing .env"                   test "$(sed -n 's/^POSTGRES_PASSWORD=//p' "$P/.env")" = "$pw"
fresh; T_BUILD_FAIL=1; export T_BUILD_FAIL; t "failed build stops" exit_is 1 prov
fresh; T_NOIMAGE=1; export T_NOIMAGE; t "missing image after build stops" exit_is 1 prov
fresh; mkdir -p "$P"; t "a non-git $P is refused"    exit_is 1 prov
fresh; t "unknown portfolio commit is refused"       exit_is 1 run provision --portfolio-commit 1111111111111111111111111111111111111111 --old-commit "$OLD"

# ---- builds: one at a time, guarded
fresh; prov >/dev/null 2>&1
t "builds run strictly one after the other"          test "$(grep '^build' "$CALLS" | awk '{print $1}' | tr '\n' ' ')" = "build-start build-end build-start build-end "
fresh; T_DF_MB=100; export T_DF_MB; t "too little disk stops before any build" exit_is 1 prov
t "  and no build started"                           bash -c "! grep -q build-start '$CALLS'"
fresh; T_MEMAVAIL=10; T_SWAPFREE=10; export T_MEMAVAIL T_SWAPFREE; t "too little memory stops before any build" exit_is 1 prov
t "  and no build started"                           bash -c "! grep -q build-start '$CALLS'"
fresh; T_BUILD_DRAIN=1; export T_BUILD_DRAIN; t "resources running out mid-build stops the build" exit_is 1 prov
t "  and the message says why"                       grep -q "critically low during: build" "$R"/provision-*.log
t "  and the second build never started"             bash -c "! grep -q 'build-start $NEW' '$CALLS'"
provisioned; T_MEMAVAIL=10; T_SWAPFREE=10; export T_MEMAVAIL T_SWAPFREE; t "the drill refuses to start under memory pressure" exit_is 1 drill
t "  and nothing was deployed"                       bash -c "! grep -q '^deploy' '$CALLS'"

# ---- drill
fresh; t "drill before provision is refused"         exit_is 1 drill
provisioned; t "full drill succeeds"                 exit_is 0 drill
t "sequence: init old, upgrade, rollback, redeploy, restore" test "$(grep '^deploy' "$CALLS" | awk '{print $2}' | tr '\n' ' ')" = "$OLD $NEW --rollback $NEW --restore "
t "old release is initialised first"                 bash -c "grep '^deploy' '$CALLS' | head -1 | grep -q -- '$OLD --init'"
t "restore uses the dump"                            called "deploy --restore backups/b.dump"
t "drill reports completion"                         grep -q "DRILL COMPLETE" "$R"/drill-*.log
t "checks ran after every step (5 times)"            test "$(count 'verify qual.test --private')" = 5
provisioned; T_REPLACED=$'portfolio_db_replaced_20261211101010\n'; export T_REPLACED
t "drill drops the database kept by the restore"     exit_is 0 drill
t "  DROP DATABASE was issued"                       called "DROP DATABASE"
provisioned; T_REPLACED='x; drop'; export T_REPLACED
t "an unexpected database name is refused"           exit_is 1 drill
provisioned; T_FAIL_ON="$OLD"; export T_FAIL_ON
t "failed first deployment stops"                    exit_is 1 drill
t "  and the upgrade never ran"                      bash -c "! grep -q 'deploy $NEW' '$CALLS'"
provisioned; T_FAIL_ON="$NEW"; export T_FAIL_ON
t "failed upgrade stops"                             exit_is 1 drill
t "  and no rollback or restore followed"            bash -c "! grep -q -- '--rollback\|--restore' '$CALLS'"
provisioned; T_ROLLBACK_NOOP=1; export T_ROLLBACK_NOOP
t "rollback that does not return to old stops"       exit_is 1 drill
provisioned; T_DF_MB=10; QUAL_MIN_DISK_MB=1; export T_DF_MB QUAL_MIN_DISK_MB
t "too little disk for a restore stops before it"    exit_is 1 drill
t "  and the restore never ran"                      bash -c "! grep -q -- '--restore' '$CALLS'"

# ---- restore integrity
provisioned; drill >/dev/null 2>&1
t "fingerprints before and after are kept"           test -s "$R/fingerprint-before.txt" -a -s "$R/fingerprint-after.txt"
t "fingerprints hold counts and hashes only"         grep -qE '^projects\|3\|hashA$' "$R/fingerprint-before.txt"
t "drill reports identical restored data"            grep -q "identical: 3 rows" "$R"/drill-*.log
provisioned; T_FP_AFTER=hashB; export T_FP_AFTER; t "restored data that differs fails the drill" exit_is 1 drill
t "  and says so"                                    grep -q "restored data differs" "$R"/drill-*.log
provisioned; T_NOMARKER=1; export T_NOMARKER; t "data without the fictional marker fails" exit_is 1 drill
t "  and nothing was restored"                       bash -c "! grep -q -- '--restore' '$CALLS'"
provisioned; T_FP_EMPTY=1; export T_FP_EMPTY; t "a database without tables fails"       exit_is 1 drill
provisioned; T_ROWS=0; export T_ROWS; t "a database without rows fails"                  exit_is 1 drill

# ---- no secrets in results
provisioned; T_LEAK='POSTGRES_PASSWORD=supersecretvalue1234567890 DATABASE_URL=postgresql+psycopg://portfolio_app:hunter2hunter2hunter2@db:5432/x'; export T_LEAK
t "a drill that echoes secrets still succeeds"       exit_is 0 drill
t "  assignments are redacted in the log"            grep -q 'POSTGRES_PASSWORD=\[redacted\]' "$R"/drill-*.log
t "  no secret appears anywhere in the results"      bash -c "! grep -rqE 'supersecretvalue|hunter2hunter2' '$R'"
provisioned; T_PLAIN_PW=1; export T_PLAIN_PW
t "a drill that prints a bare password still finishes" exit_is 0 drill
pw2="$(sed -n 's/^APP_DB_PASSWORD=//p' "$P/.env")"
t "  the leak scan deleted the file that held it"    bash -c "! grep -rqF -e '$pw2' '$R'"

# ---- every exposure or restriction problem fails the drill and the check stage
bad_case() { # bad_case <description> <VAR=value> ...
  local desc="$1"; shift
  provisioned; export "$@"
  t "$desc fails the checks"                         exit_is 1 run check
  local v; for v in "$@"; do unset "${v%%=*}"; done
}
bad_case "a published app port"                      T_PORTS="8000/tcp -> 0.0.0.0:8000"
bad_case "a database on the web network"             T_DBNET="portfolio_backend web "
bad_case "an app missing the web network"            T_APPNET="portfolio_backend "
bad_case "a backend network with a route out"        T_INTERNAL=false
bad_case "port 8000 listening on all addresses"      T_SS=$'LISTEN 0 4096 0.0.0.0:22 x\nLISTEN 0 4096 0.0.0.0:8000 x'
bad_case "port 5432 listening on a public address"   T_SS=$'LISTEN 0 4096 0.0.0.0:22 x\nLISTEN 0 4096 203.0.113.5:5432 x'
bad_case "an unexpected listener"                    T_SS=$'LISTEN 0 4096 0.0.0.0:22 x\nLISTEN 0 4096 0.0.0.0:9999 x'
bad_case "an unreadable port list"                   T_SS=""
bad_case "an unhealthy app"                          T_STATE="running unhealthy"
bad_case "a caddy that is no longer private"         T_SITEMODE=public
bad_case "a changed owner address in caddy"          T_OWNER=203.0.113.9
bad_case "a failing verify.sh"                       T_VERIFY_RC=2
provisioned; chmod 644 "$P/.env"; t "a world-readable .env fails the checks" exit_is 1 run check
provisioned; chmod 755 "$P/backups"; t "readable backups fail the checks"  exit_is 1 run check
provisioned; chmod g+w "$P/compose.yml"; t "a group-writable file fails the checks" exit_is 1 run check
if [ "$(id -u)" = 0 ]; then provisioned; chown 1000 "$P/compose.yml"; t "a file owned by another user fails the checks" exit_is 1 run check; fi
provisioned; t "healthy state passes the check stage" exit_is 0 run check

# ---- route
provisioned; t "route sets FRONT and recreates caddy" exit_is 0 run route
t "  FRONT=portfolio is in caddy/.env"               grep -qx FRONT=portfolio "$I/caddy/.env"
t "  caddy was recreated"                            test -s "$WORK/caddy_up"
provisioned; T_WGET_RC=1; export T_WGET_RC
t "caddy that cannot reach the app fails"            exit_is 1 run route
provisioned; T_STATE="running unhealthy"; export T_STATE
t "route refuses an unhealthy app"                   exit_is 1 run route
t "  and does not touch caddy/.env"                  bash -c "! grep -q FRONT '$I/caddy/.env'"
provisioned; printf 'FRONT=portfolio\n' >>"$I/caddy/.env"; : >"$WORK/front"
t "route --off removes FRONT"                        exit_is 0 run route --off
t "  FRONT is gone from caddy/.env"                  bash -c "! grep -q FRONT '$I/caddy/.env'"
provisioned; T_CADDY_UP_RC=1; export T_CADDY_UP_RC
t "failing caddy restart stops"                      exit_is 1 run route

# ---- measure
provisioned; t "measure samples and summarises"      exit_is 0 run measure --seconds 2
t "  summary was printed"                            grep -q "peak swap used" "$R"/measure-*.log
fresh; t "a non-numeric duration is refused"         exit_is 1 run measure --seconds x

echo
echo "passed: $PASSED  failed: $FAILED"
[ "$FAILED" = 0 ]
