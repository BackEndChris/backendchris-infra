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

In private mode Caddy answers only `OWNER_IP`, drops everyone else without a response (HTTP and HTTPS), and issues certificates from its own authority, so nothing is requested from Let's Encrypt and nothing appears in certificate logs.

## Fictional legal pages cannot reach the public
- `render-legal.sh --private-test` writes only to `/srv/legal/private-test`. The real pages in `/srv/legal/public` are not touched.
- Public mode always reads `/srv/legal/public`, whatever `LEGAL_PAGES` says. Rendering test pages while public changes nothing visitors see.
- Public mode also refuses to start if a real page contains `PRIVATE-TEST` (checked at start), and `verify.sh` fails on it.
- Not covered: someone copying a test page into `public/` by hand while Caddy runs. `verify.sh` catches it afterwards.
- Two markers, two domains: `PRIVATE-TEST` marks Caddy's fictional legal pages; `[PLACEHOLDER]` marks the app's fictional seed content. In public mode `verify.sh` fails if either appears in the real legal pages. The app's own release check gates its content separately.

## Fail-closed behaviour
| What goes wrong | Result |
| --- | --- |
| A firewall rule is widened by mistake | Caddy still drops strangers |
| `SITE_MODE`, `OWNER_IP`, `LEGAL_PAGES` or `FRONT` wrong, or `OWNER_IP` missing | Caddy does not start (`SITE_MODE` unset means private) |
| A legal page is missing | Caddy does not start |
| Reboot | The firewall is not on the server. Docker restarts Caddy with the same settings and the start checks run again |
| An older commit is checked out (no access rules) **and** the firewall is open | **Exposed.** Keep the firewall narrowed whatever is checked out |

Limits: an address allowlist is **not authentication**. Others behind the same carrier-grade NAT address, or someone who later gets your old address, could reach the site. Fictional content only.

## If your public IP address changes
You are locked out of the website; SSH still works. Until both layers are updated, whoever now holds your old address could reach the site, so do it promptly or stop Caddy (`sudo -H docker compose down` in `/srv/infra/caddy`, without `-v`).

1. Log in over IPv4 and read the new address (Remote Ubuntu): `echo "${SSH_CONNECTION%% *}"`
2. Hetzner Console, firewall `backendchris-web`: **replace** the old `/32` in all three web rules (TCP 80, TCP 443, UDP 443). Do not just add the new one.
3. Remote Ubuntu. A plain `restart` does not re-read `.env`; recreate:
   ```bash
   cd /srv/infra/caddy
   sudo nano .env      # OWNER_IP=<new address>
   sudo -H docker compose up -d --force-recreate
   sudo -H bash /srv/infra/server/verify.sh backendchris.dev --private
   ```
4. Repeat the owner and stranger checks (acceptance 3 and 4).

Certificates, the private authority and the browser profile stay as they are.

## Browser testing with certificate verification on
`.dev` forces HTTPS and Caddy's private authority is unknown to your PC. Trust it **in one throwaway Firefox profile only**: Firefox keeps a certificate store per profile, while Chrome and Edge use the Windows one. Firefox must be installed. Not yet tried.

1. Remote Ubuntu, once Caddy runs (the file is a public certificate, not a key):
   ```bash
   cd /srv/infra/caddy
   sudo -H docker compose exec -T caddy cat /data/caddy/pki/authorities/local/root.crt > ~/bc-qual-root.crt
   ```
2. Local PowerShell: create the profile, then copy the certificate into it. The first setting sends every name in this profile to your server, so no hosts file changes and the profile cannot browse elsewhere.
   ```powershell
   $p = "$env:USERPROFILE\bc-qual-firefox"; New-Item -ItemType Directory $p | Out-Null; Set-Content -Encoding ascii "$p\user.js" 'user_pref("network.dns.forceResolve", "<SERVER_IP>");', 'user_pref("network.trr.mode", 5);'
   scp -i "$env:USERPROFILE\.ssh\id_ed25519_backendchris" deploy@<SERVER_IP>:bc-qual-root.crt "$env:USERPROFILE\bc-qual-firefox\root.crt"
   ```
3. Compare the SHA-256 fingerprint of the copy with the one on the server.
4. Local PowerShell: `& "C:\Program Files\Mozilla Firefox\firefox.exe" -no-remote -profile "$env:USERPROFILE\bc-qual-firefox"`
5. In that window: Settings, search "certificates", View Certificates, Authorities, Import `root.crt`, trust it for websites only.
6. Open `https://backendchris.dev/`: no warning. **If there is a warning, stop; do not add an exception.**

Do not import this certificate into Windows or another profile, and do not switch certificate checks off: whoever controls the authority's key (on the server) could impersonate any site to a store that trusts it.

Command line, verification on: `curl.exe --ssl-revoke-best-effort --cacert root.crt --resolve backendchris.dev:443:<SERVER_IP> https://backendchris.dev/`. The flag only tolerates the missing revocation list; chain and name are still checked.

## Live sequence (each stage needs your approval)
| # | Step | Who |
| --- | --- | --- |
| 1 | Load the SSH key into the agent; install Firefox | You |
| 2 | Pre-checks over SSH without `sudo`: server state, nothing listening on 80/443; public DNS empty | Claude |
| 3 | Read your address (as in "If your public IP address changes", step 1) | You |
| 4 | Narrow the three firewall rules. **Before Caddy ever starts** | You |
| 5 | `sudo -H git -C /srv/infra fetch`, then `sudo -H git -C /srv/infra checkout --detach <reviewed commit>` | You |
| 6–7 | One command: `qualify-private.sh` (below) does pages, `.env`, validate, start, `verify.sh --private` and certificate export | You (password) |
| 8 | Fetch the certificate, create the profile, compare fingerprints, owner checks | Claude |
| 9 | Import the certificate, look at the pages; phone check | You |
| 10 | `sudo reboot`, then step 7's check and the phone check again | You |
| 11 | Repeat the owner checks, record all results in `docs/phase-0.md` | Claude |

Step 6, Remote Ubuntu. `server/qualify-private.sh` is reviewed, root-owned and tested (`server/tests/test_qualify_private.sh`). It runs only if the checkout is exactly the approved commit and clean, the address is a single public IPv4, ports 80/443 are free, and it stops at the first failure. It also works for an IP change (pass the new address). It never touches DNS or the firewall. It validates the Caddyfile with the new settings in a throwaway container that has no network (a `docker compose run` one-off would claim Caddy's fixed address `172.30.0.2` and fail with "Address already in use" while Caddy runs; found 2026-12-12 on the first IP-change rerun), and installs the new `.env` only after that passes.
```bash
sudo -H bash /srv/infra/server/qualify-private.sh --owner-ip <YOUR_IPV4> --commit <FULL_SHA>
```
The final line must say `PRIVATE QUALIFICATION STEP 6/7 COMPLETE`. The certificate (public part only) is left in the invoking user's home as `bc-qual-root.crt`; Claude fetches it over SSH.

## Server acceptance
After any start or reboot, wait about a minute before `verify.sh`: Caddy's first health check runs 30 s after start, and until then "caddy container healthy" fails (seen live on 2026-12-11, 5 s after start).

| # | Check | Pass when | Who |
| --- | --- | --- | --- |
| 1 | Public DNS | No A or AAAA record for the domain or `www` | Claude |
| 2 | `verify.sh --private` | All pass: SSH hardening, sudo-only Docker, private mode with one address, fictional pages, only 22/80/443 listening | You |
| 3 | Access as owner | Placeholder and both legal pages (`PRIVATE-TEST`) with verification on; issuer is Caddy's local authority | Claude |
| 4 | **Access restriction** | Phone on mobile data (Wi-Fi off): `http://<SERVER_IP>/` and `https://<SERVER_IP>/` time out | You |
| 5 | Firewall rules | Console shows only your `/32` on the three web rules | You |
| 6 | Hardening unchanged | As `deploy`, `docker ps` is refused; root and password SSH logins are refused | Claude |
| 7 | **Reboot persistence** | New boot ID; Caddy healthy with no command run; checks 2 to 6 pass again; same authority fingerprint | You and Claude |

Caddy's own refusal cannot be probed from outside while the firewall blocks strangers. It is covered by check 2 (the server's own request is dropped) and the local tests.

## Completed and deferred
| Requirement | Where it stands |
| --- | --- |
| Access mode, start checks, `verify.sh --private`, separate fictional pages | **Done in the repository**, tested locally |
| Firewall, private Caddy, browser trust, acceptance 1 to 7 | **Pending on the server** |
| Portfolio clone, acceptance run, owner-only route, backups and off-server restore | **Pending on the server** (`docs/phase-1.md`) |
| Public DNS records | **Deferred, mandatory before public release** |
| Publicly trusted certificates and renewal | **Deferred, mandatory** |
| External uptime monitoring | **Deferred, mandatory** |
| Final legal verification (imprint, address, email, AVV, privacy text) | **Deferred, mandatory** |

## Removing the private configuration (before public activation)
1. Stop the Portfolio and delete its test data and database, following its own instructions.
2. Remove `FRONT` from `/srv/infra/caddy/.env`.
3. Real legal pages: fill in `/srv/legal/identity.env`, run `render-legal.sh` without a flag, set `LEGAL_PAGES=real` in `.env`, `sudo -H docker compose up -d --force-recreate`. Still private: check both pages and approve them for publication.
4. Delete the private authority and test certificates: `sudo -H docker compose down`, then `sudo docker volume rm caddy_data caddy_config`. **Only before the first public certificate**; afterwards these volumes must never be removed.
5. On your PC, delete the folder `%USERPROFILE%\bc-qual-firefox` (profile and trust go with it).
6. Public activation, with its own approval (`docs/phase-0.md`, 0.6): set `SITE_MODE=public`, remove `OWNER_IP` and `LEGAL_PAGES`, widen the three firewall rules to Any IPv4, add DNS records, start Caddy, run `verify.sh` without `--private`.
