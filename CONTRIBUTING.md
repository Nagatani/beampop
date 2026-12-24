# コントリビューションガイド

不具合報告・機能提案・プルリクエストを歓迎します。

## Issue

- 不具合や要望は [Issue](https://github.com/Nagatani/beampop/issues/new/choose) からお知らせください。
- 脆弱性は公開 Issue に書かず、[セキュリティポリシー](SECURITY.md) の手順で報告してください。

## プルリクエスト

`main` への直接 push はできません。ブランチを作成して PR を送ってください。CI がすべて成功するとマージできます。

開発環境の準備は [ビルド・リリース手順](docs/build-and-release.md) を参照してください。PR の前に、変更した部分のチェックを手元で実行してください。

```bash
# Elixir サーバー
cd server
mix format --check-formatted
MIX_ENV=test mix compile --warnings-as-errors
mix test

# Tauri デスクトップアプリ
cd desktop/src-tauri
cargo fmt --check
cargo clippy --all-targets
cargo test --lib
```

### GitHub Actions を変更する場合

- サードパーティを含むすべての Action は、コミット SHA で固定してください（例: `actions/checkout@<SHA> # v7.0.1`）。更新は Dependabot が行います。
- 許可済み以外の Action を追加するには、リポジトリの Settings → Actions で許可リストへの追加が必要です。
