#!/usr/bin/env bash
set -euo pipefail

# BeamPop Release Script (branch-protection compatible)
#
# Because `main` is protected against direct pushes, version bumps are submitted
# via a release PR (`release/vX.Y.Z` -> `main`), and the git tag (`vX.Y.Z`) is
# pushed once the PR is merged into `main`.
#
# Usage:
#   ./scripts/release.sh patch              # Create release/vX.Y.Z branch & PR
#   ./scripts/release.sh patch --merge      # Create PR, wait for CI, merge, and push tag
#   ./scripts/release.sh minor              # Bump minor version via PR
#   ./scripts/release.sh major              # Bump major version via PR
#   ./scripts/release.sh 0.2.3              # Explicit version via PR
#   ./scripts/release.sh --tag              # After merging release PR, tag origin/main & push tag
#   ./scripts/release.sh --retag            # Re-apply current version tag to origin/main & force-push

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT_DIR}"

DRY_RUN=false
NO_PUSH=false
AUTO_MERGE=false
TAG_ONLY=false
RETAG=false
BUMP_KIND=""
RAW_VERSION=""

usage() {
  cat <<'EOF'
Usage: ./scripts/release.sh [patch|minor|major|<version>|--tag|--retag] [options]

Actions / Version specifiers:
  patch, --patch    Bump patch version (e.g. 0.2.2 -> 0.2.3) via release PR
  minor, --minor    Bump minor version (e.g. 0.2.2 -> 0.3.0) via release PR
  major, --major    Bump major version (e.g. 0.2.2 -> 1.0.0) via release PR
  <version>         Explicit SemVer version (e.g. 0.2.3 or v0.2.3) via release PR
  --tag             Tag current origin/main with current version (run after merging release PR)
  --retag           Force-update an existing tag to current origin/main and force-push

Options:
  --merge           With a version bump: wait for CI, merge the release PR, then tag & push
  --no-push         Create branch/commit/tag locally without pushing or opening a PR
  --dry-run         Show planned actions without modifying files or git state
  -h, --help        Show this help message

Examples:
  ./scripts/release.sh patch                  # Open release PR (merge on GitHub, then run --tag)
  ./scripts/release.sh patch --merge          # Open PR -> wait CI -> merge -> push tag
  ./scripts/release.sh --tag                  # Push tag for the version currently on main
  ./scripts/release.sh --retag                # Re-push existing tag on current origin/main
  ./scripts/release.sh minor --dry-run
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
    --tag)
      TAG_ONLY=true
      ;;
    --retag)
      RETAG=true
      ;;
    --merge)
      AUTO_MERGE=true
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

if ${TAG_ONLY} && (${RETAG} || [ -n "${BUMP_KIND}" ]); then
  echo "Error: '--tag' cannot be combined with '--retag' or a version bump." >&2
  usage
  exit 1
fi

if [ -z "${BUMP_KIND}" ] && [ -z "${RAW_VERSION}" ] && ! ${TAG_ONLY} && ! ${RETAG}; then
  echo "Error: Specify 'patch', 'minor', 'major', an explicit version, '--tag', or '--retag'." >&2
  usage
  exit 1
fi

if ${AUTO_MERGE} && ${NO_PUSH}; then
  echo "Error: '--merge' cannot be combined with '--no-push'." >&2
  exit 1
fi

# Ensure we start on main branch
CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [ "${CURRENT_BRANCH}" != "main" ]; then
  echo "Error: Releases must be started from the 'main' branch (current: '${CURRENT_BRANCH}')." >&2
  exit 1
fi

# Ensure working tree is clean (unless dry-run)
if ! ${DRY_RUN} && [ -n "$(git status --porcelain)" ]; then
  echo "Error: Working tree has uncommitted changes. Please commit or stash them first." >&2
  git status -s >&2
  exit 1
fi

# Sync with origin/main so we branch/tag from the latest protected main
if ! ${NO_PUSH}; then
  git fetch origin main --tags >/dev/null 2>&1 || git fetch origin main >/dev/null 2>&1
  LOCAL_SHA="$(git rev-parse HEAD)"
  REMOTE_SHA="$(git rev-parse origin/main)"
  if [ "${LOCAL_SHA}" != "${REMOTE_SHA}" ]; then
    if git merge-base --is-ancestor "${LOCAL_SHA}" "${REMOTE_SHA}"; then
      if ${DRY_RUN}; then
        echo "Note: Local 'main' is behind 'origin/main' (will fast-forward when executed)."
      else
        echo "==> Fast-forwarding local 'main' to 'origin/main'..."
        git pull --ff-only origin main
      fi
    else
      echo "Error: Local 'main' has commits not on 'origin/main'. Push via PR first." >&2
      exit 1
    fi
  fi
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
  VERSION="${CURRENT_VERSION}"
fi

if [[ ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "Error: Invalid SemVer version '${VERSION}' (expected e.g. 0.2.3 or v0.2.3)" >&2
  exit 1
fi

TAG="v${VERSION}"
RELEASE_BRANCH="release/${TAG}"

NEEDS_VERSION_UPDATE=true
if ${TAG_ONLY} || [ "${VERSION}" = "${CURRENT_VERSION}" ]; then
  NEEDS_VERSION_UPDATE=false
fi

if ${TAG_ONLY} && [ "${VERSION}" != "${CURRENT_VERSION}" ]; then
  echo "Error: '--tag' requested '${VERSION}', but main is currently at '${CURRENT_VERSION}'." >&2
  exit 1
fi

# Check existing tags unless --retag is specified
if ! ${RETAG}; then
  if git rev-parse "${TAG}" >/dev/null 2>&1; then
    echo "Error: Tag '${TAG}' already exists locally. Use '--retag' to force-update it." >&2
    exit 1
  fi
  if ! ${NO_PUSH} && git ls-remote --tags origin "refs/tags/${TAG}" | grep -q "${TAG}"; then
    echo "Error: Tag '${TAG}' already exists on origin. Use '--retag' to force-update it." >&2
    exit 1
  fi
fi

# Check that release branch does not already exist when creating a version-bump PR
if ${NEEDS_VERSION_UPDATE}; then
  if git show-ref --verify --quiet "refs/heads/${RELEASE_BRANCH}"; then
    echo "Error: Local branch '${RELEASE_BRANCH}' already exists. Delete it first if unused." >&2
    exit 1
  fi
  if ! ${NO_PUSH} && git ls-remote --heads origin "refs/heads/${RELEASE_BRANCH}" | grep -q "${RELEASE_BRANCH}"; then
    echo "Error: Remote branch 'origin/${RELEASE_BRANCH}' already exists. Close/delete it first." >&2
    exit 1
  fi
  if ! ${NO_PUSH}; then
    if ! command -v gh >/dev/null 2>&1; then
      echo "Error: GitHub CLI ('gh') is required to open a release PR. Install it via 'brew install gh'." >&2
      exit 1
    fi
    if ! gh auth status >/dev/null 2>&1; then
      echo "Error: GitHub CLI is not authenticated. Run 'gh auth login' first." >&2
      exit 1
    fi
  fi
fi

echo "==> Release plan:"
echo "    Base branch:     main"
echo "    Current version: ${CURRENT_VERSION}"
echo "    Target version:  ${VERSION}${BUMP_KIND:+ (${BUMP_KIND} bump)}"
echo "    Git tag:         ${TAG}$(${RETAG} && echo ' (--retag: force update)')"

if ${NEEDS_VERSION_UPDATE}; then
  echo "    Mode:            Release PR (${RELEASE_BRANCH} -> main)"
  echo "    Auto-merge PR:   $(${AUTO_MERGE} && echo 'yes (wait for CI, merge, then push tag)' || echo 'no (open PR only; run --tag after merge)')"
  echo "    Push to origin:  $(${NO_PUSH} && echo 'no (--no-push)' || echo 'yes')"
  echo "    Files to update:"
  echo "      - desktop/src-tauri/Cargo.toml"
  echo "      - desktop/src-tauri/Cargo.lock"
  echo "      - desktop/src-tauri/tauri.conf.json"
  echo "      - desktop/package.json"
  echo "      - server/mix.exs"
else
  echo "    Mode:            Tag current main (no file changes, no push to main)"
  echo "    Push tag:        $(${NO_PUSH} && echo 'no (--no-push)' || echo 'yes')"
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

create_and_push_tag() {
  if ${RETAG}; then
    git tag -fa "${TAG}" -m "Release ${TAG}"
  else
    git tag -a "${TAG}" -m "Release ${TAG}"
  fi

  if ${NO_PUSH}; then
    echo ""
    echo "==> Created tag '${TAG}' locally (--no-push)."
    if ${RETAG}; then
      echo "    Run 'git push origin ${TAG} --force' when ready."
    else
      echo "    Run 'git push origin ${TAG}' when ready."
    fi
  else
    echo ""
    echo "==> Pushing tag '${TAG}' to origin..."
    if ${RETAG}; then
      git push origin "${TAG}" --force
    else
      git push origin "${TAG}"
    fi
    echo ""
    echo "==> Tag '${TAG}' pushed! GitHub Actions will now build and publish the release."
  fi
}

if ! ${NEEDS_VERSION_UPDATE}; then
  create_and_push_tag
  exit 0
fi

# Create release branch from main
git checkout -b "${RELEASE_BRANCH}"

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

if ${NO_PUSH}; then
  echo ""
  echo "==> Created branch '${RELEASE_BRANCH}' and commit locally (--no-push)."
  echo "    Next steps:"
  echo "      1. git push -u origin ${RELEASE_BRANCH}"
  echo "      2. Open and merge a PR into main"
  echo "      3. git checkout main && ./scripts/release.sh --tag"
  exit 0
fi

echo ""
echo "==> Pushing branch '${RELEASE_BRANCH}' and opening PR..."
git push -u origin "${RELEASE_BRANCH}"

PR_URL="$(gh pr create \
  --base main \
  --head "${RELEASE_BRANCH}" \
  --title "Release ${TAG}" \
  --body "Bump version from \`${CURRENT_VERSION}\` to \`${VERSION}\` for release \`${TAG}\`.")"

echo "==> Created release PR: ${PR_URL}"

wait_for_pr_checks() {
  local pr_url="$1"
  local max_wait_attempts=12
  local attempt=1

  # GitHub Actions takes a few seconds after PR creation to register check runs.
  while [ "${attempt}" -le "${max_wait_attempts}" ]; do
    local rc=0
    gh pr checks "${pr_url}" >/dev/null 2>&1 || rc=$?
    # Exit code 0 = all passed, 8 = checks exist and are pending.
    if [ "${rc}" -eq 0 ] || [ "${rc}" -eq 8 ]; then
      break
    fi
    echo "    Waiting for CI checks to register (${attempt}/${max_wait_attempts})..."
    sleep 5
    attempt=$((attempt + 1))
  done

  gh pr checks "${pr_url}" --watch
}

if ${AUTO_MERGE}; then
  echo ""
  echo "==> Waiting for CI checks on ${PR_URL}..."
  if wait_for_pr_checks "${PR_URL}"; then
    echo "==> Merging ${PR_URL} into main..."
    if gh pr merge "${PR_URL}" --merge --delete-branch; then
      git checkout main
      git pull --ff-only origin main
      git branch -d "${RELEASE_BRANCH}" 2>/dev/null || true
      create_and_push_tag
      exit 0
    fi
  fi

  echo ""
  echo "Warning: Could not automatically merge ${PR_URL} (e.g. review required or checks failed)." >&2
  echo "         After merging the PR on GitHub, run:" >&2
  echo "           git checkout main && ./scripts/release.sh --tag" >&2
  git checkout main
  exit 1
fi

git checkout main

echo ""
echo "==> Next steps:"
echo "    1. Review and merge the PR: ${PR_URL}"
echo "    2. Run './scripts/release.sh --tag' to push tag '${TAG}' and trigger the release build."
