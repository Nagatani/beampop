#!/usr/bin/env bash
set -euo pipefail

# BeamPop Release Script
# Supports SemVer bumps (patch / minor / major), explicit versions, and --retag.
# Updates version across Cargo.toml, Cargo.lock, tauri.conf.json, package.json, and mix.exs,
# then creates a release commit, annotated git tag (vX.Y.Z), and pushes to origin.
#
# Usage:
#   ./scripts/release.sh patch              # 0.2.0 -> 0.2.1
#   ./scripts/release.sh minor              # 0.2.0 -> 0.3.0
#   ./scripts/release.sh major              # 0.2.0 -> 1.0.0
#   ./scripts/release.sh 0.2.1              # explicit version
#   ./scripts/release.sh --retag            # re-apply current version tag to HEAD and force-push
#   ./scripts/release.sh 0.2.0 --retag      # re-apply specific tag to HEAD and force-push

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT_DIR}"

DRY_RUN=false
NO_PUSH=false
RETAG=false
BUMP_KIND=""
RAW_VERSION=""

usage() {
  cat <<'EOF'
Usage: ./scripts/release.sh [patch|minor|major|<version>] [options]

Version specifiers:
  patch, --patch    Bump patch version (e.g. 0.2.0 -> 0.2.1)
  minor, --minor    Bump minor version (e.g. 0.2.0 -> 0.3.0)
  major, --major    Bump major version (e.g. 0.2.0 -> 1.0.0)
  <version>         Explicit SemVer version (e.g. 0.2.1 or v0.2.1)

Options:
  --retag           Force-update an existing tag to current HEAD (defaults to current version if omitted)
  --no-push         Commit and create tag locally without pushing to origin
  --dry-run         Show planned changes without modifying files or git state
  -h, --help        Show this help message

Examples:
  ./scripts/release.sh patch
  ./scripts/release.sh minor --dry-run
  ./scripts/release.sh major --no-push
  ./scripts/release.sh --retag
  ./scripts/release.sh 0.2.0 --retag
EOF
}

for arg in "$@"; do
  case "${arg}" in
    patch|--patch)
      BUMP_KIND="patch"
      ;;
    minor|--minor)
      BUMP_KIND="minor"
      ;;
    major|--major)
      BUMP_KIND="major"
      ;;
    --retag)
      RETAG=true
      ;;
    --dry-run)
      DRY_RUN=true
      ;;
    --no-push)
      NO_PUSH=true
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "Error: Unknown option '${arg}'" >&2
      usage
      exit 1
      ;;
    *)
      if [ -z "${RAW_VERSION}" ]; then
        RAW_VERSION="${arg}"
      else
        echo "Error: Unexpected argument '${arg}'" >&2
        usage
        exit 1
      fi
      ;;
  esac
done

if [ -n "${BUMP_KIND}" ] && [ -n "${RAW_VERSION}" ]; then
  echo "Error: Cannot specify both '${BUMP_KIND}' and explicit version '${RAW_VERSION}'." >&2
  usage
  exit 1
fi

if [ -z "${BUMP_KIND}" ] && [ -z "${RAW_VERSION}" ] && ! ${RETAG}; then
  echo "Error: Specify 'patch', 'minor', 'major', an explicit version, or '--retag'." >&2
  usage
  exit 1
fi

CURRENT_VERSION="$(python3 -c '
import json
with open("desktop/src-tauri/tauri.conf.json", "r", encoding="utf-8") as f:
    print(json.load(f)["version"])
')"

if [ -n "${BUMP_KIND}" ]; then
  VERSION="$(python3 - "${CURRENT_VERSION}" "${BUMP_KIND}" <<'PY'
import re, sys
cur, kind = sys.argv[1], sys.argv[2]
m = re.match(r'^(\d+)\.(\d+)\.(\d+)', cur)
if not m:
    sys.exit(f"Cannot parse current version: {cur}")
major, minor, patch = map(int, m.groups())
if kind == "major":
    print(f"{major + 1}.0.0")
elif kind == "minor":
    print(f"{major}.{minor + 1}.0")
elif kind == "patch":
    print(f"{major}.{minor}.{patch + 1}")
PY
)"
elif [ -n "${RAW_VERSION}" ]; then
  VERSION="${RAW_VERSION#v}"
else
  # --retag without explicit version: reuse current version
  VERSION="${CURRENT_VERSION}"
fi

if [[ ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "Error: Invalid SemVer version '${VERSION}' (expected e.g. 0.2.1 or v0.2.1)" >&2
  exit 1
fi

TAG="v${VERSION}"
NEEDS_VERSION_UPDATE=true
if [ "${VERSION}" = "${CURRENT_VERSION}" ]; then
  NEEDS_VERSION_UPDATE=false
fi

# Ensure we are on main branch
CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [ "${CURRENT_BRANCH}" != "main" ]; then
  echo "Error: Releases must be created from the 'main' branch (current: '${CURRENT_BRANCH}')." >&2
  exit 1
fi

# Ensure working tree is clean (unless dry-run)
if ! ${DRY_RUN} && [ -n "$(git status --porcelain)" ]; then
  echo "Error: Working tree has uncommitted changes. Please commit or stash them first." >&2
  git status -s >&2
  exit 1
fi

# Check existing tags unless --retag is specified
if ! ${RETAG}; then
  if git rev-parse "${TAG}" >/dev/null 2>&1; then
    echo "Error: Tag '${TAG}' already exists locally. Use '--retag' to force-update it." >&2
    exit 1
  fi
  if git ls-remote --tags origin "refs/tags/${TAG}" | grep -q "${TAG}"; then
    echo "Error: Tag '${TAG}' already exists on origin. Use '--retag' to force-update it." >&2
    exit 1
  fi
fi

echo "==> Release plan:"
echo "    Branch:          ${CURRENT_BRANCH}"
echo "    Current version: ${CURRENT_VERSION}"
echo "    Target version:  ${VERSION}${BUMP_KIND:+ (${BUMP_KIND} bump)}"
echo "    Git tag:         ${TAG}$(${RETAG} && echo ' (--retag: force update)')"
echo "    Update files:    $(${NEEDS_VERSION_UPDATE} && echo 'yes' || echo 'no (already at target version)')"
echo "    Push to origin:  $(${NO_PUSH} && echo 'no (--no-push)' || echo 'yes')"

if ${NEEDS_VERSION_UPDATE}; then
  echo "    Files to update:"
  echo "      - desktop/src-tauri/Cargo.toml"
  echo "      - desktop/src-tauri/Cargo.lock"
  echo "      - desktop/src-tauri/tauri.conf.json"
  echo "      - desktop/package.json"
  echo "      - server/mix.exs"
fi

if ${DRY_RUN}; then
  echo ""
  echo "[dry-run] No files were modified and no git commands were executed."
  exit 0
fi

echo ""
read -r -p "Proceed with release ${TAG}? [y/N] " REPLY
if [[ ! "${REPLY}" =~ ^[Yy]$ ]]; then
  echo "Aborted."
  exit 1
fi

if ${NEEDS_VERSION_UPDATE}; then
  python3 - "${VERSION}" <<'PY'
import json, re, sys

new_ver = sys.argv[1]

# 1. desktop/src-tauri/Cargo.toml ([package] section version)
cargo_path = "desktop/src-tauri/Cargo.toml"
with open(cargo_path, "r", encoding="utf-8") as f:
    cargo_text = f.read()
cargo_updated, n = re.subn(
    r'(^\[package\][\s\S]*?^version\s*=\s*")[^"]+(")',
    rf'\g<1>{new_ver}\g<2>',
    cargo_text,
    count=1,
    flags=re.MULTILINE,
)
if n != 1:
    sys.exit(f"Failed to update version in {cargo_path}")
with open(cargo_path, "w", encoding="utf-8") as f:
    f.write(cargo_updated)

# 2. desktop/src-tauri/Cargo.lock (beampop package version)
lock_path = "desktop/src-tauri/Cargo.lock"
with open(lock_path, "r", encoding="utf-8") as f:
    lock_text = f.read()
lock_updated, n = re.subn(
    r'(\[\[package\]\]\nname = "beampop"\nversion = ")[^"]+(")',
    rf'\g<1>{new_ver}\g<2>',
    lock_text,
    count=1,
)
if n == 1:
    with open(lock_path, "w", encoding="utf-8") as f:
        f.write(lock_updated)

# 3. desktop/src-tauri/tauri.conf.json
tauri_conf_path = "desktop/src-tauri/tauri.conf.json"
with open(tauri_conf_path, "r", encoding="utf-8") as f:
    tauri_conf = json.load(f)
tauri_conf["version"] = new_ver
with open(tauri_conf_path, "w", encoding="utf-8") as f:
    json.dump(tauri_conf, f, indent=2, ensure_ascii=False)
    f.write("\n")

# 4. desktop/package.json
pkg_path = "desktop/package.json"
with open(pkg_path, "r", encoding="utf-8") as f:
    pkg = json.load(f)
pkg["version"] = new_ver
with open(pkg_path, "w", encoding="utf-8") as f:
    json.dump(pkg, f, indent=2, ensure_ascii=False)
    f.write("\n")

# 5. server/mix.exs
mix_path = "server/mix.exs"
with open(mix_path, "r", encoding="utf-8") as f:
    mix_text = f.read()
mix_updated, n = re.subn(
    r'(version:\s*")[^"]+(")',
    rf'\g<1>{new_ver}\g<2>',
    mix_text,
    count=1,
)
if n != 1:
    sys.exit(f"Failed to update version in {mix_path}")
with open(mix_path, "w", encoding="utf-8") as f:
    f.write(mix_updated)
PY

  echo ""
  echo "==> Updated version diffs:"
  git diff --stat

  git add \
    desktop/src-tauri/Cargo.toml \
    desktop/src-tauri/Cargo.lock \
    desktop/src-tauri/tauri.conf.json \
    desktop/package.json \
    server/mix.exs

  git commit -m "Release ${TAG}"
fi

if ${RETAG}; then
  git tag -fa "${TAG}" -m "Release ${TAG}"
else
  git tag -a "${TAG}" -m "Release ${TAG}"
fi

if ${NO_PUSH}; then
  echo ""
  echo "==> Created tag '${TAG}' locally (--no-push)."
  if ${RETAG}; then
    echo "    Run 'git push origin main && git push origin ${TAG} --force' when ready."
  else
    echo "    Run 'git push origin main && git push origin ${TAG}' when ready."
  fi
else
  echo ""
  echo "==> Pushing main and tag '${TAG}' to origin..."
  git push origin main
  if ${RETAG}; then
    git push origin "${TAG}" --force
  else
    git push origin "${TAG}"
  fi
  echo ""
  echo "==> Release ${TAG} pushed! GitHub Actions will now build and publish the release."
fi
