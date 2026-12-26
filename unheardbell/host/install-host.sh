#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Forex Robotics Co., Ltd.
# install-host.sh — バックアップ対象のサーバに unheardbell を入れる
#
#   sudo unheardbell-install-host --bundle ./web1.env   （git clone なら sudo ./install-host.sh …） [--discord-webhook URL] [--app-dir DIR] [--run-now]
#
#   --bundle           受け口のサーバの unheardbell-add-host が作った接続情報（リポジトリ URL とパスワード）
#   --discord-webhook  失敗時の通知先
#   --app-dir          アプリの場所（マニフェストの APP_DIR を書き換える）
#   --products LIST    入れる製品（既定 "system"）。products.d/ か examples/ の <名前>.conf
#   --run-now          入れ終わったらすぐ 1 回バックアップする
#
# 何度実行しても大丈夫（既存の products.d/*.conf は上書きしない）。
set -Eeuo pipefail
umask 077

RESTIC_VERSION=0.20.0
declare -A RESTIC_SHA256=(
  [amd64]=0ccd9fa7885074a24603b051e01bf9bd8b5e45d6a1791e9d9887e9e9372107f7
  [arm64]=1188daded239bccb5952a01d2ad33e77a0d3dc34f9d9fc1e7fdda618d44938ef
)

HERE=$(cd "$(dirname "$0")" && pwd)
CONF_DIR=${UNHEARDBELL_CONF_DIR:-/etc/unheardbell}
BIN_DIR=${UNHEARDBELL_BIN_DIR:-/usr/local/sbin}
RESTIC_DEST=${RESTIC_DEST:-/usr/local/bin/restic}
SKIP_SYSTEMD=${SKIP_SYSTEMD:-0}
SKIP_APT=${SKIP_APT:-0}

bundle='' webhook='' app_dir='' products='system' run_now=0
while [[ $# -gt 0 ]]; do
  case $1 in
    --bundle) bundle=$2; shift 2 ;;
    --discord-webhook) webhook=$2; shift 2 ;;
    --app-dir) app_dir=$2; shift 2 ;;
    --products) products=$2; shift 2 ;;
    --run-now) run_now=1; shift ;;
    *) echo "不明な引数: $1" >&2; exit 1 ;;
  esac
done

say() { printf '\n==> %s\n' "$*"; }
die() { echo "ERROR: $*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die "sudo で実行してください"

# ---- 1. 依存パッケージ
if [[ $SKIP_APT != 1 ]]; then
  say "依存パッケージを入れます（jq rsync bzip2 curl）"
  DEBIAN_FRONTEND=noninteractive apt-get install -y -q jq rsync bzip2 curl >/dev/null
fi

# ---- 2. restic（公式リリースを固定版・SHA256 検証つきで導入）
install_restic() {
  local arch; arch=$(dpkg --print-architecture)
  [[ -n ${RESTIC_SHA256[$arch]:-} ]] || die "未対応のアーキテクチャ: $arch"
  if [[ -x $RESTIC_DEST ]] && "$RESTIC_DEST" version | grep -q "restic $RESTIC_VERSION "; then
    echo "restic $RESTIC_VERSION は導入済み"; return
  fi
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' RETURN
  local f=restic_${RESTIC_VERSION}_linux_${arch}.bz2
  curl -fsSL -o "$tmp/$f" "https://github.com/restic/restic/releases/download/v${RESTIC_VERSION}/$f"
  echo "${RESTIC_SHA256[$arch]}  $tmp/$f" | sha256sum -c --quiet - || die "restic の SHA256 が一致しません"
  bunzip2 -c "$tmp/$f" >"$tmp/restic"
  install -m 0755 "$tmp/restic" "$RESTIC_DEST"
  echo "restic $RESTIC_VERSION を $RESTIC_DEST に導入しました"
}
say "restic $RESTIC_VERSION"
install_restic

# ---- 3. unheardbell 本体
say "unheardbell を $BIN_DIR に配置"
if [[ -n ${UNHEARDBELL_PIP_BIN:-} && -x $UNHEARDBELL_PIP_BIN/unheardbell ]]; then
  # pip で入れたときは、venv のコマンドへのリンクにする（pip install -U unheardbell だけで本体が新しくなる）
  ln -sfn "$UNHEARDBELL_PIP_BIN/unheardbell" "$BIN_DIR/unheardbell"
  echo "$BIN_DIR/unheardbell → $UNHEARDBELL_PIP_BIN/unheardbell"
else
  rm -f "$BIN_DIR/unheardbell"
  install -m 0755 "$HERE/unheardbell" "$BIN_DIR/unheardbell"
fi
install -d -m 0700 "$CONF_DIR" "$CONF_DIR/products.d"
install -d -m 0755 /var/lib/unheardbell /var/lib/unheardbell/status
install -d -m 0700 /var/cache/unheardbell

# ---- 4. 接続情報
bundle_get() { grep -m1 "^$1=" "$bundle" | cut -d= -f2-; }
if [[ -n $bundle ]]; then
  [[ -r $bundle ]] || die "バンドルが読めません: $bundle"
  repo=$(bundle_get RESTIC_REPOSITORY); pass=$(bundle_get RESTIC_PASSWORD); hid=$(bundle_get UNHEARDBELL_HOST)
  [[ -n $repo && -n $pass ]] || die "バンドルの形式が違います"
  printf '%s\n' "$pass" >"$CONF_DIR/restic.pass"; chmod 0600 "$CONF_DIR/restic.pass"
  old_hook=''
  [[ -f $CONF_DIR/unheardbell.env ]] && old_hook=$(grep -m1 '^DISCORD_WEBHOOK_URL=' "$CONF_DIR/unheardbell.env" | cut -d= -f2- || true)
  {
    echo "# unheardbell の設定（install-host.sh が生成）"
    echo "RESTIC_REPOSITORY=$repo"
    echo "RESTIC_PASSWORD_FILE=$CONF_DIR/restic.pass"
    echo "UNHEARDBELL_HOST=${hid:-$(hostname -s)}"
    echo "DISCORD_WEBHOOK_URL=${webhook:-$old_hook}"
    echo "NOTIFY_SUCCESS=0"
    echo "VERIFY_SUBSET=5%"
  } >"$CONF_DIR/unheardbell.env"
  chmod 0600 "$CONF_DIR/unheardbell.env"
  echo "接続情報を $CONF_DIR に保存しました。バンドルファイルは消してください: shred -u $bundle"
elif [[ ! -f $CONF_DIR/unheardbell.env ]]; then
  die "初回は --bundle が必要です"
elif [[ -n $webhook ]]; then
  sed -i "s|^DISCORD_WEBHOOK_URL=.*|DISCORD_WEBHOOK_URL=$webhook|" "$CONF_DIR/unheardbell.env"
fi

# ---- 5. 製品マニフェスト
say "製品マニフェスト"
for p in $products; do
  src=$HERE/products.d/$p.conf dst=$CONF_DIR/products.d/$p.conf
  [[ -f $src ]] || src=$HERE/../examples/$p.conf
  [[ -f $src ]] || die "マニフェストがありません: products.d/$p.conf か examples/$p.conf"
  if [[ -f $dst ]]; then echo "  $p: 既存のものを使います"; continue; fi
  install -m 0600 "$src" "$dst"
  if [[ -n $app_dir ]] && grep -q '^APP_DIR=' "$dst"; then sed -i "s|^APP_DIR=.*|APP_DIR=$app_dir|" "$dst"; fi
  ad=$(grep -m1 '^APP_DIR=' "$dst" | cut -d= -f2- || true)
  if [[ -n $ad && ! -f $ad/.env ]]; then
    mv "$dst" "$dst.disabled"
    echo "  $p: $ad/.env が見つからないので無効にしました（--app-dir を確認）"
  else
    echo "  $p: 追加しました"
  fi
done

# ---- 6. 接続確認
say "バックアップ先に接続できるか確認"
# shellcheck disable=SC1091
( set -a; . "$CONF_DIR/unheardbell.env"; set +a; "$RESTIC_DEST" cat config >/dev/null ) \
  && echo "OK" || die "リポジトリに接続できません（ネットワークと受け口の rest-server を確認）"

# ---- 7. systemd timer
if [[ $SKIP_SYSTEMD != 1 ]]; then
  say "systemd timer を設定（毎晩 JST 03:30 前後／毎週日曜 05:00 に検証）"
  install -m 0644 "$HERE"/systemd/unheardbell{,-verify}.{service,timer} /etc/systemd/system/
  systemctl daemon-reload
  systemctl enable --now unheardbell.timer unheardbell-verify.timer
  systemctl list-timers 'unheardbell*' --no-pager
fi

if [[ $run_now == 1 ]]; then
  say "初回バックアップを実行"
  "$BIN_DIR/unheardbell" run
  "$BIN_DIR/unheardbell" status
fi
say "完了"
