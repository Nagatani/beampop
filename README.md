# BeamPop

![BeamPop の使用イメージ](docs/assets/beampop-demo.svg)

講義中の PC 画面（スライドやブラウザ等）の最前面に、学生のスマートフォンから送られたリアクション絵文字・画像・コメントをリアルタイムに透過オーバーレイ表示するデスクトップアプリです。

クラウドサーバーは不要で、講師用 PC 1 台の中で Elixir サーバーと Tauri v2 透過アプリが完結します。
同じ LAN（Wi-Fi）内の学生スマホからブラウザで QR コードを読み取るだけで参加できます。
本番ビルド（`.dmg` / `.exe`）には Erlang/OTP ランタイムが同梱されるため、配布先 PC に Elixir が入っていなくても単体で動作します。

## 主な特徴

- 透過・最前面・クリックスルー: スライド操作を妨げず、PowerPoint / Keynote の発表者モード（マルチディスプレイ）上にも表示可能
- リアルタイムカスタマイズ: 絵文字・カスタム画像・テキストスタンプ・自由コメント送信を講師画面から即時変更
- セッションログ＆自動復旧: リアクション／コメントの CSV 自動保存、サーバークラッシュ時の自動再起動、ポート競合時の自動フォールバック
- GitHub Releases 自動アップデート: アプリ内メニューからワンクリックで最新版へ更新可能

## ダウンロード

[GitHub Releases](https://github.com/Nagatani/beampop/releases/latest) から OS 向けのインストーラーをダウンロードしてください。

- macOS (Apple Silicon): `BeamPop_<version>_aarch64.dmg`
- Windows (64bit): `BeamPop_<version>_x64-setup.exe`（推奨）または `.msi`

> 初回起動時に未署名アプリの警告が出た場合の対処は [使い方・トラブルシューティング](docs/usage.md) を参照してください。

## 基本ショートカット

| 操作 | macOS | Windows |
| --- | --- | --- |
| QR コードパネル (HUD) 切替 | `Ctrl + Option + Cmd + H` | `Ctrl + Alt + Shift + H` |
| 設定画面を開く／閉じる | `Ctrl + Option + Cmd + S` | `Ctrl + Alt + Shift + S` |
| ログ一覧を開く／閉じる | `Ctrl + Option + Cmd + L` | `Ctrl + Alt + Shift + L` |
| アプリ終了 | `Cmd + Q` | `Alt + F4` |

macOS メニューバーおよびタスクバー通知領域（トレイアイコン）からも同じ操作やディスプレイ切替が行えます。

## 開発クイックスタート

```bash
# 1. Elixir サーバーの依存取得・テスト
cd server && mix deps.get && mix test

# 2. Tauri デスクトップアプリの開発起動（サーバーも自動起動します）
cd ../desktop && npm install && npm run dev
```

## ドキュメント

- [使い方・発表者モード・トラブルシューティング](docs/usage.md) — メニュー操作、マルチディスプレイ、初回起動警告の解除、接続トラブル対処
- [アーキテクチャ・API 仕様](docs/architecture.md) — システム構成、ディレクトリ構成、HTTP / WebSocket エンドポイント、アクセス制限
- [ビルド・リリース・自動アップデート手順](docs/build-and-release.md) — macOS / Windows 本番ビルド、署名鍵設定、`scripts/release.sh` によるリリース手順

## コントリビューション・脆弱性の報告

- 不具合報告や PR の送り方は [CONTRIBUTING.md](CONTRIBUTING.md) を参照してください。
- 脆弱性は公開 Issue に書かず、[SECURITY.md](SECURITY.md) の手順で非公開で報告してください。

## ライセンス

[LICENSE](LICENSE) を参照してください。
