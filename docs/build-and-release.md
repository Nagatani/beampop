# 開発・ビルド・リリース手順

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

#### 前提環境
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

## GitHub Actions リリース＆自動アップデート

同梱の [`.github/workflows/release.yml`](../.github/workflows/release.yml) により、GitHub Actions 上で macOS（`.dmg`）と Windows（`.exe` / `.msi`）を自動ビルドし、**`v*` タグの push 時に GitHub Release を自動作成してアプリ内ソフトウェアアップデート用の `latest.json` も公開**できます。

### 1. 初回のみ：アップデート署名鍵のセットアップ

Tauri の自動アップデートは改ざん防止のために公開鍵・秘密鍵による署名を使用します。

```bash
cd desktop
npx tauri signer generate -w ~/.tauri/beampop.key
```

1. 出力された **公開鍵（`.pub` の内容）** を [`desktop/src-tauri/tauri.conf.json`](../desktop/src-tauri/tauri.conf.json) の `plugins.updater.pubkey` に貼り付けます。
2. 出力された **秘密鍵（`~/.tauri/beampop.key` の中身全文）** と設定したパスワードを、GitHub リポジトリの **Settings → Secrets and variables → Actions** に登録します：
   - `TAURI_SIGNING_PRIVATE_KEY`: 秘密鍵の内容
   - `TAURI_SIGNING_PRIVATE_KEY_PASSWORD`: パスワード（空なら不要）

> 秘密鍵が未登録でも手動実行（`workflow_dispatch`）やタグ push 時の通常ビルド（`.dmg` / `.exe` / `.msi`）は問題なく完了します。通常の `main` ブランチへの push ではリリースビルドは実行されません（軽量な [`ci.yml`](../.github/workflows/ci.yml) のみ実行されます）。

### 2. 新バージョンをリリースする手順

`main` ブランチ保護（PR 経由マージ必須）に対応した [`scripts/release.sh`](../scripts/release.sh) でリリースできます：

```bash
# 事前確認（変更なし）
./scripts/release.sh patch --dry-run

# パターンA：PR作成 → CI完了待ち → 自動マージ → タグpush まで一括実行
./scripts/release.sh patch --merge    # 例: 0.2.3 -> 0.2.4
./scripts/release.sh minor --merge    # 例: 0.2.3 -> 0.3.0
./scripts/release.sh major --merge    # 例: 0.2.3 -> 1.0.0

# パターンB：PR作成とタグpushを分けて実行
./scripts/release.sh patch            # release/vX.Y.Z ブランチとPRを作成
# GitHub 上で PR をマージしたあと：
./scripts/release.sh --tag            # 最新の origin/main にタグを打って push

# 既存タグを最新の origin/main に付け直して再リリース（main へは push しない）
./scripts/release.sh --retag
```

> `v*` タグはルールセットで保護されており、作成・付け直し・削除ができるのはリポジトリ管理者だけです。

> プッシュせずにローカルでブランチ・コミット作成だけ行いたい場合は `--no-push` を付けて実行してください。

タグが push されると、GitHub Actions が macOS / Windows インストーラーと署名ファイル・`latest.json` を自動ビルドして GitHub Release を公開します。既存ユーザーは BeamPop のメニュー（**「アップデートを確認...」**）または設定画面の **「ソフトウェアアップデート」** からワンクリックで最新版へ更新できます。
