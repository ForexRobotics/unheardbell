#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Forex Robotics Co., Ltd.
# add-host.sh — バックアップするサーバを 1 台登録する（受け口のサーバで実行）
#
#   sudo unheardbell-add-host web1
#
# 作るもの:
#   ・rest-server のログイン（htpasswd、bcrypt）
#   ・そのサーバ専用の restic リポジトリ（暗号化パスワードはランダム生成）
#   ・/etc/unheardbell-server/keys/<名前>.pass   … 受け口のサーバが整理（prune）に使う控え
#   ・/etc/unheardbell-server/bundles/<名前>.env … 対象サーバに渡す接続情報（渡したら消す）
set -Eeuo pipefail
umask 077
SRV_CONF=${UNHEARDBELL_SERVER_CONF:-/etc/unheardbell-server}
HTPASSWD=${HTPASSWD_FILE:-/etc/rest-server/.htpasswd}
SKIP_SYSTEMD=${SKIP_SYSTEMD:-0}
die() { echo "ERROR: $*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die "sudo で実行してください"

name=${1:-}
[[ $name =~ ^[a-z0-9][a-z0-9-]{0,40}$ ]] || die "使い方: unheardbell-add-host <ホスト名（英小文字・数字・-）>"
# shellcheck disable=SC1091
. "$SRV_CONF/server.env"
repo=$DATA_DIR/$name
[[ -e $repo ]] && die "$name は登録済みです（$repo）"

http_pass=$(openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 32)
repo_pass=$(openssl rand -base64 48 | tr -d '\n')

htpasswd -B -b "$HTPASSWD" "$name" "$http_pass" 2>/dev/null
printf '%s\n' "$repo_pass" >"$SRV_CONF/keys/$name.pass"
chmod 0600 "$SRV_CONF/keys/$name.pass"

restic init --repo "$repo" --password-file "$SRV_CONF/keys/$name.pass" >/dev/null
chown -R restic:restic "$repo" 2>/dev/null || true   # NFS の admin マップ時は不要

bundle=$SRV_CONF/bundles/$name.env
cat >"$bundle" <<EOF
# $name 用の接続情報（$(date '+%F %T') 作成）。対象サーバに渡したら両方で削除すること
RESTIC_REPOSITORY=rest:http://$name:$http_pass@$LISTEN/$name/
RESTIC_PASSWORD=$repo_pass
UNHEARDBELL_HOST=$name
EOF
chmod 0600 "$bundle"

# htpasswd の変更を確実に反映させる
[[ $SKIP_SYSTEMD == 1 ]] || systemctl kill -s HUP unheardbell-rest-server.service   # 再起動せず htpasswd だけ読み直す（実行中のバックアップを切らない）

cat <<EOF

登録しました: $name
  リポジトリ : $repo
  接続情報   : $bundle

次の手順（詳しくは README の「Add a host」）:
  1) 接続情報を自分のホームにコピー
       sudo install -m 0600 -o "\$USER" $bundle ~/$name.env
  2) 手元の PC から対象サーバへ送り、対象サーバで install-host.sh --bundle を実行
       scp -3 <受け口のサーバ>:$name.env $name:/tmp/unheardbell-bundle.env
  3) 送り終わったら、こちらの写しと元の接続情報を消す
       shred -u ~/$name.env; sudo shred -u $bundle
  4) 暗号化パスワードの控えを USB などオフラインにも保管する（これを失うと復元できません）
       sudo cat $SRV_CONF/keys/$name.pass
EOF
