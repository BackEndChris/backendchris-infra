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

**Acceptance (P1-A)**
- [ ] Handoff reconciled (table above); findings relayed.
- [ ] Provision, drill and route complete with every deploy step exiting 0 and every check passing.
- [ ] Measured peak CPU, memory, swap and disk during builds and deployments, and idle, recorded here.
- [ ] No direct internet access to the app or database: no published ports; outside check from the owner's PC (ports 8000 and 5432 closed) and from the phone on mobile data (nothing answers).
- [ ] Private access preserved through deploy, upgrade, rollback and restore (checks after each step), and after a reboot.
- [ ] Containers return after `sudo reboot`; `/ready` answers 200.
- [ ] Owner-only route: HTTPS through the private CA, headers once, visitor address in the app log.
- [ ] Route removed again (`route --off`) or kept until 1.4, as decided.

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
