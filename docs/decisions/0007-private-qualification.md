# 0007: Private qualification before public activation

**Status:** approved to prepare (2026-12-11); applying it to the server needs approval.

**Decision.** Qualify the server while only the owner can reach it: web ports in the Hetzner firewall limited to one IPv4 address, plus a Caddy access mode that is private by default, answers only that address, and uses Caddy's own certificate authority. No public DNS record. Plan: `docs/private-qualification.md`.

**Why.** Deploy, rollback, restore and reboot behaviour can be proven without publishing a name or any personal detail, while the legal decisions are open.

**Alternatives.** Caddy on loopback with an SSH tunnel: the real visitor address cannot be tested. Public placeholder first: waits on the imprint decisions.

**Consequences.** Phase 1 overlaps an open Phase 0. DNS, trusted certificates, external monitoring and legal verification remain mandatory before release. An address allowlist is not authentication.
