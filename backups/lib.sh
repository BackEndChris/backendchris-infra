# Shared by the server backup job and the PC scripts. Source it; it runs nothing by itself.

NAME_RE='^bc-backup-[0-9]{8}T[0-9]{6}Z\.tar\.age$'

# Session settings that change how a row is written as text. Both sides of a comparison must use them.
FP_SETTINGS="SET timezone='UTC'; SET datestyle='ISO, MDY'; SET intervalstyle='postgres'; SET extra_float_digits=1; SET bytea_output='hex';"
# Visitor addresses of login attempts are never backed up: the rows are left out of the dump
# (the table itself is kept), so it is left out of the comparison too.
NO_DATA_TABLE="public.login_attempt"
# Every other table outside the system schemas, as a safely quoted qualified name.
FP_TABLES="SELECT format('%I.%I', schemaname, tablename) FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema') AND (schemaname, tablename) <> ('public','login_attempt') ORDER BY 1;"
# The uploaded pictures the site names (the app's slots "photo" and "seo_image"). Ask for
# HAS_SLOTS first: the second statement fails where the table does not exist.
HAS_SLOTS="SELECT to_regclass('public.content_slot') IS NOT NULL;"
MEDIA_REFS="SELECT value FROM public.content_slot WHERE key IN ('photo','seo_image') AND value LIKE '/media/%' ORDER BY 1;"
fp_query() { # fp_query <qualified table>: prints name|rows|content hash, no data
  printf "SELECT '%s', count(*), md5(coalesce(string_agg(x::text, '' ORDER BY x::text), '')) FROM %s x;" "${1//\'/\'\'}" "$1"
}

# retention_drop <days> <weeks>: reads archive names on stdin, prints those that may be deleted.
# Keeps the newest archive of each of the newest <days> days that have one, the newest of each of the
# newest <weeks> ISO weeks, and always the newest of all.
retention_drop() {
  local days="$1" weeks="$2" name day week nd=0 nw=0 first=1 keep
  local -A seen_day seen_week
  while read -r name; do
    [[ "$name" =~ $NAME_RE ]] || continue
    day="${name:10:8}"
    week="$(date -u -d "$day" +%G%V)" || return 1
    keep=$first; first=0
    if [ -z "${seen_day[$day]:-}" ]; then
      seen_day[$day]=1; nd=$((nd + 1)); [ "$nd" -gt "$days" ] || keep=1
    fi
    if [ -z "${seen_week[$week]:-}" ]; then
      seen_week[$week]=1; nw=$((nw + 1)); [ "$nw" -gt "$weeks" ] || keep=1
    fi
    [ "$keep" = 1 ] || echo "$name"
  done < <(LC_ALL=C sort -r)
}

# Age in seconds of an archive, from the UTC time in its name.
name_age() {
  local n="${1:10:16}" t
  t="$(date -u -d "${n:0:4}-${n:4:2}-${n:6:2} ${n:9:2}:${n:11:2}:${n:13:2}" +%s)" || return 1
  echo $(($(date -u +%s) - t))
}
