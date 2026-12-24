# アーキテクチャ・API 仕様

## システム構成

```text
[学生のスマホ (ブラウザ)]
   │  HTTP GET /           (スマホ最適化リアクションUI)
   │  WS   /ws/student     ({"type": "reaction", "id": "..."} / {"type": "text", "text": "..."})
   ▼
[Elixir サーバー (0.0.0.0:4000)]  ← Tauri が起動・監視・自動再起動・終了を管理
   │  Bandit + Plug + WebSockAdapter + GenServer + ETS RateLimiter
   │  GET  /api/info       (LAN内IPv4アドレス・接続URL・接続人数)
   │  WS   /ws/host        (リアクション・コメント・参加人数・設定を配信)
   ▼
[Tauri v2 透過オーバーレイ (BeamPop)]
   ・背景完全透過 / 枠なし / 常に最前面 / クリックスルー
   ・画面隅にQRコード＆接続人数HUD（設定・ログ・システム診断モーダル内蔵）
```

---

## ディレクトリ構成

```text
beampop/
├── README.md
├── CONTRIBUTING.md              # 開発参加・PR の手順
├── SECURITY.md                  # 脆弱性の報告方法・セキュリティ上の前提
├── docs/
│   ├── usage.md                  # 使い方・発表者モード・トラブルシューティング
│   ├── architecture.md           # アーキテクチャ・ディレクトリ構成・API仕様（本ファイル）
│   └── build-and-release.md      # 開発起動・本番ビルド・リリース・自動アップデート手順
├── .github/
│   ├── dependabot.yml            # 依存パッケージ週次更新設定
│   ├── ISSUE_TEMPLATE/           # 不具合報告・機能提案フォーム
│   ├── PULL_REQUEST_TEMPLATE.md  # PR テンプレート
│   └── workflows/
│       ├── ci.yml                # PR / main 向けテスト・静的チェック
│       └── release.yml           # macOS (.dmg) / Windows (.exe) 自動ビルド・リリース
├── scripts/
│   ├── build-macos.sh            # macOS 向け .app / .dmg ワンコマンドビルド
│   ├── build-windows.ps1         # Windows 向け .exe / NSIS / MSI ワンコマンドビルド
│   ├── release.sh                # バージョン更新PR・タグ作成・プッシュ
│   └── release_assets.py         # リリースノート・latest.json 生成（release.yml から実行）
├── server/                       # Elixir アプリケーション (Phoenix 不使用)
│   ├── config/config.exs         # テスト環境用設定（実ポート非使用・ログは一時ディレクトリ）
│   ├── lib/
│   │   ├── beampop.ex
│   │   └── beampop/
│   │       ├── application.ex    # Supervisor & Bandit 起動 (0.0.0.0:4000)
│   │       ├── ip_resolver.ex    # LAN内IPv4アドレス自動取得（仮想NIC回避）
│   │       ├── parent_watchdog.ex # 親プロセス (Tauri) 終了時にサーバーを自動停止
│   │       ├── rate_limiter.ex   # IP単位 ETS トークンバケットによるレート制限
│   │       ├── room_server.ex    # GenServer による接続管理・ブロードキャスト・CSVログ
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
    │   ├── styles.css            # 透過・アニメーション・HUD・設定モーダルスタイル
    │   ├── qrcode.js             # オフライン対応・依存ゼロのQRコード生成 (SVG)
    │   ├── settings-store.js     # 設定の既定値・検証・localStorage 保存
    │   ├── overlay.js            # リアクションの浮遊表示（6種類の表示スタイル）
    │   └── main.js               # WebSocket受信・QR描画・設定/ログ画面・ショートカット制御
    └── src-tauri/
        ├── Cargo.toml
        ├── tauri.conf.json       # productName: "BeamPop" / 透過・枠なし・最前面・CSP・バンドル設定
        ├── tauri.updater.conf.json # 署名付きアップデータ成果物生成用オーバーライド設定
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
            ├── app_log.rs        # システム実行ログ（ローテーション対応）
            └── paths.rs          # ログ等の保存先パス
```

---

## エンドポイント仕様とセキュリティ

「講師専用」のエンドポイントは、講師 PC 自身（ループバック）から、かつ Tauri の WebView または localhost の Origin からのアクセスのみ受け付けます。LAN 内の学生端末や、講師 PC のブラウザで開いた外部サイトからは `403` になります。

| Method / Protocol | Path | アクセス | 説明 |
| --- | --- | --- | --- |
| `GET` | `/` | 全員 | 学生用コントローラー HTML (`student.html`) を配信 |
| `GET` | `/api/health` | 全員 | ヘルスチェック (`{"status":"ok"}`) |
| `WS` | `/ws/student` | 全員 | 学生からのリアクション送信 (`{"type":"reaction","id":"..."}`) および自由テキスト送信 (`{"type":"text","text":"..."}`)。IP 単位のレート制限・フレームサイズ上限（16 KB）あり |
| `GET` | `/api/info` | 講師専用 | `ip`, `port`, `url`, `ws_host_url`, `student_count`, `host_count` を JSON 返却 |
| `GET` / `POST` | `/api/config` | 講師専用 | リアクション一覧（絵文字・画像・テキスト）および自由テキスト許可設定の取得・更新（更新時は全クライアントへ即時ブロードキャスト） |
| `GET` / `DELETE` | `/api/logs` | 講師専用 | セッションログ（IP 付き）の取得・画面上ログのクリア |
| `GET` | `/api/logs/csv` | 講師専用 | セッションログの CSV エクスポート（数式インジェクション対策済み） |
| `WS` | `/ws/host` | 講師専用 | 講師オーバーレイへのリアクション・テキスト・参加人数 (`{"type":"stats","student_count":N}`)・設定の配信 |
