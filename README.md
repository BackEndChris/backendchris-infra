# backendchris-infra

Shared infrastructure for `backendchris.dev`: the reverse proxy, the shared Docker network, server setup, backups, monitoring and recovery procedures.

The three applications live in their own repos and deploy on their own:

| Repo | What it is |
| --- | --- |
| `backendchris-portfolio` | The portfolio site, admin panel and CV request flow |
| `pokemon-api` | Pokemon API project, with its own database |
| `routewise` | RouteWise project, which uses outside APIs |
| `backendchris-infra` (this repo) | Everything those three share on the server |

LARP Finance is not part of this infrastructure in any way.

## What's in here

```
caddy/          Reverse proxy and HTTPS. Also creates the shared 'web' Docker network.
server/         How the VPS is set up and hardened, plus a script that checks it.
backups/        Backup and restore scripts (added in Phase 1, when the first database exists).
monitoring/     Uptime checks and where alerts go.
runbooks/       Step-by-step procedures: disaster recovery, restore test.
env-examples/   Templates for every .env file on the server. Never real values.
docs/           Phase plans, decision records and concept explanations.
```

`server/tests/test_verify.sh` tests `server/verify.sh` without a server (see the file for how to run it).

## Rules

- **No secrets in Git.** Real `.env` files exist only on the server, with permissions `600`. This repo holds `.env.example` templates only, and `.gitignore` blocks `.env`.
- **No extra tooling without a concrete need.** Docker Compose and documented manual steps cover the server. No Kubernetes, Terraform or Ansible.
- **Every important decision gets a record** in `docs/decisions/`, with the reason and the alternatives considered.

## Phase numbering

This repo numbers the phases from 0. The PRD's roadmap numbers the same six phases from 1:

| This repo | PRD | Phase |
| --- | --- | --- |
| Phase 0 | 1 | Server |
| Phase 1 | 2 | Portfolio |
| Phase 2 | 3 | Admin panel |
| Phase 3 | 4 | CV requests |
| Phase 4 | 5 | Project APIs |
| Phase 5 | 6 | Demos and launch |

## Where to start

1. `docs/phase-0.md`: the current phase, its milestones and acceptance criteria
2. `docs/concepts.md`: plain explanations of the infrastructure ideas used here
3. `server/SETUP.md`: building the server from nothing
