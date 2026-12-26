# Changelog

## 0.3.1 (2026-12)

- `unheardbell-setup-server` can be run again on a receiver whose store is already mounted over NFS. 0.3.0 stopped with "cannot change permissions" at `/srv/unheardbell/store`, because `all_squash` refuses chmod; nothing had been changed at that point.

## 0.3.0 — on PyPI (2026-12)

- Install and upgrade with pip: `sudo python3 -m venv /opt/unheardbell && sudo /opt/unheardbell/bin/pip install unheardbell`, then `pip install -U unheardbell`.
- New commands, all in the venv: `unheardbell-install-host`, `unheardbell-setup-server`, `unheardbell-add-host`, `unheardbell-prune`. The setup commands link `/usr/local/sbin/unheardbell*` to them instead of copying files. Running a setup command once moves a 0.2.x install (copied files) to links.
- The scripts moved into the package: `unheardbell/host/`, `unheardbell/server/`, `unheardbell/examples/`.
- The tool calls itself through bash, because wheels don't keep the executable bit.
- The receiver commands are put in place even with `SKIP_SYSTEMD=1`.
- The warning about local disk is shown only when the store isn't a mount point.
- CI runs the end-to-end test from source and from the wheel, and checks that pyproject, the script and the changelog agree on the version. Tags `v*` publish to PyPI through Trusted Publishing.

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
