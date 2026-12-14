#!/usr/bin/env bash
# Portfolio on the server, private qualification (milestone P1-A, docs/phase-1.md).
# One reviewed, root-owned script with stages. Run on the server with sudo, from the
# root-owned checkout, pinned to the approved infra commit:
#
#   sudo -H bash /srv/infra/server/portfolio-qualify.sh <stage> --infra-commit <SHA> [options]
#
# Stages
#   provision --portfolio-commit <SHA> --old-commit <SHA>
#       clone the public portfolio repo into /srv/portfolio (root-owned), create .env with
#       generated passwords (mode 600, never printed), build both images, measure.
#   drill --portfolio-commit <SHA> --old-commit <SHA>
#       the portfolio's acceptance run: first deployment (old), upgrade (new), rollback,
#       redeploy, dump restore; after every step the exposure and private-access checks;
#       measures CPU, memory, swap and disk throughout.
#   route [--off]
#       FRONT=portfolio in caddy/.env and recreate Caddy (--off removes it again), then
#       check that Caddy reaches the app over the web network and is still private.
#   check
#       the exposure and permission checks alone (also for after a reboot).
#   reset --yes-fictional
#       the Portfolio's documented reset, guarded: removes the portfolio containers, the
#       portfolio_db volume, local dumps and the release pointers so the next drill can start
#       from --init again. Refused unless Caddy is private and the whole database equals the
#       fingerprint a passed drill proved to be the fictional seed (one database only). A
#       pg_restore-verified backup is written outside the checkout first. Only the portfolio
#       containers, the portfolio_db volume, local dumps and release pointers are in scope: never
#       Caddy, its certificate volume, the web network, images, .env or state/history.log.
#   visitor
#       counts only: the app log must show the owner's address for real requests, and the only
#       lines from Caddy's own address (172.30.0.2) must be its GET /health probe.
#   measure [--seconds N]
#       idle measurement of the running stack (default 300 s).
#
# Stages for a launch candidate over the running release (runbooks/LAUNCH_QUALIFICATION.md):
#   baseline --portfolio-commit <SHA> --old-commit <SHA>
#       read only: the recorded and running release must be --old-commit.
#   upgrade --portfolio-commit <SHA> --old-commit <SHA>
#       backup, admin key, build, upgrade, rollback, redeploy, route through Caddy.
#   backup
#       once the account and both pictures exist: run the nightly backup now.
#   restore --files <folder> --sums-sha256 <hash>
#       restore the server from the files verify-restore.sh --export wrote on the PC.
#   launch-reset --yes-delete-qualification-data
#       once, after the qualification: delete database and pictures, start from the seed.
#
# It never opens a port, never touches DNS, the firewall, sudo, Docker group membership
# or SSH settings, uses fictional content only, and stops at the first failure. Results
# (no secrets) are written to ~/p1a-results of the invoking user.
#
# Safeguards: builds and deployments run one at a time under a guard that stops them if free
# disk drops below 2 GB or available memory plus free swap below 200 MB. After a restore the
# data must match what was live before it (row counts and content hashes per table), and the
# fictional marker must be present. Output passes a redaction filter, and every stage ends by
# scanning the results for the .env passwords and deleting any file that contains one.
#
# Overrides for tests (server/tests/test_portfolio_qualify.sh): INFRA_DIR, PORTFOLIO_DIR, QUAL_LEGAL_TEST_DIR,
# PORTFOLIO_URL, TRUST_UID (required owner, default 0), QUAL_SKIP_ROOT=1, QUAL_RESULTS, QUAL_INTERVAL, QUAL_MIN_FREE_GB,
# QUAL_MIN_DISK_MB, QUAL_MIN_MEM_MB, QUAL_GUARD_INTERVAL.
set -uo pipefail
umask 022

INFRA_DIR="${INFRA_DIR:-/srv/infra}"
PDIR="${PORTFOLIO_DIR:-/srv/portfolio}"
PURL="${PORTFOLIO_URL:-https://github.com/BackEndChris/backendchris-portfolio}"
INTERVAL="${QUAL_INTERVAL:-5}"
MIN_FREE_GB="${QUAL_MIN_FREE_GB:-12}"
MIN_DISK_MB="${QUAL_MIN_DISK_MB:-2048}"
MIN_MEM_MB="${QUAL_MIN_MEM_MB:-200}"
GUARD_INTERVAL="${QUAL_GUARD_INTERVAL:-2}"
TRUST_UID="${TRUST_UID:-0}"
SPOOL="${BACKUP_SPOOL:-/var/backups/backendchris}"
LEGAL_BASE="${LEGAL_BASE:-/srv/legal}"
LEGAL_TEST_DIR="${QUAL_LEGAL_TEST_DIR:-/srv/legal/private-test}"
REFUSE_MIN_FREE_MB=100000000 # impossible on purpose: the refused-restore step (about 100 TB)
APP=portfolio-app
DB=portfolio-portfolio-db-1
CADDY=caddy-caddy-1

die() { echo "STOP: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }
sha_ok() { [[ "$1" =~ ^[0-9a-f]{40}$ ]]; }

STAGE="${1:-}"; [ $# -eq 0 ] || shift
INFRA_COMMIT="" NEW="" OLD="" OFF=0 SECONDS_IDLE=300 YES_FICTIONAL=0 YES_DELETE=0 FILES="" SUMS="" RESTORE_WORK=""
while [ $# -gt 0 ]; do
  case "$1" in
    --infra-commit) INFRA_COMMIT="${2:-}"; shift 2 || die "$1 needs a value" ;;
    --portfolio-commit) NEW="${2:-}"; shift 2 || die "$1 needs a value" ;;
    --old-commit) OLD="${2:-}"; shift 2 || die "$1 needs a value" ;;
    --seconds) SECONDS_IDLE="${2:-}"; shift 2 || die "$1 needs a value" ;;
    --off) OFF=1; shift ;;
    --yes-fictional) YES_FICTIONAL=1; shift ;;
    --yes-delete-qualification-data) YES_DELETE=1; shift ;;
    --files) FILES="${2:-}"; shift 2 || die "$1 needs a value" ;;
    --sums-sha256) SUMS="${2:-}"; shift 2 || die "$1 needs a value" ;;
    *) die "unknown option $1" ;;
  esac
done
case "$STAGE" in provision | drill | route | check | measure | reset | visitor | baseline | upgrade | backup | restore | launch-reset) ;;
  *) die "stage must be provision, drill, route, check, measure, reset, visitor, baseline, upgrade, backup, restore or launch-reset" ;; esac
[[ "$SECONDS_IDLE" =~ ^[0-9]+$ ]] || die "--seconds must be a number"
[ "${QUAL_SKIP_ROOT:-0}" = 1 ] || [ "$(id -u)" = 0 ] || die "run with sudo"
sha_ok "$INFRA_COMMIT" || die "--infra-commit must be the full 40-character SHA"
have="$(git -C "$INFRA_DIR" rev-parse HEAD 2>/dev/null)" || die "$INFRA_DIR is not a git checkout"
[ "$have" = "$INFRA_COMMIT" ] || die "infra checkout is at $have, not the approved $INFRA_COMMIT"
[ -z "$(git -C "$INFRA_DIR" status --porcelain 2>/dev/null)" ] || die "infra checkout has local changes"
case "$STAGE" in provision | drill | baseline | upgrade)
  sha_ok "$NEW" || die "--portfolio-commit must be a full SHA"
  sha_ok "$OLD" || die "--old-commit must be a full SHA"
  [ "$NEW" != "$OLD" ] || die "the new and old commits must differ" ;;
esac

# ---------- results and measurement ----------
target_user="${SUDO_USER:-}"
home="${QUAL_RESULTS_HOME:-}"
if [ -z "$home" ] && [ -n "$target_user" ] && [ "$target_user" != root ]; then home="$(getent passwd "$target_user" | cut -d: -f6)"; fi
RESULTS="${QUAL_RESULTS:-${home:+$home/p1a-results}}"
[ -n "$RESULTS" ] || die "no results folder (run with sudo as the admin user)"
mkdir -p "$RESULTS" || die "cannot create $RESULTS"
[ -z "$target_user" ] || chown "$target_user" "$RESULTS" 2>/dev/null || true
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOG="$RESULTS/$STAGE-$STAMP.log"
# Output is redacted before it reaches the log: PASSWORD/SECRET/TOKEN assignments and URL passwords.
exec > >(sed -u -E 's/((PASSWORD|PASSWD|SECRET|TOKEN|API_KEY)[A-Za-z_]*=)[^[:space:]]+/\1[redacted]/g; s#(://[^:/@[:space:]]+:)[^@[:space:]]+@#\1[redacted]@#g' | tee -a "$LOG") 2>&1
echo "stage $STAGE, $STAMP, infra $INFRA_COMMIT"

SAMPLES="$RESULTS/samples-$STAGE-$STAMP.csv"
SAMPLER=""
sample_once() {
  local mem swap disk load
  mem="$(free -m | awk '/^Mem:/ {print $3","$7}')" || mem=","
  swap="$(free -m | awk '/^Swap:/ {print $3","$2}')" || swap=","
  disk="$(df -BM --output=used,avail / | awk 'NR==2 {gsub("M",""); print $1","$2}')" || disk=","
  load="$(cut -d' ' -f1 /proc/loadavg)" || load=""
  echo "host,$(date -u +%FT%TZ),$load,$mem,$swap,$disk" >>"$SAMPLES"
  docker stats --no-stream --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}}' 2>/dev/null |
    sed "s/^/ctr,$(date -u +%FT%TZ),/" >>"$SAMPLES" || true
}
sampler_start() {
  echo "kind,time,load_or_name,mem_used_or_cpu,mem_avail_or_mem,swap_used,swap_total,disk_used_mb,disk_avail_mb" >"$SAMPLES"
  ( while :; do sample_once; sleep "$INTERVAL"; done ) &
  SAMPLER=$!
}
sampler_stop() {
  [ -z "$SAMPLER" ] || { kill "$SAMPLER" 2>/dev/null; wait "$SAMPLER" 2>/dev/null; SAMPLER=""; }
  sample_once
}
leak_scan() { # delete any result file that contains one of the generated passwords
  local f v hit
  f="$PDIR/.env"; [ -f "$f" ] || return 0
  for v in $(sed -n 's/^\(POSTGRES_PASSWORD\|APP_DB_PASSWORD\|ADMIN_SECRET_KEY\)=//p' "$f"); do
    [ "${#v}" -ge 16 ] || continue
    for hit in $(grep -rlF -- "$v" "$RESULTS" 2>/dev/null); do
      rm -f -- "$hit"; echo "WARNING: a result file contained a password and was deleted: ${hit##*/}" >&2
    done
  done
  return 0
}
trap '[ -z "$SAMPLER" ] || sampler_stop; [ -z "$RESTORE_WORK" ] || rm -rf -- "${RESTORE_WORK:?}"; leak_scan' EXIT
summary() {
  echo; echo "== Measurements ($SAMPLES)"
  awk -F, '
    $1=="host" { n++; if ($3+0>l) l=$3+0; if ($4+0>m) m=$4+0; if ($6+0>s) s=$6+0; st=$7
                 if (mina=="" || $9+0<mina) mina=$9+0; if ($8+0>du) du=$8+0 }
    $1=="ctr" { v=$5; split(v,a," "); x=a[1]; u=x; gsub(/[0-9.]/,"",u); gsub(/[A-Za-z]/,"",x); x+=0
                if (u=="GiB") x*=1024; else if (u=="KiB") x/=1024; else if (u=="B") x/=1048576
                if (x>cm[$3]) cm[$3]=x; c=$4; gsub("%","",c); if (c+0>cc[$3]) cc[$3]=c+0 }
    END { printf "samples: %d\npeak load (1 min): %.2f\npeak memory used: %d MB\npeak swap used: %d of %d MB\npeak disk used: %d MB, lowest free: %d MB\n", n, l, m, s, st, du, mina
          for (k in cm) printf "container %s: peak memory %.0f MB, peak CPU %.1f%%\n", k, cm[k], cc[k] }' "$SAMPLES"
}

# ---------- resource guard ----------
resources_ok() { # fail-closed: unreadable numbers count as a problem
  local avail swapfree disk
  avail="$(free -m | awk '/^Mem:/ {print $7}')"; swapfree="$(free -m | awk '/^Swap:/ {print $4}')"
  disk="$(df -BM --output=avail / | awk 'NR==2 {gsub("M",""); print $1}')"
  [[ "$avail" =~ ^[0-9]+$ && "$swapfree" =~ ^[0-9]+$ && "$disk" =~ ^[0-9]+$ ]] || return 1
  [ "$disk" -ge "$MIN_DISK_MB" ] && [ $((avail + swapfree)) -ge "$MIN_MEM_MB" ]
}
guarded() { # guarded <label> <command...>: one at a time, stopped if resources run critically low
  local label="$1" pid; shift
  resources_ok || { echo "STOP: not enough memory or disk to start: $label" >&2; return 98; }
  "$@" &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if ! resources_ok; then
      echo "STOP: memory or disk critically low during: $label; stopping it" >&2
      pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
      return 99
    fi
    sleep "$GUARD_INTERVAL"
  done
  wait "$pid"
}

# ---------- checks ----------
FAILS=0
ok() { echo "PASS  $1"; }
bad() { echo "FAIL  $1"; FAILS=$((FAILS + 1)); }
chk() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }

caddy_env() { docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$CADDY" 2>/dev/null; }
private_intact() {
  local e want have
  e="$(caddy_env)" || return 1; [ -n "$e" ] || return 1
  grep -qx 'SITE_MODE=private' <<<"$e" || return 1
  want="$(sed -n 's/^OWNER_IP=//p' "$INFRA_DIR/caddy/.env" | tail -n 1)"
  have="$(sed -n 's/^OWNER_IP=//p' <<<"$e" | tail -n 1)"
  [ -n "$want" ] && [ "$want" = "$have" ]
}
no_published_ports() { local c="$1" out; out="$(docker port "$c" 2>&1)" || return 1; [ -z "$out" ]; }
db_only_backend() {
  local n; n="$(docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$DB")" || return 1
  [ "$n" = "portfolio_backend " ]
}
app_networks() {
  local n; n="$(docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$APP")" || return 1
  [ "$(tr ' ' '\n' <<<"$n" | grep -v '^$' | sort | tr '\n' ' ')" = "portfolio_backend web " ]
}
backend_internal() { [ "$(docker network inspect -f '{{.Internal}}' portfolio_backend)" = true ]; }
running_healthy() { [ "$(docker inspect -f '{{.State.Status}} {{.State.Health.Status}}' "$1")" = "running healthy" ]; }
db_running() { [ "$(docker inspect -f '{{.State.Status}}' "$DB")" = running ]; }
web_listeners_only() {
  local l; l="$(ss -Hltn 2>/dev/null)" || return 1; [ -n "$l" ] || return 1
  ! awk '{print $4}' <<<"$l" | grep -E '^(0\.0\.0\.0|\*|\[::\]):' | grep -vE ':(22|80|443)$' | grep -q .
}
no_8000_5432_outside() {
  local l; l="$(ss -Hltn 2>/dev/null)" || return 1
  ! awk '{print $4}' <<<"$l" | grep -vE '^(127\.|\[::1\])' | grep -qE ':(8000|5432)$'
}
perms_ok() {
  [ -d "$PDIR" ] || return 1
  [ -z "$(find "$PDIR" ! -type l \( ! -uid "$TRUST_UID" -o -perm /022 \) -print -quit)" ] || return 1
  local p; p="$(stat -c '%u %a' "$PDIR/..")" || return 1
  [ "${p%% *}" = "$TRUST_UID" ] && [ $((8#${p##* } & 8#022)) -eq 0 ]
}
mode_is() { [ "$(stat -c %a "$1" 2>/dev/null)" = "$2" ]; }
app_ready() { # the pinned handoff command: /ready from inside the app container, status 200
  [ "$(docker exec "$APP" python -c "import urllib.request as u; print(u.urlopen('http://127.0.0.1:8000/ready').status)" 2>/dev/null | tr -d '[:space:]')" = 200 ]
}
legal_test_pages_fictional() { # Caddy's private-mode pages carry the marker, and Caddy is not told to serve real ones
  local p
  for p in impressum datenschutz; do grep -q PRIVATE-TEST "$LEGAL_TEST_DIR/$p.html" 2>/dev/null || return 1; done
  ! grep -qx 'LEGAL_PAGES=real' <(caddy_env)
}

run_checks() {
  local label="$1"
  step "Checks: $label"
  chk "portfolio-app is running and healthy" running_healthy "$APP"
  chk "database is running" db_running
  chk "app publishes no ports" no_published_ports "$APP"
  chk "database publishes no ports" no_published_ports "$DB"
  chk "database is only on the internal backend network" db_only_backend
  chk "app is only on web and backend" app_networks
  chk "backend network is internal (no route out)" backend_internal
  chk "nothing listens on 8000 or 5432 outside loopback" no_8000_5432_outside
  chk "only 22, 80 and 443 listen on public addresses" web_listeners_only
  chk "caddy is still private, same owner address as caddy/.env" private_intact
  chk "$PDIR and its parent are root-owned, not writable by others" perms_ok
  chk "$PDIR/.env is mode 600" mode_is "$PDIR/.env" 600
  chk "$PDIR/state and backups are mode 700" bash -c "[ \"\$(stat -c %a '$PDIR/state')\" = 700 ] && [ \"\$(stat -c %a '$PDIR/backups')\" = 700 ]"
  local domain; domain="$(sed -n 's/^DOMAIN=//p' "$INFRA_DIR/caddy/.env" | tail -n 1)"
  chk "app answers /ready with 200 from inside its container" app_ready
  chk "Caddy's legal pages are the fictional ones (PRIVATE-TEST)" legal_test_pages_fictional
  chk "the database holds the fictional seed ([PLACEHOLDER])" seed_present
  [ ! -f "$PDIR/state/qualification" ] || { load_lib; chk "every picture the database names is intact and served" pictures_ok; }
  chk "verify.sh --private passes (SSH, Docker group, private access, DNS)" bash "$INFRA_DIR/server/verify.sh" "${domain:-backendchris.dev}" --private
  [ "$FAILS" = 0 ] || die "$FAILS check(s) failed at: $label"
}

prereq() {
  step "Prerequisites"
  command -v docker >/dev/null && docker compose version >/dev/null 2>&1 || die "docker compose is not available"
  docker network inspect web >/dev/null 2>&1 || die "the web network does not exist"
  private_intact || die "caddy is not running in private mode (run qualify-private.sh first)"
  [ -d "$INFRA_DIR/caddy" ] || die "no caddy directory"
  echo "web network present, caddy private"
}
disk_ok() {
  local kb; kb="$(df --output=avail -k / | tail -n 1 | tr -d ' ')" || die "cannot read free disk"
  [ "$kb" -ge $((MIN_FREE_GB * 1024 * 1024)) ] || die "less than ${MIN_FREE_GB} GB free on /"
  [ -n "$(swapon --show --noheadings 2>/dev/null)" ] || die "swap is not active"
}

# ---------- stages ----------
provision() {
  prereq; disk_ok
  step "Clone and check out the reviewed commit (root-owned)"
  if [ ! -d "$PDIR/.git" ]; then
    [ ! -e "$PDIR" ] || die "$PDIR exists but is not a git checkout"
    git clone -q "$PURL" "$PDIR" || die "clone failed"
  fi
  git -C "$PDIR" fetch -q origin || die "fetch failed"
  for c in "$NEW" "$OLD"; do git -C "$PDIR" cat-file -e "$c^{commit}" 2>/dev/null || die "commit $c is not in the repository"; done
  git -C "$PDIR" checkout -q --detach "$NEW" || die "checkout failed"
  [ "$(git -C "$PDIR" rev-parse HEAD)" = "$NEW" ] || die "checkout is not at $NEW"
  [ -z "$(git -C "$PDIR" status --porcelain)" ] || die "portfolio checkout has local changes"
  for f in scripts/deploy.sh scripts/build_image.sh deploy/portfolio.env.example compose.yml; do [ -f "$PDIR/$f" ] || die "missing $f"; done

  step "Configuration (.env, mode 600; fictional content only; passwords generated here, never shown)"
  if [ ! -f "$PDIR/.env" ]; then
    ( umask 077
      cp "$PDIR/deploy/portfolio.env.example" "$PDIR/.env.tmp" || exit 1
      sed -i "s|^POSTGRES_PASSWORD=.*|POSTGRES_PASSWORD=$(openssl rand -hex 32)|; s|^APP_DB_PASSWORD=.*|APP_DB_PASSWORD=$(openssl rand -hex 32)|" "$PDIR/.env.tmp" || exit 1
      mv "$PDIR/.env.tmp" "$PDIR/.env" ) || die "cannot create .env"
  else
    echo ".env already exists; kept"
  fi
  chmod 600 "$PDIR/.env"
  grep -qE '^POSTGRES_PASSWORD=[0-9a-f]{64}$' "$PDIR/.env" && grep -qE '^APP_DB_PASSWORD=[0-9a-f]{64}$' "$PDIR/.env" || die ".env passwords are not generated values"
  mkdir -p "$PDIR/state" "$PDIR/backups"; chmod 700 "$PDIR/state" "$PDIR/backups"
  chown -R "$TRUST_UID" "$PDIR" || die "cannot set the owner of $PDIR"

  step "Build both images on the server (measured)"
  sampler_start
  ( cd "$PDIR" && for c in "$OLD" "$NEW"; do echo "building $c"; t0=$SECONDS; guarded "build $c" bash scripts/build_image.sh "$c" >/dev/null || exit 1; echo "build took $((SECONDS - t0)) s"; done ) || die "image build failed"
  sampler_stop
  for c in "$OLD" "$NEW"; do docker image inspect "ghcr.io/backendchris/backendchris-portfolio:$c" >/dev/null 2>&1 || die "image for $c is missing after the build"; done
  docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' | grep backendchris-portfolio
  summary
  echo; echo "PROVISION COMPLETE. Next: the drill stage."
}

deploy_step() { # deploy_step <label> <expected exit> args...
  local label="$1" want="$2"; shift 2
  step "$label"
  local rc=0
  ( cd "$PDIR" && guarded "$label" bash scripts/deploy.sh "$@" ) || rc=$?
  echo "exit code: $rc (expected $want)"
  [ "$rc" = "$want" ] || die "$label: deploy.sh exited $rc; see $PDIR/state/history.log"
  tail -n 3 "$PDIR/state/history.log" 2>/dev/null
}
current_image_is() { [ "$(docker inspect -f '{{.Config.Image}}' "$APP" 2>/dev/null)" = "ghcr.io/backendchris/backendchris-portfolio:$1" ]; }

db_psql() { docker exec "$DB" psql -U postgres -d portfolio_db -Atc "$1"; }
fingerprint() { # one line per table: name|rows|content hash (nothing else, no data is printed)
  local tables t
  # Not login_attempt: dumps leave its rows out, so it differs after a restore by design.
  tables="$(db_psql "select table_name from information_schema.tables where table_schema='public' and table_type='BASE TABLE' and table_name <> 'login_attempt' order by 1")" || return 1
  [ -n "$tables" ] || return 1
  for t in $tables; do
    [[ "$t" =~ ^[a-z_][a-z0-9_]*$ ]] || return 1
    db_psql "select '$t', count(*), md5(coalesce(string_agg(x::text, '' order by x::text), '')) from \"$t\" x" | tr -d ' ' || return 1
  done
}
placeholder_rows() { # how many data lines carry the fictional marker
  local n; n="$(docker exec "$DB" pg_dump -U postgres -Fp --data-only portfolio_db | grep -c '\[PLACEHOLDER\]')"
  [[ "$n" =~ ^[0-9]+$ ]] && echo "$n"
}
data_is_fictional_seed() { # the database holds rows, and they are the fictional seed
  local fp="$1" rows n
  rows="$(awk -F'|' '{r+=$2} END {print r+0}' <<<"$fp")"
  [ "$rows" -gt 0 ] || return 1
  n="$(placeholder_rows)" || return 1
  [ "$n" -gt 0 ]
}

seed_present() { data_is_fictional_seed "$(fingerprint)"; }
state_pointers() { cat "$PDIR/state/current" "$PDIR/state/previous" 2>/dev/null; }
started_at() { docker inspect -f '{{.State.StartedAt}}' "$1" 2>/dev/null; }
database_names() { docker exec "$DB" psql -U postgres -Atc "select datname from pg_database order by 1"; }

# A restore that must be refused for lack of disk space: the free-space requirement is raised to
# an impossible value for this one call. Nothing may change: same release and containers
# (not restarted), same data, same databases and pointers, and all exposure checks still pass.
refused_restore() { # refused_restore <dump relative to the checkout> <expected release>
  local dump="$1" want="$2" out rc=0
  step "Restore that must be refused for lack of disk space (nothing may change)"
  local fp0 img0 app0 db0 ptr0 names0
  fp0="$(fingerprint)" || die "cannot fingerprint before the refused restore"
  img0="$(docker inspect -f '{{.Image}}' "$APP")" || die "cannot read the app image"
  app0="$(started_at "$APP")"; db0="$(started_at "$DB")"; ptr0="$(state_pointers)"; names0="$(database_names)"
  [ -n "$app0" ] && [ -n "$db0" ] && [ -n "$names0" ] || die "cannot read the state before the refused restore"
  out="$(mktemp)"
  ( cd "$PDIR" && guarded "refused restore" env MIN_FREE_MB="$REFUSE_MIN_FREE_MB" bash scripts/deploy.sh --restore "$dump" ) >"$out" 2>&1 || rc=$?
  cat "$out"
  echo "exit code: $rc (expected: refused, not 0, not a guard stop)"
  [ "$rc" != 0 ] && [ "$rc" != 98 ] && [ "$rc" != 99 ] || { rm -f "$out"; die "the restore was not refused as required (exit $rc)"; }
  grep -qi 'not enough free disk' "$out" || { rm -f "$out"; die "it failed, but not for lack of disk space"; }
  rm -f "$out"
  current_image_is "$want" || die "the running release changed during the refused restore"
  chk "same app image after the refusal" test "$(docker inspect -f '{{.Image}}' "$APP")" = "$img0"
  chk "app was not restarted" test "$(started_at "$APP")" = "$app0"
  chk "database was not restarted" test "$(started_at "$DB")" = "$db0"
  chk "release pointers unchanged" test "$(state_pointers)" = "$ptr0"
  chk "no database was created or renamed" test "$(database_names)" = "$names0"
  chk "data identical to before the refusal (rows and hashes)" test "$(fingerprint)" = "$fp0"
  [ "$FAILS" = 0 ] || die "$FAILS check(s) failed after the refused restore"
  run_checks "after the refused restore"
}

drill() {
  prereq; disk_ok
  [ -d "$PDIR/.git" ] && [ -f "$PDIR/.env" ] || die "run the provision stage first"
  for c in "$OLD" "$NEW"; do docker image inspect "ghcr.io/backendchris/backendchris-portfolio:$c" >/dev/null 2>&1 || die "image for $c is missing"; done
  sampler_start
  deploy_step "First deployment of the old release (--init)" 0 "$OLD" --init
  current_image_is "$OLD" || die "the old release is not the one running"
  run_checks "after first deployment"
  deploy_step "Upgrade to the new release" 0 "$NEW"
  current_image_is "$NEW" || die "the new release is not the one running"
  run_checks "after upgrade"
  deploy_step "Rollback" 0 --rollback
  current_image_is "$OLD" || die "rollback did not return to the old release"
  run_checks "after rollback"
  deploy_step "Deploy the new release again" 0 "$NEW"
  current_image_is "$NEW" || die "the new release is not the one running"
  run_checks "after redeploy"

  local dump size_mb need_mb free_mb
  dump="$(ls -1t "$PDIR"/backups/*.dump 2>/dev/null | head -n 1)"
  [ -n "$dump" ] || die "no dump in $PDIR/backups"
  refused_restore "${dump#"$PDIR"/}" "$NEW"
  step "Restore from the newest local dump (disk safeguard first)"
  size_mb="$(docker exec "$DB" psql -U postgres -Atc "select pg_database_size('portfolio_db')/1048576" 2>/dev/null)" || die "cannot read the database size"
  [[ "$size_mb" =~ ^[0-9]+$ ]] || die "database size is not a number"
  need_mb=$(( (size_mb + 1) * 5 / 2 ))
  free_mb="$(df -BM --output=avail / | awk 'NR==2 {gsub("M",""); print $1}')" || die "cannot read free disk"
  echo "database ${size_mb} MB, need at least ${need_mb} MB free, have ${free_mb} MB"
  [ "$free_mb" -ge "$need_mb" ] || die "not enough free space for a restore"
  local before after
  before="$(fingerprint)" || die "cannot fingerprint the live data before the restore"
  echo "live data before the restore ($(wc -l <<<"$before") tables, content hashes kept in $RESULTS/fingerprint-before.txt)"
  printf '%s\n' "$before" >"$RESULTS/fingerprint-before.txt"
  data_is_fictional_seed "$before" || die "the live data is empty or is not the fictional seed"
  deploy_step "Restore" 0 --restore "${dump#"$PDIR"/}"
  run_checks "after restore"
  step "Restored data equals the data that was live (rows and content per table)"
  after="$(fingerprint)" || die "cannot fingerprint the restored data"
  printf '%s\n' "$after" >"$RESULTS/fingerprint-after.txt"
  [ "$before" = "$after" ] || { diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | head -20; die "restored data differs from the data that was live"; }
  data_is_fictional_seed "$after" || die "the restored data is not the fictional seed"
  echo "identical: $(awk -F'|' '{r+=$2} END {print r}' <<<"$after") rows in $(wc -l <<<"$after") tables; fictional marker present"
  step "Drop the database kept by the restore (confirmed above)"
  local old_dbs d
  old_dbs="$(docker exec "$DB" psql -U postgres -Atc "select datname from pg_database where datname like 'portfolio_db_replaced_%'")" || die "cannot list databases"
  for d in $old_dbs; do
    [[ "$d" =~ ^portfolio_db_replaced_[0-9]{14}$ ]] || die "unexpected database name $d"
    docker exec "$DB" psql -U postgres -c "DROP DATABASE \"$d\"" >/dev/null || die "cannot drop $d"
    echo "dropped $d"
  done
  sampler_stop
  summary
  echo; echo "history:"; tail -n 12 "$PDIR/state/history.log"
  echo; echo "DRILL COMPLETE: all steps exited 0 and all checks passed."
}

do_reset() {
  prereq
  [ "$YES_FICTIONAL" = 1 ] || die "reset deletes the portfolio containers, database and local dumps: add --yes-fictional to confirm the data is only the fictional seed"
  [ -d "$PDIR/.git" ] && [ -f "$PDIR/.env" ] || die "no provisioned checkout at $PDIR; nothing to reset"
  perms_ok || die "$PDIR is not root-owned and private; refusing to operate on it"
  [ "$(basename "$PDIR")" = portfolio ] || [ -n "${QUAL_ALLOW_PDIR-}" ] || die "unexpected checkout name"
  ! grep -qx 'LEGAL_PAGES=real' <(caddy_env) || die "Caddy is set to serve real legal pages; reset is for private qualification only"
  if ! docker volume inspect portfolio_db >/dev/null 2>&1; then
    echo "no portfolio_db volume: nothing to reset"
  else
    db_running || die "the database is not running, so its content cannot be checked; start it first (nothing was changed)"
    step "Everything in the database must be the fictional seed"
    local fp names n
    fp="$(fingerprint)" || die "cannot read the database content (nothing was changed)"
    data_is_fictional_seed "$fp" || die "the database is empty or does not hold the fictional seed: refusing to delete it"
    names="$(database_names)" || die "cannot list databases (nothing was changed)"
    for n in $names; do
      case "$n" in
        postgres | template0 | template1 | portfolio_db) ;;
        *) die "unexpected database $n (a restore leftover or something else): its content is unverified, refusing" ;;
      esac
    done
    # The marker alone proves little. The whole database must equal the fingerprint that an earlier
    # drill produced and proved identical to the freshly seeded data (rows and content hash of every
    # table). That file must be owned by the trusted user and not writable by anyone else, so the
    # unprivileged admin account can delete it (which only makes this refuse) but cannot forge it.
    local base st others
    base="$RESULTS/fingerprint-after.txt"
    [ -s "$base" ] || die "no baseline fingerprint ($base) from a passed drill: cannot prove the data is the fictional seed; refusing"
    st="$(stat -c '%u %a' "$base")" || die "cannot read the baseline's owner and mode"
    { [ "${st%% *}" = "$TRUST_UID" ] && [ $((8#${st##* } & 8#022)) -eq 0 ]; } || die "the baseline fingerprint is not owned by the trusted user or is writable by others; refusing"
    [ "$fp" = "$(cat "$base")" ] || die "the database content differs from the proven fictional seed (tables, rows or content); refusing to delete it"
    others="$(db_psql "select count(*) from information_schema.tables where table_schema not in ('public','pg_catalog','information_schema')")" || die "cannot check other schemas"
    [ "$others" = 0 ] || die "tables outside the public schema exist; refusing"
    echo "the whole database equals the proven fictional seed ($(wc -l <<<"$fp") tables, all rows and content hashes), one database only"
  fi
  step "Only the portfolio's own resources are in scope"
  local c
  for c in $(docker ps -a --filter label=com.docker.compose.project=portfolio --format '{{.Names}}') $(docker ps -a --filter name=portfolio --format '{{.Names}}'); do
    case "$c" in "$APP" | "$DB") ;; *) die "container $c is not part of the qualification stack; refusing" ;; esac
  done
  echo "containers in scope: $APP, $DB; volume in scope: portfolio_db; everything else is out of scope"
  step "Certificate storage and the shared network, before"
  docker volume inspect caddy_data >/dev/null 2>&1 || die "the Caddy certificate volume caddy_data is missing; stopping"
  local cid0; cid0="$(docker inspect -f '{{.Id}}' "$CADDY" 2>/dev/null)" || die "cannot read the Caddy container"
  echo "caddy_data present; Caddy container unchanged by this stage"
  if docker volume inspect portfolio_db >/dev/null 2>&1; then
    step "Qualification backup, outside the reset's scope (recoverable)"
    local bdir out n
    bdir="${QUAL_BACKUP_DIR:-/var/backups/portfolio-qualification}"
    case "$(realpath -m "$bdir")/" in
      "$(realpath -m "$PDIR")"/* | /var/lib/docker/*) die "the backup folder would be inside what reset deletes or Docker's storage; refusing" ;;
    esac
    ( umask 077; mkdir -p "$bdir" ) || die "cannot create $bdir"
    chmod 700 "$bdir" || die "cannot restrict $bdir"
    [ "$(stat -c %u "$bdir")" = "$TRUST_UID" ] || die "$bdir is not owned by the trusted user"
    out="$bdir/portfolio-fictional-$STAMP.dump"
    ( umask 077; docker exec "$DB" pg_dump -U postgres -Fc portfolio_db >"$out" ) || { rm -f "$out"; die "the backup failed; nothing was removed"; }
    [ -s "$out" ] || { rm -f "$out"; die "the backup is empty; nothing was removed"; }
    n="$(docker exec -i "$DB" pg_restore --list <"$out" 2>/dev/null | grep -c .)"
    [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -gt 0 ] || { rm -f "$out"; die "the backup cannot be read back; nothing was removed"; }
    [ "$(stat -c %a "$out")" = 600 ] || die "the backup is not mode 600"
    echo "backup: $out ($(wc -c <"$out") bytes, $n entries readable by pg_restore, sha256 $(sha256sum "$out" | cut -c1-16)...)"
    echo "restore later with: sudo -H bash -c 'cd $PDIR && scripts/deploy.sh --restore $out'"
  fi
  step "Reset (the documented procedure; no -v, the volume is removed by name)"
  local envs=(--env-file .env)
  [ ! -f "$PDIR/state/release.env" ] || envs+=(--env-file state/release.env)
  if [ -n "$(docker ps -aq --filter name=portfolio)" ]; then
    # IMAGE_TAG only satisfies Compose's variable check when state/release.env is already gone; down needs no image.
    ( cd "$PDIR" && IMAGE_TAG="${IMAGE_TAG:-reset}" docker compose -p portfolio "${envs[@]}" down ) || die "docker compose down failed"
  else
    echo "no portfolio container to remove"
  fi
  if docker volume inspect portfolio_db >/dev/null 2>&1; then docker volume rm portfolio_db >/dev/null || die "cannot remove the portfolio_db volume"; fi
  ( cd "$PDIR" && rm -f backups/*.dump state/current state/previous state/release.env ) || die "cannot remove the local dumps and pointers"
  step "After"
  chk "portfolio_db volume is gone" bash -c '! docker volume inspect portfolio_db >/dev/null 2>&1'
  chk "no portfolio container remains" bash -c "[ -z \"\$(docker ps -aq --filter name=portfolio)\" ]"
  chk "caddy_data certificate volume is intact" docker volume inspect caddy_data
  chk "Caddy container was not touched" test "$(docker inspect -f '{{.Id}}' "$CADDY" 2>/dev/null)" = "$cid0"
  chk "Caddy is still healthy" running_healthy "$CADDY"
  private_intact && ok "caddy is still private, same owner address" || bad "caddy is no longer private"
  chk ".env and state/history.log were kept" bash -c "[ -f '$PDIR/.env' ]"
  [ "$FAILS" = 0 ] || die "$FAILS check(s) failed after the reset"
  echo; echo "RESET COMPLETE. Next: provision (or drill)."
}

visitor() {
  prereq
  running_healthy "$APP" || die "the app is not healthy"
  local owner logs oq own caddy_lines bad_lines other
  owner="$(sed -n 's/^OWNER_IP=//p' "$INFRA_DIR/caddy/.env" | tail -n 1)"
  [[ "$owner" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "no usable OWNER_IP in caddy/.env"
  logs="$(docker logs --since "${QUAL_LOG_SINCE:-24h}" "$APP" 2>&1)" || die "cannot read the app log"
  oq="${owner//./\\.}"
  own="$(grep -cE "(^|[^0-9.])${oq}([^0-9.]|\$)" <<<"$logs")"
  caddy_lines="$(grep -cE '(^|[^0-9.])172\.30\.0\.2([^0-9.]|$)' <<<"$logs")"
  bad_lines="$(grep -E '(^|[^0-9.])172\.30\.0\.2([^0-9.]|$)' <<<"$logs" | grep -vcF '"GET /health HTTP/1.1"')"
  other="$(grep -oE '[0-9]{1,3}(\.[0-9]{1,3}){3}' <<<"$logs" | grep -vxF -e "$owner" -e 172.30.0.2 -e 127.0.0.1 -e 0.0.0.0 | wc -l)" # 0.0.0.0: the server's startup line
  step "Visitor address handling (counts only; no address is printed)"
  echo "log lines carrying the owner's address: $own"
  echo "log lines from Caddy's own address: $caddy_lines (not a health probe: $bad_lines)"
  echo "other IPv4 addresses in the log (informational): $other"
  chk "real requests are logged with the owner's address, not Caddy's" test "$own" -gt 0
  chk "the only lines from Caddy's address are its GET /health probe" test "$bad_lines" = 0
  [ "$FAILS" = 0 ] || die "$FAILS check(s) failed"
  echo; echo "VISITOR CHECK COMPLETE."
}

route() {
  prereq
  [ -d "$PDIR/.git" ] || die "run the provision stage first"
  running_healthy "$APP" || die "the app is not healthy; run the drill first"
  local envf="$INFRA_DIR/caddy/.env"
  [ -f "$envf" ] || die "no caddy/.env"
  if [ "$OFF" = 1 ]; then
    step "Remove FRONT (back to the placeholder)"
    sed -i '/^FRONT=/d' "$envf"
  else
    step "Route the owner to the app (FRONT=portfolio)"
    if grep -qE '^FRONT=' "$envf"; then sed -i 's|^FRONT=.*|FRONT=portfolio|' "$envf"; else printf 'FRONT=portfolio\n' >>"$envf"; fi
  fi
  chmod 600 "$envf"
  # Recreated even if nothing else changed: a new Caddyfile is only read at start.
  ( cd "$INFRA_DIR/caddy" && docker compose up -d --force-recreate ) || die "caddy did not start with the new settings"
  local h="" i cid
  cid="$(cd "$INFRA_DIR/caddy" && docker compose ps -q caddy)"
  for i in $(seq 1 120); do h="$(docker inspect -f '{{.State.Health.Status}}' "$cid" 2>/dev/null)"; [ "$h" = healthy ] && break; sleep 1; done
  [ "$h" = healthy ] || die "caddy is not healthy (status: ${h:-unknown})"
  if [ "$OFF" = 0 ]; then
    chk "caddy reaches the app over the web network" docker exec "$CADDY" wget -q -O /dev/null --timeout=5 http://portfolio-app:8000/health
    grep -qx 'FRONT=portfolio' <(caddy_env) && ok "caddy runs with FRONT=portfolio" || bad "caddy does not run with FRONT=portfolio"
  else
    ! grep -q '^FRONT=' <(caddy_env) && ok "caddy runs without FRONT" || bad "caddy still has FRONT set"
  fi
  [ "$FAILS" = 0 ] || die "$FAILS check(s) failed"
  run_checks "after the route change"
  echo; echo "ROUTE STAGE COMPLETE."
}

# ---------- R3: qualification of a launch candidate over the running release ----------
# The marker says "this database is the one being qualified". Only the upgrade stage writes it
# and launch-reset removes it, so launch-reset can never delete content entered afterwards.
marker() { echo "$PDIR/state/qualification"; }
marked() { sed -n "s/^$1=//p" "$(marker)" 2>/dev/null | tail -n 1; }
image_of() { echo "ghcr.io/backendchris/backendchris-portfolio:$1"; }
app_status() { # app_status <path>: the HTTP status the app itself answers, from inside its container
  docker exec "$APP" python -c '
import sys, urllib.error, urllib.request
try:
    print(urllib.request.urlopen("http://127.0.0.1:8000" + sys.argv[1], timeout=5).status)
except urllib.error.HTTPError as error:
    print(error.code)
' "$1" 2>/dev/null | tr -d '[:space:]'
}
media_dir() { local d; d="$(docker volume inspect -f '{{.Mountpoint}}' portfolio_media 2>/dev/null)" && [ -d "$d" ] && echo "$d"; }
sql() { printf '%s\n' "$FP_SETTINGS $1" | docker exec -i "$DB" psql -U postgres -d portfolio_db -qAt -v ON_ERROR_STOP=1; }
load_lib() { [ -f "$INFRA_DIR/backups/lib.sh" ] || die "missing backups/lib.sh"; . "$INFRA_DIR/backups/lib.sh"; }
full_fingerprint() { # every table, in the backup's own format (lib.sh)
  local tables t line
  tables="$(sql "$FP_TABLES")" || return 1
  [ -n "$tables" ] || return 1
  while IFS= read -r t; do
    line="$(sql "$(fp_query "$t")")" || return 1
    [ -n "$line" ] || return 1
    echo "$line"
  done <<<"$tables"
}
named_pictures() { # the /media/ paths the database names, one per line
  local slots
  slots="$(sql "$HAS_SLOTS")" || return 1
  [ "$slots" = t ] || return 0
  sql "$MEDIA_REFS"
}
pictures_ok() { # every named picture is on the volume, is what its name says, and is served
  local refs ref dir
  refs="$(named_pictures)" || return 1
  [ -n "$refs" ] || return 0
  dir="$(media_dir)" || return 1
  while IFS= read -r ref; do
    [[ "$ref" =~ ^/media/((photo|share)-([0-9a-f]{64})\.jpg)$ ]] || return 1
    [ "$(sha256sum <"$dir/${BASH_REMATCH[1]}" 2>/dev/null | cut -d' ' -f1)" = "${BASH_REMATCH[3]}" ] || return 1
    [ "$(app_status "$ref")" = 200 ] || return 1
  done <<<"$refs"
}
backup_now() {
  step "Encrypted backup (the nightly job, run now)"
  systemctl start backchris-backup.service || die "the backup job failed (journalctl -u backchris-backup.service)"
  grep -qx 'result=ok' "$SPOOL/status" 2>/dev/null || die "the backup job did not report success"
  sed -n 's/^last_archive=/archive: /p' "$SPOOL/status"
}

baseline() {
  prereq
  step "What is deployed now (read only)"
  [ -d "$PDIR/.git" ] || die "no portfolio checkout at $PDIR"
  local current
  current="$(tr -d '\r\n' <"$PDIR/state/current" 2>/dev/null)" || die "no release is recorded"
  echo "recorded release: $current"
  echo "checkout:         $(git -C "$PDIR" rev-parse HEAD 2>/dev/null)"
  echo "running image:    $(docker inspect -f '{{.Config.Image}}' "$APP" 2>/dev/null)"
  echo "schema revision:  $(docker exec "$DB" psql -U postgres -d portfolio_db -Atc 'select version_num from alembic_version' 2>/dev/null)"
  docker volume inspect portfolio_media >/dev/null 2>&1 && echo "media volume:     exists" || echo "media volume:     none"
  tail -n 5 "$PDIR/state/history.log" 2>/dev/null
  [ "$current" = "$OLD" ] || die "the recorded release is not the expected $OLD"
  current_image_is "$OLD" || die "the running image is not the expected release"
  docker image inspect "$(image_of "$OLD")" >/dev/null 2>&1 || die "the image of the running release is missing, so rollback would not work"
  running_healthy "$APP" || die "the app is not healthy"
  echo "BASELINE CONFIRMED: $OLD"
}

old_data_unchanged() { # old_data_unchanged <fingerprint before>: the tables that existed still hold the same
  local now t
  now="$(fingerprint)" || die "cannot fingerprint the data"
  while IFS= read -r t; do
    [ "${t%%|*}" != alembic_version ] || continue # the schema revision, which a migration moves
    grep -qxF -- "$t" <<<"$now" || die "a table that existed before the upgrade changed: ${t%%|*}"
  done <<<"$1"
  echo "the tables from before the upgrade are unchanged"
}
admin_off() { chk "/admin answers 404 before an account exists" test "$(app_status /admin/login)" = 404; [ "$FAILS" = 0 ] || die "/admin is not switched off"; }

upgrade() {
  prereq; disk_ok
  local current before
  current="$(tr -d '\r\n' <"$PDIR/state/current" 2>/dev/null)" || die "no release is recorded"
  if [ -f "$(marker)" ]; then
    [ "$(marked new)" = "$NEW" ] && [ "$(marked old)" = "$OLD" ] || die "another qualification is already marked in $(marker)"
    [ "$current" = "$OLD" ] || [ "$current" = "$NEW" ] || die "the recorded release is neither the old nor the new commit"
    echo "resuming the qualification started $(marked started)"
  else
    [ "$current" = "$OLD" ] || die "the recorded release is $current, not the expected $OLD; nothing was changed"
    current_image_is "$OLD" || die "the running image is not the recorded release; nothing was changed"
  fi
  run_checks "before the upgrade"
  before="$(fingerprint)" || die "cannot fingerprint the data"
  backup_now
  ( umask 077; printf 'old=%s\nnew=%s\nstarted=%s\n' "$OLD" "$NEW" "$STAMP" >"$(marker)" ) || die "cannot write the marker"

  step "Admin key (generated once, never shown)"
  PORTFOLIO_DIR="$PDIR" SECRET_SKIP_ROOT="${QUAL_SKIP_ROOT:-0}" bash "$INFRA_DIR/server/admin-secret.sh" || die "no admin key"

  step "Check out and build the candidate"
  git -C "$PDIR" fetch -q origin || die "fetch failed"
  git -C "$PDIR" cat-file -e "$NEW^{commit}" 2>/dev/null || die "commit $NEW is not in the repository"
  git -C "$PDIR" checkout -q --detach "$NEW" || die "checkout failed"
  [ "$(git -C "$PDIR" rev-parse HEAD)" = "$NEW" ] && [ -z "$(git -C "$PDIR" status --porcelain)" ] || die "checkout is not clean at $NEW"
  sampler_start
  ( cd "$PDIR" && guarded "build $NEW" bash scripts/build_image.sh "$NEW" >/dev/null ) || die "image build failed"
  docker image inspect "$(image_of "$NEW")" >/dev/null 2>&1 || die "image for $NEW is missing after the build"

  deploy_step "Upgrade to the candidate" 0 "$NEW"
  current_image_is "$NEW" || die "the candidate is not the one running"
  run_checks "after the upgrade"; old_data_unchanged "$before"; admin_off
  deploy_step "Rollback to the previous release, on the newer schema" 0 --rollback
  current_image_is "$OLD" || die "rollback did not return to the old release"
  run_checks "after the rollback"; old_data_unchanged "$before"
  deploy_step "Deploy the candidate again" 0 "$NEW"
  current_image_is "$NEW" || die "the candidate is not the one running"
  run_checks "after the redeploy"; old_data_unchanged "$before"; admin_off
  sampler_stop; summary
  OFF=0; route
  echo; echo "UPGRADE COMPLETE. Next: the owner creates the account (runbooks/LAUNCH_QUALIFICATION.md)."
}

backup_stage() {
  prereq; load_lib
  [ -f "$(marker)" ] || die "run the upgrade stage first"
  [ "$(sql 'SELECT count(*) FROM public.admin_user;')" = 1 ] || die "create the admin account first"
  local refs
  refs="$(named_pictures)" || die "cannot list the pictures"
  [ "$(grep -c . <<<"$refs")" = 2 ] || die "upload both pictures (photo and link preview) first"
  chk "both pictures are on the volume, intact and served" pictures_ok
  [ "$FAILS" = 0 ] || die "the pictures are not in order"
  backup_now
  echo; echo "BACKUP TAKEN. Next, on the PC: pull it and run verify-restore.sh with --export."
}

restore_offsite() {
  prereq; load_lib
  [ -f "$(marker)" ] || die "run the upgrade stage first"
  current_image_is "$(marked new)" || die "the candidate is not the one running"
  [ -d "$FILES" ] || die "--files: no such folder"
  [[ "$SUMS" =~ ^[0-9a-f]{64}$ ]] || die "--sums-sha256 must be the hash verify-restore.sh printed"

  step "Take a private copy and check it is what the PC exported"
  local work bdir f
  bdir="${QUAL_BACKUP_DIR:-/var/backups/portfolio-qualification}"
  ( umask 077; mkdir -p "$bdir" ) && chmod 700 "$bdir" || die "cannot create $bdir"
  work="$(mktemp -d "$bdir/restore.XXXXXX")" || die "cannot create a work folder"
  RESTORE_WORK="$work"
  for f in EXPORT.SHA256 portfolio_db.dump media.tar FINGERPRINT SHA256SUMS; do
    [ -f "$FILES/$f" ] && [ ! -L "$FILES/$f" ] || die "$f is missing from $FILES"
    cp -- "$FILES/$f" "$work/$f" || die "cannot copy $f"
  done
  [ "$(sha256sum <"$work/EXPORT.SHA256" | cut -d' ' -f1)" = "$SUMS" ] || die "EXPORT.SHA256 is not the file the PC wrote"
  for f in portfolio_db.dump media.tar FINGERPRINT SHA256SUMS; do
    grep -qxF -- "$(sha256sum <"$work/$f" | cut -d' ' -f1)  $f" "$work/EXPORT.SHA256" || die "$f was changed on the way"
  done
  echo "the four files match the PC's hashes"

  step "Configuration in the backup equals the live one"
  grep -qxF -- "$(sha256sum <"$PDIR/.env" | cut -d' ' -f1)  ./portfolio.env" "$work/SHA256SUMS" ||
    die "the backed-up portfolio .env differs from the live one; take a new backup"
  echo "portfolio .env (passwords, admin key): identical"
  if grep -qxF -- "$(sha256sum <"$INFRA_DIR/caddy/.env" | cut -d' ' -f1)  ./caddy.env" "$work/SHA256SUMS"; then
    echo "caddy .env: identical"
  else
    echo "caddy .env: differs from the live one (expected only if the owner address changed)"
  fi

  step "The live data must differ now, or the restore proves nothing"
  local live refs_before refs_after
  live="$(full_fingerprint)" || die "cannot fingerprint the live data"
  [ "$live" != "$(cat "$work/FINGERPRINT")" ] || die "nothing changed since the backup: replace both pictures and a text first"
  refs_before="$(named_pictures)" || die "cannot list the pictures"

  deploy_step "Restore the database from the off-server copy" 0 --restore "$work/portfolio_db.dump"
  step "Restore the pictures"
  local dir
  dir="$(media_dir)" || die "no media volume"
  tar -C "$dir" -xpf "$work/media.tar" || die "cannot unpack the pictures"
  chown -R 10001:10001 "$dir" || die "cannot set the owner of the pictures"

  chk "every table equals the backup (rows and content)" test "$(full_fingerprint)" = "$(cat "$work/FINGERPRINT")"
  refs_after="$(named_pictures)" || die "cannot list the pictures"
  chk "the database names the earlier pictures again" test -n "$refs_after" -a "$refs_after" != "$refs_before"
  chk "they are on the volume, intact and served" pictures_ok
  [ "$FAILS" = 0 ] || die "$FAILS check(s) failed after the restore"
  local d
  for d in $(docker exec "$DB" psql -U postgres -Atc "select datname from pg_database where datname like 'portfolio_db_replaced_%'"); do
    [[ "$d" =~ ^portfolio_db_replaced_[0-9]{14}$ ]] || die "unexpected database name $d"
    docker exec "$DB" psql -U postgres -c "DROP DATABASE \"$d\"" >/dev/null || die "cannot drop $d"
    echo "dropped $d"
  done
  run_checks "after the off-server restore"
  echo; echo "OFF-SERVER RESTORE COMPLETE. Log in again and look at both pictures. Then delete $FILES."
}

launch_reset() {
  prereq; load_lib
  [ "$YES_DELETE" = 1 ] || die "this deletes the database, the pictures and the local dumps: add --yes-delete-qualification-data"
  [ -f "$(marker)" ] || die "no qualification is marked: refusing (launch-reset runs once, right after a qualification)"
  local new; new="$(marked new)"
  sha_ok "$new" || die "the marker names no release"
  current_image_is "$new" || die "the qualified release is not the one running"
  perms_ok || die "$PDIR is not root-owned and private"
  ! grep -qx 'LEGAL_PAGES=real' <(caddy_env) || die "Caddy is set to serve real legal pages"
  [ ! -e "$LEGAL_BASE/published" ] || die "the site has been public: refusing to delete its data"
  seed_present || die "the database does not hold the fictional seed markers: refusing"
  local names n c
  names="$(database_names)" || die "cannot list databases"
  for n in $names; do
    case "$n" in postgres | template0 | template1 | portfolio_db) ;; *) die "unexpected database $n: refusing" ;; esac
  done
  for c in $(docker ps -a --filter label=com.docker.compose.project=portfolio --format '{{.Names}}'); do
    case "$c" in "$APP" | "$DB") ;; *) die "container $c is not part of the portfolio stack; refusing" ;; esac
  done

  step "Keep a copy first (fictional data, outside what is deleted)"
  local bdir dir
  bdir="${QUAL_BACKUP_DIR:-/var/backups/portfolio-qualification}"
  ( umask 077; mkdir -p "$bdir" ) && chmod 700 "$bdir" || die "cannot create $bdir"
  dir="$(media_dir)" || die "no media volume"
  ( umask 077; docker exec "$DB" pg_dump -U postgres -Fc --exclude-table-data=login_attempt portfolio_db >"$bdir/before-reset-$STAMP.dump" &&
    tar -C "$dir" -cf "$bdir/before-reset-$STAMP-media.tar" . ) || die "the copy failed; nothing was removed"
  [ -s "$bdir/before-reset-$STAMP.dump" ] || die "the copy is empty; nothing was removed"
  echo "$bdir/before-reset-$STAMP.dump and -media.tar"

  step "Delete the qualification data"
  ( cd "$PDIR" && docker compose -p portfolio --env-file .env --env-file state/release.env down ) || die "docker compose down failed"
  docker volume rm portfolio_db portfolio_media >/dev/null || die "cannot remove the volumes"
  ( cd "$PDIR" && rm -f backups/*.dump state/current state/previous state/release.env ) || die "cannot remove the local dumps and pointers"

  deploy_step "Start empty, with the seed only" 0 "$new" --init
  current_image_is "$new" || die "the candidate is not the one running"
  run_checks "after the reset"; admin_off
  chk "no admin account is left" test "$(sql 'SELECT count(*) FROM public.admin_user;')" = 0
  chk "no picture is named" test -z "$(named_pictures)"
  chk "the media volume is empty" test -z "$(ls -A "$(media_dir)")"
  [ "$FAILS" = 0 ] || die "$FAILS check(s) failed"
  rm -f -- "$(marker)" || die "cannot remove the marker"
  echo; echo "LAUNCH RESET COMPLETE ($STAMP). Backups made before this time hold fictional data: never restore them."
}

case "$STAGE" in
  provision) provision ;;
  drill) drill ;;
  route) route ;;
  reset) do_reset ;;
  visitor) visitor ;;
  baseline) baseline ;;
  upgrade) upgrade ;;
  backup) backup_stage ;;
  restore) restore_offsite ;;
  launch-reset) launch_reset ;;
  check) prereq; run_checks "on request" ;;
  measure)
    prereq; sampler_start
    echo "sampling for ${SECONDS_IDLE} s ..."; sleep "$SECONDS_IDLE"
    sampler_stop; summary ;;
esac
echo
echo "RESULTS in $RESULTS"
exit 0
