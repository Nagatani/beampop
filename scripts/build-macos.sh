#!/usr/bin/env bash
set -euo pipefail

# Builds standalone BeamPop.app and .dmg for macOS (includes bundled Elixir release).

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_DIR="${ROOT_DIR}/server"
DESKTOP_DIR="${ROOT_DIR}/desktop"
RESOURCES_SERVER_DIR="${DESKTOP_DIR}/src-tauri/resources/server"

echo "==> [1/3] Building Elixir production release (MIX_ENV=prod)..."
cd "${SERVER_DIR}"
MIX_ENV=prod mix deps.get --only prod
MIX_ENV=prod mix release --overwrite
# Prevent macOS Spotlight from indexing Erlang *.app metadata files under _build
touch "${SERVER_DIR}/_build/.metadata_never_index"

echo "==> [2/3] Copying Elixir release into Tauri bundle resources..."
rm -rf "${RESOURCES_SERVER_DIR}"
mkdir -p "${RESOURCES_SERVER_DIR}"
cp -R "${SERVER_DIR}/_build/prod/rel/beampop/." "${RESOURCES_SERVER_DIR}/"
# Prevent macOS Spotlight from indexing bundled Erlang *.app files (e.g. telemetry.app) inside BeamPop.app
touch "${RESOURCES_SERVER_DIR}/.metadata_never_index"

echo "==> [3/3] Building Tauri macOS bundle (.app / .dmg)..."
cd "${DESKTOP_DIR}"
mkdir -p "${DESKTOP_DIR}/src-tauri/target"
touch "${DESKTOP_DIR}/src-tauri/target/.metadata_never_index"
if [ ! -d "node_modules" ]; then
  npm install
fi
if [ -n "${TAURI_SIGNING_PRIVATE_KEY:-}" ]; then
  echo "==> Signing key detected: building with updater artifacts (.app.tar.gz + .sig)..."
  npm run build -- --config src-tauri/tauri.updater.conf.json
else
  npm run build
fi

echo ""
echo "==> Build complete!"
echo "    .app: ${DESKTOP_DIR}/src-tauri/target/release/bundle/macos/BeamPop.app"
echo "    .dmg: ${DESKTOP_DIR}/src-tauri/target/release/bundle/dmg/"
