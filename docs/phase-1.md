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

**Acceptance (P1-A), closed 2026-12-12 on the real server against Portfolio `f869a9f` and infra `f8d4317` (both pins unchanged throughout)**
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

## P1-B: renewed qualification against Portfolio `78c0a84` (proposed, not approved)
Covers PRs #7 and #8 (free-space safeguards, mode-700 folders, new smoke checks, Caddy-owned legal pages, footer links, `/privacy` 308) and the corrected IP-change rerun. Private mode, fictional data only, no public activation, no DNS or privilege change. Needs the approvals marked below.
1. **Infra pin** (approval needed): move `/srv/infra` from `f8d4317` to a reviewed commit at or after `eb3e036`, with `portfolio-qualify.sh` extended by a legal-route stage and a corrected summary. Tests and CI first.
2. **Provision**: fetch `78c0a84` into the root-owned clone, build its image (sequential, guarded).
3. **Upgrade drill from `f869a9f`** (the realistic path), then rollback, redeploy and restore with the fingerprint comparison. A restore deliberately refused for lack of space is forced by raising `MIN_FREE_MB`, not by filling the disk.
4. **Route checks through real Caddy**: `/impressum` and `/datenschutz` 200 with headers once; `/privacy` 308 with relative `Location: /datenschutz`, followed to 200; footer links resolve; `PRIVATE-TEST` present; app's sitemap lists neither page; visitor address in the app log.
5. **IP-change rerun**, live: at the next real address change (or one deliberately staged by the owner), run the corrected `qualify-private.sh` and record the result.
6. **Reboot, `check`, `measure`, phone check**, as in P1-A; then `route --off` unless the owner keeps it.
7. Close with results in this file; hand the findings above to the Portfolio conversation.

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
