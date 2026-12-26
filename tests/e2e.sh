#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# End-to-end test: receiver (rest-server, append-only) + one host with a Laravel-like app on MySQL/MariaDB.
# Runs as root on a throwaway machine (CI runner or VM). It writes to /etc, /srv, /var/lib and /var/www.
#
#   sudo MYSQL_ROOT_ARGS="-uroot -proot" bash tests/e2e.sh                 # scripts from this tree
#   sudo UHB_MODE=pip UHB_PIP_BIN=/opt/unheardbell/bin bash tests/e2e.sh   # commands installed with pip
set -Eeuo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MYSQL_ROOT_ARGS=${MYSQL_ROOT_ARGS:--uroot}
APP=/var/www/e2e-app
LISTEN=127.0.0.1:18000
export SKIP_SYSTEMD=1 SKIP_APT=1
if [[ ${UHB_MODE:-source} == pip ]]; then
  B=${UHB_PIP_BIN:?UHB_PIP_BIN is the venv bin directory}
  SETUP=("$B/unheardbell-setup-server"); ADDHOST=("$B/unheardbell-add-host")
  INSTALL=("$B/unheardbell-install-host"); PRUNE=("$B/unheardbell-prune")
else
  SETUP=(bash "$ROOT/unheardbell/server/setup-backup-server.sh"); ADDHOST=(bash "$ROOT/unheardbell/server/add-host.sh")
  INSTALL=(bash "$ROOT/unheardbell/host/install-host.sh"); PRUNE=(bash "$ROOT/unheardbell/server/unheardbell-prune.sh")
fi

pass=0
ok()   { pass=$((pass+1)); echo "ok $pass - $*"; }
fail() { echo "FAIL - $*" >&2; exit 1; }
# shellcheck disable=SC2086  # MYSQL_ROOT_ARGS holds several words on purpose
sql()  { mysql $MYSQL_ROOT_ARGS -N -e "$1" 2>/dev/null; }

[[ $EUID -eq 0 ]] || fail "run as root"

# ---------------------------------------------------------------- receiver
"${SETUP[@]}" --listen "$LISTEN" >/dev/null
# shellcheck disable=SC1091
. /etc/unheardbell-server/server.env
runuser -u restic -- /usr/local/bin/rest-server --path "$DATA_DIR" --listen "$LISTEN" \
  --append-only --private-repos --htpasswd-file /etc/rest-server/.htpasswd >/tmp/e2e-rest.log 2>&1 &
REST_PID=$!
trap 'kill $REST_PID 2>/dev/null; pkill -x rest-server 2>/dev/null || true' EXIT
sleep 1
[[ $(stat -c '%U:%G %a' "$(dirname "$DATA_DIR")") == "root:restic 750" ]] || fail "store parent must be root:restic 0750"
runuser -u nobody -- test -x "$DATA_DIR" && fail "nobody can enter the store"
ok "receiver set up, store hidden from other users"

# Running setup again must work on a store mounted over NFS, where all_squash refuses chmod.
# A stand-in `install` refuses to set the mode of the store, as the NAS does.
mkdir -p /tmp/e2e-shim
cat >/tmp/e2e-shim/install <<SHIM
#!/bin/bash
for a in "\$@"; do [[ \$a == "$DATA_DIR" ]] && { echo "install: cannot change permissions of '\$a': Operation not permitted" >&2; exit 1; }; done
exec /usr/bin/install "\$@"
SHIM
chmod 0755 /tmp/e2e-shim/install
PATH=/tmp/e2e-shim:$PATH "${SETUP[@]}" --listen "$LISTEN" >/tmp/e2e-setup2.log 2>&1 \
  || { cat /tmp/e2e-setup2.log >&2; fail "setup must run again on a store that refuses chmod"; }
ok "setup runs again on a mounted store"

"${ADDHOST[@]}" web1 >/dev/null
pkill -HUP -x rest-server; sleep 1
ok "host registered"

# ---------------------------------------------------------------- app and database
sql "DROP DATABASE IF EXISTS e2e; CREATE DATABASE e2e CHARACTER SET utf8mb4;
     DROP USER IF EXISTS 'e2e'@'localhost'; CREATE USER 'e2e'@'localhost' IDENTIFIED BY 'p@ss\"w:1';
     GRANT ALL ON e2e.* TO 'e2e'@'localhost';
     CREATE TABLE e2e.items (id INT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(20)) ENGINE=InnoDB;
     INSERT INTO e2e.items (name) VALUES ('a'),('b'),('c');" || fail "MySQL/MariaDB is not reachable with MYSQL_ROOT_ARGS"
rm -rf "$APP"
mkdir -p "$APP"/{public,vendor,storage/app/public,storage/logs,storage/framework/{cache/data,sessions,views}}
cat >"$APP/.env" <<'EOF'
APP_NAME=e2e
DB_CONNECTION=mysql
DB_HOST=localhost
DB_DATABASE=e2e
DB_USERNAME=e2e
DB_PASSWORD="p@ss\"w:1"
EOF
# A stand-in for Laravel's artisan: down/up use the same marker file as Laravel.
cat >"$APP/artisan" <<'EOF'
<?php
$cmd = $argv[1] ?? '';
$down = __DIR__.'/storage/framework/down';
if ($cmd === 'down') { file_put_contents($down, '{}'); }
if ($cmd === 'up') { $cmd = file_exists($down) ? 'up:down-present' : 'up:down-missing'; @unlink($down); }
file_put_contents(__DIR__.'/artisan.log', $cmd."\n", FILE_APPEND);
EOF
echo v1 >"$APP/storage/app/public/photo.jpg"
echo keep >"$APP/vendor/keep.php"
chown -R www-data:www-data "$APP"
ok "app and database prepared"

# ---------------------------------------------------------------- host install and backup
"${INSTALL[@]}" --bundle /etc/unheardbell-server/bundles/web1.env \
  --products laravel-app --app-dir "$APP" --run-now >/tmp/e2e-install.log 2>&1 || { cat /tmp/e2e-install.log; fail "install"; }
st=$(unheardbell status)
[[ $(jq -r '.schema_version' <<<"$st") == 1 ]] || fail "schema_version"
[[ $(jq -r '.products[0].last_backup.result' <<<"$st") == ok ]] || fail "first backup"
[[ $(unheardbell --version) == "unheardbell $(sed -n 's/^UNHEARDBELL_VERSION=//p' "$ROOT/unheardbell/host/unheardbell")" ]] || fail "version"
if [[ ${UHB_MODE:-source} == pip ]]; then
  [[ $(readlink -f /usr/local/sbin/unheardbell) == "$(readlink -f "$B/unheardbell")" ]] || fail "/usr/local/sbin/unheardbell must link to the pip command"
  [[ -L /usr/local/sbin/unheardbell-prune ]] || fail "receiver commands must link to the pip commands"
fi
ok "installed ($([[ ${UHB_MODE:-source} == pip ]] && echo pip || echo source)), first backup ok"

# shellcheck disable=SC1091
( set -a; . /etc/unheardbell/unheardbell.env; set +a
  id=$(restic snapshots --json | jq -r '.[0].id')
  restic forget "$id" >/dev/null 2>&1 ) && fail "host could delete a snapshot"
ok "append-only: host cannot delete snapshots"

# ---------------------------------------------------------------- damage, preview, conflict, apply
sql "DELETE FROM e2e.items WHERE id >= 2"
echo broken >"$APP/storage/app/public/photo.jpg"
echo evil >"$APP/public/shell.php"
chown -R www-data:www-data "$APP"
plan=$(unheardbell restore laravel-app latest --json 2>/dev/null)
hash=$(jq -r '.plan.hash' <<<"$plan"); snap=$(jq -r '.snapshot_id' <<<"$plan")
[[ $(jq -r '.paths[0].changes_count' <<<"$plan") == 2 ]] || fail "preview should list 2 changes"
ok "preview lists the changes"

echo later >"$APP/public/later.txt"
rc=0; unheardbell restore laravel-app "$snap" --apply --expect "$hash" >/dev/null 2>&1 || rc=$?
[[ $rc == 4 ]] || fail "apply with a stale plan must exit 4 (got $rc)"
[[ $(sql "SELECT COUNT(*) FROM e2e.items") == 1 ]] || fail "stale apply changed the database"
ok "stale plan refused, nothing changed"

hash=$(unheardbell restore laravel-app "$snap" --json 2>/dev/null | jq -r '.plan.hash')
unheardbell restore laravel-app "${snap:0:8}" --apply --expect "${hash:0:16}" >/tmp/e2e-apply.log 2>&1 || { cat /tmp/e2e-apply.log; fail "apply"; }
[[ $(sql "SELECT COUNT(*) FROM e2e.items") == 3 ]] || fail "database not restored"
[[ $(cat "$APP/storage/app/public/photo.jpg") == v1 ]] || fail "file not restored"
[[ ! -e $APP/public/shell.php && ! -e $APP/public/later.txt ]] || fail "extra files not removed"
[[ -f $APP/vendor/keep.php ]] || fail "excluded vendor/ was touched"
grep -q '^up:down-present$' "$APP/artisan.log" || fail "maintenance mode ended before the database import"
[[ $(unheardbell list laravel-app --json | jq '[.[] | select(.tags | index("pre-restore"))] | length') -ge 1 ]] || fail "no pre-restore snapshot"
ok "apply restored database and files, stayed in maintenance until done, kept a pre-restore snapshot"

# ---------------------------------------------------------------- ssh-gate
gate() { local role=$1 user=$2 req=$3
  if [[ $user == root ]]; then printf '%s' "$req" | unheardbell ssh-gate --role "$role" 2>/dev/null || true
  else printf '%s' "$req" | runuser -u "$user" -- /usr/local/sbin/unheardbell ssh-gate --role "$role" 2>/dev/null || true; fi; }
[[ $(gate read nobody '{"op":"backup.capabilities"}' | jq -r .ok) == true ]] || fail "read capabilities"
[[ $(gate read nobody '{"op":"backup.status"}' | jq -r '.data.products[0].product') == laravel-app ]] || fail "read status"
[[ $(gate read nobody '{"op":"backup.run"}' | jq -r .code) == forbidden ]] || fail "read must not run"
[[ $(gate operate nobody '{"op":"backup.run"}' | jq -r .code) == forbidden ]] || fail "operate needs root"
[[ $(gate read nobody 'nope' | jq -r .code) == bad_request ]] || fail "bad json"
[[ $(gate read nobody '{"op":"x"}' | jq -r .code) == unknown_op ]] || fail "unknown op"
job=$(gate operate root '{"op":"backup.restore.preview","args":{"product":"laravel-app"}}' | jq -r .data.job_id)
for _ in $(seq 60); do
  state=$(gate operate root "{\"op\":\"backup.job.get\",\"args\":{\"id\":\"$job\"}}" | jq -r .data.state)
  [[ $state == succeeded || $state == failed ]] && break; sleep 1
done
[[ $state == succeeded ]] || fail "preview job: $state"
ok "ssh-gate roles, errors and jobs"

# ---------------------------------------------------------------- verify and manifest safety
unheardbell verify >/dev/null 2>&1 || fail "verify"
ok "verify (repository check + dump restore test)"

chmod g+w /etc/unheardbell/products.d/laravel-app.conf
unheardbell run laravel-app >/dev/null 2>&1 && fail "group-writable manifest was loaded"
chmod g-w /etc/unheardbell/products.d/laravel-app.conf
ok "group-writable manifest refused"

"${PRUNE[@]}" >/dev/null 2>&1 || fail "prune"
ok "receiver prune and check"

echo "all $pass checks passed"
