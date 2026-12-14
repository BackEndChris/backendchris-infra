#!/usr/bin/env bash
# Prove that a backup can be restored, on the PC (docs/phase-1.md, P1-C). Git Bash, Docker Desktop.
# Run it yourself: it needs a private key, which never goes to the server, the repository or Claude.
#
#   bash verify-restore.sh --key <identity file | -> [options] <archive.tar.age | --latest>
#     --key -             ask for the key and take it from the keyboard (nothing is written to disk)
#     --decrypt-only      only checksum, decryption and file hashes (used for the recovery key)
#     --app-repo <path>   local clone of the portfolio repo: build the recorded release and ask /ready
#     --app-image <img>   use an existing image for that check instead
#     --folder <path>     where --latest looks (default ~/bc-backups/archives)
#     --export <folder>   qualification only: write database dump, pictures and hashes (no .env
#                         files) there, to restore the server from. Refused for data without the
#                         fictional [PLACEHOLDER] marker, or if any check failed.
#
# The report separates four things. Only what says PASS was checked:
#   1 archive readable   2 database restored   3 configuration recovered   4 replacement server (never here)
# Everything decrypted goes into a temporary folder that is removed on exit, and the throwaway
# containers have no route to any network. Exit code: number of failed checks.
set -uo pipefail
umask 077
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/lib.sh" ]; then . "$HERE/lib.sh"; else . "$HERE/../lib.sh"; fi
AGE="${AGE:-age}"

die() { echo "STOP: $*" >&2; exit 1; }
dk() { MSYS_NO_PATHCONV=1 docker "$@"; } # keep container paths as written (Git Bash)
key="" only_decrypt=0 app_repo="" app_image="" archive="" latest=0 folder="$HOME/bc-backups/archives" export_dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --key) key="${2:-}"; shift 2 || die "--key needs a value" ;;
    --decrypt-only) only_decrypt=1; shift ;;
    --app-repo) app_repo="${2:-}"; shift 2 || die "--app-repo needs a value" ;;
    --app-image) app_image="${2:-}"; shift 2 || die "--app-image needs a value" ;;
    --folder) folder="${2:-}"; shift 2 || die "--folder needs a value" ;;
    --latest) latest=1; shift ;;
    --export) export_dir="${2:-}"; shift 2 || die "--export needs a value" ;;
    -*) die "unknown option $1" ;;
    *) archive="$1"; shift ;;
  esac
done
[ -n "$key" ] || die "give --key <file> or --key -"
[ -z "$export_dir" ] || [ "$only_decrypt" = 0 ] || die "--export needs the full check, not --decrypt-only"
[ -z "$export_dir" ] || [ ! -e "$export_dir" ] || die "--export: $export_dir already exists"
if [ "$latest" = 1 ]; then
  name="$(cd "$folder" && ls | grep -E "$NAME_RE" | LC_ALL=C sort | tail -n 1)" || die "no archive in $folder"
  archive="$folder/$name"
fi
[ -f "$archive" ] || die "no such archive: $archive"
command -v "$AGE" >/dev/null 2>&1 || die "age is not installed"

FAILS=0
ok() { echo "PASS  $1"; }
no() { echo "FAIL  $1"; FAILS=$((FAILS + 1)); }
is() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else no "$d"; fi; }

T="$(mktemp -d)" || die "no temporary folder"
NET="" DBC="" APPC=""
cleanup() {
  [ -z "$APPC" ] || dk rm -f -v "$APPC" >/dev/null 2>&1
  [ -z "$DBC" ] || dk rm -f -v "$DBC" >/dev/null 2>&1
  [ -z "$NET" ] || dk network rm "$NET" >/dev/null 2>&1
  rm -rf -- "${T:?}"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
mkdir "$T/a" "$T/certs"

echo "== 1. Archive: $(basename "$archive")"
base="$(basename "$archive")"
is "checksum matches" test "$(sha256sum <"$archive" | cut -d' ' -f1)" = "$(awk -v n="$base" '$2==n {print $1}' "$archive.sha256" 2>/dev/null)"
if [ "$key" = - ]; then
  read -rsp "paste the private key (AGE-SECRET-KEY-...), then Enter: " secret; echo
  printf '%s\n' "$secret" | "$AGE" -d -i - -o "$T/archive.tar" "$archive"
  rc=$?; secret=""
else
  "$AGE" -d -i "$key" -o "$T/archive.tar" "$archive"
  rc=$?
fi
[ "$rc" = 0 ] || { no "decrypts with this key"; echo "$FAILS check(s) failed."; exit "$FAILS"; }
ok "decrypts with this key"
tar -C "$T/a" -xf "$T/archive.tar" || die "the archive does not unpack"
is "every file matches its recorded hash" bash -c 'cd "$1/files" && sha256sum --quiet -c ../SHA256SUMS' _ "$T/a"
M="$T/a/MANIFEST"
m() { sed -n "s/^$1=//p" "$M" | head -n 1; }
echo "made $(m created), portfolio $(m portfolio_current), infra $(m infra_commit)"
if [ "$only_decrypt" = 1 ]; then
  echo "Decrypt-only: the database and configuration were NOT restored or checked."
  [ "$FAILS" = 0 ] && echo "All checks passed." || echo "$FAILS check(s) failed."
  exit "$FAILS"
fi

echo "== 2. Database restore into a throwaway PostgreSQL"
F="$T/a/files"
envv() { sed -n "s/^$2=//p" "$1" | head -n 1 | tr -d '\r'; }
image="$(m db_image)"
[[ "$image" == *@sha256:* ]] || die "the manifest has no digest-pinned database image"
suffix="$$-$(date +%s)"
NET="bc-restore-$suffix"; DBC="bc-restore-db-$suffix"
dk network create --internal "$NET" >/dev/null || die "cannot create the isolated network"
POSTGRES_PASSWORD="$(head -c 24 /dev/urandom | sha256sum | cut -c1-32)" \
  dk run -d --name "$DBC" --network "$NET" --network-alias portfolio-db -e POSTGRES_PASSWORD "$image" >/dev/null || die "cannot start PostgreSQL"
for _ in $(seq 60); do dk exec "$DBC" pg_isready -h 127.0.0.1 -U postgres >/dev/null 2>&1 && break; sleep 1; done
sql() { dk exec -i "$DBC" psql -U postgres -d "$1" -qAt -v ON_ERROR_STOP=1; }
pw="$(envv "$F/portfolio.env" APP_DB_PASSWORD)"
[[ "$pw" =~ ^[A-Za-z0-9]+$ ]] || die "APP_DB_PASSWORD from the backup is missing or not letters and digits"
printf "CREATE ROLE portfolio_app LOGIN PASSWORD '%s';\nCREATE DATABASE portfolio_db OWNER portfolio_app;\n" "$pw" | sql postgres >/dev/null || die "cannot create the role and database"
if dk exec -i "$DBC" pg_restore -U postgres -d portfolio_db --exit-on-error <"$F/portfolio_db.dump"; then
  ok "pg_restore completed"
else
  no "pg_restore completed"
fi
{
  echo "$FP_SETTINGS"
  echo "$FP_TABLES" | sql portfolio_db | tr -d '\r' | while IFS= read -r t; do fp_query "$t"; echo; done
} >"$T/fp.sql"
sql portfolio_db <"$T/fp.sql" | tr -d '\r' >"$T/fp.txt"
is "tables, row counts and content hashes equal the server's" bash -c '[ -s "$1" ] && diff <(tr -d "\r" <"$1") "$2"' _ "$T/a/FINGERPRINT" "$T/fp.txt"
echo "      $(grep -c . "$T/fp.txt") tables, $(awk -F'|' '{r+=$2} END {print r+0}' "$T/fp.txt") rows"

# The one-time codes are derived from a key in the .env: without it the restored login is useless.
if [ "$(echo "SELECT to_regclass('public.admin_user') IS NOT NULL;" | sql portfolio_db | tr -d '\r')" = t ] &&
   [ "$(echo "SELECT count(*) FROM public.admin_user;" | sql portfolio_db | tr -d '\r')" != 0 ]; then
  is "the admin account has its ADMIN_SECRET_KEY in the backup" grep -qE '^ADMIN_SECRET_KEY=.{32,}' "$F/portfolio.env"
fi

sha="$(m portfolio_current)"
if [ -z "$app_image" ] && [ -n "$app_repo" ]; then
  app_image="bc-restore-app:${sha:0:12}"
  echo "building the recorded release ${sha:0:12} from $app_repo (the first time takes a few minutes)"
  git -C "$app_repo" archive "$sha" | dk build -q -t "$app_image" - >/dev/null || { no "the recorded release builds"; app_image=""; }
fi
if [ -n "$app_image" ]; then
  APPC="bc-restore-app-$suffix"
  DATABASE_URL="postgresql+psycopg://portfolio_app:$pw@portfolio-db:5432/portfolio_db" SITE_URL="https://example.test" \
    dk run -d --name "$APPC" --network "$NET" -e DATABASE_URL -e SITE_URL "$app_image" >/dev/null || no "the app starts"
  ready() {
    dk exec "$APPC" python -c "import urllib.request as u; u.urlopen('http://127.0.0.1:8000/ready',timeout=3); u.urlopen('http://127.0.0.1:8000/',timeout=5)"
  }
  for _ in $(seq 30); do ready >/dev/null 2>&1 && break; sleep 1; done
  is "the recorded release serves the restored data (/ready and /)" ready
else
  echo "NOT CHECKED  the app on the restored database (give --app-repo or --app-image)"
fi

echo "== 3. Configuration recovery (files only, nothing is printed)"
is "portfolio .env has its required settings" bash -c 'for k in SITE_URL POSTGRES_PASSWORD APP_DB_PASSWORD; do grep -qE "^$k=.+" "$1" || exit 1; done' _ "$F/portfolio.env"
is "caddy .env has its required settings" bash -c 'for k in DOMAIN ACME_EMAIL; do grep -qE "^$k=.+" "$1" || exit 1; done' _ "$F/caddy.env"
is "release pointer equals the manifest" test "$(tr -d '\r\n' <"$F/state/current")" = "$sha"
is "certificate storage unpacks" tar -C "$T/certs" -xf "$F/caddy_data.tar"
if [ -f "$F/media.tar" ]; then
  mkdir "$T/media"
  is "uploaded files unpack and match their hashes ($(m media_files) files)" bash -c \
    'tar -C "$1" -xf "$2/media.tar" && [ "$(cd "$1" && find . -type f | wc -l)" = "$(grep -c . "$2/media.sha256")" ] &&
     { [ ! -s "$2/media.sha256" ] || (cd "$1" && sha256sum --quiet -c "$2/media.sha256"); }' _ "$T/media" "$F"
else
  echo "      (no upload volume when this backup was made)"
fi
ask() { echo "$1" | sql portfolio_db | tr -d '\r'; }
if [ "$(ask "SELECT to_regclass('public.login_attempt') IS NOT NULL;")" = t ]; then
  is "no login attempts are in the backup" test "$(ask "SELECT count(*) FROM public.login_attempt;")" = 0
fi
if [ "$(ask "$HAS_SLOTS")" = t ]; then
  total=0 bad=0
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    total=$((total + 1))
    # An upload is named after its content, so the name also proves the bytes.
    if [[ "$ref" =~ ^/media/((photo|share)-([0-9a-f]{64})\.jpg)$ ]] &&
       [ "$(sha256sum <"$T/media/${BASH_REMATCH[1]}" 2>/dev/null | cut -d' ' -f1)" = "${BASH_REMATCH[3]}" ]; then :; else
      bad=$((bad + 1))
    fi
  done <<<"$(ask "$MEDIA_REFS")"
  is "every picture the database names is restored ($total named)" test "$bad" = 0
fi
want="$(m caddy_root_sha256)"
if [ -n "$want" ]; then
  root="$T/certs/caddy/pki/authorities/local"
  is "root certificate fingerprint matches" test "$(openssl x509 -in "$root/root.crt" -noout -fingerprint -sha256 2>/dev/null | cut -d= -f2)" = "$want"
  is "the root certificate's private key is there" test -s "$root/root.key"
else
  echo "NOT CHECKED  certificates: the backup records no private root certificate"
fi
[ ! -f "$F/identity.env" ] && echo "      (no identity.env in this backup)"

if [ -n "$export_dir" ]; then
  echo "== Export for the server restore"
  marked="$(dk exec "$DBC" pg_dump -U postgres -Fp --data-only portfolio_db | grep -c '\[PLACEHOLDER\]')"
  if [ "$FAILS" != 0 ]; then
    echo "NOT EXPORTED  a check failed"
  elif [ "${marked:-0}" = 0 ] || [ ! -f "$F/media.tar" ]; then
    no "export: only fictional data with its pictures is exported"
  else
    mkdir -p "$export_dir" && cp "$F/portfolio_db.dump" "$F/media.tar" "$T/a/FINGERPRINT" "$T/a/SHA256SUMS" "$export_dir/" || die "cannot write the export"
    (cd "$export_dir" && for f in portfolio_db.dump media.tar FINGERPRINT SHA256SUMS; do
      echo "$(sha256sum <"$f" | cut -d' ' -f1)  $f"; done >EXPORT.SHA256) || die "cannot hash the export"
    ok "exported to $export_dir (delete it after the server restore)"
    echo "      --sums-sha256 $(sha256sum <"$export_dir/EXPORT.SHA256" | cut -d' ' -f1)"
  fi
fi

echo "== 4. Replacement server"
echo "NOT PERFORMED  firewall, installation, DNS, certificates and recovery time need a real replacement server."
echo
[ "$FAILS" = 0 ] && echo "All performed checks passed." || echo "$FAILS check(s) failed."
exit "$FAILS"
