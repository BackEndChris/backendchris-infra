#!/usr/bin/env bash
# Tests for server/render-legal.sh with made-up details. Run on Linux:
#   docker run --rm -v "$PWD:/repo:ro" postgres:18 bash /repo/server/tests/test_render_legal.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
RENDER="$HERE/../render-legal.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PASSED=0; FAILED=0
t() { local name="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "ok    $name"; PASSED=$((PASSED + 1)); else echo "FAIL  $name"; FAILED=$((FAILED + 1)); fi; }
run() { LEGAL_BASE="$B" bash "$RENDER"; }
exit_is() { local want="$1" rc=0; shift; "$@" >/dev/null 2>&1 || rc=$?; [ "$rc" = "$want" ]; }
fresh() { B="$WORK/legal"; rm -rf "$B"; }
fill() { # test values, including characters that HTML and bash treat specially
  cat >"$B/identity.env" <<'VALUES'
NAME=Test & <Person>
STREET="Beispielweg 1/2"
POSTCODE_CITY=00000 Beispielstadt
COUNTRY=Testland
EMAIL=test@example.com
MAIL_PROVIDER=Example Mail
AUTHORITY_NAME=Example Authority
AUTHORITY_ADDRESS=Example Street 2, 00000 Beispielstadt
VALUES
}

fresh; t "first run creates the file and stops"  exit_is 2 run
t "identity.env is mode 600"                      test "$(stat -c %a "$B/identity.env")" = 600
t "no pages yet"                                  test ! -e "$B/public/impressum.html"
t "empty values are refused"                      exit_is 1 run
t "still no pages"                                test ! -e "$B/public/impressum.html"
fill; t "renders with complete values"            run
t "pages are mode 600 in 700 folders"             test "$(stat -c %a "$B" "$B/public" "$B/public/impressum.html" | tr '\n' ' ')" = "700 700 600 "
t "special characters are escaped"                grep -qF 'Test &amp; &lt;Person&gt;' "$B/public/impressum.html"
t "quotes around a value are removed"             grep -qF '<br>Beispielweg 1/2<br>' "$B/public/impressum.html"
t "no placeholder is left"                        bash -c "! grep -q '{{' '$B'/public/*.html"
t "privacy page names the authority"              grep -qF 'Example Authority' "$B/public/datenschutz.html"
quiet() { ! run 2>&1 | grep -qE 'Beispiel|example\.com|Person'; }
t "values are never printed"                      quiet
cp "$B/public/impressum.html" "$WORK/before"
sed -i 's/^EMAIL=.*/EMAIL=/' "$B/identity.env"
t "a later error is refused"                      exit_is 1 run
t "and leaves the old pages untouched"            cmp -s "$WORK/before" "$B/public/impressum.html"
fill; printf 'NAME=$(touch %s/ran)\n' "$WORK" >>"$B/identity.env"
t "a command in a value is not executed"          run
t "nothing ran"                                   test ! -e "$WORK/ran"
# Fictional pages for private qualification, kept apart from the real ones.
run_test() { LEGAL_BASE="$B" bash "$RENDER" --private-test; }
fresh; t "private test needs no details"          run_test
t "test pages are marked PRIVATE-TEST"            bash -c "grep -q 'PRIVATE-TEST NAME' '$B/private-test/impressum.html' && grep -q PRIVATE-TEST '$B/private-test/datenschutz.html'"
t "nothing is written to the public folder"       test -z "$(ls -A "$B/public")"
t "no identity.env is created"                    test ! -e "$B/identity.env"
fill; t "real pages render beside them"           run
cp "$B/identity.env" "$WORK/identity"; cp "$B/public/impressum.html" "$WORK/real"
t "private test runs again"                       run_test
t "and leaves the real pages untouched"           cmp -s "$WORK/real" "$B/public/impressum.html"
t "and no real value reaches the test page"       bash -c "! grep -q Beispiel '$B/private-test/impressum.html'"
t "and the details file is untouched"             cmp -s "$WORK/identity" "$B/identity.env"
bad_option() { LEGAL_BASE="$B" bash "$RENDER" --private; }
t "unknown option is refused"                     exit_is 1 bad_option
# The two versions of the privacy notice.
page() { grep -qF "$1" "$B/public/datenschutz.html"; }
t "the default notice is for the placeholder"     page 'content="placeholder"'
t "it says there is no access log"                page 'Zugriffsprotokoll wird nicht'
t "it has no admin text"                          bash -c "! grep -qE 'Anmeldung|content=\"app\"' '$B/public/datenschutz.html'"
run_app() { LEGAL_BASE="$B" bash "$RENDER" --app; }
t "the app version renders"                       run_app
t "it is marked as the app version"               page 'content="app"'
t "it describes the request log"                  page 'protokolliert zu jeder Anfrage'
t "it describes the admin cookie"                 page 'Sitzungs-Cookie'
t "it states the login-attempt retention"         page 'spätestens nach etwa 75 Minuten'
t "and what happens after downtime"               page 'nach der Wiederinbetriebnahme'
t "and that backups do not hold the attempts"     page 'nicht in Datensicherungen enthalten'
t "it does not deny the access log"               bash -c "! grep -qE 'Zugriffsprotokoll wird nicht|keine Cookies, nutzt|access log' '$B/public/datenschutz.html'"
t "neither version keeps block markers"           bash -c "! grep -qE '<!--/?(APP|NOAPP)-->' '$B'/public/*.html '$B'/private-test/*.html"
# The templates in Git must hold placeholders only.
t "templates take name and address from placeholders" grep -qF '<p>{{NAME}}<br>{{STREET}}<br>{{POSTCODE_CITY}}<br>{{COUNTRY}}</p>' "$HERE/../../legal/impressum.html.template"
t "the example file holds no values"              bash -c "! grep -qE '^[A-Z_]+=.' '$HERE/../../legal/identity.env.example'"

echo
echo "$PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
