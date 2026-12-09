# 0001: One self-managed VPS running Docker Compose

**Status:** accepted, 2026-12-09

## Context
The portfolio, the Pokemon API and RouteWise need to be public, isolated from each other and cheap to run. The project is also meant to build real deployment experience for backend job applications.

## Decision
Run everything on one Hetzner Cloud VPS. Each app is its own Docker Compose stack, from its own repo, with its own deploy pipeline. Server setup is documented step by step in `server/SETUP.md` rather than automated.

## Why
- One small server easily fits three small apps, two small databases and Caddy.
- Compose gives each app its own containers, network, volumes and limits, which is the isolation the PRD asks for.
- Setting it up by hand teaches what each piece does; a document is easier to follow and review than automation code for a single server.

## Alternatives considered
- **Managed platform (Railway, Render, Fly.io):** less work, but less control and much less to talk about in a backend interview.
- **Kubernetes:** built for fleets of servers and auto-scaling. Far more complexity than one server needs.
- **Terraform or Ansible:** valuable for recreating many servers repeatedly. With one server, the documented manual steps are faster to write, read and fix.

## Consequences
- **The VPS is a single point of failure.** If the server, its disk or its network fails, all three apps go down together. This is accepted for v1: the site is a portfolio, not a business. Mitigations: off-server backups, a tested restore, uptime alerts, and `runbooks/DISASTER_RECOVERY.md` for rebuilding on a fresh server.
- Security updates and monitoring are our responsibility (handled by `unattended-upgrades` and uptime checks).
