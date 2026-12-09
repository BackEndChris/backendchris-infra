# Environment file templates

Every `.env` file on the server, with its location and a template. Templates contain placeholder values only.

| Server path | Template | Added in |
| --- | --- | --- |
| `/srv/infra/caddy/.env` | `caddy/.env.example` | Phase 0 |
| `/srv/portfolio/.env` | `env-examples/portfolio.env.example` | Phase 1 |
| `/srv/pokemon-api/.env` | `env-examples/pokemon-api.env.example` | Phase 4 |
| `/srv/routewise/.env` | `env-examples/routewise.env.example` | Phase 4 |

On the server, every real `.env` file is set to `chmod 600`, and a copy is kept somewhere safe off the server (for example a password manager), since disaster recovery needs them.
