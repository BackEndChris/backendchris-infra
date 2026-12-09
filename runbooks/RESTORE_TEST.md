# Restore test

**Why:** a backup that has never been restored is only a hope. Before launch, both PostgreSQL databases and the uploaded files must be restored successfully into a fresh environment (PRD success criteria and FR6).

> Outline for now. The commands are added in Phase 1 (portfolio database and uploads) and Phase 4 (Pokemon database). The full test runs in Phase 5.

## Procedure
1. Pick the latest off-server backup set.
2. Restore it into a fresh, separate environment (a temporary server or local Docker), never over production.
3. Restore `portfolio_db`, `pokemon_db` and the uploads volume.
4. Start the apps against the restored data.
5. Check that the content slots, the CV file, the CV requests and the Pokemon base data are all present.
6. Record the date, the backup used, how long it took, and any problems in the log below.

## Log
| Date | Backup used | Result | Duration | Notes |
| --- | --- | --- | --- | --- |
