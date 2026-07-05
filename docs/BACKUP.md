# Backup & Restore Guide

## How backups work

`scripts/backup.sh` wraps Mailcow's own officially supported
`helper-scripts/backup_and_restore.sh`, which knows how to consistently dump
every stateful component:

- `vmail` — mailboxes (maildir)
- `crypt` — encrypted attachment store
- `redis` — session/cache data
- `rspamd` — spam filter learning data
- `postfix` — mail queue state
- `mysql` — the full database (accounts, aliases, settings)
- `dovecot-metadata` — IMAP metadata

Each run creates a new timestamped directory under `BACKUP_DIR` (default
`/var/backups/mailcow`), and mailcow-deploy records an entry in
`/var/lib/mailcow-deploy/backups.log` (timestamp, path, size) so
`mailcow-manager status` and `health` can report backup freshness.

Old backups older than `BACKUP_RETENTION_DAYS` (default 7) are pruned
automatically by Mailcow's helper script on every run.

## Running a backup

```bash
mailcow-manager backup
```

This is also scheduled automatically, daily at 03:00 local time, via a
systemd timer installed by `install.sh`:

```bash
systemctl list-timers mailcow-backup.timer
systemctl status mailcow-backup.service   # check the last run
journalctl -u mailcow-backup.service      # backup logs
```

## Off-site copies

Local backups protect against data corruption or accidental deletion, but
not against losing the whole server. Set `REMOTE_BACKUP_CMD` in
`/etc/mailcow-deploy/mailcow-deploy.conf` to run a command after every
successful backup; `$BACKUP_PATH` is exported with the path to the backup
just taken. For example, with [rclone](https://rclone.org):

```ini
REMOTE_BACKUP_CMD=rclone sync "$BACKUP_PATH" remote:mailcow-backups/$(basename "$BACKUP_PATH")
```

Or a simple `rsync` to another host:

```ini
REMOTE_BACKUP_CMD=rsync -az "$BACKUP_PATH"/ backup-host:/srv/mailcow-backups/$(basename "$BACKUP_PATH")/
```

A failed off-site copy does not fail the local backup — it's logged as a
warning so the local copy is never lost due to a flaky remote.

## Restoring

```bash
mailcow-manager restore
```

Without an argument this lists available backups under `BACKUP_DIR` and
prompts you to choose one. You can also pass a path directly:

```bash
mailcow-manager restore /var/backups/mailcow/mailcow-2026-07-01-03-00-00
```

**This is destructive** — it stops the stack, overwrites current mailboxes,
database, and keys with the backup's contents, then restarts. You will be
asked to confirm explicitly before anything happens.

## Update-time snapshots vs. backups

`mailcow-manager update` takes a full backup automatically before updating,
*and* separately records a lightweight "rollback point" (git commit +
`mailcow.conf` snapshot) under `/var/lib/mailcow-deploy/updates/`. This
means:

- `mailcow-manager rollback` reverts **code and configuration** to before
  the last update (fast, no data changes) — for when an update itself broke
  something (e.g. a container failing to start).
- `mailcow-manager rollback --with-data` **also** restores the mailbox/
  database backup taken at that time — for when the update also
  corrupted/migrated data in a way you need to undo.

## Disaster recovery drill

Periodically verify your backups are actually restorable — an untested
backup is not a backup:

1. Spin up a throwaway Ubuntu VM.
2. Run `install.sh` there with a **different** test hostname (or `--skip-dns`)
   just far enough to get Mailcow installed.
3. Copy a production backup directory over and run
   `mailcow-manager restore <path>`.
4. Confirm you can log in and see real mailbox data.
5. Destroy the throwaway VM.

Do this at least quarterly, or after any major Mailcow version upgrade.
