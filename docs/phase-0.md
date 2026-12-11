# Phase 0: Server

**Goal:** a hardened server, behind a firewall, serving a placeholder page on `https://backendchris.dev` through Caddy, with uptime monitoring and the infra repo in place. Every later phase deploys onto this.

**Scope is frozen** as of 2026-12-09 (PRD v1). Anything not listed here or in the PRD needs approval before it's added.

This is the PRD's roadmap phase 1 ("Server"); see the numbering table in `README.md`.

---

## Milestones

| # | Milestone | Cost | Who | Status |
| --- | --- | --- | --- | --- |
| 0.1 | Infra repo scaffold, docs and decision records | Free | Claude | **Done** (closed 2026-12-09) |
| 0.2 | Buy the domain | Paid, **needs approval** | You | **Done** (closed 2026-12-11) |
| 0.3 | Create the server and cloud firewall | Paid, **needs approval** | You | **Done** (closed 2026-12-10) |
| 0.4 | Harden the server (SSH, updates, admin user) | Free | You, guided | **Done** (closed 2026-12-10) |
| 0.5 | Clone this repo as root, install Docker, apply settings | Free | You, guided | **Done** (closed 2026-12-10; 15-day retention check pending) |
| 0.6 | DNS records and Caddy serving the placeholder over HTTPS | Free | You, guided | Repository work done; **private qualification passed 2026-12-11** (results below); public activation **deferred** |
| 0.7 | Uptime monitoring with email alerts | Free account, **needs approval** | You | **Deferred**: after public activation |
| 0.8 | Run `verify.sh`, outside checks, and close the phase | Free | Both | Waiting on 0.3 to 0.7 |

Purchases and account sign-ups are done by you, after you approve them. Claude never enters payment details or creates accounts.

## Current status (2026-12-09)

- **Milestone 0.1:** **done**, closed 2026-12-09. Repo public on GitHub; first CI run green (script checks and `verify.sh` tests, Caddy config and runtime test, Gitleaks on the full history).
- **Milestone 0.2:** domain `backendchris.dev` registered through Cloudflare (first year $8.20 before tax; advertised renewal $12.20/year). No DNS records exist. Cloudflare auto-renew and account 2FA were not confirmed at this date (confirmed 2026-12-11, see 0.2).
- **Milestone 0.3, blocked:** the SSH key (`id_ed25519_backendchris`, passphrase set) is created and its public half is uploaded to Hetzner as `backendchris-vps`. The cloud firewall `backendchris-web` exists with five IPv4 inbound rules (TCP 22, 80, 443, UDP 443, ICMP). **No server has been purchased.** The CX23 in Nuremberg (€7.13/month including IPv4 and VAT) was available briefly, then became unavailable; neither Nuremberg nor Falkenstein offers it now.
- **Milestones 0.4 to 0.8:** all need the server and wait on 0.3. Every check that needs the real VPS, domain or monitoring account stays pending; none was ticked from a local run.
- **Parallel work (approved 2026-12-09):** Phase 1, the portfolio app, may be developed locally in the separate `backendchris-portfolio` repo while 0.3 is blocked. See "Roadmap amendment" below.

**Decisions waiting on you**
1. When the CX23 is available again, give final approval to buy it (`backendchris-prod-01`, Nuremberg or Falkenstein, Ubuntu 24.04, no backups or volumes). Check the price again first. A different provider or plan needs its own approval and a new decision record.
2. Confirm the Cloudflare checks: auto-renew on, account 2FA on.
3. Approve the uptime-monitoring account (0.7), when 0.6 is reached.
4. Later, optional: a licence (unlicensed for now, by your choice).

**Next steps: where infrastructure work resumes**
1. Check Hetzner for the CX23 (Nuremberg, then Falkenstein). When it is available, get your approval and create the server with the existing key and firewall; follow `SETUP.md` step 2.
2. Then 0.4 to 0.8 in order, recording each result against its acceptance criteria.
3. Until then, repo work is limited to documentation and checks that need no server.

## Update (2026-12-10)

The CX23 became available and you bought `backendchris-prod-01` (reported by you; not yet verified). The "Milestone 0.3, blocked" text above is history. You approved the continuation plan: Phase 0 order unchanged, then `docs/phase-1.md`; manual SSH for first verification and hardening; journald retention in principle (policy to be presented first); automatic reboots deferred until monitoring and recovery exist; resource figures provisional until measured. Every live-server change keeps its own approval.

- **2026-12-10, firewall allows IPv6:** the rules were recorded as IPv4 only, but the console shows IPv4 and IPv6 sources and port 22 answers over IPv6. `docs/decisions/0004` also says the firewall rules were unchanged and SSH uses IPv6, which conflicts with `SETUP.md` step 6. Settled the same day by step 1 of the 0.4 plan: you removed the IPv6 sources from the TCP and UDP rules, and ADR 0004 and `SETUP.md` now agree. The table above records the state before the fix.

## Roadmap amendment (2026-12-09)

Provisioning the VPS is deferred until the CX23 is available again or you explicitly approve an alternative provider. Phase 1 local portfolio development may proceed in parallel with the remaining Phase 0 milestones, in its own repo and its own Claude Code conversation (`backendchris-portfolio`). Local work can't satisfy the production-dependent criteria: a deployed site, HTTPS, the automatic-rollback test and the trusted-proxy check on the real server all stay unticked until they have been run on the VPS. No architecture decision changes, including IPv4-only. This repo and its conversation stay responsible for the server, networking, Caddy and HTTPS, shared deployment infrastructure, monitoring, backups and recovery, and their documentation.

---

## Roadmap amendment (2026-12-11)

You approved private qualification before public activation. Order: `docs/roadmap.md`; plan: `docs/private-qualification.md`. Phase 0 stays open until public activation, monitoring and the final checks are done.

## Acceptance criteria

Each milestone is only done when its checks pass.

**0.1 Infra repo**
- [x] The repo has the structure described in `README.md`.
- [x] `docker compose config` validates `caddy/compose.yml` (with a `.env` present); `bash -n` passes for every script.
- [x] `caddy validate` passes for the Caddyfile, with the pinned image `caddy:2.10.2-alpine`, for both `DOMAIN=backendchris.dev` and `DOMAIN=localhost`. A deliberately broken Caddyfile fails.
- [x] Caddy runs locally: healthy, at `172.30.0.2`, resource limits applied, web ports on IPv4 only, placeholder and security headers served, redirects work, and certificates survive `down`/`up`.
- [x] Caddy keeps `172.30.0.2` whatever order containers start in.
- [x] `server/tests/test_verify.sh`: every `verify.sh` check prints FAIL, never PASS, when its command fails, is missing or finds a problem.
- [x] No `.env` file is tracked (`git ls-files | grep -E '(^|/)\.env$'` prints nothing), and the files were checked for secrets before the first commit.
- [x] Decision records 0001 to 0005 exist; 0004 is amended for the reserved address range and IPv4-only v1.
- [x] You've reviewed the repo (conditionally accepted 2026-12-09).
- [x] Publication checks: commits use the GitHub noreply address; Gitleaks finds nothing in the working tree or the full history; CI workflow and badge added; `CLAUDE.md` added; repo left unlicensed.
- [x] You've approved the push, the repo is on GitHub (`BackEndChris/backendchris-infra`, public), and the first CI run is green ([run 48304127913](https://github.com/BackEndChris/backendchris-infra/actions/runs/48304127913), commit `27d2189`, rewritten to `0f4d73a` on 2026-12-09 when automatic AI attribution was removed from history; same tree, and the run is the evidence for the original commit: all three jobs passed).

### Milestone 0.1 verification results (2026-12-09)

Run on Windows 10 with Docker Desktop 29.10.1 (Compose v5.8.1) and Git 2.55. Image: `caddy:2.10.2-alpine`, digest `sha256:4c6e91c6ed0e2fa03efd5b44747b625fec79bc9cd06ac5235a779726618e530d`.

**Verified locally**

| Check | Result |
| --- | --- |
| Secret scan of the original scaffold (keys, tokens, private keys, passwords, emails, IPs) | Only placeholders (`you@example.com`, `203.0.113.7`) and the private subnet |
| `.gitignore` blocks `caddy/.env` and `*.env`; a force-added `.env` is detected | Pass |
| Line endings | All files LF; `.gitattributes` keeps them LF on Windows checkouts |
| `docker compose config` | Pass with a `.env`; without one it stops with "env file not found", as intended |
| `caddy validate` (production values, local values, broken file) | Pass, pass, fails as expected |
| Caddy runtime, with `DOMAIN=localhost` (Caddy's internal CA, no Let's Encrypt) | 22 of 22 checks pass: health check (busybox `wget` to the admin API), address `172.30.0.2`, 256 MB / 0.5 CPU limits, ports `0.0.0.0` only, 200 with placeholder, HSTS, `nosniff`, `X-Frame-Options`, no `Server` header, HTTP→HTTPS and `www`→main redirects, certificates reused after `down`/`up` |
| Startup order: 3 app containers join `web` while Caddy is stopped, then Caddy starts; then `down`/`up` with the apps still attached | Apps get `.129` to `.131`; Caddy is healthy at `.2` both times |
| Same startup-order test on the original `compose.yml` (control) | Fails: the first app takes `.2`, and Caddy can't start ("Address already in use") |
| `docker compose run ... caddy validate` while Caddy is running | Fails ("Address already in use"), so `SETUP.md` step 10 now uses `docker compose exec` for later changes; `exec validate` and `exec reload` pass |
| `server/tests/test_verify.sh` (in a Debian 13 container) | 21 of 21 cases pass, including: `sshd -T`, `apt-config`, `git`, `ss` or `dig` failing or missing; `.env` tracked; wrong mode; database port published; web port on IPv6; AAAA record; Caddy at the wrong address |

**Needs the real VPS (milestones 0.3 to 0.8)**

| Check | Why it can't be checked locally | Where |
| --- | --- | --- |
| Let's Encrypt certificate for the real domain, and renewal | Needs public DNS pointing at the server | 0.6 |
| Persistence test against Let's Encrypt (no new certificate after `down`/`up`) | Verified locally with the internal CA only | 0.6 |
| HTTP/3 over UDP 443 from outside | Needs a public address | 0.6 |
| `verify.sh` against the real system (sshd, systemd, apt, `ss`, DNS) | Covered with stubs only | 0.8 |
| SSH hardening and the cloud firewall | Needs the server and Hetzner Console | 0.3, 0.4 |
| Uptime alerts | Needs the monitoring account | 0.7 |
| IPv6 client addresses through Docker | Docker Desktop has no public IPv6 path; v1 avoids the question by being IPv4-only | Before IPv6 is ever enabled (ADR 0004) |

**0.2 Domain**
- [x] `backendchris.dev` is registered through Cloudflare (first year $8.20 before tax; advertised renewal $12.20/year).
- [x] Auto-renew is on and Cloudflare account 2FA (authenticator app) is active. Checked by you in the dashboard on 2026-12-11; registration active, expires 2027-12-09.
- [x] No DNS records exist yet (public lookup 2026-12-11); they are added in 0.6 (A records only, "DNS only", see `SETUP.md` step 9).

**0.3 Server**
- [x] A dedicated SSH key exists (`id_ed25519_backendchris`, passphrase set; the private key never leaves your computer). The public key is uploaded to Hetzner as `backendchris-vps`. Reported by you; not checked from here.
- [x] The `backendchris-web` cloud firewall has five inbound rules: TCP 22, 80, 443 and UDP 443 with IPv4 sources only, ICMP with both. Fixed and re-probed on 2026-12-10: over IPv4, 22 open and 80/443 refused; over IPv6, 22, 80 and 443 unanswered and ping answers. UDP 443 not probed (nothing listens yet). An earlier tick, before the fix, was wrong.
- [x] The server `backendchris-prod-01` runs Ubuntu 24.04 LTS, was created with that key, and has the firewall attached (verification below).

### Milestone 0.3 verification (2026-12-10)

| Item | Actual | How it was checked |
| --- | --- | --- |
| Plan, size | CX23, 2 vCPU, 3.7 GiB RAM, 38 GB root filesystem (35 GB free, 5% used) | Server output and console |
| Location | `nbg1-dc3` (Nuremberg) | Server metadata |
| OS | Ubuntu 24.04.5 LTS, kernel 6.8.0-155-generic, x86_64, hostname `backendchris-prod-01` | Server output |
| Addresses | One public IPv4, one public IPv6 (active) | Server output |
| SSH key | Exactly one `authorized_keys` entry, ED25519, fingerprint matches the local public key | Server output |
| Listening | SSH on 22 (IPv4 and IPv6); DNS resolver on loopback; DHCP client. Nothing else | Server output |
| SSH policy | `permitrootlogin without-password`, `pubkeyauthentication yes`, **`passwordauthentication yes`**, `kbdinteractiveauthentication no`; `sshd_config.d` listing printed nothing | Server output |
| Users with a shell | `root` only | Server output |
| Swap | None | Server output |
| Time zone, updates | UTC; `unattended-upgrades` service enabled; about 20 packages upgradable; no reboot-required file | Server output |
| Docker | Not installed | Server output |
| Firewall | Attached; five inbound rules, **all IPv4 and IPv6**; no outbound rules (all outbound allowed) | Console (reported by you) |
| Firewall from outside, IPv4 and IPv6 | 22 open; 80 and 443 refused (let through, nothing listening); 5432 no answer; ping answers on IPv4 | Probed from your PC |
| Backups, volumes | Disabled; none | Console (reported by you) |

**Not checked:** the SSH host key (accepted on first use, not compared independently); which pending updates are security fixes; whether daily upgrades are switched on in APT; the root password's status; UDP 443 (nothing listens yet).

**0.4 Hardening plan (approved 2026-12-10, including swap)**

Each step is a separate go-ahead; keep one working session open while changing access.

1. **Firewall (closes 0.3):** in the console, remove the IPv6 source from TCP 22, 80, 443 and UDP 443. Keep ICMP for both, so IPv6 path-MTU and error messages for outbound connections are not at risk. The server keeps its IPv6 address for outbound use. Amend ADR 0004 ("SSH" over IPv6 is then blocked) and `SETUP.md` step 6.
2. **Updates:** `apt update`, review the list, `apt upgrade`, reboot, reconnect. This one manual reboot is not the deferred automatic reboot.
3. **Admin user:** create `deploy` with a password (for `sudo` and the Hetzner console), add to `sudo`, copy the authorized key. Prove login and `sudo` in a second session.
4. **SSH policy:** `/etc/ssh/sshd_config.d/10-hardening.conf` from `server/sshd-hardening.conf` (no root login, no passwords, keys only); `sshd -t`, reload; test from new sessions. Undo: delete the file in the open session and reload.
5. **Automatic updates:** `SETUP.md` step 5 (install `bind9-dnsutils`, confirm daily upgrades in APT). No automatic reboot.
6. **Swap (recommended):** a 2 GB swap file, `vm.swappiness=10`, as a margin for image builds on the server. Memory use is not yet measured. Note that Docker lets a memory-limited container also use swap, up to its limit again, unless told otherwise.
7. **Verify:** reboot once more and repeat the checks.

**0.4 progress (2026-12-10)**
- Step 1, firewall: done and probed from outside.
- Step 2, updates: done. Reported by you, not checked from here: package metadata refreshed; all 22 standard LTS security updates installed; none removed or held back; manual reboot; SSH reconnect works; kernel 6.8.0-155-generic; nothing left to upgrade; no failed systemd units; no reboot-required file; Ubuntu 24.04.5 LTS.
- Step 3, admin user `deploy`: done. Reported by you, not checked from here: created with a strong password and added to `sudo`; only `authorized_keys` copied (not the whole `.ssh` folder); `.ssh` mode 700 and `authorized_keys` mode 600, owned by `deploy`; fingerprint matches; key login from a separate window; `sudo whoami` prints `root`.
- Step 4, SSH policy: done. Reported by you, not checked from here: `10-hardening.conf` written; `sshd -t` OK; effective settings `permitrootlogin no`, `passwordauthentication no`, `kbdinteractiveauthentication no`, `pubkeyauthentication yes`; service reloaded; fresh `deploy` key login and `sudo` work; `root` login and password-only login both refused with `Permission denied (publickey)`.
- Step 5, automatic security updates: done. Reported by you, not checked from here: `unattended-upgrades` and `bind9-dnsutils` installed; daily list updates and unattended upgrades on; security repositories in the allowed origins; automatic reboot not enabled; service enabled and active; both apt timers scheduled; dry run found nothing to upgrade or remove, no visible errors; UTC; no reboot-required file.
- Agent-assisted SSH (approved 2026-12-10): your key is loaded into Git's in-memory `ssh-agent` for 4 hours; Claude connects as `deploy` with no agent forwarding. `sudo` still asks for the password, which only you type. Revoke with `ssh-add -D; ssh-agent -k`.
- **Checked directly over SSH on 2026-12-10** (steps 2 to 5, previously reported only): groups include `sudo`; `sudo -n` refused without a password; `10-hardening.conf` has the four settings; `root` key login and password-only login refused; `.ssh` 700 and `authorized_keys` 600 with one key; APT daily updates and unattended upgrades on, no automatic reboot setting, security origins listed, service enabled and active, timers scheduled; nothing upgradable; no failed units or reboot-required file; UTC; only SSH and the loopback resolver listening. Not checked: `sshd -T` (needs root).
- Step 6, 2 GB swap file: done. You ran `server/add-swap.sh` (checksum verified). Checked over SSH: `/swapfile` 2 GiB, `root:root`, 600, active; swappiness 10; one `fstab` line, backup kept. `findmnt --verify`: no errors; your two warnings (a regular file as swap source; systemd not yet reloaded after the `fstab` edit) are expected and harmless. The uploaded script was removed from `deploy`'s home afterwards.
- Step 7, reboot and verify: done. You rebooted; checked over SSH: new boot (21:17:50 UTC), kernel 6.8.0-155-generic; swap active again, now from `/etc/fstab`; swappiness 10; SSH settings and key permissions unchanged; `sudo` still asks for a password; `root` and password-only logins refused; daily updates on, no automatic reboot, timers active; system `running`, no failed units, nothing upgradable, no reboot-required file; clock synchronised, UTC; 33 GB free; only SSH and the loopback resolver listening. From outside: IPv4 22 open, 80/443 refused; IPv6 22/80/443 filtered.

**M0.4 closed 2026-12-10.**

**0.4 Hardening**
- [x] From your computer, `ssh root@SERVER_IP` is refused. _(2026-12-10, reported by you)_
- [x] `ssh -o PubkeyAuthentication=no deploy@SERVER_IP` is refused (no password logins). _(2026-12-10, reported by you)_
- [x] `ssh deploy@SERVER_IP` works and `sudo` works. _(2026-12-10, reported by you)_
- [x] `unattended-upgrades` is enabled. _(2026-12-10, reported by you)_

**0.5 plan (approved 2026-12-10)**

Your decisions so far: `deploy` is **not** added to the `docker` group (not approved); provisionally approved are 14-day container and journal retention, a 500 MB journal limit, no longer-retained copy of container logs, unchanged SSH security logs, and manual Docker updates.

*1. Docker permissions*

| Option | Portfolio `deploy.sh` (deploy, rollback, restore) | Caddy and visitor IPs | Agent SSH | Verdict |
| --- | --- | --- | --- | --- |
| Rootful Docker, `sudo` | Works unchanged under `sudo` | Unchanged | No Docker access; you run a reviewed command | **Recommended** |
| Rootless Docker | Docker CLI works unchanged | Source IPs not preserved by default (needs RootlessKit 3.0+ and `userland-proxy: false`, or a slower network driver); ports 80/443 need an extra setting; no AppArmor for containers; needs lingering | Full Docker control, including app secrets and data, without root | Not now: more parts, and visitor IPs are essential |
| Root-owned wrapper with a `NOPASSWD` rule for fixed commands | Wrapper calls `deploy <sha>` and `--rollback`; `--init` and `--restore` keep the password | Unchanged | Can deploy a release, nothing else | Possible later, separate approval |

Consequences of the recommended option:
- `/srv/infra` and `/srv/portfolio` are owned by `root` and updated with `sudo git`. Otherwise someone holding the loaded key could edit a script that you later run with `sudo`.
- The Portfolio handoff (item 3) expects a `deploy`-owned clone with Docker access. This is a deviation to tell the Portfolio conversation; its scripts need no change.
- `.env`, `state/` and `backups/` become root-owned. The off-server backup job (Phase 1) must be designed for that.
- Claude can still check files, services, ports, disk and memory. `docker ps`, logs and stats need a command you run.

*2. Log retention*

| Destination | Retention |
| --- | --- |
| Container output, `journald` driver, tag `ctr-<name>` | At most about 15 days |
| journal: `MaxRetentionSec=14day`, `MaxFileSec=1day`, `SystemMaxUse=500M`, plus a daily `journalctl --rotate --vacuum-time=14d` timer | At most about 15 days |
| rsyslog text files | Container output dropped by tag; everything else as today |
| `auth.log`, `btmp`, `wtmp` | Unchanged |

Limitations:
- journald deletes whole archived files only, so entries can last about a day over 14. Its documentation does not say when time-based deletion runs, hence the timer. A full 500 MB removes entries sooner.
- The timer applies to the whole journal, including its copy of SSH events; the longer security-log copies in text files stay.
- Not covered: database contents and dumps, copies you paste or download, and anything Hetzner or Cloudflare keep.
- **Not yet verified.** After install: the tag appears in the journal; a test line appears in none of `/var/log/*`; the timer runs and succeeds. The 15-day bound can only be confirmed after 15 days (check the oldest entry).
- Final privacy notice wording remains a public release requirement.

*3. Network ranges*

Docker's built-in pools include `172.30.0.0/24` (our `web`) and the server's gateway `172.31.1.1`. Proposed in `daemon.json`: `"bip": "10.201.0.1/24"` and `"default-address-pools": [{"base": "10.200.0.0/16", "size": 24}]`. Automatic networks, including `portfolio_backend`, then cannot take `web`'s range, whatever the start order. `web` stays unchanged, so the Portfolio's trusted address `172.30.0.2`, tests and rehearsal need no change. `verify.sh` gets a check. Any future private network must avoid `10.200.0.0/16` and `10.201.0.0/24`.

*4. Resources (CX23: 33 GB disk free, 3.7 GB RAM)*

| Disk | Estimate | Basis |
| --- | --- | --- |
| Docker packages | 0.5 GB | estimate |
| Caddy, Postgres, three app images | 1.6 GB | local sizes: 83 MB, 656 MB, 273 MB each |
| Build cache | 3 GB (`builder.gc.defaultKeepStorage`) | a target, not a hard limit; this PC's cache reached 14 GB uncapped |
| Journal | 0.5 GB | configured cap |
| Database and dumps | 1 GB | assumption |

About 7 GB, leaving about 26 GB. Memory: 0.4 GB used now; Docker itself perhaps 0.1 to 0.2 GB (estimate); limits for Caddy, app and database total 1 GB, plus 256 MB during a deploy. The two other projects are not sized. Building images on the server is the unmeasured peak.

Retention: no automatic image pruning, because `deploy.sh` needs the running and previous images (on the server they are the only copies). Old images are removed by hand. `verify.sh` fails below 8 GB free.

*Install (after approval):* you clone this repo as `root` to `/srv/infra` at the reviewed commit, then run one script with `sudo` that installs Docker from its apt repository and writes `daemon.json`, the journald, rsyslog and timer settings. Updates `server/SETUP.md` steps 7 and 8, `server/verify.sh` and its tests.

*Prepared 2026-12-10:* `server/install-docker.sh`, `server/docker/`, new `verify.sh` checks, `docs/decisions/0006`, `docs/portfolio-handoff.md`.

*Verified locally:* `test_verify.sh` 33 pass; `test_install_docker.sh` 28 pass (stubbed).

**Rehearsal (2026-12-10, approved)** with `server/tests/rehearse_install_docker.sh`: privileged Ubuntu 24.04.5 container running systemd, own network (copy of the server's gateway subnet), own volumes; no host folder, Docker socket or SSH agent. Privileged mode was needed for systemd and a nested Docker daemon; it reaches the Docker Desktop VM's kernel, so units touching devices, kernel settings, clock and disk trim were masked.

| Check | Result |
| --- | --- |
| Fresh install | All script checks `ok`. Docker 29.10.2, containerd 2.4.3, Buildx 0.39.1, Compose 5.8.1 |
| Second run | All `ok`; configs, package list and Docker start time unchanged |
| Restart | System `running`, no failed units, Docker, rsyslog and timer active, Caddy back and healthy |
| Networks | `web` 172.30.0.0/24 (Caddy `.2`), `portfolio_backend` 10.200.0.0/24, bridge 10.201.0.0/24 |
| Logs | Caddy's 36 lines in the journal, none in `/var/log` text files; other messages still reach syslog |
| Journal limits | Shortened limits: an entry present when logged was gone 75 s later on a quiet system; 80 MB of messages with a 24 MB cap left 18.9 MB |
| Download failure | Stops at the failed step; rerun succeeds |
| `apt`/`dpkg` killed mid-install | `dpkg` left broken. Script now stops before any change and prints the repair; following it, the rerun succeeds |
| Hang-up signal during install | Script finishes |
| `verify.sh` | New checks all `PASS`; 6 expected failures (no unattended-upgrades or `dig` in the container, no public domain or certificate) |
| Host cleanup | Containers, networks, volumes and images identical to before |

Resource use in the container (indicative only): `/var/lib/docker` 58 MB and `/var/lib/containerd` 81 MB with the Caddy image; daemons 20 to 125 MB each by cgroup accounting, which includes cache. Server figures are still to be recorded.

*Corrections from the rehearsal:* the claimed `sudo` HOME flaw does not exist on stock Ubuntu 24.04 (configuration change replaced by a check); an interrupted install now has a clear stop and repair.

*Not verifiable in the container:* Hetzner's kernel and firewall; AppArmor and the real boot; `unattended-upgrades` and the other services already on the server; port publishing from the internet and visitor IPs; the 14-day limit over real time and the timer firing on its calendar; the 500 MB cap at full size; real memory and disk use; the Portfolio's scripts under `sudo`.

*Review findings fixed:* log search and group lookup could pass on error; bridge subnet may be printed two ways; UDP ports could cause a false failure; required tools were not checked.

*Remaining risks:* a failure after the first change leaves a partial setup (nothing rolls back; rerun, after the `dpkg` repair if asked); Docker packages are the latest stable, not pinned; see 0006 on password capture.

*Verification plan:* (1) the script's own checks; (2) over SSH without `sudo`: report, config files and ownership, `deploy` groups, timer, listeners, routes, SSH refusals; (3) outside port probe of IPv4 and IPv6; (4) reboot, then repeat 2 and 3; (5) **pending:** oldest journal entry after 15 days. `verify.sh` as a whole passes only after Caddy and DNS (0.6).

*To undo:* `apt-get purge` the five Docker packages, remove the files listed in `targets()`, `/etc/apt/sources.list.d/docker.list` and its key, restart journald and rsyslog.

**0.5 results on the server (2026-12-10)**

You approved pushing; at commit `ae0e2d6` (CI passed) you cloned it as `root` and ran `install-docker.sh`; every check `ok`. You then rebooted. Checked directly over SSH after both, without `sudo`:

- `/srv` and `/srv/infra` root-owned, nothing writable by others; checkout at `ae0e2d6`.
- The five installed config files match the repo; journald shows 14 days, daily files, 500M.
- `deploy` not in the `docker` group, no members, Docker socket refused; `sudo` asks for a password; SSH hardening unchanged.
- After the reboot (new boot ID, 22:56:31 UTC, kernel 6.8.0-155): system `running`, no failed units; docker, containerd, rsyslog, cleanup timer, unattended-upgrades active; swap on, swappiness 10; `docker0` 10.201.0.1/24; only SSH and the local resolver listening.
- From outside: IPv4 22 open, 80/443 refused, 2375/2376/5432 filtered; IPv6 all filtered; `root` and password logins refused.
- One update waiting: `tmux`, held back by Ubuntu's phased rollout. No reboot required.

Resource use: Docker 29.10.2, containerd 2.4.3, Buildx 0.39.1, Compose 5.8.1. Disk used 4.1 of 38 GB (32 GB free; was 3.6 GB before), mostly packages and the 83 MB Caddy image. Memory used 431 to 496 MB of 3.8 GB (about 400 MB before), swap unused. Journal 73 MB.

Not checked directly: `sudo` configuration folder (needs root); container log routing after the reboot (checked by the script during install); `verify.sh` as a whole (waits for Caddy and DNS, 0.6).

**0.5 Docker**
- [x] `install-docker.sh` finishes with every check `ok`.
- [x] `deploy` is not in the `docker` group; `/srv/infra` is root-owned.
- [x] Resource use recorded.
- [x] Checks repeated after a reboot.
- [ ] Pending: on or after 2026-12-26, the oldest journal entry is at most about 15 days old (`sudo journalctl --no-pager | head -2`).

**0.6 plan (2026-12-11: repository changes approved; live steps not approved)**

This is the first public exposure: the placeholder only. The Portfolio is not deployed.

*Found:* the zone is at Cloudflare with no A, AAAA, CAA, MX or TXT records. The firewall already allows 80, 443 and UDP 443 (IPv4). The latest Caddy is 2.11.9; we pin 2.10.2, and later releases fix several security advisories (mostly in FastCGI, matchers and `reverse_proxy`, which the placeholder does not use, but the Portfolio route will).

*Repository changes first (local, tested, then pushed with approval):*
1. Pin `caddy:2.11.9-alpine` and run the runtime tests against it. Release 2.11.6 adds default idle timeouts and a 16 KiB header limit; tell the Portfolio conversation, whose rehearsal uses 2.10.2.
2. Harden the container: `no-new-privileges`, drop all capabilities except `NET_BIND_SERVICE`.
3. Correct the comments saying Let's Encrypt emails expiry warnings (it stopped in 2025). Uptime monitoring (0.7) is what catches a failed renewal.

*Live steps (you):* update `/srv/infra` to the reviewed commit; add two Cloudflare records, `A @` and `A www`, **DNS only**, TTL 300, no AAAA; wait until public DNS shows them; create `caddy/.env` (root, 600) with an email you choose, which stays on the server; validate; `docker compose up -d`.

*Verification (Claude, without `sudo`):* DNS has A records only; certificate valid for both names; redirects and security headers; only 22, 80, 443 open on IPv4 and nothing on IPv6. Persistence: you run `down` and `up`, and the certificate serial must not change.

*Consequences:* the names and server address become public (certificate logs), and bots arrive quickly. Caddy's access log stays off; its error messages may hold IP addresses and follow the 14-day journal retention. The page is `noindex` and holds no personal details. Visitor IP preservation is checked later, with the owner-only route (Phase 1).

*To undo:* `sudo -H docker compose down` and delete the two records. Certificate log entries cannot be removed.

*Not proposed:* CAA records, DNSSEC, a staging certificate run. Let's Encrypt limits failed attempts, so Caddy starts only after DNS is correct.

*Prepared 2026-12-11:* `caddy:2.11.9-alpine` pinned by digest (matches Docker Hub); `no-new-privileges`, only `NET_BIND_SERVICE`; admin API fixed to `localhost:2019`; `server/check-cert.sh`; new `verify.sh` checks; `runbooks/PUBLIC_ROLLBACK.md`, `runbooks/CERTIFICATES.md`, `docs/privacy-placeholder.md`.

*Verified locally:* `test_runtime.sh` 52 pass (admin API unreachable from another container, nothing but the placeholder served, no `reverse_proxy` configured, same certificate after restart and after container replacement); `test_verify.sh` 39 pass. **Not verified:** anything with a real certificate authority, DNS or the VPS.

*Critical review:* Caddy still runs as root inside its container, with one capability; a non-root user is possible later. The certificate check is manual. A digest pin means upgrades are deliberate and manual. The server keeps the old 2.10.2 image from the M0.5 log test; remove it after the update. Before activation: the decisions in `docs/privacy-placeholder.md`. CI passed on `dd5b591`.

*Activation procedure (not approved; first remove the private configuration, `docs/private-qualification.md`):*
1. Legal decisions made, AVV concluded. Templates, renderer and Caddy routes are prepared (`legal/`, `server/render-legal.sh`).
2. Server: `sudo -H git -C /srv/infra fetch`, then `checkout --detach <reviewed commit>`.
3. Cloudflare: `A @` and `A www`, DNS only, TTL 300, no AAAA. Claude confirms with public lookups.
4. Server: run `render-legal.sh`, fill in `/srv/legal/identity.env`, run it again. Then in `/srv/infra/caddy`: edit `.env` (`SITE_MODE=public`, a real `ACME_EMAIL`), validate, `sudo -H docker compose up -d`, watch the logs.
5. `sudo -H bash /srv/infra/server/verify.sh backendchris.dev`; Claude runs `check-cert.sh` and outside probes.
6. Restart and `up -d --force-recreate`; Claude confirms the same certificate serial.
7. `sudo -H docker image rm caddy:2.10.2-alpine`.

If anything is wrong: `runbooks/PUBLIC_ROLLBACK.md`.

*Before live implementation (2026-12-11):* fictional pages moved to their own folder, which public mode never reads (they could previously have replaced live pages if rendered while public); browser testing trusts Caddy's authority in one Firefox profile; acceptance procedure covers access restriction and reboot. Local runs: `test_runtime.sh` 94 pass, `test_verify.sh` 59 pass, `test_render_legal.sh` 28 pass.

*Private mode (2026-12-11):* `SITE_MODE` (private by default) and `OWNER_IP`; `render-legal.sh --private-test`; `verify.sh --private`. Verified locally: `test_runtime.sh` 89 pass (strangers get no response over HTTP or HTTPS, also after a restart; wrong settings serve nothing), `test_verify.sh` 57 pass, `test_render_legal.sh` 25 pass. **Not verified:** the server, the Hetzner firewall, a real reboot.

*Templates (2026-12-11):* neutral placeholder; `/impressum` and `/datenschutz` rendered on the server; Caddy refuses to serve without both. Verified locally: `test_runtime.sh` 62 pass, `test_verify.sh` 43 pass, `test_render_legal.sh` 18 pass. Private qualification: see above.

**0.6 DNS and Caddy**
- [ ] `/impressum` and `/datenschutz` answer 200 with your details, which you have checked and approved for publication.
- [ ] Cloudflare 2FA and auto-renew confirmed (done 2026-12-11); imprint, privacy and AVV decisions made (`docs/privacy-placeholder.md`).
- [ ] `verify.sh` Caddy checks pass: pinned image, hardening, admin API on loopback.
- [ ] `check-cert.sh backendchris.dev` prints two `PASS` lines.
- [ ] Outside: only 22, 80, 443 reachable on IPv4, nothing on IPv6; only the placeholder is served.
- [ ] Same certificate serial after restart and after `--force-recreate`.
- [ ] `https://backendchris.dev` shows the placeholder with a valid certificate.
- [ ] DNS has A records only: `dig +short AAAA backendchris.dev` and `dig +short AAAA www.backendchris.dev` print nothing (IPv4-only v1, ADR 0004).
- [ ] `http://backendchris.dev` and `https://www.backendchris.dev` both redirect to `https://backendchris.dev`.
- [ ] **Persistence test:** `docker compose down && docker compose up -d` in `caddy/` brings the site back **without** requesting a new certificate (the logs show no new "certificate obtained" line). This proves the certificates live in the volume.

**0.6 private qualification results (2026-12-11, `docs/private-qualification.md`)**

Run on the real server with the real firewall; no public DNS record exists and the public site was never reachable. Fictional `PRIVATE-TEST` pages only.

- [x] Firewall: TCP 80, TCP 443 and UDP 443 narrowed to the owner's address as `/32` before Caddy started; SSH and ICMP unchanged (reported by you from the Hetzner console).
- [x] Step 5, checkout: `/srv/infra` set to the reviewed commit by `sudo` (root-owned, detached). It is at `f16c22a`; the repository is now at `1667b0a` (health wait in `qualify-private.sh`, nothing in Caddy or `verify.sh` changed). Update the server's checkout before the next privileged run.
- [x] Step 6, `qualify-private.sh` (one reviewed, root-owned script, 72 stubbed tests, CI green): pages, `.env` (mode 600, `SITE_MODE=private`), validate, start. First run ended with one failure: **"caddy container healthy"**. Cause: `verify.sh` ran 5 s after start and the first health check runs after 30 s (no defect). Confirmed by a rerun; fixed in `1667b0a` (the script waits for healthy). Not a configuration defect.
- [x] `verify.sh --private`: **0 failures** before and after the reboot (SSH hardening, sudo-only Docker, root-owned `/srv/infra`, pinned Caddy with `no-new-privileges` and `NET_BIND_SERVICE` only, admin API on loopback, private mode for one address, fictional pages, only 22/80/443 listening, none on IPv6, no public DNS, a non-owner dropped). Run by you.
- [x] Certificate: SHA-256 fingerprint `38:AE:FE:56:3A:25:E4:1F:00:CA:BE:45:A7:46:E0:44:61:46:29:B9:0A:06:2B:AD:FF:36:B2:EC:B0:65:90:7A` identical in the script output, on the server and on the copy in the Firefox profile; the file has no private key. Imported into one dedicated Firefox profile only (websites only), not into Windows or other browsers.
- [x] Owner access with certificate verification on (curl and Firefox): `/` 200 neutral placeholder; `/impressum` and `/datenschutz` 200 with `PRIVATE-TEST` content, no real personal data; unknown path 404; `www` 301 to the apex; HTTP 301 to HTTPS; HSTS, `nosniff` and frame-deny headers present; `check-cert.sh` PASS for both names (Caddy's internal leaf certificates live about 12 h and renew themselves); without the private CA the connection fails; `https://<server IP>/` is dropped.
- [x] **Access restriction:** HTTP and HTTPS to the server IP from a phone on mobile data (Wi-Fi off) failed to load, before and after the reboot (you).
- [x] **Reboot persistence:** new boot ID (`e86eca7b…` to `51d5bbc0…`); Caddy came back by itself in private mode; same private CA (the profile still trusted it); same listeners; firewall restriction still effective from outside; owner checks repeated and passed.
- [x] SSH hardening and sudo-only Docker preserved: after the reboot, `deploy` is refused by Docker and `sudo` asks for a password; `deploy` is not in the docker group; root and password SSH logins are refused (public key only).
- [x] DNS unchanged: no A or AAAA record for `backendchris.dev` or `www`.
- Not covered, still required before public release: public DNS; Let's Encrypt certificate and its persistence across `down`/`up`; HTTP/3 and `SITE_MODE=public` checks from outside; external uptime monitoring and the alert test (0.7); real Impressum and Datenschutzerklärung (address, contact email, imprint decision, Hetzner AVV); a final legal check; IPv6 decision unchanged (ADR 0004).

**Open items after this qualification**
1. The residential address is dynamic: if it changes, the site becomes unreachable to you until both firewall rules and `OWNER_IP` are updated (SSH is unaffected). Procedure: `docs/private-qualification.md`.
2. The server's checkout lags the repository by one commit (see above).
3. `fail2ban` is not installed; not part of the approved plan, SSH is key-only, so noted only.
4. The Firefox profile `%USERPROFILE%\bc-qual-firefox` and the server file `~/bc-qual-root.crt` hold only the public CA certificate. Delete the profile when private qualification ends (removal procedure in `docs/private-qualification.md`).
5. 15-day log retention check due on or after 2026-12-26.

**0.7 Monitoring**
- [ ] An HTTPS monitor checks `https://backendchris.dev` every 5 minutes.
- [ ] **Alert test:** stopping Caddy for about 10 minutes produces an email alert, and starting it again produces a recovery email.

**0.8 Close**
- [ ] `sudo bash /srv/infra/server/verify.sh backendchris.dev` prints only `PASS` lines.
- [ ] `docs/phase-0.md` statuses are updated, and any deviations from the plan are written down with the reason.

---

## Mandatory vs optional

| Item | Status | Reason |
| --- | --- | --- |
| SSH keys only, no root login | Mandatory | The most common attack on public servers |
| Cloud firewall | Mandatory | Docker can bypass a firewall on the server itself |
| Automatic security updates | Mandatory | Unpatched software is the most common way in |
| HTTPS with automatic renewal | Mandatory | Required by `.dev` domains and by every browser |
| Log rotation | Mandatory | Unbounded logs fill the disk |
| Uptime monitoring | Mandatory | You need to know the site is down before a recruiter does |
| Hetzner's paid daily backups (20% of server price) | Optional | Our own off-server backups arrive in Phase 1; this would be an extra layer |
| fail2ban | Optional | With password logins off, it mostly reduces log noise |
| Swap file (2 GB) | Added in 0.4, approved 2026-12-10 | Margin for image builds on the server; memory use not yet measured |
| Restricting SSH to your home IP | Optional | Home IPs often change, which can lock you out |

---

## Approvals needed in this phase

1. **Domain:** `backendchris.dev` (or `.com`), about one year's registration.
2. **Server:** a Hetzner Cloud shared vCPU server with 2 vCPU and 4 GB RAM, billed monthly.
3. **Uptime monitoring account:** a free plan (for example UptimeRobot). No payment.

Nothing else in Phase 0 costs money.

---

## Deviations and notes

_Write down anything that differs from the plan, and why._

- **2026-12-09, milestone 0.1 review (Claude Code):** four corrections to Cowork's scaffold, approved by you.
  1. `caddy/compose.yml`: `ip_range: 172.30.0.128/25`, so no app container can take Caddy's fixed address. Reproduced and fixed locally.
  2. `server/verify.sh`: every check is now fail-closed. Before, the Git check printed PASS when `git` failed or the directory wasn't a repo, and the port check printed PASS when `ss` failed. Added checks: daily upgrades actually configured in APT, Caddy at `172.30.0.2`, no web port on IPv6, A record present, no AAAA records. Added `server/tests/test_verify.sh`.
  3. **IPv4-only v1** (ADR 0004 amendment): no AAAA records, Caddy publishes on `0.0.0.0` only. `SETUP.md` step 9 no longer lists AAAA records.
  4. `.gitattributes` for LF line endings; `SETUP.md` step 10 explains validating a running Caddy with `exec`; `bind9-dnsutils` added in step 5 for `dig`; phase numbering mapped to the PRD in `README.md`.
- **2026-12-09, milestones 0.2 and 0.3 prepared (Claude Code):**
  - Domain registered through Cloudflare. The PRD's "one year's registration" estimate becomes $8.20 first year, then $12.20/year at the advertised renewal rate (check before each renewal).
  - Server: CX23, Nuremberg, 2 vCPU / 4 GB / 40 GB SSD, Ubuntu 24.04 LTS, €7.13/month including IPv4 and VAT, no extra volumes or backups. Name changed from `backendchris-1` to `backendchris-prod-01` (`SETUP.md` step 2). Not yet purchased: awaiting your final configuration approval.
  - DNS is at Cloudflare, so records must be **DNS only** (grey cloud), not proxied. Proxying would hide visitor IPs behind Cloudflare's and break the trusted-proxy design (ADR 0004). Noted in `SETUP.md` step 9.
  - No `~/.ssh` folder existed on this computer, so nothing was at risk of being overwritten. The dedicated key is `id_ed25519_backendchris`.
- **2026-12-09, firewall sources are IPv4 only:** `SETUP.md` step 6 said "Any" source, which includes IPv6. The firewall was created with IPv4 sources only, which matches the IPv4-only decision (ADR 0004). If the server has an IPv6 address, the firewall blocks all inbound IPv6, including SSH over IPv6, which is fine. `SETUP.md` now says so.
- **2026-12-09, CX23 unavailable (blocker for 0.3):** the CX23 was briefly available at €7.13/month, then sold out before purchase, in both German locations. Provisioning is deferred (see "Roadmap amendment"). Hetzner's availability problem was already noted below; a fallback provider still needs its own approval and decision record.
- **2026-12-09, publication checks (Claude Code):** added `.github/workflows/ci.yml` (verify.sh tests, script syntax, compose and Caddyfile validation, Caddy runtime test, Gitleaks on the full history) and `caddy/tests/test_runtime.sh` (the runtime test used for 0.1, moved into the repo). Added `CLAUDE.md`. The two existing commits were rewritten to use the GitHub noreply address; names, dates and contents are unchanged. Repo stays unlicensed for now. The CI workflow has not run yet: it runs for the first time on the push.
- **2026-12-09, milestone 0.1 closed:** pushed to the public repo `BackEndChris/backendchris-infra`; first CI run green with no fixes needed. On GitHub's runner `dig` is installed, so the "dig not installed" case in `test_verify.sh` is skipped there (20 of 21 cases run); it ran locally.
- **2026-12-09, Hetzner availability:** Hetzner's website marks its shared cloud plans as currently unavailable, and since 26 June 2026 Hetzner has restricted new cloud servers for new customers because of hardware shortages. If the Console won't create a server for a new account, the fallback provider needs a new approval and a new decision record. Stated prices at the time of writing (excl. VAT, incl. IPv4): CX23 (2 vCPU, 4 GB) €5.99/month, CX33 (4 vCPU, 8 GB) €8.99/month. Check them again before buying.
