<img src="https://raw.githubusercontent.com/ForexRobotics/unheardbell/main/docs/img/unheardbell-logo.png" alt="unheardbell" align="right" width="72">

# アンハードベル（`unheardbell`）

[![CI](https://github.com/ForexRobotics/unheardbell/actions/workflows/ci.yml/badge.svg)](https://github.com/ForexRobotics/unheardbell/actions/workflows/ci.yml)
[![License: AGPL v3](https://img.shields.io/badge/License-AGPL%20v3-blue.svg)](LICENSE)
[![PyPI](https://img.shields.io/pypi/v/unheardbell.svg)](https://pypi.org/project/unheardbell/)
[![bash](https://img.shields.io/badge/bash-4.4%2B-blue.svg)](unheardbell/host/unheardbell)

**Linux サーバの製品ごとのバックアップと、1 コマンドの復旧。保存先は追加専用です。**

[English](README.md)

鳴らすと時が止まる鐘。実行のたびに、製品（DB のダンプ・設定・ファイル）を restic のスナップショットとして止めておきます。復旧では、何が変わるかを見せてから、元どおりに戻します。

アンハードベルは*サーバの上で*動き、困った日にだけ聞く 3 つの問いに答えます。

1. **戻せるか？**
   - 製品（Laravel のアプリ、サーバの `/etc` など）ごとに、毎晩ひとまとまりのスナップショットを取ります。
   - 中身は、テーブルを止めずに取った DB のダンプと、ファイルと設定です。
   - 毎週の検証で、最新のダンプを実際に戻して確かめます。
2. **戻そうとしているサーバに、バックアップを消されないか？**
   - 消されません。サーバは追加専用の [rest-server](https://github.com/restic/rest-server) に書き込みます。スナップショットを足すことはできますが、消したり書き換えたりはできません。
   - 各サーバは、自分のリポジトリしか見えません。
   - 古いスナップショットの整理は、受け口のサーバの中だけで行います。
3. **復旧で何が変わるか？**
   - 書き込む前に、スナップショットをステージングに展開して plan を出します。
   - plan に出るのは、変わる・消えるファイルと、値が変わる `.env` のキー名（値は出しません）です。
   - 復旧は、その plan のハッシュがないと実行されません。見たあとで本番が変わっていたら、何も触りません。

timer で**バックアップ**し、一致する plan を付けて明示したときだけ**復旧**します。復旧は、メンテナンスモード → ファイル → DB → 解除、の順です。

> **範囲：これは防御のための道具です。** アンハードベルが扱うのは、自分が動いているサーバと、自分で用意した受け口だけです。ほかのシステムを調べたり、触ったり、操作したりはしません。[restic](https://restic.net/) の上の薄い層で、暗号化・重複の除去・検査は restic が行います。

## 導入

使う機械は 2 種類です。

- **受け口**：バックアップを預かります。
- **サーバ**：バックアップする対象です。

受け口はインターネットに出さないでください。例では [Tailscale](https://tailscale.com/) を使っています。

**おすすめ：`/opt/unheardbell` の venv に入れる**（受け口とサーバで同じ）：

```bash
sudo apt install -y python3-venv
sudo python3 -m venv /opt/unheardbell
sudo /opt/unheardbell/bin/pip install unheardbell
```

- 中身は bash の本体と、5 つのコマンドです：`unheardbell`、`unheardbell-install-host`、`unheardbell-setup-server`、`unheardbell-add-host`、`unheardbell-prune`。
- セットアップのコマンドが `/usr/local/sbin/unheardbell*` を venv へのリンクにします。そのため `sudo unheardbell …` がそのまま使え、更新は `pip install -U` だけで済みます。

> **注意：** Ubuntu 24.04 や Debian では、そのままの `pip install unheardbell` は [PEP 668](https://peps.python.org/pep-0668/)（`externally-managed-environment`）で止められます。上のように venv を使ってください。サーバで `--break-system-packages` は使わないでください。

**受け口**（いつも動いている Linux。データは NFS で NAS に置けます）：

```bash
sudo /opt/unheardbell/bin/unheardbell-setup-server --nfs <NASのIP>:/volume1/unheardbell   # --nfs なしならローカルのディスク
sudo unheardbell-add-host web1                                      # サーバ 1 台につき 1 回
sudo cat /etc/unheardbell-server/keys/web1.pass                     # オフラインに控える。鍵がないと戻せません
```

- 受け口は、Tailscale の IPv4 の 8000 番で待ち受けます。変えるときは `--listen <IP>:8000`。
- `unheardbell-add-host` は、1 回だけ使う接続情報 `/etc/unheardbell-server/bundles/web1.env` を作ります。中身はサーバの宛先と鍵です。
- 接続情報は SSH でサーバに送り、送り終わったら両方とも消してください。

**サーバ**：

```bash
sudo tailscale up --advertise-tags=tag:backup-client --shields-up   # Tailscale を使う場合
sudo /opt/unheardbell/bin/unheardbell-install-host --bundle /tmp/web1.env \
  --products "laravel-app system" --app-dir /var/www/app \
  --discord-webhook 'https://discord.com/api/webhooks/…' --run-now
shred -u /tmp/web1.env
```

Tailscale なら、バックアップを送るサーバを受け口の番号だけに絞れます。

```jsonc
"tagOwners": { "tag:backup-client": ["autogroup:admin"] },
"grants": [
  { "src": ["autogroup:member"], "dst": ["*"], "ip": ["*"] },
  { "src": ["tag:backup-client"], "dst": ["<受け口のTailscaleのIP>"], "ip": ["tcp:8000"] }
]
```

**更新**（設定・マニフェスト・データはそのまま）：

```bash
sudo /opt/unheardbell/bin/pip install -U unheardbell
sudo /opt/unheardbell/bin/unheardbell-install-host    # サーバ：restic・timer・リンクを新しくする
sudo /opt/unheardbell/bin/unheardbell-setup-server    # 受け口
```

git から入れた 0.2.x からの移行も同じです。venv に入れて、セットアップのコマンドを 1 回動かすと、コピーしてあったファイルがリンクに置き換わります。

**ソースから**（開発用）：

```bash
git clone https://github.com/ForexRobotics/unheardbell
cd unheardbell
sudo bash unheardbell/server/setup-backup-server.sh …   # 受け口
sudo bash unheardbell/host/install-host.sh …            # サーバ
```

**必要なもの：** systemd、bash 4.4 以上、Python 3.10 以上（コマンドの入口にだけ使います）の Linux。Ubuntu 22.04・24.04（x86_64）で試しています。arm64 用のファイルもハッシュで照合します。

- サーバ：`jq`・`rsync`・`bzip2`・`curl`（インストーラが入れます）と、製品の DB の道具。
- 受け口：`apache2-utils`。保存先が NFS なら `nfs-common`。
- restic 0.20.0 と rest-server 0.15.0 は、GitHub のリリースから取り、固定した SHA-256 で照合します。

### 対応している製品

| 製品 | マニフェスト | DB | 復旧 |
|---|---|---|---|
| Laravel のアプリ | [`unheardbell/examples/laravel-app.conf`](unheardbell/examples/laravel-app.conf) | MySQL、MariaDB、PostgreSQL・SQLite *（CI はまだ）* | 自動。メンテナンスモードで |
| サーバの設定 | [`unheardbell/host/products.d/system.conf`](unheardbell/host/products.d/system.conf) | — | プレビューだけ（`/etc`・cron・`/root`）。戻すのは手で |

ほかの製品は、マニフェストを 1 つ書けば足せます。[マニフェスト](#マニフェスト) を見てください。

## 使い方

```bash
sudo unheardbell run                    # 全製品を今すぐバックアップ
sudo unheardbell run laravel-app        # 1 つだけ
unheardbell status                      # JSON：製品ごとの最後のバックアップ・復旧・検証
unheardbell status --max-age 26         # 失敗中か 26 時間より古い製品があれば終了コード 2
sudo unheardbell list laravel-app       # スナップショットの一覧
sudo unheardbell restore laravel-app    # プレビュー：最新を展開して plan を出す。何も変えない
sudo unheardbell restore laravel-app 8ec90b77 --apply --expect cc3f0154f671f9ac
sudo unheardbell verify                 # restic check（データの 5%）＋最新ダンプを戻して確かめる
unheardbell products                    # 登録している製品
```

### 安全のための決まり

- **既定は読むだけ。** `status`・`list` と、`--apply` なしの `restore` は、本番を変えません。
- **復旧には一致する plan が必要。**
  - `--apply --expect <plan>` は、先に plan を計算し直します。見たものと違えば、何も書きません（終了コード 4）。
  - 何かを書く前に、今の状態を必ず `pre-restore` として取っておきます。
- **サーバは履歴を消せない。** 受け口は追加専用（削除は HTTP 403）です。各サーバは自分のリポジトリしか見えず、整理は受け口でだけ行います。
- **秘密を出さない。** `.env` の違いはキー名だけを出し、値は出しません。DB のパスワードはコマンドラインに載せません。
- **だめなら止まる。**
  - root 以外が書き込めるマニフェストや設定は、読み込みません。
  - 保存先が外れていると、rest-server も整理も起動しません。

## しくみ

```
 サーバ（web1, web2, …）              受け口                           保存先
 ─────────────────────              ──────                           ──────
 unheardbell run      ── ネット ─▶   rest-server               ── NFS ─▶  NAS の共有フォルダ
  （毎晩の timer）     （Tailscale    --append-only                       （またはローカルのディスク）
 unheardbell verify     など）       --private-repos
  （毎週の timer）                   unheardbell-prune（毎日・ローカル）
```

- **サーバごとのリポジトリ**：サーバごとに別のリポジトリと暗号化の鍵を持ちます。1 台の鍵が盗まれても、開けるのはそのサーバの分だけです。
- **NFS の保存先**：全ユーザーを 1 つのアカウントにまとめる NFS（all_squash）では、ファイルの権限が効きません。
  - そこで、マウント先を `root:restic 0750` のディレクトリの 1 つ下に置き、root と rest-server 以外がたどり着けないようにしています。
  - ほかのユーザーが入れる状態なら、セットアップのスクリプトは途中で止まります。
- **受け口の先の守り**：受け口が乗っ取られた場合や拠点ごと失った場合に備えて、次のものを足してください。
  - 保存先側のスナップショット（NAS の Btrfs スナップショットなど）
  - 別の拠点へのコピー

## 復旧

`sudo unheardbell restore <製品> <ID> --apply --expect <plan>` は、次の順に進みます。

1. スナップショットを `/var/lib/unheardbell/restore/<製品>/<ID>/` に展開し、plan を計算し直します。`--expect` と違えば、ここで止まります。
2. 今の状態を `pre-restore` として取っておきます。
3. 製品の `restore_apply` を動かし、そのあと `post_restore_check` を動かします。

Laravel の見本の `restore_apply` は、次の順です。

1. `artisan down`
2. ファイルを `rsync --delete` で戻します。`vendor/`、ログ、セッション、キャッシュ、メンテナンスの印には触りません。
3. DB を取り込みます。
4. `vendor/` がなければ `composer install`。
5. `optimize:clear`
6. `artisan up`

途中で失敗したら、メンテナンスモードのまま止まり、Discord に通知します。直前の状態は `pre-restore` に残っています。

DB は plan のハッシュに入りません。いつもスナップショットのダンプで置き換えます。

## マニフェスト

`/etc/unheardbell/products.d/<名前>.conf` に置く bash のファイルです。

```bash
PRODUCT=laravel-app                     # ファイル名と同じにする
APP_DIR=/var/www/app
BACKUP_PATHS=("$APP_DIR")
EXCLUDES=("$APP_DIR/vendor" "$APP_DIR/storage/logs/*")
pre_backup()         { frb_laravel_db_dump "$APP_DIR/.env" "$DUMP_DIR"; }
restore_apply()      { …; }                  # $1 はステージングのディレクトリ
post_restore_check() { …; }
```

マニフェストから使えるヘルパー：

| ヘルパー | すること |
|---|---|
| `frb_laravel_db_dump`、`frb_laravel_db_restore` | Laravel の `.env` を読み、MySQL/MariaDB・PostgreSQL・SQLite をダンプ、または取り込む |
| `frb_artisan <アプリ> <引数…>` | アプリのファイルの持ち主として artisan を動かす |
| `rsync_excludes_for <基点>` | `EXCLUDES` を rsync の形にする |
| `env_get <ファイル> <キー>` | `.env` の値を 1 つ読む |

マニフェストは root で動きます。ファイル・そのディレクトリ・`/etc/unheardbell` がすべて次の条件を満たすときだけ、読み込みます。

- root の持ち物である
- グループやほかの人が書き込めない
- シンボリックリンクでない

## スケジュール

インストーラは、各サーバで 2 つの timer を有効にします。

| timer | いつ | 動かすもの |
|---|---|---|
| `unheardbell.timer` | 毎日 3:30（Asia/Tokyo）、最大 30 分ずらす | `unheardbell run` |
| `unheardbell-verify.timer` | 日曜 5:00（Asia/Tokyo）、最大 30 分ずらす | `unheardbell verify` |

受け口では、`unheardbell-prune.timer` が毎日 12:00（Asia/Tokyo）に動きます。各サーバのリポジトリを整理し（日次 14・週次 8・月次 12 を残す）、検査します。時刻を変えるときは、`systemctl edit unheardbell.timer` などで `OnCalendar=` を書き換えます。

## ssh-gate（kevward と FR Security Centre 向け）

`unheardbell ssh-gate --role <read|operate>` は、[kevward の ssh-gate プロトコル v1](https://github.com/ForexRobotics/kevward/blob/main/docs/ssh-gate-protocol.md) に合わせています。

- 標準入力に 1 行の JSON（256 KiB まで）を受けて、1 行の JSON を返します。
- kevward 0.42 以降は `backup.*` をここに中継し、レポートには `unheardbell status` を使います。

| op | ロール | args | data |
|---|---|---|---|
| `backup.capabilities` | read | — | `{version, protocol, schema_version, role, ops}` |
| `backup.status` | read | — | `unheardbell status` と同じ |
| `backup.list` | read | `product` | スナップショット一覧の写し（最新 200 件） |
| `backup.run` | operate | `products?` | `{job_id}` |
| `backup.verify` | operate | — | `{job_id}` |
| `backup.restore.preview` | operate | `product`, `snapshot?` | `{job_id}`。ジョブの `result` が plan |
| `backup.restore.apply` | operate | `product`, `snapshot`, `expect` | `{job_id}`。plan が古ければ `code: "conflict"` で失敗 |
| `backup.job.get` | operate | `id` | `{id, kind, product, state, exit_code, code, result, log_tail, …}` |

- **read**：どのユーザーでも動きます。状態の写しを読むだけで、リポジトリの鍵には触れません。
- **operate**：root でないと `forbidden` です。
- 時間のかかる操作は、systemd の一時ユニット（`unheardbell-job-<id>`）で動きます。

## 制約

- 表示とコードのコメントは、今は日本語だけです。英語は予定しています。
- 通しテストは MySQL/MariaDB だけです。PostgreSQL と SQLite は、まだ CI で試していません。
- truthgate でロックダウンしているサーバでは、復旧の前に窓を要求する部分がまだありません。そのため、止められることがあります。
- 1 台のサーバの送り先は、受け口 1 つです。複製は保存先の機能に任せています。

## 製品を足す

マニフェストを 1 つ書いてください。[マニフェスト](#マニフェスト)、見本、[CONTRIBUTING.md](CONTRIBUTING.md) を見てください。

## セキュリティ

アンハードベルの脆弱性を見つけたら、非公開で知らせてください。方法は [SECURITY.md](SECURITY.md) にあります。セキュリティの問題は、公開の issue には書かないでください。

## 人が決め、AI が作る

[kevward](https://github.com/ForexRobotics/kevward) と同じく、アンハードベルは「人が方向と判断を決め、実装の多くを AI と一緒に作る」プロジェクトです。人が目標と判断を決めてすべての変更を見て、実装の多くを AI アシスタントが担っています。設計と実装は、**Claude**（Anthropic の AI アシスタント）とのペアプログラミングで行いました。

これは Anthropic の推薦や公式のプロジェクトではありません。設計の判断とコードの責任は、すべてメンテナにあります。AI が作ったものも含めて、すべての変更は人のレビューと CI を通ってからマージします。

## アンハードベルを支える

いちばんの支えは**貢献**です。

- ほかの製品のマニフェストを書く
- 自分のサーバで使ってみて、うまくいかなかったことを知らせる
- ドキュメントをよくする

詳しくは [CONTRIBUTING.md](CONTRIBUTING.md) を見てください。スターや紹介も、守れる人に届くための大きな助けになります。

## ライセンス

AGPL-3.0-or-later。[LICENSE](LICENSE) を見てください。

アンハードベルは、ネットワーク越しにも及ぶ強いコピーレフトです。改変した版をサービスとして動かす場合は、そのサービスの利用者にソースを提供する必要があります（AGPL §13）。Copyright © 2026 Forex Robotics Co., Ltd.（Forex Robotics 株式会社）。

貢献は [CLA](CLA.md) のもとで受け付けています。これにより、メンテナが選べば、将来ライセンスを変えられます（[CONTRIBUTING.md](CONTRIBUTING.md) を参照）。
