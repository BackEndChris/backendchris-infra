# Roadmap

## Accelerated path to the first public release (approved 2026-12-14, `decisions/0009`)
The owner needs an earlier release (job search). Portfolio development runs in parallel. R1 is approved; each public step still needs its own approval, and nothing is bought.

**Scope of the first release:** the Portfolio with its admin panel. CV requests, the project APIs and demos follow later (hidden until then). This amends the PRD: its roadmap launches after all six phases, and FR6 names both databases and three hostnames.

### Stages
| Stage | Infra work | Owner | Needs |
| --- | --- | --- | --- |
| R0 | **Closed 2026-12-16**: P1-C three nights observed (`docs/phase-1.md`) | | |
| R1 prepare, in parallel with Portfolio | public-activation and rollback script with tests; privacy notice matching the real logging (ADR 0008); Caddy setting "public placeholder, owner's address sees the Portfolio"; public checks in `verify.sh` | legal details and decision | review |
| R2 public placeholder | firewall 80/443 opened to all, DNS A records (DNS only), real legal pages, Let's Encrypt, outside checks, uptime monitor | console, DNS, monitor sign-up, sudo | approval to go public |
| R3 qualify the release | **Closed 2026-12-15** (private mode, see results below): one consolidated run on the launch candidate (`runbooks/LAUNCH_QUALIFICATION.md`): deploy, rollback, database and media restore, admin login, short load check | sudo, restore check | Portfolio release |
| R4 content | private mode, owner's address only (changed 2026-12-15: needs no DNS, public certificate or legal details); public HTTPS owner-only access stays an option after R2 | enter content through the admin panel | R3 |
| R5 release | `app.release` exits 0, route opened to everyone, outside checks | approve | R4 |

R2 before the app is ready finds DNS, certificate and legal problems early. It does publish the legal pages, so it waits for the legal decision.

### Mandatory before the public Portfolio
1. Admin panel with mandatory TOTP and content management (owner's gate, `decisions` and PRD amendment 2026-12-10).
2. Real Impressum and privacy notice on the server, checked by the owner; data processing agreement with Hetzner.
3. Privacy notice corrected: it says there is no access log, the app keeps one.
4. Public Caddy route for the Portfolio (deliberately absent today).
5. Release qualified on the server, including rollback and restore; uploads in backups.
6. Admin routes safe to expose: app-side session, CSRF and rate limits tested; client address verified from outside.
7. Trusted certificate, redirects and headers checked from outside; only 22, 80, 443.
8. Uptime monitoring with alerts.
9. No placeholder content (`python -m app.release`).

### Can run alongside Portfolio development
R1 entirely; P1-C's observation; legal details; monitor sign-up; R2 after approval.

### Safely deferred until after launch
| Item | Risk carried |
| --- | --- |
| Paid independent backup storage | copies exist only on the server and one PC |
| Replacement-server rehearsal | recovery time unknown, runbook unproven |
| Pokemon API, RouteWise, demos, CV requests | smaller first release |
| Post-quantum backup keys, `fail2ban`, dead-man switch, image registry and CI deploys, IPv6, automatic reboots | low for this site; updates needing a reboot are done by hand |

The journal retention observation is due 2026-12-26. Retention is configured and checked by `verify.sh`; if launch is earlier, confirm it then.

### R1 local verification (2026-12-14)
Script suites: verify 86, render-legal 37, go-public 88, admin-secret 11, qualify-private 79, portfolio-qualify 204, install-docker 28, owner-route 43, run-pull 8; backups 146 and restore 14; Compose config and Caddyfile validation; secret scan. All without failures.
**Caddy runtime:** 105/105 and 125/125. Three earlier runs failed their first section (49 failures). Cause, found when it recurred: the Portfolio's `rehearse_deploy.sh` was using `172.30.0.0/24` on the same PC (`Pool overlaps`; the two earlier logs did not keep the error). The test now stops with that message. CI on `740197e` (run 49274014093): scripts, Caddy and secret scan passed; the backup job failed one new restore check, because the test itself removed a folder's execute bit (Windows ignores that). Fixed in the following commit. **Nothing in R1 has run on the server.**

### Portfolio L3 compatibility (2026-12-14, local only)
Backups leave out `login_attempt` rows; a backup fails if a picture the database names is missing from the archive; the restore check verifies the named pictures; the privacy notice states the 75-minute retention. Backups 154 and restore 17 checks, Caddy 125, verify 86, render-legal 39, go-public 88, portfolio-qualify 204, run-pull 8, no failures. **Not pushed, not run in CI, not on the server.**

## Original order (revised 2026-12-11)
Approved change: qualify the server privately **before** public activation. Nothing else in the architecture changes. Each live step still needs its own approval.

| Order | Work | Public? | Status |
| --- | --- | --- | --- |
| 1 | 0.1 to 0.5: repository, domain, server, hardening, Docker | No | **Done** (15-day log retention check pending) |
| 2 | Caddy, legal page templates, private mode (repository) | No | **Done** |
| 3 | Private Caddy on the server (`docs/private-qualification.md`) | No | **Done** (2026-12-11, M0.6) |
| 4 | 1.1 Portfolio clone, 1.2 server acceptance run, 1.3 owner-only route | No | P1-A **closed** 2026-12-12 (Portfolio `f869a9f`); P1-B **closed** 2026-12-12 (`78c0a84`, infra `9bfcede`) |
| 5 | 1.4 backups, recovery, restore from the off-server copy | No | Proposed as P1-C (`docs/phase-1.md`), needs approval |
| 6 | Remove the private configuration | No | After 3 to 5 |
| 7 | Final legal verification (the privacy notice must describe the actual logging and retention, ADR 0008), then 0.6 public activation: DNS, trusted certificates | **Placeholder only** | Needs approval |
| 8 | 0.7 external monitoring, 0.8 outside checks; closes Phase 0 | | Needs approval |
| 9 | 1.5 close Phase 1, hand results to the Portfolio conversation | | |

- Phase 0 stays **open** until step 8; Phase 1 can reach 1.4 while it is.
- Public activation could come earlier, but finish 3 to 5 first: public mode has no owner-only route.
- The public Portfolio still waits for a working admin panel (Phase 2). Caddy has no public Portfolio mode at all.

### R3 preparation (2026-12-14, local only)
Candidate `8936d894d520f9678d66d72d676b35e697920824`. `portfolio-qualify.sh` gained `baseline`, `upgrade`, `backup`, `restore` and `launch-reset`; `verify-restore.sh --export` and the route check's admin checks are new (`runbooks/LAUNCH_QUALIFICATION.md`). R3 runs entirely in private mode, independent of R2 and the legal details.

**Rehearsed locally** with the real images of both releases and real Caddy in an isolated Docker-in-Docker host: baseline, upgrade, rollback, redeploy, route, admin login and uploads over HTTPS, backup, PC export, server restore with the earlier pictures back, visitor check, reset. `verify.sh`, `ss`, `swapon` and the systemd unit were stand-ins there. **Not performed:** anything on the server, a phone authenticator, a reboot. The server baseline is owner-stated until `baseline` confirms it.


### R3 live private qualification (2026-12-15, results)
Run on the real server in private mode, no DNS change, no public access. Infra pinned at `d74f39082f571f7c9068360b34f8e462255aa277` (CI green); candidate `8936d894d520f9678d66d72d676b35e697920824`; baseline `78c0a8464b787ae0755a84ac05768f9427c80e89`. Executed by the owner stage by stage; outside checks repeated by Claude.

**Passed (live):**
- Baseline confirmed (release pointer and running image); upgrade with migrations, rollback, redeploy and private route; peak host memory 861 MB, swap unused, about 30 GB disk free.
- Throwaway admin account, real phone authenticator login, one-time code refused when reused in a private window, logout, text and picture editing, profile photo and share image upload (share image served as 1200x630 JPEG, hash equals its name), 6th wrong login answered 429 (automated, 5 allowed per 15 minutes).
- Encrypted backup; PC pull; verification with the operating key (12 tables, 58 rows, pictures, configuration) and with the recovery key; decrypted export protected and removed from both machines afterwards.
- Restore on the server from the PC export: tables equal the backup, the earlier name, role, headline, text and both pictures returned (checked in the browser and by hash from outside).
- Visitor address check (12 requests attributed to the owner, none to Caddy); measurements over 43 samples (peak memory 692 MB, load 0.57, swap 0 of 2047 MB, Caddy 18 MB, PostgreSQL 95 MB, app 85 MB); reboot; `check` after reboot; outside check after reboot (all pages 200 with the qualification root, pictures unchanged, refused without it).
- Preserved backup `bc-backup-20261215T123047Z.tar.age`: PC copy equals the pulled copy (SHA-256 `22701650d03950b43205d33d391ad0dae80e8e543975d69a14a694d2b6765a0d`), two recipients, verified with both keys. It holds fictional data and must never be restored for real content.

**Limitations:**
- A managed local group, `CodexSandboxUsers`, was granted read access on the decrypted export folder on the PC (and can modify `%TEMP%`, where the verify script keeps its short-lived working copy). Fictional data only; the entry was removed and checked, but whether anything read the files in that time, and whether the grant recurs, was not investigated. Accepted by the owner for this qualification.
- Not verified from outside: firewall rules, swap, database state after the reboot (relied on the on-server `check`, reported by the owner).
- The `--export` folder must not pre-exist, so the PC export used a protected parent folder.
- Night-3 backup (2026-12-16 03:00 UTC) is the first run of the `d74f390` backup script; the P1-C observation counted the `3022b23` script.
- Telegram preview generation is deferred to public activation.

**Launch reset (approved by the owner, run 2026-12-15 12:36 UTC):** `launch-reset` completed in about one minute (`LAUNCH RESET COMPLETE`, log `launch-reset-20261215T123632Z.log`): a local copy of the fictional data was kept first in `/var/backups/portfolio-qualification/` (not read by Claude, root-only), the old containers, the database volume and the picture volume were removed, the candidate was started empty with `--init` (13 seed rows), and all 22 post-reset checks passed (no admin account, no picture named, empty media volume, private Caddy, only 22/80/443 listening, `verify.sh --private`, `/admin` 404). The release content check reports 20 placeholder problems, as intended until real content exists. The owner's terminal stopped updating during the run (the SSH session ended at 12:53 UTC); the log shows the stage had finished at 12:37 UTC, no process was left running, and the outside check agreed (seed headline, `/admin/login` 404, `/health` and `/ready` 200). The marker file is root-only and was not read; its removal is the last step of the stage, which runs only after every check passes.

**R3 closed 2026-12-15 by the owner.** Backups made before the reset hold fictional data and must never be restored for real content (the last is `bc-backup-20261215T123047Z`; they age out). The local pre-reset copy in `/var/backups/portfolio-qualification/` also holds only fictional data; deleting it needs the owner's yes.

**Not done:** replacement-server recovery, public DNS, certificates, legal details, public activation (separate approval).

### L5 (bilingual Portfolio) deployed privately (2026-12-16)
Release `3ebe64ec192e7e12ab2701135a9eb4f10e4d8d5a` (migration `0005_german_content`, CI green on the merge commit) replaced `8936d894…` in private mode, with no change to Infra, Caddy, the firewall, DNS or the Infra pin (`d74f390`). Sequence: night-3 backup verified, state read-only, verified pre-deployment backup (`bc-backup-20261216T113501Z`, SHA-256 `28775f38…`, two recipients, copied to `bc-backups\keep` with the night-3 archive), `build_image.sh` and `deploy.sh` on the pinned commit, `verify.sh --private` (owner-reported pass of the private infrastructure checks). Outside checks by Claude afterwards: `l5-route-check.sh` 39 checks passed, `owner-route-check.sh` with `OWNER_CHECK_ADMIN=on` 0 failures. The owner's browser checks (switcher, login, English content preserved) passed (owner-reported). German content, the German interface wording and the legal details are the owner's; the Portfolio's release check stays red until the German texts exist, which gates public launch only.

**L5 closed 2026-12-16 by the owner.** First archive of the new release (schema `0005`, recorded commit `3ebe64e`): `bc-backup-20261216T115807Z.tar.age`, 102,714 bytes, SHA-256 `57974b09…`; the PC copy equals a fresh pull from the server and its `.sha256` file, two recipients, server status ok, pull log OK; copied to `bc-backups\keep\`. The owner's working-key restore verification (with the app built from `3ebe64e`) and recovery-key decryption both passed (owner-reported, not read by Claude). The pre-deployment archive `20261216T113501Z` was pruned from the normal folder and is kept in `keep\`.

**Still open:** R2 inputs (legal decision, contact email, data protection authority, Hetzner DPA, uptime monitor); log retention check on or after 2026-12-26; replacement-server recovery; deleting the pre-reset copy in `/var/backups/portfolio-qualification/` (needs the owner's yes). Public activation needs separate approval.
