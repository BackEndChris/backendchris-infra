# Server setup

How to build the VPS from nothing. Follow the steps in order. Each one says **what** to do and **why**.

These steps are written down by hand on purpose. With one server, a clear document is simpler than an automation tool, and doing it by hand once teaches you what each piece does. If the server ever has to be rebuilt, `runbooks/DISASTER_RECOVERY.md` points back here.

> Placeholders: `SERVER_IP` is the server's IPv4 address. `deploy` is the admin user created in step 3. `backendchris.dev` is the domain.

---

## 1. Create an SSH key on your computer (free)

**What:** in PowerShell on Windows (or any terminal):

First check that the key name is free, so nothing is overwritten:

```powershell
Test-Path $env:USERPROFILE\.ssh\id_ed25519_backendchris     # must print False
```

Then create a key used for this server only:

```powershell
New-Item -ItemType Directory -Force $env:USERPROFILE\.ssh | Out-Null
ssh-keygen -t ed25519 -C "backendchris-vps" -f $env:USERPROFILE\.ssh\id_ed25519_backendchris
```

When asked, set a passphrase. This creates two files: `id_ed25519_backendchris` (private, never shared, never pasted anywhere) and `id_ed25519_backendchris.pub` (public, safe to give to the server). Print only the public one:

```powershell
Get-Content $env:USERPROFILE\.ssh\id_ed25519_backendchris.pub
```

**Why:** SSH keys replace passwords for logging in to the server. A bot can guess a password; it can't guess a key. Step 4 turns password logins off completely.

## 2. Create the server (paid, needs approval)

In the Hetzner Console:

| Setting | Value | Why |
| --- | --- | --- |
| Location | Nuremberg or Falkenstein (Germany) | Close to you and your visitors, EU data protection |
| Image | Ubuntu 24.04 LTS | Long-term support: security updates until 2029 |
| Type | Shared vCPU, x86, 2 vCPU / 4 GB RAM (CX23 or the closest available) | Enough for Caddy, three small apps and two small Postgres databases |
| Networking | Public IPv4 + IPv6 | The site is served over IPv4 only in v1 (no AAAA records, see `docs/decisions/0004`). An IPv6 address, if assigned, is used for outbound traffic only: the firewall below allows no inbound IPv6 except ICMP. |
| SSH key | Paste the contents of `id_ed25519_backendchris.pub` | The server is created with key login only |
| Firewall | Create one now (see step 6) and attach it | The server is never exposed without it |
| Backups | Off | Backups are handled by our own scripts (Phase 1). Hetzner's paid backups are an optional extra. |
| Name | `backendchris-prod-01` | |

## 3. First login and an admin user

```bash
ssh root@SERVER_IP
apt update && apt upgrade -y
adduser deploy                      # set a strong password; it's only used for sudo
usermod -aG sudo deploy
install -d -m 700 -o deploy -g deploy /home/deploy/.ssh
install -m 600 -o deploy -g deploy /root/.ssh/authorized_keys /home/deploy/.ssh/authorized_keys   # only the key list
```

**Why:** `root` can do anything, so it's a bad account to log in with every day. `deploy` logs in with your key and uses `sudo` when it needs root powers, which makes every root action deliberate.

**Check before going on:** in a **new** terminal, run `ssh deploy@SERVER_IP` and then `sudo whoami` (it should print `root`). Keep the root session open until this works.

## 4. Lock down SSH

Create `/etc/ssh/sshd_config.d/10-hardening.conf` with this content (see `server/sshd-hardening.conf`):

```
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
```

Then:

```bash
sudo sshd -t && sudo systemctl reload ssh
```

**Why:** this turns off the two things bots attack all day: logging in as root, and guessing passwords. `sshd -t` tests the config first, so a typo can't lock you out.

**Check:** from a new terminal, `ssh root@SERVER_IP` must be refused, and `ssh deploy@SERVER_IP` must still work. Only then close the old session.

## 5. Automatic security updates

```bash
sudo apt install -y unattended-upgrades bind9-dnsutils   # dig, used by verify.sh
sudo dpkg-reconfigure -plow unattended-upgrades   # answer "Yes"
sudo timedatectl set-timezone UTC
```

**Why:** security fixes for the operating system install themselves every day, so the server doesn't sit with known holes while you're busy job hunting. UTC keeps log timestamps unambiguous.

## 5b. Swap file (2 GB)

```bash
swapon --show; ls /swapfile                # both must show nothing, or stop
sudo fallocate -l 2G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
sudo cp /etc/fstab /etc/fstab.bak
grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
echo 'vm.swappiness=10' | sudo tee /etc/sysctl.d/99-swappiness.conf
sudo sysctl -p /etc/sysctl.d/99-swappiness.conf
sudo findmnt --verify
sudo swapoff /swapfile && sudo swapon -a   # proves the fstab line works
```

**Why:** swap is disk space used when memory runs short, so a spike (for example an image build) slows things down instead of getting processes killed. `swappiness=10` makes the kernel prefer real memory. Containers with a memory limit can also use swap.

## 6. Firewall: Hetzner Cloud Firewall, not ufw

In the Hetzner Console, create a firewall named `backendchris-web` with these **inbound** rules, and apply it to the server:

| Protocol | Port | Source | Purpose |
| --- | --- | --- | --- |
| TCP | 22 | Any IPv4 (or your home IP) | SSH |
| TCP | 80 | Any IPv4 | HTTP, redirected to HTTPS |
| TCP | 443 | Any IPv4 | HTTPS |
| UDP | 443 | Any IPv4 | HTTP/3 |
| ICMP | | Any IPv4 and IPv6 | Ping and network error messages |

Everything else inbound is blocked. Outbound stays open.

**Why not ufw on the server?** Docker writes its own firewall rules when a container publishes a port, and those rules skip ufw entirely. A database port published by mistake would be open to the internet even with ufw "blocking" it. The Hetzner firewall sits in front of the server, so Docker can't get around it. See `docs/decisions/0005-cloud-firewall.md`.

## 7. Get this repo onto the server, owned by root

```bash
sudo mkdir -p /srv && sudo chown root:root /srv && sudo chmod 755 /srv
sudo -H git clone https://github.com/BackEndChris/backendchris-infra.git /srv/infra
sudo -H git -C /srv/infra checkout --detach <reviewed commit>
```

**Why:** files run with `sudo` must not be changeable by `deploy` (`docs/decisions/0006`). Pinning the commit means you run exactly what you reviewed. Later updates: `sudo -H git -C /srv/infra fetch`, then check out the new reviewed commit.

## 8. Install Docker

```bash
sudo -H bash /srv/infra/server/install-docker.sh
```

It installs Docker from Docker's apt repository and applies the settings in `server/docker/`: logs to the journal with 14-day retention, network ranges and a build cache target. If an install is interrupted, running it again says how to repair `dpkg`. It checks first, verifies afterwards and writes `/var/log/backendchris-install-docker.log`.

**Do not** add `deploy` or anyone else to the `docker` group: that is root without a password. Use `sudo docker ...`.

## 9. DNS records (at your domain registrar)

| Type | Name | Value | TTL |
| --- | --- | --- | --- |
| A | `@` | server IPv4 | 300 |
| A | `www` | server IPv4 | 300 |

**If DNS is at Cloudflare, set every record to "DNS only" (grey cloud), not "Proxied" (orange).** Proxying makes Cloudflare answer instead of your server: visitors' IPs would arrive as Cloudflare's, which breaks the trusted-proxy rule in `docs/decisions/0004`, and Caddy's certificate request would pass through Cloudflare too.

**No AAAA (IPv6) records in v1.** Docker would pass IPv6 visitors to Caddy from one shared internal address, which breaks per-IP rate limits. IPv6 is added only after that's been fixed and verified on this server (`docs/decisions/0004`, amendment). If the registrar created AAAA records automatically, delete them.

The `pokemon` and `routewise` A records are added in Phase 4. Raise the TTL to 3600 once everything works.

**Why:** DNS is the internet's address book. These records tell browsers that `backendchris.dev` lives at your server's IP. Caddy can only get a certificate once they point to the server. The low TTL means a mistake is fixed within 5 minutes instead of an hour.

**Check (on the server):** `dig +short A backendchris.dev` shows the server's IPv4 address, and `dig +short AAAA backendchris.dev` prints nothing. On Windows, `nslookup -type=AAAA backendchris.dev` must show no address.

## 10. Start Caddy

**Access mode.** `caddy/.env` starts as `SITE_MODE=private`: only `OWNER_IP` is answered, with private certificates (`docs/private-qualification.md`). The steps below are for **public** activation, which needs its own approval and `SITE_MODE=public`.

Use `server/go-public.sh` (`runbooks/GO_PUBLIC.md`) for activation; it does the steps below with checks and undoes them on failure. By hand:

**First, the legal pages** (`docs/privacy-placeholder.md`). Caddy will not start without them:

```bash
sudo -H bash /srv/infra/server/render-legal.sh   # first run creates /srv/legal/identity.env
sudo nano /srv/legal/identity.env                 # your details; they stay on the server
sudo -H bash /srv/infra/server/render-legal.sh
```

```bash
cd /srv/infra/caddy
sudo install -m 600 .env.example .env
sudo nano .env                         # set DOMAIN, ACME_EMAIL and SITE_MODE=public
sudo -H docker compose run --rm caddy caddy validate --config /etc/caddy/Caddyfile
sudo -H docker compose up -d
sudo -H docker compose logs -f caddy      # watch for "certificate obtained successfully"
```

**Check:** `https://backendchris.dev` shows the placeholder page with a valid lock icon, and from your PC `bash server/check-cert.sh backendchris.dev` prints two `PASS` lines (`runbooks/CERTIFICATES.md`). To take the site down again: `runbooks/PUBLIC_ROLLBACK.md`.

**Changing the Caddyfile later:** once Caddy is running, `docker compose run` can't be used to validate, because the temporary container asks for Caddy's fixed address and fails with "Address already in use". Validate and reload inside the running container instead, which also avoids downtime:

```bash
sudo -H docker compose exec caddy caddy validate --config /etc/caddy/Caddyfile
sudo -H docker compose exec -w /etc/caddy caddy caddy reload --config /etc/caddy/Caddyfile
```

## 11. Verify everything

```bash
sudo bash /srv/infra/server/verify.sh backendchris.dev
```

Every line must say `PASS` before Phase 0 counts as done.
