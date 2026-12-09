# 0005: Hetzner Cloud Firewall instead of ufw

**Status:** accepted, 2026-12-09

## Context
The server should accept only SSH (22), HTTP (80) and HTTPS (443) from the internet.

## Decision
Use a Hetzner Cloud Firewall attached to the server. Don't rely on `ufw` on the server itself.

## Why
When Docker publishes a container port, it writes its own iptables rules, which are processed before `ufw`'s. A port published by mistake (for example `5432:5432` on a database) would be reachable from the internet even with `ufw` set to block it. The cloud firewall filters traffic before it reaches the server, so nothing Docker does can bypass it. It's included at no extra cost.

## Consequences
- Firewall rules live in the Hetzner Console, not on the server. They're documented in `server/SETUP.md` step 6 and must be recreated in a rebuild.
- `server/verify.sh` also checks for unexpected listening ports, as a second line of defence.
