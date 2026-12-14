# BeamPop

講義中のPC画面（スライドやブラウザ等）の最前面に、学生のスマートフォンから送られたリアクション絵文字をリアルタイムに透過オーバーレイ表示するデスクトップアプリです。

クラウドサーバーは一切使わず、**講師用PC1台の中で「Elixir製の軽量Web/WebSocketサーバー（Bandit + Plug + WebSockAdapter + GenServer）」と「Tauri v2製の透過デスクトップアプリ」が連携し、同じLAN（Wi-Fi）内の学生スマホからブラウザで直接アクセスできるオールインワン構成**になっています。

本番ビルド（`.app` / `.dmg` / `.exe`）には `mix release` で生成した Erlang/OTP ランタイム同梱のサーバーがバンドルされるため、**配布先のPCに Elixir や Erlang がインストールされていなくても単体で動作**します。

---

## アーキテクチャ

```text
[学生のスマホ (ブラウザ)]
   │  HTTP GET /           (スマホ最適化リアクションUI)
   │  WS   /ws/student     ({"type": "reaction", "emoji": "👏"})
   ▼
[Elixir サーバー (0.0.0.0:4000)]  ← Tauri が起動・終了を自動管理
   │  Bandit + Plug + WebSockAdapter + GenServer (インメモリ接続管理)
   │  GET  /api/info       (LAN内IPv4アドレス・接続URL・接続人数)
   │  WS   /ws/host        (リアクション & 参加人数を配信)
   ▼
[Tauri v2 透過オーバーレイ (BeamPop)]
   ・背景完全透過 / 枠なし / 常に最前面 / クリックスルー
   ・画面隅にQRコード＆接続人数HUD（Ctrl + Option + Cmd + H / Ctrl + Alt + Shift + H で表示切替）
```

---

## ディレクトリ構成

```text
beampop/
├── README.md
├── .github/workflows/
│   ├── ci.yml                    # PR / main 向けテスト・静的チェック
│   └── release.yml               # macOS (.dmg) / Windows (.exe) 自動ビルド・リリース
├── scripts/
│   ├── build-macos.sh            # macOS 向け .app / .dmg ワンコマンドビルド
│   ├── build-windows.ps1         # Windows 向け .exe / NSIS / MSI ワンコマンドビルド
│   ├── release.sh                # バージョン更新・タグ作成・プッシュ
│   └── release_assets.py         # リリースノート・latest.json 生成（release.yml から実行）
├── server/                       # Elixir アプリケーション (Phoenix 不使用)
│   ├── config/config.exs         # テスト環境用設定（実ポート非使用・ログは一時ディレクトリ）
│   ├── lib/
│   │   ├── beampop.ex
│   │   └── beampop/
│   │       ├── application.ex    # Supervisor & Bandit 起動 (0.0.0.0:4000)
│   │       ├── ip_resolver.ex    # LAN内IPv4アドレス自動取得
│   │       ├── parent_watchdog.ex # 親プロセス (Tauri) 終了時にサーバーを自動停止
│   │       ├── room_server.ex    # GenServer による接続管理・ブロードキャスト
│   │       ├── ws_handler.ex     # WebSocket ハンドラ (/ws/host, /ws/student)
│   │       └── router.ex         # Plug.Router (HTML配信・API・WSアップグレード・アクセス制限)
│   ├── priv/static/
│   │   └── student.html          # 学生用スマホコントローラー画面
│   ├── rel/env.sh.eex            # リリース起動時のファイルディスクリプタ上限調整
│   ├── test/
│   └── mix.exs
└── desktop/                      # Tauri v2 デスクトップアプリ (BeamPop)
    ├── package.json
    ├── src/
    │   ├── index.html            # 講師用透過オーバーレイ画面
    │   ├── styles.css            # 透過・絵文字アニメーション・HUDスタイル
    │   ├── qrcode.js             # オフライン対応・依存ゼロのQRコード生成 (SVG)
    │   ├── settings-store.js     # 設定の既定値・検証・localStorage 保存
    │   ├── overlay.js            # リアクションの浮遊表示（表示スタイル別アニメーション）
    │   └── main.js               # WebSocket受信・QR描画・設定/ログ画面・ショートカット制御
    └── src-tauri/
        ├── Cargo.toml
        ├── tauri.conf.json       # productName: "BeamPop" / 透過・枠なし・最前面・バンドル設定
        ├── capabilities/
        │   └── default.json      # Tauri v2 権限設定
        ├── icons/                # macOS / Windows 向けアイコン (.png / .ico)
        ├── resources/server/     # 本番ビルド時に Elixir mix release が配置される領域
        └── src/
            ├── main.rs
            ├── lib.rs            # モジュール構成・ウィンドウ初期化・run()
            ├── server.rs         # Elixir サーバーの起動・監視・自動再起動・停止
            ├── commands.rs       # フロントエンドから呼ぶ Tauri コマンド
            ├── menu.rs           # メニューバー・トレイメニュー
            ├── shortcuts.rs      # グローバルショートカット
            ├── monitors.rs       # マルチディスプレイ・最前面表示
            ├── app_log.rs        # システム実行ログ
            └── paths.rs          # ログ等の保存先パス
```

---

## 開発起動方法

### 1. Elixir サーバー単体での起動

```bash
cd server
mix deps.get
mix test
mix run --no-halt
```

- ブラウザで `http://localhost:4000` を開くと学生用リアクション画面が表示されます。
- `http://localhost:4000/api/info` で LAN IP・アクセス URL・接続人数 JSON を確認できます。
- ポート変更: `BEAMPOP_PORT=4001 mix run --no-halt`（デフォルト `4000`。すでに使用中の場合は `4001`, `4002`... へ自動的にフォールバックして起動します。デスクトップアプリから起動された場合は、アプリ側が選んだポートをそのまま使用します）。

### 2. Tauri デスクトップアプリの開発起動

```bash
cd desktop
npm install
npm run dev
```

---

## 本番ビルド手順（macOS `.app` / `.dmg` ・ Windows `.exe`）

> **重要:** Elixir の `mix release` はターゲット OS の Erlang ランタイム（ERTS）を同梱するため、**macOS 用は macOS 上で、Windows 用は Windows 上（または下記の GitHub Actions）でビルドする**必要があります。

### macOS 向けビルド（`.app` / `.dmg`）

#### 前提環境（macOS）
- Xcode Command Line Tools (`xcode-select --install`)
- Elixir 1.16+ / Erlang OTP
- Rust / Cargo
- Node.js 18+ / npm

#### ビルド実行（ワンコマンド）

```bash
./scripts/build-macos.sh
```

スクリプト内部で以下を自動実行します：
1. `server/` で `MIX_ENV=prod mix release --overwrite` を実行
2. 生成されたスタンドアロンサーバーを `desktop/src-tauri/resources/server/` へコピー
3. `desktop/` で `npm run build`（`tauri build`）を実行

#### 出力先
- アプリ本体: `desktop/src-tauri/target/release/bundle/macos/BeamPop.app`
- 配布用ディスクイメージ: `desktop/src-tauri/target/release/bundle/dmg/BeamPop_<version>_aarch64.dmg`（Intel Mac でビルドした場合は `x64`。GitHub Actions のリリースは Apple Silicon 版のみ）

> **補足（未署名アプリの初回起動）:** Apple Developer 証明書で署名していない `.app` を他の Mac へコピーした場合、初回起動時に Gatekeeper の警告が出ます。右クリック →「開く」または `xattr -cr /Applications/BeamPop.app` で起動できます。

---

### Windows 向けビルド（`.exe` / インストーラー）

#### 前提環境（Windows 10 / 11）
- [Microsoft C++ Build Tools](https://visualstudio.microsoft.com/visual-cpp-build-tools/)（「C++ によるデスクトップ開発」ワークロード）
- [WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/)（Windows 11 には標準搭載）
- Elixir 1.16+ / Erlang OTP（[公式インストーラー](https://elixir-lang.org/install.html#windows)）
- Rust / Cargo（[rustup](https://rustup.rs/)）
- Node.js 18+ / npm

#### ビルド実行（PowerShell）

```powershell
.\scripts\build-windows.ps1
```

スクリプト内部で以下を自動実行します：
1. `server/` で `MIX_ENV=prod mix release --overwrite` を実行（`beampop.bat` と Windows 用 ERTS を生成）
2. `desktop\src-tauri\resources\server\` へコピー
3. `desktop/` で `npm run build`（`tauri build`）を実行

#### 出力先
- NSIS インストーラー（`.exe`、配布に最も推奨）: `desktop\src-tauri\target\release\bundle\nsis\BeamPop_<version>_x64-setup.exe`
- MSI インストーラー（`.msi`）: `desktop\src-tauri\target\release\bundle\msi\BeamPop_<version>_x64_en-US.msi`
- 実行バイナリ単体: `desktop\src-tauri\target\release\beampop.exe`（単体配布する場合は同一フォルダに `resources\server\` を同梱してください。通常は **NSIS `.exe` インストーラー** の利用を推奨します）

---

### macOS から Windows 用 `.exe` をビルド・GitHub Releases 公開＆自動アップデート

同梱の [`.github/workflows/release.yml`](.github/workflows/release.yml) により、GitHub Actions 上で macOS（`.dmg`）と Windows（`.exe` / `.msi`）を自動ビルドし、**`v*` タグの push 時に GitHub Release を自動作成してアプリ内ソフトウェアアップデート用の `latest.json` も公開**できます。

#### 1. 初回のみ：アップデート署名鍵のセットアップ

Tauri の自動アップデートは改ざん防止のために公開鍵・秘密鍵による署名を使用します。

```bash
cd desktop
npx tauri signer generate -w ~/.tauri/beampop.key
```

1. 出力された **公開鍵（`.pub` の内容）** を [`desktop/src-tauri/tauri.conf.json`](desktop/src-tauri/tauri.conf.json) の `plugins.updater.pubkey` に貼り付けます。
2. 出力された **秘密鍵（`~/.tauri/beampop.key` の中身全文）** と設定したパスワードを、GitHub リポジトリの **Settings → Secrets and variables → Actions** に登録します：
   - `TAURI_SIGNING_PRIVATE_KEY`: 秘密鍵の内容
   - `TAURI_SIGNING_PRIVATE_KEY_PASSWORD`: パスワード（空なら不要）

> 秘密鍵が未登録でも手動実行（`workflow_dispatch`）やタグ push 時の通常ビルド（`.dmg` / `.exe` / `.msi`）は問題なく完了します。通常の `main` ブランチへの push ではビルドは実行されません。

#### 2. 新バージョンをリリースする手順

`main` ブランチ保護（PR 経由マージ必須）に対応した [`scripts/release.sh`](scripts/release.sh) でリリースできます：

```bash
# 事前確認（変更なし）
./scripts/release.sh patch --dry-run

# パターンA：PR作成 → CI完了待ち → 自動マージ → タグpush まで一括実行
./scripts/release.sh patch --merge    # 例: 0.2.2 -> 0.2.3
./scripts/release.sh minor --merge    # 例: 0.2.2 -> 0.3.0
./scripts/release.sh major --merge    # 例: 0.2.2 -> 1.0.0

# パターンB：PR作成とタグpushを分けて実行
./scripts/release.sh patch            # release/vX.Y.Z ブランチとPRを作成
# GitHub 上で PR をマージしたあと：
./scripts/release.sh --tag            # 最新の origin/main にタグを打って push

# 既存タグを最新の origin/main に付け直して再リリース（main へは push しない）
./scripts/release.sh --retag
```

> プッシュせずにローカルでブランチ・コミット作成だけ行いたい場合は `--no-push` を付けて実行してください。

タグが push されると、GitHub Actions が macOS / Windows インストーラーと署名ファイル・`latest.json` を自動ビルドして GitHub Release を公開します。既存ユーザーは BeamPop のメニュー（**「アップデートを確認...」**）または設定画面の **「ソフトウェアアップデート」** からワンクリックで最新版へ更新できます。

---

## ショートカット・操作方法

| 操作 | ショートカット | 説明 |
| --- | --- | --- |
| QRコードパネル表示切替 | `Ctrl + Option + Cmd + H`（macOS） / `Ctrl + Alt + Shift + H`（Windows） | クリックスルー状態のまま、右上のQRコード＆接続人数パネルを表示/非表示にします |
| 設定画面を開く／閉じる | `Ctrl + Option + Cmd + S`（macOS） / `Ctrl + Alt + Shift + S`（Windows） | 設定モーダルを開きます（開いている間はクリックスルーが自動解除され、**表示ディスプレイ切替**・絵文字・カスタム画像・テキストスタンプ・自由テキスト送信を編集できます。`Esc` でも閉じます） |
| ログ一覧を開く／閉じる | `Ctrl + Option + Cmd + L`（macOS） / `Ctrl + Alt + Shift + L`（Windows） | セッションログ一覧・CSVエクスポート画面を開きます |
| アプリ終了 | `Cmd + Q`（macOS） / `Alt + F4`（Windows） | オーバーレイと Elixir サーバーを両方終了します |

> ショートカットは BeamPop の起動中、システム全体で有効になります。PowerPoint / Keynote などの `Cmd + Shift + S`（別名で保存）と衝突しないよう、修飾キーを3つ組み合わせています。

### PowerPoint / Keynote 発表者モード（マルチディスプレイ）およびメニューからの操作

ショートカットキーのほか、以下のメニューからも **表示ディスプレイの切り替え・設定画面を開く・ログ一覧を開く・HUD表示切替・終了** が行えます：

- **macOS:** 画面上部のメニューバー（`BeamPop` / `表示` → `表示ディスプレイ`）またはメニューバー右上の **BeamPop トレイアイコン**
- **Windows:** タスクバー右下（通知領域）の **BeamPop アイコンを右クリック**（または左クリック）

#### 発表者モードでの手順
1. プロジェクターや外部モニターを接続した状態で BeamPop を起動します（起動後に接続した場合はメニューの **「ディスプレイを再検出」** を実行）。
2. メニュー（または `Ctrl + Option + Cmd + S` / `Ctrl + Alt + Shift + S` の設定画面）の **表示ディスプレイ** からスライドが映る外部ディスプレイを選択します。
3. PowerPoint / Keynote の発表者モード（スライドショー）を開始します。macOS では `NSScreen` ネイティブ座標と最前面レベル（`NSScreenSaverWindowLevel` + `FullScreenAuxiliary`）で描画されるため、Retina／非Retina が混在する環境でもスライドショーの上へ正確にオーバーレイ表示されます。

---

## エンドポイント仕様

「講師専用」のエンドポイントは、講師 PC 自身（ループバック）から、かつ Tauri の WebView または localhost の Origin からのアクセスのみ受け付けます。LAN 内の学生端末や、講師 PC のブラウザで開いた外部サイトからは `403` になります。

| Method / Protocol | Path | アクセス | 説明 |
| --- | --- | --- | --- |
| `GET` | `/` | 全員 | 学生用コントローラー HTML (`student.html`) を配信 |
| `GET` | `/api/health` | 全員 | ヘルスチェック (`{"status":"ok"}`) |
| `WS` | `/ws/student` | 全員 | 学生からのリアクション送信 (`{"type":"reaction","id":"..."}`) および自由テキスト送信 (`{"type":"text","text":"..."}`)。接続ごとにレート制限あり |
| `GET` | `/api/info` | 講師専用 | `ip`, `port`, `url`, `ws_host_url`, `student_count`, `host_count` を JSON 返却 |
| `GET` / `POST` | `/api/config` | 講師専用 | リアクション一覧（絵文字・画像・テキスト）および自由テキスト許可設定の取得・更新（更新時は全クライアントへ即時ブロードキャスト） |
| `GET` / `DELETE` | `/api/logs` | 講師専用 | セッションログ（IP 付き）の取得・画面上ログのクリア |
| `GET` | `/api/logs/csv` | 講師専用 | セッションログの CSV エクスポート |
| `WS` | `/ws/host` | 講師専用 | 講師オーバーレイへのリアクション・テキスト・参加人数 (`{"type":"stats","student_count":N}`)・設定の配信 |

---

## トラブルシューティング

- **サーバーが起動しない／QRコードが「起動中...」のまま表示されない場合:**
  - 設定画面（`Ctrl + Option + Cmd + S` / `Ctrl + Alt + Shift + S`）の **「システム」タブ**（またはトレイ／メニューバーの **「システム実行ログを開く...」**）を開くと、サーバー探索パス・起動コマンド・`stdout` / `stderr` のエラー詳細を確認でき、ログのコピーや **「サーバー再起動」** も行えます。
  - 実行ログは `Documents/BeamPop/logs/app-runtime.log` にも自動保存されます。
  - サーバーが予期せず終了した場合は自動で再起動します（60 秒以内に 3 回まで）。それでも落ち続ける場合は自動再起動を止め、HUD に「サーバー未接続」と表示します。システムタブのログで原因を確認してから「サーバー再起動」を押してください。
- **QR コードの URL がスマホから開けない（Wi-Fi 以外のアドレスが表示される）場合:**
  - LAN IP は物理アダプタ（Wi-Fi / 有線）を優先し、Hyper-V・WSL・VirtualBox・Docker・VPN などの仮想アダプタは後回しにして選びます。それでも違うアドレスが出る場合は、使っていない仮想アダプタや VPN を一時的に無効にしてください。
- **スマホから接続できない場合:**
  - 講師 PC と学生スマホが同じ Wi-Fi（LAN）に接続されているか確認してください（大学 Wi-Fi 等で AP アイソレーションが有効な場合は、テザリングやモバイルルーター経由で利用してください）。
  - macOS / Windows のファイアウォールでポート `4000`（または `BeamPop`）のプライベートネットワーク通信を許可してください。
- **グローバルショートカット (`Ctrl + Option + Cmd + H`) が効かない場合（macOS）:**
  - 「システム設定」→「プライバシーとセキュリティ」→「アクセシビリティ」で BeamPop を許可してください。
