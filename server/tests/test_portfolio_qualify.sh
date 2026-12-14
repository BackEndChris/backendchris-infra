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
  logs) printf "%s\n" "${T_LOGS-INFO: 198.51.100.23:5000 - \"GET / HTTP/1.1\" 200 OK
INFO: 198.51.100.23:5001 - \"GET /about HTTP/1.1\" 200 OK
INFO: 172.30.0.2:4000 - \"GET /health HTTP/1.1\" 200 OK}"; exit 0 ;;
  volume)
    case "$2" in
      inspect) case "$3" in
                 caddy_data) [ -z "${T_NO_CADDYDATA-}" ] || exit 1 ;;
                 portfolio_db) { [ -z "${T_NOVOLUME-}" ] && [ ! -e "$WORK/vol_removed" ]; } || exit 1 ;;
               esac; exit 0 ;;
      rm) echo "volume rm $3" >>"$WORK/removed"; [ "$3" != portfolio_db ] || : >"$WORK/vol_removed"; exit 0 ;;
    esac; exit 0 ;;
  ps) [ -e "$WORK/downed" ] && exit 0
      case "$*" in *--format*) printf "portfolio-app\nportfolio-portfolio-db-1\n"; [ -z "${T_EXTRA_CTR-}" ] || echo "$T_EXTRA_CTR" ;; *) echo cidx ;; esac; exit 0 ;;
  image) case "$2" in inspect) [ -z "${T_NOIMAGE-}" ] || exit 1 ;; ls) echo "ghcr.io/backendchris/backendchris-portfolio:x 275MB" ;; esac; exit 0 ;;
  network) [ -z "${T_NONET-}" ] || exit 1
    case "$*" in *Internal*) echo "${T_INTERNAL-true}" ;; esac; exit 0 ;;
  compose)
    case " $* " in *" down "*) : >"$WORK/downed"; exit "${T_DOWN_RC-0}" ;; esac
    case "$2" in
      version) exit 0 ;;
      up) echo up >>"$WORK/caddy_up"
          if grep -q '^FRONT=portfolio' "$I/caddy/.env"; then echo 1 >"$WORK/front"; else : >"$WORK/front"; fi
          exit "${T_CADDY_UP_RC-0}" ;;
      ps) echo cid1; exit 0 ;;
    esac ;;
  exec)
    if [ "$2" = -i ] && [ "$4" = psql ]; then
      q="$(cat)"
      case "$q" in *admin_user*) echo "${T_ADMINS-0}" ;; *string_agg*) echo "public.projects|3|hashA" ;; *format*) echo public.projects ;; *to_regclass*) echo f ;; esac; exit 0
    fi
    case "$*" in
      *urlopen*) echo "${T_READY-200}" ;;
      *pg_dump*-Fc*) [ -z "${T_BACKUP_FAIL-}" ] || exit 1; [ -n "${T_BACKUP_EMPTY-}" ] || echo PGDMP-fictional-binary ;;
      *pg_restore*) [ -n "${T_NOTOC-}" ] || printf "; Archive created\n; TOC entry 1\n" ;;
      *"table_schema not in"*) echo "${T_OTHER_SCHEMA-0}" ;;
      *"from pg_database order by"*) printf "%b\n" "${T_DBNAMES-postgres\\nportfolio_db}" ;;
      *"DROP DATABASE"*) echo "dropped" ;;
      *information_schema.tables*) [ -n "${T_FP_EMPTY-}" ] || echo projects ;;
      *string_agg*) if [ -e "$WORK/damaged" ]; then echo "projects | ${T_ROWS-3} | hashDAMAGED"; elif [ -e "$WORK/restored" ]; then echo "projects | ${T_ROWS-3} | ${T_FP_AFTER-hashA}"; else echo "projects | ${T_ROWS-3} | hashA"; fi ;;
      *pg_dump*) [ -n "${T_NOMARKER-}" ] || echo "row [PLACEHOLDER] text" ;;
      *pg_database_size*) echo "${T_DBMB-12}" ;;
      *portfolio_db_replaced_%*) printf "%s" "${T_REPLACED-}" ;;
      *wget*) exit "${T_WGET_RC-0}" ;;
    esac; exit 0 ;;
  inspect)
    fmt="$3"; name="$4"
    case "$fmt" in
      *Config.Env*) printf "SITE_MODE=%s\nOWNER_IP=%s\n" "${T_SITEMODE-private}" "${T_OWNER-198.51.100.23}"; [ ! -s "$WORK/front" ] || echo FRONT=portfolio; [ -z "${T_LEGAL_REAL-}" ] || echo LEGAL_PAGES=real ;;
      *StartedAt*) if [ "$name" = portfolio-app ]; then echo "t0$(cat "$WORK/restarted_app" 2>/dev/null)"; else echo "t0$(cat "$WORK/restarted_db" 2>/dev/null)"; fi ;;
      "{{.Image}}") echo "sha256:img$(cat "$WORK/imgid" 2>/dev/null)" ;;
      "{{.Id}}") echo "caddyid" ;;
      *"State.Status}} {{.State.Health"*) echo "${T_STATE-running healthy}" ;;
      *"State.Health.Status"*) echo "${T_CADDY_HEALTH-healthy}" ;;
      *State.Status*) if [ "$name" = portfolio-portfolio-db-1 ]; then echo "${T_DB_STATE-running}"; else echo running; fi ;;
      *Networks*) if [ "$name" = portfolio-portfolio-db-1 ]; then echo "${T_DBNET-portfolio_backend }"; else echo "${T_APPNET-web portfolio_backend }"; fi ;;
      *Config.Image*) echo "ghcr.io/backendchris/backendchris-portfolio:$(cat "$WORK/image" 2>/dev/null)" ;;
    esac; exit 0 ;;
esac
exit 0'

fresh() {
  I="$WORK/infra"; P="$WORK/srv/portfolio"; R="$WORK/results"; REMOTE="$WORK/remote"
  CALLS="$WORK/calls"; export WORK CALLS I
  rm -rf "$I" "$WORK/srv" "$R" "$REMOTE" "$CALLS" "$WORK/image" "$WORK/front" "$WORK/caddy_up" "$WORK/lowdisk" "$WORK/restored" "$WORK/statn" \
    "$WORK/downed" "$WORK/vol_removed" "$WORK/removed" "$WORK/restarted_app" "$WORK/restarted_db" "$WORK/damaged" "$WORK/imgid" "$WORK/dbs_changed" "$WORK/legal-test" "$WORK/backups-out"
  mkdir -p "$I/caddy" "$I/server" "$WORK/srv" "$REMOTE" "$WORK/legal-test"
  printf 'PRIVATE-TEST fictional\n' >"$WORK/legal-test/impressum.html"; printf 'PRIVATE-TEST fictional\n' >"$WORK/legal-test/datenschutz.html"
  : >"$CALLS"; chmod 755 "$WORK/srv"
  printf 'DOMAIN=qual.test\nSITE_MODE=private\nOWNER_IP=198.51.100.23\n' >"$I/caddy/.env"
  printf '#!/usr/bin/env bash\necho "verify $*" >>"$CALLS"\nexit "${T_VERIFY_RC-0}"\n' >"$I/server/verify.sh"
  mkdir -p "$I/backups"; cp "$HERE/../../backups/lib.sh" "$I/backups/"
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
echo "minfree ${MIN_FREE_MB-unset}" >>"$CALLS"
echo "deploy $*" >>"$CALLS"
[ -z "${T_LEAK-}" ] || echo "$T_LEAK"
[ -z "${T_PLAIN_PW-}" ] || sed -n 's/^APP_DB_PASSWORD=//p' .env
mkdir -p state backups
cur="$(cat "$WORK/image" 2>/dev/null)"
case "$1" in
  --rollback) [ -n "${T_ROLLBACK_NOOP-}" ] || echo "$(cat state/previous)" >"$WORK/image" ;;
  --restore) if [ "${MIN_FREE_MB-0}" -gt 100000 ]; then
               [ -z "${T_NOREFUSE-}" ] || { : >"$WORK/restored"; echo "ok $*" >>state/history.log; exit 0; }
               [ -z "${T_REFUSE_WRONG-}" ] || { echo "the dump could not be restored" >&2; exit 1; }
               [ -z "${T_REFUSE_DAMAGE-}" ] || : >"$WORK/damaged"
               [ -z "${T_REFUSE_APP_RESTART-}" ] || echo 2 >"$WORK/restarted_app"
               [ -z "${T_REFUSE_DB_RESTART-}" ] || echo 2 >"$WORK/restarted_db"
               [ -z "${T_REFUSE_IMGID-}" ] || echo 2 >"$WORK/imgid"
               [ -z "${T_REFUSE_PTR-}" ] || echo changed >state/previous
               [ -z "${T_REFUSE_DBS-}" ] || : >"$WORK/dbs_changed"
               [ -z "${T_REFUSE_GUARD-}" ] || exit 99
               echo "not enough free disk for restoring a dump: 100000000 MB needed" >&2; exit 1
             fi
             : >"$WORK/restored" ;;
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
    T_STATE T_CADDY_HEALTH T_DBNET T_APPNET T_VERIFY_RC T_BUILD_FAIL T_NOIMAGE T_ROLLBACK_NOOP T_FAIL_ON T_DEPLOY_RC T_CADDY_UP_RC T_MEMAVAIL T_SWAPFREE T_BUILD_DRAIN T_FP_EMPTY T_ROWS T_FP_AFTER T_NOMARKER T_LEAK T_PLAIN_PW QUAL_MIN_DISK_MB \
    T_LOGS T_NO_CADDYDATA T_NOVOLUME T_DOWN_RC T_READY T_DBNAMES T_LEGAL_REAL T_DB_STATE T_NOREFUSE T_REFUSE_WRONG T_REFUSE_DAMAGE T_REFUSE_APP_RESTART T_REFUSE_DB_RESTART T_REFUSE_IMGID T_REFUSE_PTR T_REFUSE_DBS T_REFUSE_GUARD T_ADMINS T_EXTRA_CTR T_BACKUP_FAIL T_BACKUP_EMPTY T_NOTOC T_OTHER_SCHEMA T_BACKUP_DIR
}
run() { # run <stage> [args]
  local stage="$1"; shift
  QUAL_BACKUP_DIR="${T_BACKUP_DIR-$WORK/backups-out}" QUAL_LEGAL_TEST_DIR="$WORK/legal-test" QUAL_ALLOW_PDIR=1 INFRA_DIR="$I" PORTFOLIO_DIR="$P" PORTFOLIO_URL="$REMOTE" TRUST_UID="$(id -u)" QUAL_SKIP_ROOT=1 QUAL_RESULTS="$R" QUAL_INTERVAL=1 QUAL_GUARD_INTERVAL=1 \
    PATH="$STUBS:$PATH" bash "$SCRIPT" "$stage" --infra-commit "$INFRA" "$@"
}
prov() { run provision --portfolio-commit "$NEW" --old-commit "$OLD"; }
drill() { run drill --portfolio-commit "$NEW" --old-commit "$OLD"; }
exit_is() { local want="$1" rc=0; shift; "$@" >/dev/null 2>&1 || rc=$?; [ "$rc" = "$want" ]; }
called() { grep -q "$1" "$CALLS"; }
count() { grep -c -- "$1" "$CALLS"; }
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
t "sequence: init old, upgrade, rollback, redeploy, refused restore, restore" test "$(grep '^deploy' "$CALLS" | awk '{print $2}' | tr '\n' ' ')" = "$OLD $NEW --rollback $NEW --restore --restore "
t "old release is initialised first"                 bash -c "grep '^deploy' '$CALLS' | head -1 | grep -q -- '$OLD --init'"
t "restore uses the dump"                            called "deploy --restore backups/b.dump"
t "refused restore ran with the impossible limit"    bash -c "grep -B1 -- 'deploy --restore' '$CALLS' | grep minfree | head -1 | grep -qx 'minfree 100000000'"
t "real restore ran with the default limit"          bash -c "grep -B1 -- 'deploy --restore' '$CALLS' | grep minfree | tail -1 | grep -qx 'minfree unset'"
t "refusal happened before the real restore"         test "$(grep -c -- '--restore' "$CALLS")" = 2
t "drill says the refusal left everything unchanged" grep -q "data identical to before the refusal" "$R"/drill-*.log
t "drill reports completion"                         grep -q "DRILL COMPLETE" "$R"/drill-*.log
t "checks ran after every step (6 times)"            test "$(count 'verify qual.test --private')" = 6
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
t "  and only the refused restore ran"               test "$(count '--restore')" = 1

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

# ---- the refused restore (insufficient disk space) must change nothing
refuse_case() { # refuse_case <description> <VAR=1>
  provisioned; export "$2"
  t "$1 fails the drill"                             exit_is 1 drill
  t "  and the real restore never ran"               test "$(count '--restore')" = 1
  unset "${2%%=*}"
}
refuse_case "a restore that is not refused"          T_NOREFUSE=1
refuse_case "a failure for another reason"           T_REFUSE_WRONG=1
refuse_case "a refusal that damaged the data"        T_REFUSE_DAMAGE=1
refuse_case "a refusal that restarted the app"       T_REFUSE_APP_RESTART=1
refuse_case "a refusal that restarted the database"  T_REFUSE_DB_RESTART=1
refuse_case "a refusal that changed the image"       T_REFUSE_IMGID=1
refuse_case "a refusal that moved the pointers"      T_REFUSE_PTR=1
refuse_case "a stop by the resource guard"           T_REFUSE_GUARD=1
provisioned; T_REFUSE_DAMAGE=1; export T_REFUSE_DAMAGE; drill >/dev/null 2>&1; unset T_REFUSE_DAMAGE
t "  the failure names the data change"              grep -q "data identical to before the refusal" "$R"/drill-*.log

# ---- new checks in every check stage
bad_case "an app that is not ready"                  T_READY=503
bad_case "Caddy serving real legal pages"            T_LEGAL_REAL=1
bad_case "a database without the fictional marker"   T_NOMARKER=1
provisioned; rm "$WORK/legal-test/impressum.html"; t "a missing fictional legal page fails the checks" exit_is 1 run check
provisioned; echo real >"$WORK/legal-test/datenschutz.html"; t "a legal page without the marker fails the checks" exit_is 1 run check

# ---- reset: guarded, fictional and private only
provisioned; drill >/dev/null 2>&1; : >"$CALLS"
t "reset without confirmation is refused"            exit_is 1 run reset
t "  and nothing was removed"                        bash -c "[ ! -e '$WORK/downed' ] && [ ! -e '$WORK/removed' ]"
t "reset succeeds on the fictional seed"             exit_is 0 run reset --yes-fictional
t "  the volume portfolio_db was removed by name"    grep -qx "volume rm portfolio_db" "$WORK/removed"
t "  nothing else was removed"                       test "$(wc -l <"$WORK/removed")" = 1
t "  compose down ran without -v"                    bash -c "grep -q 'compose.* down' '$CALLS' && ! grep -qE 'down.* -v|down.*--volumes' '$CALLS'"
t "  Caddy was never started, stopped or recreated"  bash -c "! grep -qE 'compose up|docker (stop|rm|restart|kill)|volume rm caddy' '$CALLS'"
t "  the certificate volume was not touched"         bash -c "! grep -q 'caddy_data' '$WORK/removed'"
t "  local dumps are gone"                           bash -c "[ -z \"\$(ls '$P/backups' 2>/dev/null)\" ]"
t "  release pointers are gone"                      bash -c "[ ! -e '$P/state/current' ] && [ ! -e '$P/state/previous' ]"
t "  .env and the history were kept"                 bash -c "[ -f '$P/.env' ] && [ -f '$P/state/history.log' ]"
t "  reset reports completion"                       grep -q "RESET COMPLETE" "$R"/reset-*.log
t "  a qualification backup exists outside the checkout" bash -c "ls '$WORK/backups-out'/portfolio-fictional-*.dump >/dev/null"
t "  the backup is private (dir 700, file 600)"        bash -c "[ \"\$(stat -c %a '$WORK/backups-out')\" = 700 ] && [ \"\$(stat -c %a '$WORK/backups-out'/*.dump | sort -u)\" = 600 ]"
t "  the backup is outside everything that was deleted" bash -c "case '$WORK/backups-out/' in '$P'/*) exit 1 ;; esac; [ -s '$WORK/backups-out'/portfolio-fictional-*.dump ]"
t "  the backup survived the reset"                    bash -c "[ -n \"\$(ls '$WORK/backups-out')\" ]"
t "  the log gives the restore command"                grep -q "deploy.sh --restore $WORK/backups-out" "$R"/reset-*.log
t "  the backup was made before anything was removed"  bash -c "grep -n 'pg_dump\|pg_restore' '$CALLS' | head -1 | cut -d: -f1 | { read a; grep -n 'down\|volume rm' '$CALLS' | head -1 | cut -d: -f1 | { read b; [ \"\$a\" -lt \"\$b\" ]; }; }"
t "  compose was scoped to the portfolio project"     grep -q "compose -p portfolio.* down" "$CALLS"
t "  nothing was pruned and no unrelated resource was removed" bash -c "! grep -qE 'prune|image rm|network rm|docker rm|volume rm (caddy|web)' '$CALLS'; [ \"\$(cat '$WORK/removed')\" = 'volume rm portfolio_db' ]"
t "  a second reset finds nothing to do"             exit_is 0 run reset --yes-fictional
refuse_reset() { # refuse_reset <description> <VAR=value>
  provisioned; drill >/dev/null 2>&1; export "$2"
  t "reset is refused: $1"                           exit_is 1 run reset --yes-fictional
  t "  and nothing was removed"                      bash -c "[ ! -e '$WORK/downed' ] && [ ! -e '$WORK/removed' ] && [ -e '$P/state/previous' ]"
  unset "${2%%=*}"
}
refuse_reset "Caddy in public mode"                  T_SITEMODE=public
refuse_reset "another owner address in Caddy"        T_OWNER=203.0.113.9
refuse_reset "Caddy serving real legal pages"        T_LEGAL_REAL=1
refuse_reset "data without the fictional marker"     T_NOMARKER=1
refuse_reset "an empty database"                     T_ROWS=0
refuse_reset "an unexpected extra database"          T_DBNAMES='postgres\nportfolio_db\nreal_customers'
refuse_reset "a database that is not running"        T_DB_STATE=exited
refuse_reset "a missing certificate volume"          T_NO_CADDYDATA=1
refuse_reset "a database kept by an earlier restore (content unverified)" T_DBNAMES='postgres\nportfolio_db\nportfolio_db_replaced_20261211101010'
refuse_reset "a malformed extra database name"       T_DBNAMES='postgres\nportfolio_db\nportfolio_db_replaced_x; drop'
refuse_reset "tables outside the public schema"      T_OTHER_SCHEMA=2
refuse_reset "a container that is not part of the stack" T_EXTRA_CTR=someone-elses-container
refuse_reset "a database content that differs from the proven seed" T_ROWS=4
refuse_reset "a backup that cannot be written"       T_BACKUP_FAIL=1
refuse_reset "an empty backup"                       T_BACKUP_EMPTY=1
refuse_reset "a backup that pg_restore cannot read"  T_NOTOC=1
refuse_reset "a backup folder inside the checkout"   T_BACKUP_DIR="$WORK/srv/portfolio/backups"
provisioned; drill >/dev/null 2>&1; rm "$R/fingerprint-after.txt"
t "reset is refused without a baseline fingerprint"  exit_is 1 run reset --yes-fictional
t "  and nothing was removed"                        bash -c "[ ! -e '$WORK/downed' ] && [ ! -e '$WORK/removed' ]"
provisioned; drill >/dev/null 2>&1; echo "projects|3|hashOTHER" >"$R/fingerprint-after.txt"
t "reset is refused when the baseline differs"       exit_is 1 run reset --yes-fictional
provisioned; drill >/dev/null 2>&1; chmod 664 "$R/fingerprint-after.txt"
t "reset is refused when the baseline is group-writable" exit_is 1 run reset --yes-fictional
if [ "$(id -u)" = 0 ]; then provisioned; drill >/dev/null 2>&1; chown 1000 "$R/fingerprint-after.txt"
  t "reset is refused when the baseline belongs to another user" exit_is 1 run reset --yes-fictional; fi
provisioned; drill >/dev/null 2>&1; chmod g+w "$P/compose.yml"
t "reset is refused when permissions are loosened"   exit_is 1 run reset --yes-fictional
fresh; t "reset before provision is refused"         exit_is 1 run reset --yes-fictional
provisioned; T_NOVOLUME=1; export T_NOVOLUME
t "reset without a volume does nothing and succeeds" exit_is 0 run reset --yes-fictional
t "  and removes no volume"                          test ! -e "$WORK/removed"
unset T_NOVOLUME

# ---- visitor: counts only
provisioned; t "visitor check passes on a healthy log" exit_is 0 run visitor
t "  completion is reported"                         grep -q "VISITOR CHECK COMPLETE" "$R"/visitor-*.log
t "  no address appears in the output"               bash -c "! grep -rqE '198\.51\.100|172\.30\.0' '$R'/visitor-*.log"
t "  counts are reported"                            grep -q "owner's address: 2" "$R"/visitor-*.log
provisioned; T_LOGS='INFO: 172.30.0.2:4000 - "GET /health HTTP/1.1" 200 OK'; export T_LOGS
t "no request with the owner's address fails"        exit_is 1 run visitor
provisioned; T_LOGS=$'INFO: 198.51.100.23:1 - "GET / HTTP/1.1" 200 OK\nINFO: 172.30.0.2:4000 - "GET /about HTTP/1.1" 200 OK'; export T_LOGS
t "a visitor request logged as Caddy's address fails" exit_is 1 run visitor
provisioned; T_LOGS='INFO: 198.51.100.230:1 - "GET / HTTP/1.1" 200 OK'; export T_LOGS
t "a longer address is not mistaken for the owner's"  exit_is 1 run visitor
provisioned; T_LOGS=$'INFO: 198.51.100.23:1 - "GET / HTTP/1.1" 200 OK\nINFO: 8.8.8.8:1 - "GET / HTTP/1.1" 200 OK'; export T_LOGS
t "other addresses are reported but do not fail"     exit_is 0 run visitor
t "  and are counted"                                grep -q "informational): 1" "$R"/visitor-*.log
provisioned; T_LOGS=$'INFO: Uvicorn running on http://0.0.0.0:8000\nINFO: 198.51.100.23:1 - "GET / HTTP/1.1" 200 OK'; export T_LOGS
t "the app's startup line passes"                    exit_is 0 run visitor
t "  and 0.0.0.0 is not counted as another address"  grep -q "informational): 0" "$R"/visitor-*.log
unset T_LOGS
provisioned; T_STATE="running unhealthy"; export T_STATE; t "visitor refuses an unhealthy app" exit_is 1 run visitor
unset T_STATE

# ---- measure
provisioned; t "measure samples and summarises"      exit_is 0 run measure --seconds 2
t "  summary was printed"                            grep -q "peak swap used" "$R"/measure-*.log
fresh; t "a non-numeric duration is refused"         exit_is 1 run measure --seconds x


# ---- launch candidate stages: the refusals (the success paths are rehearsed with real images)
cand() { run "$1" --portfolio-commit "$NEW" --old-commit "$OLD"; }
deployed() { provisioned; echo "$OLD" >"$P/state/current"; echo "$OLD" >"$WORK/image"; }
deployed; t "baseline confirms the expected release"   exit_is 0 cand baseline
t "  and changes nothing"                             bash -c "! grep -qE '^deploy|compose up|volume (rm|create)' '$CALLS'"
deployed; echo "$NEW" >"$P/state/current"
t "baseline refuses another recorded release"         exit_is 1 cand baseline
t "upgrade refuses another recorded release"          exit_is 1 cand upgrade
t "  before any deploy, backup or marker"             bash -c "! grep -q '^deploy' '$CALLS' && [ ! -e '$P/state/qualification' ]"
deployed; echo "$NEW" >"$WORK/image"
t "baseline refuses another running image"            exit_is 1 cand baseline
deployed; printf 'old=x\nnew=y\n' >"$P/state/qualification"
t "upgrade refuses another qualification's marker"    exit_is 1 cand upgrade
deployed; t "backup needs the upgrade first"          exit_is 1 run backup
deployed; : >"$P/state/qualification"; T_ADMINS=0; export T_ADMINS
t "backup needs the admin account"                    exit_is 1 run backup
unset T_ADMINS

marked_run() { deployed; printf 'old=%s\nnew=%s\n' "$OLD" "$NEW" >"$P/state/qualification"; echo "$NEW" >"$WORK/image"; }
export_dir() { # a well-formed export that matches the live .env
  X="$WORK/export"; rm -rf "$X"; mkdir -p "$X"; echo dump >"$X/portfolio_db.dump"; echo tar >"$X/media.tar"; echo fp >"$X/FINGERPRINT"
  echo "$(sha256sum <"$P/.env" | cut -d' ' -f1)  ./portfolio.env" >"$X/SHA256SUMS"
  (cd "$X" && for f in portfolio_db.dump media.tar FINGERPRINT SHA256SUMS; do echo "$(sha256sum <"$f" | cut -d' ' -f1)  $f"; done >EXPORT.SHA256)
  SUM="$(sha256sum <"$X/EXPORT.SHA256" | cut -d' ' -f1)"
}
no_restore() { ! grep -q -- '--restore' "$CALLS" && [ -z "$(ls "$WORK/backups-out" 2>/dev/null)" ]; }
marked_run; export_dir
t "restore refuses a wrong export hash"               exit_is 1 run restore --files "$X" --sums-sha256 "$(printf '0%.0s' {1..64})"
t "  nothing restored, no copy left"                  no_restore
echo changed >>"$X/portfolio_db.dump"
t "restore refuses a file changed after the export"   exit_is 1 run restore --files "$X" --sums-sha256 "$SUM"
t "  nothing restored, no copy left"                  no_restore
export_dir; echo other >>"$P/.env"
t "restore refuses when the backed-up .env differs"   exit_is 1 run restore --files "$X" --sums-sha256 "$SUM"
t "  nothing restored"                                no_restore
marked_run; export_dir; rm "$X/media.tar"
t "restore refuses a missing file"                    exit_is 1 run restore --files "$X" --sums-sha256 "$SUM"

reset_refused() { # reset_refused <description>
  t "launch-reset refuses $1"                          exit_is 1 run launch-reset --yes-delete-qualification-data
  t "  and removed nothing"                            bash -c "[ ! -e '$WORK/removed' ] && [ ! -e '$WORK/downed' ]"
}
marked_run; t "launch-reset without the flag is refused" exit_is 1 run launch-reset
t "  and removed nothing"                             test ! -e "$WORK/removed"
deployed; reset_refused "without a qualification marker"
marked_run; mkdir -p "$WORK/legal"; : >"$WORK/legal/published"; export LEGAL_BASE="$WORK/legal"; reset_refused "after the site was public"; unset LEGAL_BASE
marked_run; export T_LEGAL_REAL=1; reset_refused "with real legal pages"; unset T_LEGAL_REAL
marked_run; export T_SITEMODE=public; reset_refused "in public mode"; unset T_SITEMODE
marked_run; export T_NOMARKER=1; reset_refused "data without the fictional marker"; unset T_NOMARKER
marked_run; export T_DBNAMES='postgres\nportfolio_db\nother'; reset_refused "an unexpected database"; unset T_DBNAMES
marked_run; echo "$OLD" >"$WORK/image"; reset_refused "when another release runs"

echo
echo "passed: $PASSED  failed: $FAILED"
[ "$FAILED" = 0 ]
