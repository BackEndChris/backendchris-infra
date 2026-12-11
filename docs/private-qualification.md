# Private qualification: implementation plan

Prepared 2026-12-11. **Approved: preparing it in the repository. Not approved: applying anything to the server or the firewall.** No public DNS record is created at any point.

## Proposed restricted-access configuration
Two independent layers. Either one alone keeps strangers out.

**Layer 1, Hetzner firewall `backendchris-web` (outside the server):**

| Rule | Source now | Source during qualification |
| --- | --- | --- |
| TCP 22 | Any IPv4 | unchanged |
| TCP 80 | Any IPv4 | `<OWNER_IP>/32` |
| TCP 443 | Any IPv4 | `<OWNER_IP>/32` |
| UDP 443 | Any IPv4 | `<OWNER_IP>/32` |
| ICMP | Any IPv4 and IPv6 | unchanged |

**Layer 2, Caddy (`/srv/infra/caddy/.env`, `root`, 600):**

```text
DOMAIN=backendchris.dev
ACME_EMAIL=you@example.com     # unused in private mode
SITE_MODE=private
OWNER_IP=<your public IPv4>    # never in Git
```

In private mode Caddy answers only `OWNER_IP`, drops everyone else without a response (HTTP and HTTPS), and issues certificates from its own authority, so nothing is requested from Let's Encrypt and nothing appears in certificate logs. Legal pages hold fictional values marked `PRIVATE-TEST`.

## Fail-closed behaviour
| What goes wrong | Result |
| --- | --- |
| A firewall rule is widened by mistake | Caddy still drops strangers |
| `SITE_MODE`, `OWNER_IP` or `FRONT` missing, empty or wrong | Caddy does not start (`SITE_MODE` unset means private) |
| A legal page is missing | Caddy does not start |
| Public mode with fictional pages | Caddy does not start |
| Your home address changes | You are locked out of the website too; SSH is unaffected |
| Reboot | The firewall is not on the server. Docker restarts Caddy with the same settings and the start checks run again |
| An older commit is checked out (no access rules) **and** the firewall is open | **Exposed.** Keep the firewall narrowed whatever is checked out |

Limits: an address allowlist is **not authentication**. Others behind the same carrier-grade NAT address, or someone who gets your old address, could reach the site. Fictional content only.

## Steps (each needs your approval before it starts)
1. **Your address** (Remote Ubuntu, in an `ssh -4` session): `echo "${SSH_CONNECTION%% *}"`
2. **Firewall** (Hetzner Console): narrow the three web rules as above. Do this before Caddy ever starts.
3. **Server code** (Remote Ubuntu):
   ```bash
   sudo -H git -C /srv/infra fetch
   sudo -H git -C /srv/infra checkout --detach <reviewed commit>
   ```
4. **Fictional pages and Caddy** (Remote Ubuntu):
   ```bash
   sudo -H bash /srv/infra/server/render-legal.sh --private-test
   cd /srv/infra/caddy
   sudo install -m 600 .env.example .env
   sudo nano .env      # SITE_MODE=private and your OWNER_IP
   sudo -H docker compose run --rm caddy caddy validate --config /etc/caddy/Caddyfile
   sudo -H docker compose up -d
   ```
5. **Check on the server** (Remote Ubuntu): `sudo -H bash /srv/infra/server/verify.sh backendchris.dev --private`
6. **Check as owner** (Local PowerShell): `curl.exe -4 -k --resolve backendchris.dev:443:<SERVER_IP> https://backendchris.dev/` returns the placeholder.
7. **Check as a stranger** (phone, Wi-Fi off): `http://<SERVER_IP>/` must time out.
8. **Reboot** (`sudo reboot`), then repeat 5 to 7.

### Using a browser
`.dev` forces HTTPS, so a normal browser will refuse the private certificate. Use a throwaway profile that changes nothing on your PC (Local PowerShell, not yet tried):

```powershell
& "C:\Program Files\Google\Chrome\Application\chrome.exe" --user-data-dir="$env:TEMP\bc-qual" --host-resolver-rules="MAP backendchris.dev <SERVER_IP>" --ignore-certificate-errors https://backendchris.dev/
```

That window checks no certificates at all: use it only for this site, with test passwords. Do **not** import Caddy's root certificate into Windows; whoever controls its key could then impersonate any site to your PC.

## Completed and deferred
| Requirement | Where it stands |
| --- | --- |
| Access mode, start checks, `verify.sh --private`, fictional pages | **Done in the repository**, tested locally |
| Firewall narrowed, Caddy running privately, reboot check, outside check | **Pending on the server** |
| Portfolio clone, acceptance run, owner-only route, backups and off-server restore | **Pending on the server** (`docs/phase-1.md`) |
| Public DNS records | **Deferred, mandatory before public release** |
| Publicly trusted certificates and renewal | **Deferred, mandatory** |
| External uptime monitoring | **Deferred, mandatory** |
| Final legal verification (imprint, address, email, AVV, privacy text) | **Deferred, mandatory** |

## Removing the private configuration (before public activation)
1. Stop the Portfolio and delete its test data and database, following its own instructions.
2. Remove `FRONT` from `/srv/infra/caddy/.env`.
3. Real legal pages: fill in `/srv/legal/identity.env`, run `render-legal.sh` without a flag, recreate Caddy (`sudo -H docker compose up -d --force-recreate`), still private, and check both pages. Approve them for publication.
4. Delete the private authority and test certificates: `sudo -H docker compose down`, then `sudo docker volume rm caddy_data caddy_config`. **Only before the first public certificate**; afterwards these volumes must never be removed.
5. On your PC, delete the folder `%TEMP%\bc-qual`.
6. Public activation, with its own approval (`docs/phase-0.md`, 0.6): set `SITE_MODE=public`, remove `OWNER_IP`, widen the three firewall rules to Any IPv4, add DNS records, start Caddy, run `verify.sh` without `--private`.
