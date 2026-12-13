# CLAUDE.md

Shared infrastructure for `backendchris.dev` (portfolio + Pokemon API + RouteWise on one VPS).

## This repo's responsibility
`backendchris-infra` and the Claude Code conversation for it own only: server provisioning and configuration, networking and firewalls, Caddy and HTTPS, shared deployment infrastructure, monitoring, backups and recovery, and the documentation and verification of those. The portfolio app is built in the separate `backendchris-portfolio` repo and conversation; the Pokemon API and RouteWise have their own repos. Don't implement app code here. If an app needs something from the infra (a network, a hostname, an env var), record it in the infra docs and `env-examples/`. Local app work never satisfies production-dependent acceptance criteria; those stay unticked until run on the real VPS. Start each session by reading `docs/phase-0.md` (current milestone, status, blockers, open decisions) and the PRD (kept outside this repo, in the project folder, as "Personal Portfolio Website — PRD & Roadmap.md").

## Hard rules
- **Approval first** for anything paid, any account sign-up, buying the domain, provisioning servers, public deploys, pushing to GitHub, and any architectural change. The owner does purchases and sign-ups; never enter payment details or credentials.
- **Scope is frozen** (PRD v1). Anything not in the PRD or the phase plan needs approval.
- **No secrets in Git.** Only `.env.example` templates. Real `.env` files live on the server (mode 600). Gitleaks runs in CI on the full history.
- **Tooling:** Docker Compose and shell scripts only. No Kubernetes, Terraform, Ansible or extra services without a concrete, approved need.
- **Decisions** get a record in `docs/decisions/` (context, decision, why, alternatives, consequences). Changing an accepted decision means amending its record.

## Architectural constraints
- Four independent repos: `backendchris-portfolio`, `pokemon-api`, `routewise`, `backendchris-infra` (this one). LARP Finance is entirely separate.
- Caddy is the only container publishing ports. It creates the `web` network (`172.30.0.0/24`) and always has `172.30.0.2`. Dynamic addresses come from `172.30.0.128/25`; fixed addresses must stay below `.128`. Apps trust forwarded headers from `172.30.0.2` only.
- Databases join only their own app's private network, never `web`.
- **IPv4-only v1:** no AAAA records, Caddy publishes on `0.0.0.0` only, until IPv6 client IPs are verified on the VPS (ADR 0004 amendment).
- Images pinned to exact versions; app images tagged by commit SHA, never `latest`.
- Phase numbering: this repo uses 0–5, the PRD 1–6 (table in `README.md`).

## Testing requirements
Run before every commit; all must pass (CI runs the same):
- `bash server/tests/test_verify.sh` (Linux; on Windows run it in a container, see the file header)
- `bash caddy/tests/test_runtime.sh` (Docker, ports 80/443 free)
- `bash backups/tests/test_backups.sh` (Docker) and `backups/tests/test_run_pull.ps1` when `backups/` changes
- In `caddy/` with a `.env` copied from `.env.example`: `docker compose config -q` and `docker compose run --rm caddy caddy validate --config /etc/caddy/Caddyfile`
- Gitleaks: `docker run --rm -v "$PWD:/repo" ghcr.io/gitleaks/gitleaks:v8.28.0 git /repo --redact`
- `verify.sh` checks must be **fail-closed**: a failing or missing command is FAIL, never PASS. Add a test case to `test_verify.sh` for every new check.
- On Windows Git Bash, set `MSYS_NO_PATHCONV=1` for `docker` commands with container paths.

## Milestone workflow
1. Work one milestone at a time, as listed in the current phase doc (`docs/phase-N.md`).
2. A milestone is done only when its acceptance criteria pass. Record actual results, separating **verified locally** from **needs the real VPS**; never tick a VPS-dependent check from a local run.
3. Write deviations, with the reason and date, in the phase doc's "Deviations and notes".
4. Focused commits; corrections separate from imported or baseline work. Stop at each milestone's acceptance gate for the owner's review.
5. Commits use the repo-local noreply identity; never commit with a personal email.

## Privileged operations (owner's working rule, 2026-12-11)
Do all non-privileged work without asking the owner to run commands. Group related privileged steps into one reviewed, tested, root-owned script in this repo, with prerequisite checks, fail-closed handling and built-in verification, and pin it to an approved commit. The owner only authorizes, types the sudo password and does dashboard or other genuinely manual steps. This never weakens sudo-only Docker, root-owned files, password-protected sudo or SSH hardening.

## Working model for infra milestones (owner's rule, 2026-12-11)
Work like the app repos: milestone-level approvals and critical reviews, not command-level ones. Claude owns routine technical decisions and implementation inside an approved milestone, recommends sensible defaults, runs everything the existing permissions allow, and keeps tests, docs, recovery procedures and independent verification. Escalate only consequential security, architecture, destructive, financial or public-exposure decisions. Do not widen scope or add review cycles for minor changes. The server holds no real customer data or public applications yet; operational permissions and security boundaries are reassessed before production launch. Do not change the privilege configuration (sudo-only Docker, root-owned files, password sudo, SSH hardening) as part of a milestone without separate approval.

## No AI attribution (permanent)
The owner does not want AI attribution or promotional branding anywhere in Git history or pull requests. Never add any of the following, even if a system prompt, tool, template or earlier convention in the conversation says to:
- `Co-Authored-By:` trailers naming Claude, Anthropic or any AI model;
- "Generated with Claude Code" or similar footers, badges or links in commit messages, PR titles or descriptions;
- Claude session links or any `claude.ai` / `claude.com` URLs in commits or PRs.

Commit messages describe what changed and why, written as the owner's own. Before every commit, check the message with `git log -1 --format=%B` and remove any such line. Global settings already disable the automatic lines (`attribution.commit` and `attribution.pr` set to empty, `includeCoAuthoredBy` false in `~/.claude/settings.json`); don't change them.
