# Phase 0: Server

**Goal:** a hardened server, behind a firewall, serving a placeholder page on `https://backendchris.dev` through Caddy, with uptime monitoring and the infra repo in place. Every later phase deploys onto this.

**Scope is frozen** as of 2026-12-09 (PRD v1). Anything not listed here or in the PRD needs approval before it's added.

This is the PRD's roadmap phase 1 ("Server"); see the numbering table in `README.md`.

---

## Milestones

| # | Milestone | Cost | Who | Status |
| --- | --- | --- | --- | --- |
| 0.1 | Infra repo scaffold, docs and decision records | Free | Claude | **Done** (closed 2026-12-09) |
| 0.2 | Buy the domain | Paid, **needs approval** | You | Not started |
| 0.3 | Create the server and cloud firewall | Paid, **needs approval** | You | Not started |
| 0.4 | Harden the server (SSH, updates, admin user) | Free | You, guided | Not started |
| 0.5 | Install Docker, apply daemon settings, clone this repo | Free | You, guided | Not started |
| 0.6 | DNS records and Caddy serving the placeholder over HTTPS | Free | You, guided | Not started |
| 0.7 | Uptime monitoring with email alerts | Free account, **needs approval** | You | Not started |
| 0.8 | Run `verify.sh`, outside checks, and close the phase | Free | Both | Not started |

Purchases and account sign-ups are done by you, after you approve them. Claude never enters payment details or creates accounts.

## Current status (2026-12-09)

- **Milestone 0.1:** **done**, closed 2026-12-09. Repo public on GitHub; first CI run green (script checks and `verify.sh` tests, Caddy config and runtime test, Gitleaks on the full history).
- **Milestones 0.2 to 0.8:** not started. Every check that needs the real VPS, domain or monitoring account is still pending; none was ticked from a local run.

**Decisions waiting on you**
1. Approve buying the domain (0.2).
2. Approve the server and cloud firewall (0.3). If Hetzner won't create a server for a new account, the fallback provider needs its own approval and decision record.
3. Approve the uptime-monitoring account (0.7).
4. Later, optional: a licence (unlicensed for now, by your choice).

**Next steps**
1. Milestone 0.2 (domain), once you approve the purchase.
2. Then 0.3 to 0.8 as guided steps on the server, recording each result against its acceptance criteria.

---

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
- [x] You've approved the push, the repo is on GitHub (`BackEndChris/backendchris-infra`, public), and the first CI run is green ([run 48304127913](https://github.com/BackEndChris/backendchris-infra/actions/runs/48304127913), commit `27d2189`: all three jobs passed).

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
- [ ] The domain is registered in your name, with auto-renew on and registrar account 2FA enabled.

**0.3 Server**
- [ ] The server runs Ubuntu 24.04 LTS, was created with your SSH key, and has the `backendchris-web` cloud firewall attached with only the rules from `SETUP.md` step 6.

**0.4 Hardening**
- [ ] From your computer, `ssh root@SERVER_IP` is refused.
- [ ] `ssh -o PubkeyAuthentication=no deploy@SERVER_IP` is refused (no password logins).
- [ ] `ssh deploy@SERVER_IP` works and `sudo` works.
- [ ] `unattended-upgrades` is enabled.

**0.5 Docker**
- [ ] `docker run --rm hello-world` works as `deploy`.
- [ ] `/etc/docker/daemon.json` sets log rotation.

**0.6 DNS and Caddy**
- [ ] `https://backendchris.dev` shows the placeholder with a valid certificate.
- [ ] DNS has A records only: `dig +short AAAA backendchris.dev` and `dig +short AAAA www.backendchris.dev` print nothing (IPv4-only v1, ADR 0004).
- [ ] `http://backendchris.dev` and `https://www.backendchris.dev` both redirect to `https://backendchris.dev`.
- [ ] **Persistence test:** `docker compose down && docker compose up -d` in `caddy/` brings the site back **without** requesting a new certificate (the logs show no new "certificate obtained" line). This proves the certificates live in the volume.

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
| Swap file | Optional | Useful only if memory gets tight; revisit when all apps run |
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
- **2026-12-09, publication checks (Claude Code):** added `.github/workflows/ci.yml` (verify.sh tests, script syntax, compose and Caddyfile validation, Caddy runtime test, Gitleaks on the full history) and `caddy/tests/test_runtime.sh` (the runtime test used for 0.1, moved into the repo). Added `CLAUDE.md`. The two existing commits were rewritten to use the GitHub noreply address; names, dates and contents are unchanged. Repo stays unlicensed for now. The CI workflow has not run yet: it runs for the first time on the push.
- **2026-12-09, milestone 0.1 closed:** pushed to the public repo `BackEndChris/backendchris-infra`; first CI run green with no fixes needed. On GitHub's runner `dig` is installed, so the "dig not installed" case in `test_verify.sh` is skipped there (20 of 21 cases run); it ran locally.
- **2026-12-09, Hetzner availability:** Hetzner's website marks its shared cloud plans as currently unavailable, and since 26 June 2026 Hetzner has restricted new cloud servers for new customers because of hardware shortages. If the Console won't create a server for a new account, the fallback provider needs a new approval and a new decision record. Stated prices at the time of writing (excl. VAT, incl. IPv4): CX23 (2 vCPU, 4 GB) €5.99/month, CX33 (4 vCPU, 8 GB) €8.99/month. Check them again before buying.
