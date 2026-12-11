# Can the server be qualified before anything is public?

Investigated 2026-12-11. **Yes, for almost everything. Nothing here is approved or built.**

## Options
| Option | How | Real visitor IP testable | Changes needed |
| --- | --- | --- | --- |
| **A. Owner-only firewall (recommended)** | In the Hetzner firewall, limit TCP 80/443 and UDP 443 to your IPv4. Caddy uses its internal certificate authority. From your PC: `curl --resolve`, or a temporary hosts-file entry | Yes | A `tls internal` switch for Caddy (repository change); firewall change by you |
| B. Local ports and SSH tunnel | Publish Caddy on `127.0.0.1` only, reach it through `ssh -L` | No: requests arrive from Docker's own address | Compose override; relies on SSH forwarding (default on, not checked) |

With A there are no DNS records, no public certificate and no certificate-log entry. The firewall must be narrowed **before** Caddy starts, and widened again only at the approved public activation. If your home address changes, only the web ports are affected, not SSH.

## What can be qualified privately
Caddy start, hardening, admin API, certificate persistence, reboot recovery; the Portfolio's server acceptance run (deploy, upgrade, rollback, restore); no published app ports; memory and disk use; backup and restore from the off-server copy; the owner-only route and visitor-IP preservation (option A).

## What cannot
Public DNS; real certificate issuance and renewal; `verify.sh` DNS and trusted-HTTPS checks; outside uptime monitoring (M0.7); behaviour for real visitors.

## Gates
- This changes the approved order: Phase 1 starts after Phase 0 closes. Running 1.1 and 1.2 while 0.6 to 0.8 stay open **needs your approval**, and Phase 0 would still close only after public activation.
- Unchanged: no public Portfolio before the admin panel works; public activation needs its own approval; no personal data in Git.
- Caddy will not start without both legal pages. For private testing, fill in values containing `PRIVATE-TEST`, and add a `verify.sh` check that rejects them before going public (not built).
- Test content only in the database.

## Why not just create the `web` network by hand
Compose would then refuse to adopt it later. Caddy creates it.
