# Restore test

**Why:** a backup that has never been restored is only a hope. Run this after installing backups, then monthly and before launch.

## What the results mean
| Level | Proven by | Says |
| --- | --- | --- |
| 1 Archive readable | `verify-restore.sh` section 1; the server also lists the dump when it makes it | checksum, decryption, file hashes |
| 2 Database restored | section 2 | `pg_restore` works; tables, rows and content hashes equal the server's; the recorded release answers `/ready` on it |
| 3 Configuration recovered | section 3 | `.env` files, release state and certificate storage are there and intact |
| 4 Replacement server | **only a real rebuild** (`DISASTER_RECOVERY.md`) | firewall, installation, DNS, certificates, recovery time |

Levels 1 to 3 passing is **not** disaster recovery.

## Run it (Git Bash, Docker Desktop running, in the repository folder)
You run this yourself; the private key is not to be shown to anyone.

```bash
bash backups/pc/verify-restore.sh --key - --app-repo ../backendchris-portfolio --latest
```
It asks for the key (paste with Shift+Insert; nothing is shown). About 5 minutes the first time.

The recovery key, at least once and after any key change:
```bash
bash backups/pc/verify-restore.sh --key /path/to/usb/recovery.key --decrypt-only --latest
```

## Log
| Date | Backup used | Key | Levels passed | Duration | Notes |
| --- | --- | --- | --- | --- | --- |
| 2026-12-13 | `bc-backup-20261213T222308Z` (first real archive) | working, from the password manager | 1, 2, 3 | not timed | run by the owner: 8 tables, 45 rows identical; `78c0a84` served them |
| 2026-12-13 | same | recovery | 1 (decrypt and hashes only) | not timed | run by the owner |
