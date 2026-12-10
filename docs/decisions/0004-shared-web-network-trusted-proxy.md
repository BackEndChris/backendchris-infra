# 0004: A shared `web` network with a fixed Caddy address

**Status:** accepted, 2026-12-09. Amended 2026-12-09 (reserved address range; IPv4-only public deployment for v1).

## Context
Caddy has to reach each app, and the portfolio has to call the project APIs, without publishing any app ports to the internet. The apps also need the real visitor IP for rate limiting.

## Decision
- `caddy/compose.yml` creates a bridge network named `web` with the subnet `172.30.0.0/24`. Caddy always gets `172.30.0.2`.
- Containers without a fixed address get one from `ip_range: 172.30.0.128/25` only. Addresses `.1` to `.127` are reserved for fixed assignments, so no app can take Caddy's address.
- Each app's web container joins `web` as an external network. Each database joins only its own app's private network.
- Each app trusts forwarded headers only from `172.30.0.2`. For FastAPI with Uvicorn: `--proxy-headers --forwarded-allow-ips 172.30.0.2`.

## Why
- Behind a proxy, every request seems to come from the proxy. The real visitor IP arrives in the `X-Forwarded-For` header, but a visitor can also send that header themselves to fake their IP and dodge rate limits. Trusting it only from Caddy's fixed address closes that gap.
- Databases stay off the shared network, so a compromised app can't even see another app's database.
- **Why the reserved range:** without it, Docker hands out addresses from the start of the subnet. An app container that joins `web` while Caddy is stopped gets `172.30.0.2`. Caddy then can't start ("Address already in use"), and that app holds the address every other app trusts for forwarded headers. This was reproduced locally on 2026-12-09 with the original configuration, and the fix was verified (see `docs/phase-0.md`, milestone 0.1 results).

## Consequences
- Every app's Compose file must declare `networks: web: external: true`, and the `caddy` stack must be started first so the network exists.
- The subnet must not clash with other Docker networks on the server; `172.30.0.0/24` is inside Docker's built-in default pools (corrected 2026-12-10; this record first said outside). Keeping Docker's automatic networks away from it through `default-address-pools` is proposed in `docs/phase-0.md`, 0.5.
- Any future fixed address on `web` must be below `.128`.

---

## Amendment, 2026-12-09: IPv4-only public deployment for v1

### Context
The server gets both an IPv4 and an IPv6 address. The `web` network is IPv4-only. When a container port is published on IPv6 but the container has no IPv6 address, Docker relays IPv6 connections through its userland proxy, and the container sees them coming from the network's gateway (`172.30.0.1`), not from the visitor. Caddy would then report the same client IP for every IPv6 visitor. Per-IP limits would treat them as one visitor: for example, the CV form's limit of 3 requests per hour would block every IPv6 visitor after the third request.

This behaviour is expected from Docker's documentation but has **not yet been verified on the target infrastructure**: Docker Desktop on Windows, where milestone 0.1 was checked, has no public IPv6 path to test it.

### Decision
- v1 is served over **IPv4 only**.
- **No AAAA records** are published for `backendchris.dev`, `www` or any subdomain.
- Caddy publishes its ports on IPv4 only (`0.0.0.0:80`, `0.0.0.0:443`, `0.0.0.0:443/udp`), so the web ports don't listen on IPv6 at all, even for a visitor who connects to the server's IPv6 address directly.
- The server keeps its IPv6 address for outbound traffic only. The cloud firewall allows no inbound IPv6 for TCP 22, 80, 443 or UDP 443, so SSH is IPv4-only too. ICMP stays open on both, so IPv6 error and path-MTU messages for outbound connections are not at risk. _(Changed 2026-12-10, approved: this record first said SSH would use IPv6.)_
- `server/verify.sh` fails if an AAAA record exists or a web port listens on IPv6.

### Before IPv6 can be turned on (later, needs approval)
1. On the VPS, enable IPv6 on the `web` network (a ULA subnet with a fixed Caddy IPv6 address), or choose another way to preserve client addresses.
2. Verify from a real IPv6 client that the app sees the visitor's own IPv6 address, and that per-IP rate limits count IPv6 visitors separately.
3. Update this record, the apps' trusted-proxy settings and `verify.sh`, then publish the AAAA records.

### Alternatives considered
- **Publish AAAA records now and accept a shared IP for IPv6 visitors:** breaks per-IP rate limits (FR1, FR3, FR6) for a growing share of visitors.
- **Enable IPv6 on the `web` network now:** probably the right long-term setup, but it can't be verified until a real server exists, and v1 doesn't need it: visitors on IPv6-only networks (some mobile carriers) still reach IPv4 sites through their carrier's NAT64 or 464XLAT.
