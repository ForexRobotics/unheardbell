# Changelog

## 0.2.1 — first public release (2026-12)

- `unheardbell ssh-gate --role <read|operate>` (kevward ssh-gate protocol v1). Long operations run as jobs; `backup.restore.apply` requires the preview's plan hash.
- `restore --json` and `--expect`. A plan that changed since the preview exits 4 and touches nothing.
- `status` returns `{"schema_version": 1, "products": [...]}`. `last_backup.at` is the last success; failures go in `failed_at`; `at_epoch` is in UTC.
- Manifests and the config are loaded only if they are root-owned, not writable by group or others, and not symlinks.
- The Laravel example keeps maintenance mode on until the database import is done. Before this, `rsync --delete` removed `storage/framework/down` mid-restore.
- Receiver: the store mounts under `/srv/unheardbell/store`, below a `root:restic 0750` directory, because NFS `all_squash` ignores file modes. rest-server and pruning refuse to start if the store is missing.
- End-to-end test (`tests/e2e.sh`) and CI on Ubuntu 22.04 / 24.04.

## 0.1 — internal

- First version, under the working name `frbackup`.
