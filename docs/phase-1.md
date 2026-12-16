# Phase 1: Portfolio on the server

This repo's Phase 1 is the PRD's roadmap phase 2, which the portfolio repo calls its "Phase 1". It covers only the **infrastructure side**. The app is built and recorded in `backendchris-portfolio` (integration contract: its `docs/infra-handoff.md`, read at `f869a9f`).

Revised 2026-12-11 (`docs/roadmap.md`): 1.1 to 1.4 may run in **private qualification** while Phase 0 is still open. **No public launch** in this phase: the PRD gates it on the admin panel.

## Milestones

| # | Milestone | Who | Done when |
| --- | --- | --- | --- |
| 1.1 | `/srv/portfolio` clone and its `.env` (from `env-examples/portfolio.env.example`) | You, guided | Directory owned by `root` (`docs/decisions/0006`), `.env` mode 600 |
| 1.2 | The portfolio's server acceptance run | You, or Claude over SSH if approved | Deploy, upgrade, rollback, restore and reboot recovery pass; no published ports; memory within limits |
| 1.3 | Temporary owner-only route, then remove it | Both | See below |
| 1.4 | Backups, recovery and a restore from the off-server copy | Both | Restore works from a dump copied to your PC |
| 1.5 | Close, and hand results to the portfolio conversation | Both | Server-dependent criteria recorded |

## P1-A: the portfolio on the server, privately (approved 2026-12-11)
Covers 1.1 to 1.3 with fictional data only (`content/seed.yaml` holds `[PLACEHOLDER]` text and the public GitHub profile link). No public activation, no DNS change, no off-server backups (1.4 is next). One reviewed script, `server/portfolio-qualify.sh`, pinned to an approved infra commit, with 101 stubbed tests in CI. It changes no privilege setting.

**Reconciling the Portfolio handoff (read at `f869a9f`) with our model**

| Handoff says | Server model (ADR 0006) | Resolution |
| --- | --- | --- |
| `/srv/portfolio` owned by the deploy user, which has Docker access | Root-owned; `deploy` has no Docker access | Root clones and runs everything via the script; `deploy` can read the repo, not `.env`, `state/` or `backups/` |
| Run scripts directly | `sudo -H` only | `sudo -H bash server/portfolio-qualify.sh <stage> ...` runs the portfolio's own `build_image.sh` and `deploy.sh` unchanged, as root |
| Clone with umask 022 so the database can read `deploy/db-init.sh` | Our scripts use 077 elsewhere | The script uses 022 for the clone and tightens `.env`, `state/`, `backups/` |
| `rehearse_deploy.sh` is not for the server | Agreed | Not used; the drill follows the handoff's "Server acceptance run" |
| Dump backups in `backups/` are not backups | Agreed | Off-server copy stays 1.4 |
| Disk checks | `deploy.sh` has none (already reported) | The script checks free space before the restore (2.5 times the database) and at the start |
| Item 3 of "Infra must provide" is still the old wording in the handoff | Superseded | Relay `docs/portfolio-handoff.md` again |

**Stages** (`sudo -H bash /srv/infra/server/portfolio-qualify.sh <stage> --infra-commit <SHA> ...`)
1. `provision`: clone, generated `.env` (mode 600, passwords never printed), build the old and new images, measure.
2. `drill`: first deployment of the old release, upgrade, rollback, redeploy, restore from the newest dump, then drop the database the restore kept. After every step: the app and database publish no ports, the database is only on the internal backend network, the backend network has no route out, nothing listens on 8000 or 5432 outside loopback, only 22/80/443 listen publicly, Caddy is still private with the same owner address, permissions are root-only, and `verify.sh --private` passes.
3. `route`: `FRONT=portfolio` so only the owner reaches the app through Caddy; Caddy must reach `portfolio-app:8000`; `route --off` removes it again.
4. `measure`: idle sampling.

**Safeguards (reviewed 2026-12-11)**
- Builds and deployments run strictly one at a time under a guard: they do not start, and are stopped (TERM; `deploy.sh` restores the previous image on interruption), if free disk falls below 2 GB or available memory plus free swap below 200 MB.
- The restore acceptance compares the live data before the restore with the restored data: row count and content hash per table must be identical, and the fictional `[PLACEHOLDER]` marker must be present before and after. Only table names, counts and hashes are written (`fingerprint-before.txt`, `fingerprint-after.txt`), never row content.
- Output is redacted (`PASSWORD`/`SECRET`/`TOKEN` assignments and URL passwords), `.env` is never printed, and each stage ends by scanning the results for the two generated passwords and deleting any file that holds one.

**After the reboot: who does what**

| Check | Needs `sudo` | Who |
| --- | --- | --- |
| New boot ID, uptime, SSH reachable, only 22/80/443 listening (`ss`) | No | Claude, over SSH |
| Ports 8000 and 5432 closed, HTTPS through the owner route with verification on, headers once | No | Claude, from the owner's PC |
| `sudo reboot` | Yes | You |
| `portfolio-qualify.sh check`: containers back and healthy, no published ports, private access, permissions, `verify.sh --private` | Yes (Docker) | You run it; I read the log in `~/p1a-results` |
| `portfolio-qualify.sh measure --seconds 300`: idle usage | Yes (Docker) | You run it; I read the log |
| Phone on mobile data: nothing answers | No | You |
 All stages sample CPU, memory, swap, disk and per-container usage every 5 s into `~/p1a-results`, with peaks summarised.

**Acceptance (P1-A). Formally closed 2026-12-12: CI passed on the closing commit `30d4134` (run 49010473945). Verified on the real server against Portfolio `f869a9f` and infra `f8d4317` (both pins unchanged throughout)**
- [x] Handoff reconciled (table above); findings relayed (see "Findings from the 2026-12-12 handoff update" below).
- [x] Provision, drill and route complete with every deploy step exiting 0 and every check passing. Provision `PROVISION COMPLETE`; drill 70 PASS, 0 FAIL (2026-12-11); route `ROUTE STAGE COMPLETE` (2026-12-12 17:31 UTC, after the IP-change recovery below).
- [x] Measured peaks, from the raw CSV files (see "Measured resources"). Idle/normal operation: 5 minutes, 44 samples.
- [x] No direct internet access to the app or database: no published ports (checks after every drill step and after the reboot); ports 8000, 5432 and 2019 closed from the owner's PC; HTTP and HTTPS unreachable from the phone on mobile data (owner-reported 2026-12-12). Limit: the outside view of 80/443 for a stranger is covered by the firewall and Caddy's drop-all behaviour, not by a separate external scan.
- [x] Private access preserved through deploy, upgrade, rollback and restore (70 checks, 0 failures), and after the reboot (`check`: 14 PASS, 0 FAIL, including `verify.sh --private`).
- [x] Containers returned after `sudo reboot` (new boot ID, app and Caddy up within 2 minutes, `check` healthy); `/ready` answers 200 through the owner route (checked independently 2026-12-12; the pinned `check` stage verifies container health, not `/ready` directly).
- [x] Owner-only route: HTTPS through the private CA with verification on (`/`, `/health`, `/ready`, `/impressum`, `/datenschutz` 200, unknown path 404, `www` 301, HTTP 301), six security headers once each, by-IP dropped, visitor address in the app log: 10 requests show the owner's address; the single Caddy-address line is Caddy's own `GET /health` probe from the route stage (checked 2026-12-12).
- [x] Route kept, not removed: it is needed for the renewed qualification (P1-B). Remove `FRONT=portfolio` (`route --off`) at the end of P1-B; the owner can request it earlier.

**Measured resources (real server, fictional data)**
Computed from the raw `samples-*.csv`, not from the pinned script's summary: the script at `f8d4317` compared peaks as text (fixed in `5e92e06`) and, for the drill, understated some peaks.

| Stage | Host memory used (of 3.8 GB) | Swap | Load (1 min) | Disk used / lowest free | Containers (peak) |
| --- | --- | --- | --- | --- | --- |
| Provision, two sequential image builds | 615 MB | 0 | 0.87 | 4.9 GB / 31.6 GB | Caddy 57 MB |
| Drill (deploy, upgrade, rollback, redeploy, restore) | 749 MB | 0 | 1.42 | 5.5 GB / 31 GB | app 96 MB (cap 256), db 56 MB (cap 512), db CPU up to 87%, one-shot containers at most 64 MB |
| Normal operation after reboot, 300 s, 44 samples | 592 MB | 0 | 0.51 | 5.55 GB / 30.97 GB | app 109 MB, 52% CPU peak; db 70 MB, 16%; Caddy 58 MB, 7% |

The pinned summary printed 97 MB for the app in the post-reboot run; the raw maximum is 109.2 MiB (still well inside the 256 MB limit). Treat the guard as risk mitigation, not a guarantee.

**IP change during P1-A (2026-12-12), and a defect found**
The owner's residential address changed overnight (the server saw a new address while the firewall and `OWNER_IP` held the old one). The owner replaced the three firewall web rules; the rerun of `qualify-private.sh` then stopped at validation (`docker compose run` claims Caddy's fixed address `172.30.0.2`, "Address already in use"). Private mode held throughout: nobody answered the new address and the old Caddy container kept running. Corrected in `eb3e036` (no-network validation container, candidate `.env` installed only after validation; 79 stubbed tests, CI green). Recovery used the pinned commit: `.env` check, `docker compose up -d --force-recreate`, `verify.sh --private`, `route`; all passed. **The corrected script has not been run live yet**; it is exercised in P1-B.

**Findings from the 2026-12-12 handoff update** (Portfolio PRs #7 and #8, `main` at `78c0a84`; both read directly)
1. Legal route contract: consistent with Infra's Caddy (`/impressum` and `/datenschutz` answered before `reverse_proxy`; `/privacy` passes through to the app's 308). Only testable live after requalification.
2. Markers: the handoff says Caddy's fictional pages carry `[PLACEHOLDER]`; they carry `PRIVATE-TEST`. `[PLACEHOLDER]` is the app's seed content. Infra's public-mode gate and `verify.sh` check `PRIVATE-TEST` only. Decision for P1-B: the public activation check also fails on `[PLACEHOLDER]` in the real legal pages. The handoff wording is for the Portfolio conversation to correct.
3. Logging: **open, owner decision before public launch.** `legal/datenschutz.html.template` says there is no access log and error logs are kept up to 15 days; the app logs every request (visitor address, time, path, result), confirmed live. The handoff also says Caddy keeps an access log; the Caddyfile has none. Either the notice changes or the app's access log is disabled. Retention itself (journald 14 days, at most about 15) matches. Final legal verification stays mandatory before launch.
4. Public-mode safeguards intact (Caddy refuses to start in public mode with fictional pages; there is deliberately no public portfolio route).
5. The handoff header still says `f869a9f` / `f8d4317` / "ec2f1f3 or later" (cosmetic).

**Outstanding after P1-A**
- Renewed qualification P1-B (below), including the first live run of the corrected IP-change rerun.
- 1.4 backups and off-server restore, removal of the private configuration, final legal verification and public activation: each needs its own approval; none started.
- Pending package updates (gnupg suite, landscape-common, tmux; no reboot required) to recheck at the next maintenance check; log-retention check on or after 2026-12-26; fail2ban not installed; delete the Firefox qualification profile when private qualification ends; the owner's address will change again, and each change needs the firewall rules and `OWNER_IP` updated together.

## P1-B: renewed qualification against Portfolio `78c0a84` (approved and closed 2026-12-12)
**Scope.** Requalify the Portfolio at `78c0a84` (PRs #7 and #8: free-space safeguards, mode-700 folders, new smoke checks, Caddy-owned legal pages, footer links, `/privacy` 308, duplicate legal content removed) on the real server, and run the corrected IP-change rerun (`eb3e036`) live. Private mode only, fictional data only, no public activation, no DNS change, no firewall change except as the owner does at a real address change, no privilege change. Off-server backups stay in 1.4. Target selection follows the handoff's rule: `deploy.sh` changed, so the full drill; legal route and footer changed, so the route checks.

**Pins.** Portfolio `78c0a84` (new) and `f869a9f` (old, the last qualified release, whose image is already on the server). Infra: an updated commit **X**, which contains `eb3e036` and the changes below. Its SHA is fixed when I present the reviewed implementation; the server's `/srv/infra` moves from `f8d4317` to X only with the owner's explicit approval of that SHA, as one `git fetch` and `git checkout --detach X` as root. Until then nothing on the server changes.

**Infra changes (repository, tested, CI-green before any live step)**
1. `portfolio-qualify.sh` stage `reset`: the Portfolio's documented reset procedure, guarded. It runs only if Caddy is private and the live data is the fictional seed (`[PLACEHOLDER]` present), removes containers, the `portfolio_db` volume, local dumps and state pointers, keeps images, `.env` and `history.log`. Needed so the drill can start from `--init` again with `f869a9f` as the old release.
2. `drill` additions: (a) after the redeploy, a restore **forced to be refused** by running `deploy.sh --restore` with `MIN_FREE_MB` set impossibly high: it must exit non-zero, name the free-space reason, change nothing (fingerprint unchanged, app still healthy), and every exposure check must still pass; (b) `/ready` must return 200 from inside the app after each step; (c) the summary and the checks use the corrected numeric comparison and report the raw maximum.
3. `check` additions: `/ready` 200; fictional-marker consistency (below); `state/` and `backups/` mode 700 (already checked).
4. New stage `visitor`: counts app-log lines carrying the owner's address (read from `caddy/.env`, never printed) and fails unless there are some and every line from `172.30.0.2` is Caddy's own `GET /health`. Prints counts only.
5. New owner-side script `server/owner-route-check.sh <server-ip> <ca-file>` (non-privileged, run from the owner's PC by me): the legal route contract in one pass (below), tested against a local fake origin.
6. `verify.sh` public-activation marker check: in public mode both real legal pages must contain neither `PRIVATE-TEST` nor `[PLACEHOLDER]` (fail-closed, with test cases). Private mode requires `PRIVATE-TEST` on the test pages, as now.
7. Docs: this section, `docs/private-qualification.md`, ADR 0008, handoff relay note.

**Live sequence** (each privileged step is one consolidated, pinned call; the owner types the sudo password and does the dashboard and phone steps)

| # | Stage | Who | Pass criteria |
| --- | --- | --- | --- |
| 0 | Approve X; `git fetch` and `checkout --detach X` as root; `verify.sh --private` | Owner | clean checkout at X |
| 1 | Corrected IP-change rerun, live: `qualify-private.sh --owner-ip <current address> --commit X` while Caddy runs with `FRONT=portfolio` | Owner | validation passes with Caddy running (no "Address already in use"); candidate `.env` installed; `FRONT` line kept; Caddy healthy; `verify.sh --private` 0 failures; certificate and fingerprint unchanged. Limit: with an unchanged address Compose keeps the container, so the **recreate-on-change path is confirmed only at the next real address change**, recorded as an open item |
| 2 | `reset` | Owner | refused unless fictional and private; removes only portfolio data |
| 3 | `provision --portfolio-commit <78c0a84 full SHA> --old-commit <f869a9f full SHA>` | Owner | checkout at `78c0a84`, image built under the guard, `.env` kept (passwords unchanged and unprinted) |
| 4 | `drill`: init old, upgrade, rollback, redeploy, refused restore, restore with fingerprint equality, drop replaced DB | Owner | every `deploy.sh` step exits 0 (the refused restore exits non-zero as required); checks pass after every step, 0 failures |
| 5 | `route`, then owner checks from the PC (`owner-route-check.sh`) | Owner, then me | contract below |
| 6 | `visitor` | Owner | owner address present in the app log; only Caddy's `/health` probe from `172.30.0.2` |
| 7 | `sudo reboot`; my independent checks; `check`; `measure --seconds 300`; phone check on mobile data | Owner and me | boot ID changed, containers return, `/ready` 200, only 22/80/443, 0 failures, peaks within limits, nothing answers on the phone |
| 8 | Record results; `route --off` unless the owner keeps it; propose closure | Me | results here, with local and live verification kept apart |

**Legal route contract checks (owner route, real Caddy, verification on)**
- `/impressum` and `/datenschutz`: 200 HTML from Caddy (served before `reverse_proxy`), the six security headers once each, no `Set-Cookie`, no third-party URLs in the HTML, both contain `PRIVATE-TEST`, and no real-looking data (fictional values only).
- `/privacy`: 308 with relative `Location: /datenschutz`, passed through unchanged; following it ends in 200.
- Footer of `/` links `/impressum` and `/datenschutz`, and both resolve; the sitemap lists neither legal page nor `/privacy`.
- `HEAD` works for the three paths; unknown path 404; `www` 301 to the apex; HTTP 301; by-IP dropped; no CA fails.
- Headers appear exactly once; the CSP is the app's (no second policy from Caddy).

**Fictional-content marker consistency (two markers, two domains, both checked)**
- `PRIVATE-TEST`: Caddy's fictional legal pages only. Required in private mode; forbidden in public mode (already a start gate in `compose.yml`; added to `verify.sh`).
- `[PLACEHOLDER]`: the app's seed content in the database. Required before and after every restore in the drill; forbidden in the real legal pages; the app's own release check (`python -m app.release`) remains the gate for the app content before launch.
- The Portfolio handoff's statement that Caddy's pages carry `[PLACEHOLDER]` is relayed for correction.

**Regression checks**: private access, exposure and permissions after every deploy step, after the route change and after the reboot; firewall rules and `OWNER_IP` unchanged by the milestone; certificate storage (`caddy_data`) untouched and the root fingerprint unchanged; SSH hardening and sudo-only Docker unchanged; reboot persistence; measured peaks compared with P1-A (app 109 MiB, host 749 MB peak, swap 0, 31 GB free).

**Safeguards and recovery.** Builds and deploys run one at a time under the existing resource guard. `reset` touches only fictional data; recovery is to re-run `provision` and `drill` (the previous release's image stays). The rerun script validates before it installs `.env`. If any stage fails, stop and report; nothing is retried blindly.

**Implementation status (2026-12-12, repository only; nothing run on the server)**
- `portfolio-qualify.sh`: new stages `reset --yes-fictional` and `visitor`; `drill` now runs a refused restore before the real one; every check stage adds `/ready` (200 from inside the app), the Caddy test pages' `PRIVATE-TEST` marker, "Caddy not told to serve real pages", and the `[PLACEHOLDER]` seed marker in the database.
- Guarded `reset` (strengthened 2026-12-12 after review: a marker alone proves too little). It refuses unless all of these hold: `--yes-fictional` is given; Caddy is running private with the owner address from `caddy/.env` and is not set to real legal pages; `/srv/portfolio` is a provisioned, root-owned, not group/other-writable checkout; the database container is running; **the whole database equals the fingerprint of the fictional seed that a passed drill produced** (the rows and a content hash of every table, `fingerprint-after.txt` in the results folder, which must be owned by the trusted user and not writable by anyone else, so the admin account can delete it but not forge it) **and** the `[PLACEHOLDER]` marker is present, with no table outside the `public` schema; the only databases are `postgres`, `template0/1` and `portfolio_db` (a restore leftover is refused because its content is unverified); every container of the Compose project `portfolio` or with `portfolio` in its name is one of the two stack containers; the `caddy_data` certificate volume exists. Before deleting anything it writes a **qualification backup** (`pg_dump -Fc`) to `/var/backups/portfolio-qualification/` (root-owned, mode 700, file 600, refused if inside the checkout or Docker's storage), reads it back with `pg_restore --list`, and prints the restore command (`deploy.sh --restore <absolute path>`; the Portfolio's script accepts an absolute path). Only then: `docker compose -p portfolio down` (no `-v`, so only that project's containers and its own network), `docker volume rm portfolio_db` by exact name, and deletion of the local dumps and release pointers. No prune, no image, network or volume removal beyond that, never Caddy, `caddy_data`, the `web` network, `.env` or `history.log`; afterwards it verifies the volume is gone, no portfolio container remains, `caddy_data` is intact, and the Caddy container is unchanged (same ID, healthy, still private). With nothing to remove it does nothing and succeeds. Limits: the backup is on the same disk (not an off-server backup; that is 1.4), and recovery from it is by `deploy.sh --restore` on a deployed release, untested live until the first reset. `pg_restore --list` establishes only that the archive can be read, **not** that it restores; and the backup is **not an off-server backup** (1.4).

**Approved pin (2026-12-12):** infra `9bfcede29e3aa5c5a02934798ed12f51f5e8498e` (CI run 49029969462 passed). Portfolio `78c0a8464b787ae0755a84ac05768f9427c80e89` (new), `f869a9f972e7c77906d833b8b4f9db812fa33434` (old).
- Refused restore ("insufficient disk space" simulated by raising `MIN_FREE_MB` to an impossible value for that one call, never by filling the disk): the step records the data fingerprint, app image ID, start times of the app and database containers, release pointers and the list of databases, runs `deploy.sh --restore`, and requires: non-zero exit that is neither success nor a resource-guard stop, the message "not enough free disk", the same release running, same image ID, neither container restarted, pointers and database list unchanged, identical data fingerprint, and all exposure checks passing. Any deviation fails the drill before the real restore runs.
- `server/owner-route-check.sh <server-ip> <root-certificate> [domain]` (owner's PC, no sudo; curl with verification on): 51 checks of the contract above, fail-closed, no address echoed. On Windows Git Bash set `OWNER_CHECK_CURL_OPTS=--ssl-revoke-best-effort`.
- `verify.sh` (public mode): the real legal pages must contain neither `PRIVATE-TEST` nor `[PLACEHOLDER]` (a missing file also fails).
- Tests: `test_portfolio_qualify.sh` 202 cases (200 as an ordinary user), `test_owner_route_check.sh` 43 cases against a local fake origin with a throwaway CA, `test_verify.sh` 61, `test_qualify_private.sh` 79, Caddy runtime 94, all passing locally; CI wired for each.

**Acceptance branches covered only by tests (CI), not yet by the real server**
These stay unticked in P1-B until the live run produces evidence, and some remain CI-only afterwards:
1. `reset` against real Docker (`compose down`, `volume rm`) and the refusal conditions: stubbed until live step 2; the refusals themselves (public mode, wrong address, real pages, empty or non-fictional data, extra database, stopped database, missing certificate volume, loosened permissions) stay CI-only because they must not be provoked on the real server.
2. The refused restore: the stubbed `deploy.sh` models the refusal. Whether the real `deploy.sh` leaves the containers, pointers and data untouched is established only by the live drill; each damage variant (data, restart, image, pointers, databases, guard stop, wrong reason, not refused) is CI-only.
3. `visitor`: the log format is modelled on the line observed live in P1-A; the live run confirms it.
4. `owner-route-check.sh` against real Caddy and the real app: live only; its failure detection is CI-only.
5. `verify.sh` public-mode marker check: public mode has never run on the server and stays deferred; CI-only.
6. The mode-700 creation branch of the Portfolio's `deploy.sh` (it runs only when `state/` or `backups/` is missing, and ours exist): Portfolio CI only.
7. IP-change rerun: a rerun with an **unchanged** address, while Caddy runs, gives live evidence that validation no longer clashes with the running Caddy and that `FRONT`, the certificate and `verify.sh` survive. It is **not** evidence for the recreate-on-change path (new `OWNER_IP`, container recreated, firewall rules replaced). That path stays "not verified live" until a real address change is run with the corrected script; the first real change after P1-B closes it and is recorded here.

**Approvals this proposal asks for**: (1) the milestone and its scope; (2) later, the SHA X and the move of the server's Infra pin to X; (3) pushes, as always. Everything else follows the working model.

**Logging and the privacy notice (ADR 0008, 2026-12-12).** The app's access logging stays, Caddy's access logging stays disabled, and the privacy notice must describe the logging and retention that actually exist before public activation. The notice template is not edited in P1-B.

### P1-B live results (closed 2026-12-12)
- **Stage 1, pin move (2026-12-12):** `/srv/infra` at `9bfcede`; owner-reported `verify.sh --private` zero failures; commit confirmed independently over SSH.
- **Stage 2, IP-change rerun with an unchanged address (2026-12-12 22:11 UTC):** `qualify-private.sh` ended `STEP 6/7 COMPLETE` (owner-reported). **Live-verified: validation alongside a running Caddy container** (the earlier "Address already in use" failure does not occur). Checked independently: the candidate `.env` was installed (mtime 22:11:10); the Caddy process is the same one as since the 18:13:23 reboot start; the portfolio route still answers (`/`, `/health`, `/ready`, `/impressum`, `/datenschutz` 200, unknown path 404), so `FRONT` was kept; the root certificate fingerprint is unchanged (owner compared it in full). **Not verified live: recreation of Caddy after an actual IP change.**
- **Stage 3, reset, provision, drill and route (2026-12-12 22:14 to 22:18 UTC), reviewed from the result files:**
  - Reset: whole database (8 tables) equal to the P1-A baseline, scope checks, qualification backup written (19,529 bytes, 56 entries readable by `pg_restore --list`; readability only), all seven post-checks passed, Caddy untouched.
  - Provision: `78c0a84` built, `f869a9f` image reused (never rebuilt), `.env` kept.
  - Drill: init `f869a9f`, upgrade, rollback, redeploy all exit 0; all checks after each step passed. Both releases are at schema `0002`, so **rollback onto a newer schema was not exercised**.
  - Refused restore: aborted for disk space (100,000,024 MB required, 30,864 available), exit 1; image, containers (not restarted), pointers, database list and data unchanged. **Live-verified.**
  - Real restore exit 0: before and after fingerprints identical (45 rows, 8 tables, marker present); the kept database dropped.
  - Route: `ROUTE STAGE COMPLETE`. Running Portfolio `78c0a84`.
  - Release content check: 28 problems (30 on `f869a9f`); expected with fictional content, a launch gate only.
- **Measured (raw CSV):** drill: host memory peak 738 MB, swap 0, load 1.66, disk 5,679 MB used / 30,846 MB free; app 119 MiB (cap 256), db 69 MiB (CPU peak 68%), one-shot containers at most 53 MiB, Caddy 57 MiB. Provision: 632 MB, load 0.24 (3 samples; cached layers).
- **Legal route contract, from the owner's PC (`owner-route-check.sh`, 2026-12-12): 51 PASS, 0 failures** (headers once, `/privacy` 308 relative and followed to 200, `PRIVATE-TEST` pages from Caddy, footer links, sitemap, HEAD, 404, redirects, no-CA and by-IP refused, 8000/5432/2019 closed).
- **Stage 4, visitor check (22:34 UTC):** passed: 14 log lines with the owner's address, 1 line from Caddy's address (its `GET /health` probe), 0 others from it.
- **Reboot (22:34 UTC):** new boot ID; checked independently: pins `9bfcede` / `78c0a84`, Caddy and the app back within a minute, Docker and SSH active, only 22/80/443 TCP and 443 UDP, Docker refused for `deploy`, `owner-route-check.sh` 0 failures, root certificate fingerprint unchanged, owner address unchanged.
- **`check` (22:36 UTC), from its log:** 17 PASS, 0 FAIL, including `/ready`, the `PRIVATE-TEST` pages and the `[PLACEHOLDER]` seed.
- **`measure` (22:36 to 22:41 UTC), 300 s idle, 44 samples, recomputed from the raw CSV:** host memory 573 to 603 MB, swap 0, load 0.01 to 0.48, disk 5,686 MB used / 30,839 MB free; app 111 MiB peak (CPU peak 53%, mean 8%), db 75 MiB (15%, mean 4%), Caddy 60 MiB (5%). Matches the script's summary.
- **Phone on mobile data, Wi-Fi off (owner-reported):** nothing answers.
- **`0.0.0.0` in the app log (2 occurrences):** confirmed by the owner, who read the lines: both are Uvicorn startup messages (one per start: the restore's recreate and the reboot), not requests. The `visitor` stage should exclude `0.0.0.0` in its next revision.
- **Route removed (`route --off`, 2026-12-12 22:51 UTC):** `ROUTE STAGE COMPLETE`, 18 PASS and no FAIL in the log. Checked independently from the owner's PC: `/` serves the placeholder again, `/ready` and `/privacy` 404, `/impressum` and `/datenschutz` 200 from Caddy; pins unchanged; only 22/80/443 listening. The app containers keep running, reachable only inside the server.

**P1-B formally closed 2026-12-13:** CI passed on `016676c` (run 49037000436), which holds the complete results. P1-C is proposed only; no implementation has started.

**P1-B acceptance.** Full drill, refused restore, restore equality, legal route contract, visitor address, reboot persistence, private access and resource measurement: **passed on the real server**.

**Limitations carried forward**
1. ~~Caddy recreation after an actual IP change with the corrected script: not verified live.~~ **Closed 2026-12-13** on a real address change, at infra `458c581`: the owner updated the three firewall rules and ran `qualify-private.sh` (all checks passed, owner-reported). Checked independently: a new Caddy process (22:43:55 UTC; the app's processes unchanged), `/`, `/impressum` and `/datenschutz` 200 and `/ready` 404 from the new address with `PRIVATE-TEST` pages, the chain verifying against the original root (fingerprint unchanged), so certificate storage survived.
2. Rollback onto a newer schema: not exercised (both releases are at `0002`).
3. The qualification backup: readability only (`pg_restore --list`), never restored, same disk, **not an off-server backup**.
4. Tests only (CI), never provoked live: the `reset` refusals, the refused-restore failure variants, the resource-guard stop during a deploy, `verify.sh` public-mode marker check, `owner-route-check.sh` failure detection; Portfolio's mode-700 folder creation is Portfolio CI only.
5. No outside scan from a stranger's address beyond the phone test.
6. Public release gates unchanged: real legal pages and legal verification, the privacy notice matching actual logging (ADR 0008), public DNS and certificates, external monitoring, app release check (28 problems with fictional content), admin panel.
7. Maintenance: gnupg, `landscape-common`, `tmux` updates pending; 15-day log retention check on or after 2026-12-26; `fail2ban` not installed; delete the Firefox qualification profile when private qualification ends.
8. The temporary route is removed; `SITE_MODE=private` stays, so Caddy still answers only the owner.

- Observation, not a defect: `qualify-private.sh` runs `git status` under umask 077, so `/srv/infra/.git/index` is readable by root only and `deploy` cannot run `git status` there (`rev-parse` works). Stricter than needed, no effect on root-run scripts.

## P1-C: off-server backups and disaster recovery (milestone 1.4; approved 2026-12-13, **implemented and tested locally, not yet on the server**)

**Goal.** An encrypted copy of everything needed to rebuild leaves the server automatically, and a restore **from that copy** is done and recorded. Private, fictional data only. No public activation; nothing bought; sudo-only Docker, root-owned files, password sudo and SSH settings unchanged.

### Scope and consistency
| Item | Source | How it is captured |
| --- | --- | --- |
| Database | `portfolio_db` | `pg_dump -Fc`, no downtime. Roles are not dumped: `db-init.sh` recreates the app role from `.env` |
| Database fingerprint | same | Rows and content hash per table, taken from the **same exported snapshot** as the dump, so they match exactly |
| Release state | `/srv/portfolio/state/` (`current`, `previous`, `release.env`, `history.log`), Infra and Portfolio commit SHAs | files and manifest |
| Configuration and secrets | `/srv/portfolio/.env`, `/srv/infra/caddy/.env`, `/srv/legal/identity.env` if present | files, inside the encrypted archive only |
| Certificates | `caddy_data` volume (CA and site keys; later the ACME account) | tar of the volume while Caddy runs; the archive is listed and the root certificate fingerprint recorded |
| Uploads | none exist yet | added when the media volume appears (Phase 3); revisit sizing then |
| Not included | images, code, Docker build cache, logs, `caddy_config` | rebuilt from Git at the recorded SHAs; logs follow their own 14-day retention |

- While it runs, the job holds Portfolio's `state/lock`, so no deploy or restore changes the database or state half-way. A deploy started in those seconds is refused and can be repeated. A lock left by a killed backup carries the job's marker and is cleared by the next run; a lock without the marker is never touched. This depends on `deploy.sh`'s lock, so it goes into the Portfolio handoff as a contract.
- A `MANIFEST` inside the archive lists every file with its SHA-256, the fingerprint, the SHAs and the time. Restore checks against it without printing contents.

### Encryption and key recovery
- `age` (Ubuntu package 1.1.1 on the server, not installed today; the Windows build on the PC). The server holds **public keys only** and cannot read its own backups.
- **Two recipients:** a working key (private half in your password manager) and a recovery key (printed or on a USB stick, kept elsewhere). Either one opens every archive.
- You generate both on your PC. Claude never sees or reads a private key; you run the decrypting step yourself.
- Losing both keys loses every backup. A new key only protects archives made after it is added.
- `age` detects a damaged or altered archive but does not prove **who** made it: a compromised server could produce a bad one. So the PC never deletes a copy because the server did.

### Retention and storage
- Server: the last 7 archives in `/var/backups/backendchris/` (root-owned, readable by the pull group, ciphertext only).
- PC: 7 daily and 4 weekly, in a folder outside Git and cloud-sync folders. Pruned only after a successful pull, never the newest verified copy.
- Size: the database dump is 19.5 KB today; an archive should stay well under 1 MB, so both sides together are negligible against 31 GB free. The job refuses to start below 2 GB free and warns above 500 MB per archive (then switch to deduplicating backups).
- Before real personal data: the privacy notice states this backup retention, and deletion requests age out within it.

### Schedule, transfer and a PC that is off
- Server: root-owned systemd service and timer, daily 04:00 Europe/Berlin (03:00 UTC in winter, 02:00 in summer), `Persistent=true` (a run missed while the server was off happens at boot). Also runnable by hand. The job runs from the pinned checkout.
- **Pull account (needs approval):** a new user `backup-pull` with no sudo, no Docker, no password, and one SSH key locked to a root-owned command that can only list and read the spool and the status file. The PC key has no passphrase so it can run unattended; if stolen it yields ciphertext only. `deploy` and its key are untouched.
- PC: a Windows scheduled task, daily and at logon, that runs as soon as possible after a missed start. It fetches **every** archive it does not have yet, not just the newest, and verifies each checksum.
- Off for up to 7 days: nothing is lost. Longer: a gap in history, and the newest archives still arrive.
- The pull uses SSH, so a changed residential address does not break it.

### Integrity: what each check proves
| Level | When | Proves |
| --- | --- | --- |
| 1 | every backup, server | dump readable (`pg_restore --list`), tar listing complete, checksum written. **Not restorability** |
| 2 | every pull, PC | the copy equals what the server wrote |
| 3 | in P1-C, then monthly and before launch (you run it, about 5 minutes) | decrypts; restores into a throwaway PostgreSQL (same pinned image, no network); fingerprint equals the manifest; the recorded app image reports `/ready` on it; `.env`, state and `caddy_data` files match their hashes; root certificate fingerprint matches |
| 4 | **not in P1-C** | a replacement server: firewall, installation, secrets, DNS, certificates, real recovery time |

Level 3 is a **local restore**, not disaster recovery. Until level 4 runs, the runbook is unproven end to end, and it will say so.

### Failure detection and notification
- Server: the job fails closed, deletes plaintext on every exit, and writes a status file. `verify.sh` gains: newest archive under 26 h old, last run succeeded, timer enabled and active.
- PC: a Windows notification and a log line when a pull fails, the server reports failure, or the newest archive is over 26 h old.
- Gap: with the PC off, nobody is told. An external dead-man's-switch (an account at an outside service) would close it; proposed with external monitoring (step 8), not here. The server sends no mail.

### Complete server loss (runbook content)
1. Gather: Hetzner and registrar access, SSH key, newest archive, one private key, the two Git repositories (GitHub or local clones).
2. Decrypt on the PC; run the level 3 check before using the archive.
3. New server: firewall, `SETUP.md` steps, Docker install script; clone both repositories at the manifest's SHAs.
4. Restore `.env` files and `caddy_data` (before Caddy first starts), render or restore legal pages, start Caddy.
5. Build the recorded image, `deploy.sh <sha> --init`, then `deploy.sh --restore <dump>`; recreate the state pointers.
6. Update the SSH config, firewall address rules and DNS (public phase only); reinstall the backup job; run every check; record duration and problems.
If the server was **compromised**: do not reuse `.env` secrets or certificate keys; generate new ones and restore only the data, after looking at it.

**Targets.** Recovery point: at most 24 h on the server's spool, but **off-server it is the age of the PC's newest pull**. Recovery time: 4 h, an estimate until level 4.

### Stages and your part
| Stage | Work | You |
| --- | --- | --- |
| 1 | Scripts, units, tests (CI), runbooks, `verify.sh` checks, `visitor` ignores `0.0.0.0` | approve the push |
| 2 | Keys | install `age` on the PC, generate two age keys and the pull key, give the public halves |
| 3 | One pinned root script: package, account, timer, first backup, checks | one sudo command |
| 4 | PC pull task and first pull | approve the scheduled task |
| 5 | Level 3 restore with the working key, then decrypt once with the recovery key | run one command each |
| 6 | One deliberately failed backup (safe override, no service stopped), reboot | one or two sudo commands |
| 7 | Three unattended nights, results, closure | nothing until closure |

**Acceptance:** stages 3 to 6 pass on the real server and PC; three consecutive automatic backups and pulls; no plaintext left on the server and no secret in logs; `RESTORE_TEST.md` has a log entry; `DISASTER_RECOVERY.md` is complete and marked unproven beyond level 3. Tests only (not provoked live): interrupted job, full disk, stale lock, missed-timer catch-up unless it happens naturally.

### Paid off-server storage (separate decision before launch; nothing bought now)
Prices from a web search on 2026-12-13, excluding VAT; confirm on the provider's page before deciding.

| Option | About | For | Against |
| --- | --- | --- | --- |
| Backblaze B2 | $6.95 per TB-month, so cents at this size | different company from the server; object lock makes copies undeletable for a set time | new account and payment method; US provider, to be named in the privacy notice |
| Hetzner Storage Box BX11 | €3.20 per month, 1 TB | simple SFTP, EU, known provider | same company and account as the server; far more space than needed |
| Hetzner Object Storage | €4.99 to €6.49 per month (sources disagree) | S3 interface | same-account risk; poor value at this size |

Recommendation for launch: B2 with object lock, the PC pull kept as a second copy. A level 4 rehearsal needs a temporary server billed by the hour (small cost, availability not guaranteed): a separate approval, recommended once before launch.

### Outstanding limitations and maintenance (reviewed; closed milestones stay closed)
| Item | Plan |
| --- | --- |
| Caddy recreation after a real IP change unverified | **closed 2026-12-13** (see P1-B limitation 1) |
| Rollback onto a newer schema not exercised | Portfolio's next schema change |
| Qualification dump never restored, on the same disk | superseded once level 3 passes; deleting it then needs your yes |
| Pending updates (2026-12-13): gcc runtime libraries (security), gnupg set, `landscape-common`, `tmux`; no reboot flag | check at stage 3 that unattended upgrades applied the security ones; the rest is routine |
| Journal retention check on or after 2026-12-26 | do it then |
| `fail2ban` absent; password logins are off | decide before launch |
| Firefox qualification profile | delete when private qualification ends |

### Additional acceptance requirements (owner, 2026-12-13)
`backup-pull` only lists and downloads; both keys can recover, private keys never on the server or in Git; a failed or cut-off backup or transfer never replaces or deletes the last good copy; exact release identifiers, Infra commits and image digests are recorded; 04:00 Europe/Berlin; missed, duplicate, retention and notification behaviour verified; results separate archive readability, database restoration, configuration recovery and replacement-server recovery.

### Verified locally (2026-12-13; nothing on the server or the PC's scheduler)
- `backups/tests/test_backups.sh`, real PostgreSQL 18, `age`, `sshd` and the real installer in a container: 137 checks, 0 failed. Refused over SSH: shell, terminal, other commands, path tricks, `scp`, `sftp`, local and remote forwarding, password. Failed runs (deploy running, bad recipients, low disk, database stopped, volume missing, `pg_dump` failing) leave earlier archives untouched.
- The restore check with real containers: 11 checks, 0 failed; also run with Portfolio `78c0a84`'s own migrations and seed: 8 tables, 45 rows equal, `/ready` and `/` answer. Keys were throwaway test keys.
- `test_run_pull.ps1` 8/0 (no task registered, no notification shown); `systemd-analyze calendar` confirms both clock-change offsets; `verify.sh` tests 81/0.
- **Not verified:** anything under real systemd, on the real server, over the Internet, the Windows task and notification, the owner's keys, `age` on Windows. A replacement server: not part of P1-C.

### Live execution (after review, push and green CI; `<SHA>` is the approved commit)
1. **PC:** `winget install --id FiloSottile.age -e`, then a new terminal.
2. **PC, keys** (both with `-pq=false`: `age` 1.4 on Windows makes post-quantum `age1pq1` keys by default, which the server's Ubuntu `age` 1.1.1 rejects and the scripts refuse; found 2026-12-13): `age-keygen -o working.key` (store the file's contents in the password manager, delete the file); `age-keygen -o recovery.key` (each with `-pq=false`) (USB or print, then delete the local file); `ssh-keygen -t ed25519 -f $env:USERPROFILE\.ssh\bc_backup_pull -N '""' -C bc-backup-pull`. Keep the two `age1...` public keys and the `.pub` line.
3. **Server, one root block:** move `/srv/infra` to `<SHA>`, then `backups/server/install.sh --infra-commit <SHA> --recipient ... --recipient ... --pull-key '...'`.
4. **PC:** `backups\pc\install-task.ps1 -ServerAddress <address> -KeyFile $env:USERPROFILE\.ssh\bc_backup_pull`, start the task once.
5. **PC:** `verify-restore.sh` with the working key, then `--decrypt-only` with the recovery key (`runbooks/RESTORE_TEST.md`).
6. **Failure and reboot:** `sudo BK_RECIPIENTS=/dev/null bash /srv/infra/backups/server/backup.sh` (must fail; `verify.sh` shows it; the pull notifies), `sudo systemctl start backchris-backup.service`, reboot, check.
7. Three nights of automatic backup and pull, then results and closure.

### Live results (in progress)
- **Install (2026-12-13 22:23 UTC, run by the owner):** `BACKUP INSTALLATION COMPLETE` at `458c581`. Checked as `deploy`: pins `458c581` / `78c0a84`, `age` 1.1.1, `backup-pull` in its own group only, root-owned key list and forced command, the owner's two recipients, timer enabled with next run 03:00 UTC (04:00 Berlin), only 22/80/443 listening.
- **Real pull key over the Internet:** list, status and download work (71,994 bytes, checksum equal, two recipient stanzas). Refused: no command, shell, other commands, path tricks, `scp`, `sftp`, terminal, local and remote forwarding.
- **Scheduled task (registered 22:24 UTC):** started through the Windows scheduler, result 0, first archive stored, no alert; two triggers, runs when missed, not elevated. Its **timed and logon triggers have not fired yet**.
- **Restore with the real keys (owner-run, 2026-12-13, outputs reported not read by Claude):** working key: decryption, file hashes, database (8 tables, 45 rows identical), `78c0a84` serving it, configuration, release state and certificates all passed (levels 1 to 3). Recovery key: decryption and file hashes (level 1). `age` 1.4 showed its legacy-key warning, as expected. **Level 4, replacement server: not verified.**
- **Failure drill (2026-12-13 22:32 UTC):** forced failure (`BK_RECIPIENTS=/dev/null`, owner-run): expected messages and the `verify.sh` FAIL (owner-reported); Windows notification seen by the owner; alert file named the reason, task result 2; server status `failed` kept the last success; no archive made, previous copy identical on server, PC and checksum.
- **Recovery (22:36 UTC):** good run through the real service, `verify.sh` passed (owner-reported); task run by Claude: new archive (71,994 bytes, two recipients) equal on server and PC, alert cleared, result 0. Retention pruned the same-day 22:23 archive on both sides, as designed; so **the newest archive has not itself been restore-tested**.
- **Home address changed** (seen 22:38 UTC: web ports time out, SSH works); firewall and `OWNER_IP` to be updated before the reboot.
- **Baseline before the reboot (22:45 UTC):** boot `bf732b0e…`, pins `458c581` / `78c0a84`, timer enabled with next run 2026-12-14 03:00 UTC, listeners 22/80/443, newest archive `20261213T223610Z` on server and PC, task result 0.
- **First automatic backup (2026-12-14 03:00:01 UTC):** result ok, pulled to the PC (night 1 of 3).
- **Logon trigger:** sign-in 2026-12-13 23:48 local, pull two seconds later. **Missed run:** the PC was asleep at 10:00 on 2026-12-14, woke 10:54 (Windows event), the task ran 10:57 with result 0 and fetched the night's archive.
- **Reboot persistence, checked 2026-12-14:** new boot ID `0045ea98-2cd0-4b17-ae85-c5a20430adc5` (up since 2026-12-13 22:47:33 UTC); pins `458c581` and `78c0a84` unchanged; docker, ssh and the backup timer active and enabled; Caddy and the app started again; TCP listeners 22, 80, 443 only (plus local DNS); Docker refused to `deploy`; no plaintext folder left; no reboot flag, no pending security updates. **Not checked:** HTTPS from the owner's address (it changed again; the firewall was not updated) and UDP listeners.
- **Night 2 (2026-12-15 03:00:04 UTC, `3022b23` script):** result ok, pulled; the archive was later replaced on both sides by the same-day manual backups (retention keeps the newest per day, as designed).
- **Night 3 (2026-12-16 03:00:15 UTC, first run of the `d74f390` script, after the R3 reboot of 2026-12-15 12:24 UTC):** server status ok; the PC copy `bc-backup-20261216T030017Z.tar.age` (92,474 bytes, SHA-256 `63ef67a0…`) equals a fresh pull from the server and its `.sha256` file; two recipients; pull log OK, no alert file, timer active with next run 2026-12-17 03:00 UTC. The archive was copied to `%USERPROFILE%\bc-backups\keep\` before the pre-deployment manual backup could replace it. The full decryption and restore check was run by the owner on the same-day, same-schema archive `20261216T113501Z` (owner-reported, not read by Claude).
- **Observation closed 2026-12-16 at the owner's instruction:** three automatic nights ok (2026-12-14, 12-15, 12-16), across the reboots of 2026-12-13/14 and 2026-12-15, and across the pin change from `3022b23` to `d74f390` (nights 1 and 2 ran the old script, night 3 the new one). Final `verify.sh` on the pin `d74f390`: owner-reported pass after the L5 deployment (`verify.sh backendchris.dev --private`), output not read by Claude.
- **Final review, not proven by P1-C:** a replacement server (level 4), a restore of the newest unattended archive on a second machine, an unattended night while the PC is off for days, post-quantum recipients and paid off-server storage. Restores with both keys were verified several times (R3 stages E and H, pre-deploy archive).
- **Manual backups replace the same-day archive** on the server and on the PC. Verify the archive first and copy it to `bc-backups\keep\`; pull with the scheduled task, not by running the script directly (see `backups/README.md`).

**Open before launch:** post-quantum recipients would need a newer `age` or its plugin on the server, script changes and new tests. Not part of P1-C.

**Undo:** `systemctl disable --now backchris-backup.timer`; `userdel backup-pull`; remove `/var/lib/backup-pull`, `/etc/backchris-backup`, the two units. On the PC `install-task.ps1 -Remove`. Archives are kept unless you decide otherwise.

## Temporary owner-only route (approved 2026-12-10, built 2026-12-11)
- `SITE_MODE=private` with `FRONT=portfolio` in `caddy/.env`: requests from the owner's IPv4 reach `portfolio-app:8000`; **everyone else gets no response** (the earlier design showed them the placeholder; nothing is public now).
- Fail-closed: details and limits in `docs/private-qualification.md`. The address lives only on the server.
- Non-sensitive, fictional content only. **It is not authentication.**
- There is no public Portfolio mode. Remove `FRONT` when 1.3 is done.

Tested locally with a stand-in app; not on the server.

## Disk space safeguard (approved 2026-12-10)
A database restore loads a second copy next to the live one and keeps the old database until it is removed by hand.

- Infra: add a free-space check to `server/verify.sh` (fail-closed, with tests), before Phase 0 closes.
- Before every restore: free space of at least 2.5 times `pg_database_size('portfolio_db')`, and drop old `portfolio_db_replaced_*` databases once the restore is confirmed.
- **Portfolio gap, to report to the portfolio conversation:** `scripts/deploy.sh` (read at `f869a9f`) has no free-space check before a deploy dump or a restore. This repo does not change it.
- Image builds grow the Docker build cache. Limit it without removing the running or previous image.

## Resources (provisional estimates, to be measured on the server)
- Memory caps now: Caddy 256 MB, app 256 MB, database 512 MB; up to 256 MB more during a deploy.
- Disk: roughly 8 to 10 GB used of 40 GB.

## Backups
Qualification uses a dump copied to the owner's PC. That is not nightly and does not meet the launch requirement; paid off-server storage is a separate decision before public launch.

## Open decisions
- Log retention period, with the move of Docker logs to journald (approved in principle; policy to be presented before implementation).
- Automatic reboots: deferred until monitoring and recovery procedures exist.
- Publishing images to GHCR and deploying from CI: not approved.
