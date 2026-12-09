# Concepts

Plain explanations of the infrastructure ideas this project uses: what each one is, the problem it solves, and why we use it here. New concepts are added in the phase that first needs them.

---

## Phase 0

### VPS (virtual private server)
**What:** a slice of a physical machine in a data centre that behaves like your own Linux computer, with its own IP address, disk and root access.
**Problem it solves:** your site needs a computer that's always on, always online and reachable from anywhere.
**Why here:** full control for a low flat price, and running it yourself is exactly the backend and operations experience you want to show employers. The trade-off is that you're responsible for security updates and backups.

### SSH and SSH keys
**What:** SSH is the encrypted connection you use to type commands on the server. An SSH key is a pair of files: a private key that stays on your computer and a public key you put on the server. The server lets you in only if you hold the matching private key.
**Problem it solves:** passwords can be guessed, and bots try thousands every day on every public server. A key can't realistically be guessed.
**Why here:** key-only login with root login turned off removes the most common way small servers get broken into.

### Firewall
**What:** a filter that decides which network connections may reach the server, by port. A port is a numbered door; web traffic uses 80 (HTTP) and 443 (HTTPS), and SSH uses 22.
**Problem it solves:** anything listening on an open port can be attacked. A firewall makes sure only the doors you mean to open are reachable.
**Why a cloud firewall:** Docker edits the server's own firewall rules when it publishes a port and skips `ufw` while doing it. Hetzner's firewall sits in front of the server, so a mistake inside Docker can't open a door to the internet.

### Automatic security updates
**What:** `unattended-upgrades` installs operating system security fixes every day without you.
**Problem it solves:** most break-ins use holes that already have a fix; the server just hadn't installed it yet.

### DNS
**What:** the internet's address book. An **A record** maps a name to an IPv4 address, and an **AAAA record** maps it to an IPv6 address. **TTL** is how long other computers may cache the answer.
**Problem it solves:** people type `backendchris.dev`, not `203.0.113.7`. DNS turns the name into the number.
**Here:** v1 publishes A records only, no AAAA records, until IPv6 visitors' addresses are proven to reach the apps correctly (`docs/decisions/0004`).

### Reverse proxy
**What:** one program that receives every incoming web request and passes it to the right app behind it, based on the hostname or path.
**Problem it solves:** only one program can listen on port 443, yet you run several apps. The reverse proxy is that one program, and it sends `backendchris.dev` to the portfolio and `pokemon.backendchris.dev` to the Pokemon API.
**Why Caddy:** it's a reverse proxy that also handles HTTPS completely on its own (see the next concept), with a short, readable config file.

### HTTPS, TLS certificates and Let's Encrypt
**What:** HTTPS encrypts traffic between the visitor and your server. It needs a **certificate**, a file that proves you control the domain. **Let's Encrypt** gives certificates away for free, using an automated check called **ACME**: it asks the server to answer a challenge on the domain, which only the real owner can do.
**Problem it solves:** without HTTPS, browsers show "Not secure", and `.dev` domains don't load at all over plain HTTP.
**Why Caddy matters here:** it requests, installs and renews certificates (they last 90 days) automatically. The certificates live in the `caddy_data` volume, which is why that volume must never be deleted casually.

### HSTS
**What:** a response header telling browsers "only ever use HTTPS for this site".
**Problem it solves:** it stops attacks that try to downgrade a visitor to unencrypted HTTP. `.dev` domains are already on browsers' built-in HSTS list; the header makes it explicit.

### Containers, images and volumes
**What:** an **image** is a packaged app with everything it needs (Python, libraries, code). A **container** is a running copy of an image. A **volume** is storage that lives outside the container.
**Problem it solves:** "works on my machine" problems, and apps interfering with each other's dependencies. Each app brings exactly what it needs.
**Why volumes matter:** containers are disposable. Deleting or updating one throws away everything inside it. Databases, uploaded files and Caddy's certificates live in volumes so they survive.

### Docker Compose
**What:** a YAML file describing a set of containers, their volumes, networks and limits, started with one command.
**Why here:** each app gets its own Compose file in its own repo, so it can be started, updated and rolled back without touching the others. It's enough for one server; Kubernetes solves problems (many servers, auto-scaling) this project doesn't have.

### Docker networks
**What:** a private virtual network that containers join. Containers on the same network can reach each other by name (for example `http://pokemon-api:8000`), but nothing on it is reachable from the internet unless a port is published.
**Why here:** the shared `web` network is how Caddy reaches the apps and how the portfolio calls the project APIs. Only Caddy publishes ports. Each app's database sits on that app's own private network, so other apps can't reach it.

### Resource limits
**What:** a maximum amount of memory and CPU a container may use.
**Problem it solves:** on a shared server, one misbehaving app (a memory leak, a traffic spike) could otherwise starve the others and take the whole site down.
