#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Forex Robotics Co., Ltd.
# setup-backup-server.sh — バックアップの受け口（restic rest-server）を作る
#
#   sudo unheardbell-setup-server --nfs <NASのIP>:/volume1/unheardbell [--listen <TailscaleのIP>:8000]
#
# ・データは NAS（Synology）の共有フォルダに NFS で置く。このマシンのディスクには置かない
# ・NAS がマウントされていないときは rest-server を起動しない（ノートのディスクに書き込まないため）
# ・--append-only : 各サーバは「追加」だけでき、過去のスナップショットを消せない
# ・--private-repos : 各サーバは自分のリポジトリ（/<ホスト名>/）しか見えない
# ・Tailscale の IP だけで待ち受ける（インターネット側には出さない）
# ・古いスナップショットの整理（prune）は このマシン自身がローカルで行う
set -Eeuo pipefail
umask 077

REST_SERVER_VERSION=0.15.0
declare -A REST_SERVER_SHA256=(
  [amd64]=822e3d7211077305ec358a8c6548ef46307ae53f71bc6a4a6da72ac53e35e007
  [arm64]=1ed250ee1cc6229ca0d22085616292233d9714d4820bf5e4c37e1b29fc4de8ea
)
RESTIC_VERSION=0.20.0
declare -A RESTIC_SHA256=(
  [amd64]=0ccd9fa7885074a24603b051e01bf9bd8b5e45d6a1791e9d9887e9e9372107f7
  [arm64]=1188daded239bccb5952a01d2ad33e77a0d3dc34f9d9fc1e7fdda618d44938ef
)

HERE=$(cd "$(dirname "$0")" && pwd)
SRV_CONF=${UNHEARDBELL_SERVER_CONF:-/etc/unheardbell-server}
SKIP_SYSTEMD=${SKIP_SYSTEMD:-0}
SKIP_APT=${SKIP_APT:-0}
data_dir=/srv/unheardbell/store listen='' nfs=''
while [[ $# -gt 0 ]]; do
  case $1 in
    --data-dir) data_dir=$2; shift 2 ;;
    --nfs) nfs=$2; shift 2 ;;
    --listen) listen=$2; shift 2 ;;
    *) echo "不明な引数: $1" >&2; exit 1 ;;
  esac
done
say() { printf '\n==> %s\n' "$*"; }
# pip で入れたときは venv のコマンドへのリンク、git clone のときはファイルを置く
place_cmd() { # <スクリプト> <コマンド名>
  rm -f "/usr/local/sbin/$2"
  if [[ -n ${UNHEARDBELL_PIP_BIN:-} && -x $UNHEARDBELL_PIP_BIN/$2 ]]; then
    ln -s "$UNHEARDBELL_PIP_BIN/$2" "/usr/local/sbin/$2"
  else
    install -m 0755 "$1" "/usr/local/sbin/$2"
  fi
}
die() { echo "ERROR: $*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die "sudo で実行してください"

if [[ -z $listen ]]; then
  ip=$(tailscale ip -4 2>/dev/null | head -n1 || true)
  [[ -n $ip ]] || die "Tailscale の IP が取れません。--listen で指定してください"
  listen=$ip:8000
fi

if [[ $SKIP_APT != 1 ]]; then
  say "依存パッケージ（apache2-utils: htpasswd 用, bzip2, jq）"
  DEBIAN_FRONTEND=noninteractive apt-get install -y -q apache2-utils bzip2 jq curl openssl nfs-common >/dev/null
fi

arch=$(dpkg --print-architecture)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

say "rest-server $REST_SERVER_VERSION"
if /usr/local/bin/rest-server --version 2>/dev/null | grep -q "$REST_SERVER_VERSION"; then
  echo "導入済み"
else
  f=rest-server_${REST_SERVER_VERSION}_linux_${arch}.tar.gz
  curl -fsSL -o "$tmp/$f" "https://github.com/restic/rest-server/releases/download/v${REST_SERVER_VERSION}/$f"
  echo "${REST_SERVER_SHA256[$arch]}  $tmp/$f" | sha256sum -c --quiet - || die "rest-server の SHA256 が一致しません"
  tar -xzf "$tmp/$f" -C "$tmp"
  install -m 0755 "$tmp"/rest-server_*/rest-server /usr/local/bin/rest-server
fi

say "restic $RESTIC_VERSION（受け口側での初期化と整理に使う）"
if /usr/local/bin/restic version 2>/dev/null | grep -q "restic $RESTIC_VERSION "; then
  echo "導入済み"
else
  f=restic_${RESTIC_VERSION}_linux_${arch}.bz2
  curl -fsSL -o "$tmp/$f" "https://github.com/restic/restic/releases/download/v${RESTIC_VERSION}/$f"
  echo "${RESTIC_SHA256[$arch]}  $tmp/$f" | sha256sum -c --quiet - || die "restic の SHA256 が一致しません"
  bunzip2 -c "$tmp/$f" >"$tmp/restic"; install -m 0755 "$tmp/restic" /usr/local/bin/restic
fi

say "ユーザーとディレクトリ"
id restic &>/dev/null || useradd --system --home-dir "$data_dir" --shell /usr/sbin/nologin restic
# NFS（admin へのマップ）の上では chmod が効かず、マウント先は誰でも書ける見え方になる。
# そこで、マウント先の 1 つ上を root:restic 0750 にして、root と restic 以外がたどり着けないようにする
parent=$(dirname "$data_dir")
[[ $parent != / && $parent != /srv ]] || die "--data-dir は /srv/unheardbell/store のように、専用のディレクトリの下にしてください"
install -d -o root -g restic -m 0750 "$parent"
chown root:restic "$parent"; chmod 0750 "$parent"
# マウント済みの NFS 上では chmod が効かず install -d が失敗するので、無いときだけ作る（2 回目の実行・移行のため）
[[ -d $data_dir ]] || install -d -m 0755 "$data_dir"

if [[ -n $nfs ]]; then
  say "NAS をマウント（$nfs → $data_dir）"
  # hard: NAS が一時的に落ちても書き込みを諦めず待つ（中途半端なファイルを作らない）
  # nofail: NAS が無くても このマシン自体の起動は止めない
  opts=nfsvers=4.1,hard,noatime,_netdev,nofail,x-systemd.mount-timeout=30
  sed -i "\|[[:space:]]${data_dir}[[:space:]]|d" /etc/fstab
  echo "$nfs $data_dir nfs $opts 0 0" >>/etc/fstab
  [[ $SKIP_SYSTEMD == 1 ]] || systemctl daemon-reload
  mountpoint -q "$data_dir" || mount "$data_dir" || die "NAS をマウントできません（DSM の NFS 設定と、許可した IP を確認）"
fi
# 目印ファイル：これが見えないとき（＝NAS が付いていないとき）は rest-server を起動しない
if [[ ! -f $data_dir/.unheardbell-store ]]; then
  echo "unheardbell store ($(date '+%F'))" >"$data_dir/.unheardbell-store" || die "$data_dir に書き込めません"
  chmod 0644 "$data_dir/.unheardbell-store" 2>/dev/null || true
fi
# NAS 側で「すべてのユーザーを admin にマップ」にしている場合、chown はできないが読み書きはできる
chown restic:restic "$data_dir" 2>/dev/null || true
chmod 0700 "$data_dir" 2>/dev/null || true
runuser -u restic -- test -w "$data_dir" || die "restic ユーザーで $data_dir に書けません（NFS の権限を確認）"
others=$(id -un 65534 2>/dev/null || echo nobody)
if runuser -u "$others" -- test -x "$data_dir" 2>/dev/null; then die "$others ユーザーが $data_dir に入れてしまいます（$parent の権限を確認）"; fi
install -d -m 0700 "$SRV_CONF" "$SRV_CONF/keys" "$SRV_CONF/bundles"
install -d -o root -g restic -m 0750 /etc/rest-server
[[ -f /etc/rest-server/.htpasswd ]] || install -o root -g restic -m 0640 /dev/null /etc/rest-server/.htpasswd
cat >"$SRV_CONF/server.env" <<EOF
DATA_DIR=$data_dir
LISTEN=$listen
EOF

say "コマンドを /usr/local/sbin に配置（unheardbell-add-host・unheardbell-prune）"
place_cmd "$HERE/unheardbell-prune.sh" unheardbell-prune
place_cmd "$HERE/add-host.sh" unheardbell-add-host

if [[ $SKIP_SYSTEMD != 1 ]]; then
  say "systemd サービス（rest-server）と整理用 timer"
  sed -e "s|@DATA_DIR@|$data_dir|g" -e "s|@LISTEN@|$listen|g" \
    "$HERE/systemd/unheardbell-rest-server.service.in" >/etc/systemd/system/unheardbell-rest-server.service
  sed -e "s|@DATA_DIR@|$data_dir|g" "$HERE/systemd/unheardbell-prune.service.in" >/etc/systemd/system/unheardbell-prune.service
  install -m 0644 "$HERE/systemd/unheardbell-prune.timer" /etc/systemd/system/
  systemctl daemon-reload
  systemctl enable --now unheardbell-rest-server.service unheardbell-prune.timer
  systemctl --no-pager status unheardbell-rest-server.service | head -n 5
fi

say "完了。待ち受け: http://$listen （Tailscale 内のみ）"
echo "次に、バックアップするサーバを登録します:  sudo unheardbell-add-host <ホスト名>（例 web1）"
if [[ -z $nfs ]] && ! mountpoint -q "$data_dir"; then echo "注意: 保存先がマウントされていないので、データは $data_dir（このマシンのディスク）に置かれます"; fi
