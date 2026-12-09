# Phase 0: Server

**Goal:** a hardened server, behind a firewall, serving a placeholder page on `https://backendchris.dev` through Caddy, with uptime monitoring and the infra repo in place. Every later phase deploys onto this.

**Scope is frozen** as of 2026-12-09 (PRD v1). Anything not listed here or in the PRD needs approval before it's added.

---

## Milestones

| # | Milestone | Cost | Who | Status |
| --- | --- | --- | --- | --- |
| 0.1 | Infra repo scaffold, docs and decision records | Free | Claude | Done, awaiting review |
| 0.2 | Buy the domain | Paid, **needs approval** | You | Not started |
| 0.3 | Create the server and cloud firewall | Paid, **needs approval** | You | Not started |
| 0.4 | Harden the server (SSH, updates, admin user) | Free | You, guided | Not started |
| 0.5 | Install Docker, apply daemon settings, clone this repo | Free | You, guided | Not started |
| 0.6 | DNS records and Caddy serving the placeholder over HTTPS | Free | You, guided | Not started |
| 0.7 | Uptime monitoring with email alerts | Free account, **needs approval** | You | Not started |
| 0.8 | Run `verify.sh`, outside checks, and close the phase | Free | Both | Not started |

Purchases and account sign-ups are done by you, after you approve them. Claude never enters payment details or creates accounts.

---

## Acceptance criteria

Each milestone is only done when its checks pass.

**0.1 Infra repo**
- [ ] The repo has the structure described in `README.md`.
- [x] `docker compose config` validates `caddy/compose.yml`; `bash -n` passes for every script; the port check in `verify.sh` flags an unexpected port in a test.
- [ ] `caddy validate` passes for the Caddyfile. This runs on the server in milestone 0.6 (step 10 of `SETUP.md`), since Caddy can't be run in the build environment.
- [x] No `.env` file is tracked (`git ls-files | grep -E '(^|/)\.env$'` prints nothing).
- [x] Decision records 0001 to 0005 exist.
- [ ] You've reviewed the repo and it's pushed to GitHub.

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

- **2026-12-09, Hetzner availability:** Hetzner's website marks its shared cloud plans as currently unavailable, and since 26 June 2026 Hetzner has restricted new cloud servers for new customers because of hardware shortages. If the Console won't create a server for a new account, the fallback provider needs a new approval and a new decision record. Stated prices at the time of writing (excl. VAT, incl. IPv4): CX23 (2 vCPU, 4 GB) €5.99/month, CX33 (4 vCPU, 8 GB) €8.99/month. Check them again before buying.
