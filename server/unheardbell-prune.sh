#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Forex Robotics Co., Ltd.
# unheardbell-prune.sh — 古いスナップショットの整理と検査（受け口のサーバでローカルに実行）
# rest-server は append-only なので、削除はこのスクリプトでしかできない。
set -Euo pipefail
umask 077
SRV_CONF=${UNHEARDBELL_SERVER_CONF:-/etc/unheardbell-server}
# shellcheck disable=SC1091
. "$SRV_CONF/server.env"
KEEP=${PRUNE_KEEP:---keep-daily 14 --keep-weekly 8 --keep-monthly 12}
export RESTIC_CACHE_DIR=/var/cache/unheardbell-server
failed=0
shopt -s nullglob
for key in "$SRV_CONF"/keys/*.pass; do
  name=$(basename "$key" .pass) repo=$DATA_DIR/$name
  [[ -d $repo ]] || continue
  echo "== $name"
  # host と tags（product=...／pre-restore）ごとに世代を数える
  # shellcheck disable=SC2086
  if restic --repo "$repo" --password-file "$key" forget --group-by host,tags $KEEP --prune \
     && restic --repo "$repo" --password-file "$key" check; then
    echo "   OK"
  else
    echo "   失敗"; failed=1
  fi
  chown -R restic:restic "$repo" 2>/dev/null || true   # NFS の admin マップ時は不要
done
exit $failed
