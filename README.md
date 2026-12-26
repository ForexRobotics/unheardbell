<img src="https://raw.githubusercontent.com/ForexRobotics/unheardbell/main/docs/img/unheardbell-logo.png" alt="unheardbell" align="right" width="72">

# Unheard Bell (`unheardbell`)

[![CI](https://github.com/ForexRobotics/unheardbell/actions/workflows/ci.yml/badge.svg)](https://github.com/ForexRobotics/unheardbell/actions/workflows/ci.yml)
[![License: AGPL v3](https://img.shields.io/badge/License-AGPL%20v3-blue.svg)](LICENSE)
[![PyPI](https://img.shields.io/pypi/v/unheardbell.svg)](https://pypi.org/project/unheardbell/)
[![bash](https://img.shields.io/badge/bash-4.4%2B-blue.svg)](unheardbell/host/unheardbell)

**Per-product backups and one-command restores for Linux servers, on an append-only store.**

[日本語](README.ja.md)

A bell that stops time when it rings. Each run freezes a product (its database dump, its config and its files) into a restic snapshot. A restore puts it back exactly, after it has shown you what will change.

Unheard Bell runs *on a server* and answers three questions you only ask on a bad day:

1. **Can I get it back?** — every product (a Laravel app, the server's `/etc`…) is backed up nightly as one consistent snapshot: a database dump taken without locking tables, plus its files and config. A weekly verify test-restores the latest dump.
2. **Can the server I'm restoring erase the backups?** — no. Hosts write to an append-only [rest-server](https://github.com/restic/rest-server): they can add snapshots, never delete or rewrite them, and each sees only its own repository. Old snapshots are pruned only on the receiver, locally.
3. **What will a restore change?** — before anything is written, the snapshot is unpacked to a staging area and you get a *plan*: files that will change or disappear, `.env` keys that differ (names only). The restore applies only with that plan's hash, so if production moved after you looked, nothing is touched.

It can **back up** on a timer and, only when you explicitly ask with a matching plan, **restore**: maintenance mode on, files, database, maintenance mode off.

> **Scope: this is a defensive tool.** Unheard Bell backs up and restores the host it runs on, to a receiver you set up. It does not scan, access or act on any other system. It is a thin layer over [restic](https://restic.net/): the encryption, deduplication and checks are restic's.

## Install

You need two kinds of machines: a **receiver** that holds the backups, and the **hosts** you back up. Keep the receiver off the public internet; the examples use [Tailscale](https://tailscale.com/).

**Recommended — a venv in `/opt/unheardbell`** (the same on both kinds of machine):

```bash
sudo apt install -y python3-venv
sudo python3 -m venv /opt/unheardbell
sudo /opt/unheardbell/bin/pip install unheardbell
```

The package is the bash tool plus five commands: `unheardbell`, `unheardbell-install-host`, `unheardbell-setup-server`, `unheardbell-add-host` and `unheardbell-prune`. The setup commands link `/usr/local/sbin/unheardbell*` to the venv, so `sudo unheardbell …` works and an upgrade is one `pip install -U`.

> **Note:** on Ubuntu 24.04 / Debian a plain `pip install unheardbell` is blocked by [PEP 668](https://peps.python.org/pep-0668/) (`externally-managed-environment`). Use the venv as above — don't use `--break-system-packages` on a server.

**Receiver** (an always-on Linux box; the data can live on a NAS over NFS):

```bash
sudo /opt/unheardbell/bin/unheardbell-setup-server --nfs <nas-ip>:/volume1/unheardbell   # omit --nfs for local disk
sudo unheardbell-add-host web1                                     # one per host
sudo cat /etc/unheardbell-server/keys/web1.pass                    # store offline: no key, no restore
```

The receiver listens on its Tailscale IPv4 address, port 8000 (`--listen <ip>:8000` to choose). `unheardbell-add-host` writes a one-time bundle, `/etc/unheardbell-server/bundles/web1.env`, with the host's address and keys. Copy the bundle to the host over SSH, then shred both copies.

**Host**:

```bash
sudo tailscale up --advertise-tags=tag:backup-client --shields-up   # if you use Tailscale
sudo /opt/unheardbell/bin/unheardbell-install-host --bundle /tmp/web1.env \
  --products "laravel-app system" --app-dir /var/www/app \
  --discord-webhook 'https://discord.com/api/webhooks/…' --run-now
shred -u /tmp/web1.env
```

With Tailscale, limit backup clients to the receiver's port:

```jsonc
"tagOwners": { "tag:backup-client": ["autogroup:admin"] },
"grants": [
  { "src": ["autogroup:member"], "dst": ["*"], "ip": ["*"] },
  { "src": ["tag:backup-client"], "dst": ["<receiver-tailscale-ip>"], "ip": ["tcp:8000"] }
]
```

**Upgrade** (keeps the config, the manifests and the data):

```bash
sudo /opt/unheardbell/bin/pip install -U unheardbell
sudo /opt/unheardbell/bin/unheardbell-install-host    # on a host: refreshes restic, the timers and the links
sudo /opt/unheardbell/bin/unheardbell-setup-server    # on the receiver
```

Moving from a copy installed from git (0.2.x) is the same: install the venv, then run the setup command once. It replaces the copied file with a link.

**From source** (for development):

```bash
git clone https://github.com/ForexRobotics/unheardbell
cd unheardbell
sudo bash unheardbell/server/setup-backup-server.sh …   # receiver
sudo bash unheardbell/host/install-host.sh …            # host
```

**Requirements:** Linux with systemd, bash 4.4+ and Python 3.10+ (used only for the commands' entry points). Tested on Ubuntu 22.04 and 24.04 (x86_64); the arm64 downloads are hash-checked too.

- Hosts need `jq`, `rsync`, `bzip2` and `curl` (the installer adds them), plus the database tools for their products.
- The receiver needs `apache2-utils`, and `nfs-common` for an NFS store.
- restic 0.20.0 and rest-server 0.15.0 come from their GitHub releases, checked against pinned SHA-256 hashes.

### Supported products

| Product | Manifest | Database | Restore |
|---|---|---|---|
| Laravel app | [`unheardbell/examples/laravel-app.conf`](unheardbell/examples/laravel-app.conf) | MySQL, MariaDB; PostgreSQL, SQLite *(not yet in CI)* | automatic, in maintenance mode |
| Server config | [`unheardbell/host/products.d/system.conf`](unheardbell/host/products.d/system.conf) | — | preview only (`/etc`, cron, `/root`): copy back by hand |

Anything else is one manifest. See [Manifests](#manifests).

## Usage

```bash
sudo unheardbell run                    # back up every product now
sudo unheardbell run laravel-app        # just one
unheardbell status                      # JSON: last backup / restore / verify per product
unheardbell status --max-age 26         # exit 2 if a product failed or is older than 26 h
sudo unheardbell list laravel-app       # snapshots
sudo unheardbell restore laravel-app    # PREVIEW: unpack latest, print the plan, change nothing
sudo unheardbell restore laravel-app 8ec90b77 --apply --expect cc3f0154f671f9ac
sudo unheardbell verify                 # restic check (5% of data) + test-restore the latest dumps
unheardbell products                    # configured products
```

### Safety model

- **Read-only by default.** `status`, `list` and a `restore` without `--apply` never change production.
- **Restores need a matching plan.** `--apply --expect <plan>` recomputes the plan first. If it differs from the one you saw, nothing is written (exit 4). A `pre-restore` snapshot of the current state is always taken before anything else.
- **Hosts can't erase history.** The receiver is append-only (deletes are HTTP 403), and each host sees only its own repository. Pruning runs only on the receiver.
- **Nothing secret in output.** `.env` differences show key names, never values. Database passwords never appear on a command line.
- **Fail closed.** A manifest or config that is writable by anyone but root is not loaded. A missing store keeps rest-server and pruning from starting.

## How it works

```
 host (web1, web2, …)                 receiver                          storage
 ───────────────────                 ────────                          ───────
 unheardbell run      ── network ─▶  rest-server                ── NFS ─▶  NAS share
  (nightly timer)      (e.g.          --append-only                       (or local disk)
 unheardbell verify     Tailscale)    --private-repos
  (weekly timer)                     unheardbell-prune (daily, local)
```

- **Per-host repositories.** Each host has its own repository and encryption key, so a stolen host key opens only that host's backups.
- **NFS stores.** If the store is an NFS share that maps every user to one account (`all_squash`), file modes can't be enforced. The mount therefore sits one level below a `root:restic 0750` directory, so only root and rest-server can reach it. The setup script refuses to finish if another user can get in.
- **Beyond the receiver.** For protection against a compromised receiver or a lost site, add snapshots on the storage side (for example Btrfs snapshots on the NAS) and an off-site copy.

## Restores

`sudo unheardbell restore <product> <id> --apply --expect <plan>` runs these steps:

1. It unpacks the snapshot to `/var/lib/unheardbell/restore/<product>/<id>/` and recomputes the plan. If the plan doesn't match `--expect`, it stops here.
2. It takes a `pre-restore` snapshot of the current state.
3. It runs the product's `restore_apply`, then its `post_restore_check`.

For the Laravel example, `restore_apply` does this:

1. `artisan down`
2. Copies the files back with `rsync --delete`. It leaves `vendor/`, logs, sessions, caches and the maintenance marker alone.
3. Imports the database.
4. Runs `composer install` if `vendor/` is missing.
5. `optimize:clear`
6. `artisan up`

If a step fails, the app stays in maintenance mode and you get a Discord alert. The state from just before the restore is in the `pre-restore` snapshot.

The database is not part of the plan hash. It is always replaced with the snapshot's dump.

## Manifests

A manifest is a bash file, `/etc/unheardbell/products.d/<name>.conf`:

```bash
PRODUCT=laravel-app                     # must match the file name
APP_DIR=/var/www/app
BACKUP_PATHS=("$APP_DIR")
EXCLUDES=("$APP_DIR/vendor" "$APP_DIR/storage/logs/*")
pre_backup()         { frb_laravel_db_dump "$APP_DIR/.env" "$DUMP_DIR"; }
restore_apply()      { …; }                  # $1 = staging directory
post_restore_check() { …; }
```

Helpers you can call from a manifest:

| Helper | What it does |
|---|---|
| `frb_laravel_db_dump`, `frb_laravel_db_restore` | Read a Laravel `.env` and dump or import MySQL/MariaDB, PostgreSQL or SQLite. |
| `frb_artisan <app> <args…>` | Run artisan as the app's file owner. |
| `rsync_excludes_for <base>` | Turn `EXCLUDES` into rsync patterns. |
| `env_get <file> <key>` | Read one `.env` value. |

Manifests run as root. A manifest is loaded only if the file, its directory and `/etc/unheardbell` are all root-owned, not writable by group or others, and not symlinks.

## Scheduling

The installer enables two timers on each host:

| Timer | When | Runs |
|---|---|---|
| `unheardbell.timer` | daily 03:30 Asia/Tokyo, plus up to 30 min | `unheardbell run` |
| `unheardbell-verify.timer` | Sunday 05:00 Asia/Tokyo, plus up to 30 min | `unheardbell verify` |

On the receiver, `unheardbell-prune.timer` runs daily at 12:00 Asia/Tokyo. It prunes each host's repository (14 daily, 8 weekly and 12 monthly snapshots) and checks it. To change the times, edit `OnCalendar=` in a drop-in, for example `systemctl edit unheardbell.timer`.

## ssh-gate (kevward and FR Security Centre)

`unheardbell ssh-gate --role <read|operate>` speaks the [kevward ssh-gate protocol v1](https://github.com/ForexRobotics/kevward/blob/main/docs/ssh-gate-protocol.md): one JSON line in on stdin (≤ 256 KiB), one JSON line out. kevward ≥ 0.42 relays `backup.*` to it, and also reads `unheardbell status` for its report.

| op | role | args | data |
|---|---|---|---|
| `backup.capabilities` | read | — | `{version, protocol, schema_version, role, ops}` |
| `backup.status` | read | — | same as `unheardbell status` |
| `backup.list` | read | `product` | cached snapshot list (latest 200) |
| `backup.run` | operate | `products?` | `{job_id}` |
| `backup.verify` | operate | — | `{job_id}` |
| `backup.restore.preview` | operate | `product`, `snapshot?` | `{job_id}`; the job's `result` is the plan |
| `backup.restore.apply` | operate | `product`, `snapshot`, `expect` | `{job_id}`; a stale plan fails with `code: "conflict"` |
| `backup.job.get` | operate | `id` | `{id, kind, product, state, exit_code, code, result, log_tail, …}` |

- **read** works as any user. It reads cached status files and never touches the repository key.
- **operate** must run as root, or it returns `forbidden`.
- Long operations run as transient systemd units (`unheardbell-job-<id>`).

## Limitations

- Output and code comments are in Japanese for now. English is planned.
- The end-to-end test covers MySQL/MariaDB. PostgreSQL and SQLite are not yet in CI.
- On hosts locked down by truthgate, a restore doesn't yet request a maintenance window, so it may be blocked.
- Each host backs up to one receiver. Replication is left to your storage.

## Adding a product

Write one manifest. See [Manifests](#manifests), the examples, and [CONTRIBUTING.md](CONTRIBUTING.md).

## Security

Found a vulnerability in Unheard Bell? Please report it privately, as described in [SECURITY.md](SECURITY.md). Don't open a public issue for security problems.

## Human-directed, AI-built

Like [kevward](https://github.com/ForexRobotics/kevward), Unheard Bell is **human-directed, AI-built**: a person sets the goals, makes the calls and reviews every change, while an AI assistant does much of the implementation. It was designed and written in pair-programming sessions with **Claude** (Anthropic's AI assistant).

This is not an endorsement or an official Anthropic project. All design decisions and responsibility for the code rest with the maintainer. Every change, including AI-generated contributions, goes through human review and CI before it is merged.

## Supporting Unheard Bell

The most useful support is **contribution**: a manifest for another product, a run on your own servers with a report of what breaks, or improvements to the docs. See [CONTRIBUTING.md](CONTRIBUTING.md). A star or a mention also helps a young defensive project reach the people it can protect.

## License

AGPL-3.0-or-later. See [LICENSE](LICENSE).

Unheard Bell is strong copyleft, including over a network: if you run a modified version as a service, you must offer its source to that service's users (AGPL §13). Copyright © 2026 Forex Robotics Co., Ltd. (Forex Robotics 株式会社). Contributions are accepted under a [CLA](CLA.md), so the project can be relicensed in future if the maintainer chooses (see [CONTRIBUTING.md](CONTRIBUTING.md)).
