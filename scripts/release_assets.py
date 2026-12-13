#!/usr/bin/env python3
"""Collect release artifacts, write release notes and the updater manifest.

Used by .github/workflows/release.yml after the macOS / Windows builds.
Run from the repository root with TAG (e.g. v0.2.3) and REPO (owner/name) set:

    TAG=v0.2.3 REPO=Nagatani/beampop python3 scripts/release_assets.py

Inputs:  release-artifacts/{macos,windows}/** (downloaded build artifacts)
Outputs: release-notes.md, release-upload/* (installers, .sig files, latest.json)
"""
import datetime, glob, json, os, shutil, subprocess

tag = os.environ["TAG"]
repo = os.environ["REPO"]
version = tag[1:] if tag.startswith("v") else tag
base_url = f"https://github.com/{repo}/releases/download/{tag}"

def run_git(*args):
    res = subprocess.run(["git", *args], capture_output=True, text=True, check=False)
    return res.stdout.strip()

# Find previous v* tag by version order
all_tags = [t for t in run_git("tag", "-l", "v*", "--sort=-v:refname").splitlines() if t]
prev_tag = None
if tag in all_tags:
    idx = all_tags.index(tag)
    if idx + 1 < len(all_tags):
        prev_tag = all_tags[idx + 1]
elif all_tags:
    prev_tag = all_tags[0]

log_range = f"{prev_tag}..{tag}" if prev_tag else tag
raw_commits = run_git("log", log_range, "--pretty=format:- %s (%h)", "--no-merges")
commit_lines = [
    line for line in raw_commits.splitlines()
    if line.strip() and not line.startswith(f"- Release {tag} ")
]
changelog_md = "\n".join(commit_lines) if commit_lines else "- メンテナンス・ビルド更新"

compare_block = (
    f"\n\n**Full Changelog**: https://github.com/{repo}/compare/{prev_tag}...{tag}"
    if prev_tag
    else ""
)

release_notes = "\n".join([
    f"## 変更内容 ({tag})",
    "",
    changelog_md + compare_block,
    "",
    "---",
    "",
    "## ダウンロード",
    "",
    f"- **macOS (Apple Silicon):** `BeamPop_{version}_aarch64.dmg`",
    f"- **Windows (64bit):** `BeamPop_{version}_x64-setup.exe`（推奨）または `BeamPop_{version}_x64_en-US.msi`",
    "",
    "---",
    "",
    "## 初回起動時にセキュリティ警告が表示された場合",
    "",
    "本アプリは現在コード署名を行っていないため、初回起動時に OS のセキュリティ警告が表示されることがあります。以下の手順で起動できます。",
    "",
    "### macOS の場合（Gatekeeper 警告）",
    "「“BeamPop”は開発元を検証できないため開けません」または「壊れているため開けません」と表示された場合：",
    "",
    "1. `.dmg` を開き、`BeamPop.app` を **アプリケーション** フォルダへコピーします。",
    "2. **ターミナル**を開き、以下のコマンドを実行して隔離属性を解除します：",
    "   ```bash",
    "   xattr -cr /Applications/BeamPop.app",
    "   ```",
    "3. その後、`アプリケーション` フォルダから `BeamPop.app` を通常通り開きます。",
    "   - ※ macOS のバージョンによっては、一度開こうとした後に **「システム設定」→「プライバシーとセキュリティ」** 下部に表示される **「このまま開く」** ボタンからも起動できます。",
    "",
    "### Windows の場合（Microsoft Defender SmartScreen 警告）",
    "「Windows によって PC が保護されました」と表示された場合：",
    "",
    "1. 警告画面内の **「詳細情報」** をクリックします。",
    "2. 下部に表示される **「実行」** ボタンをクリックしてインストール・起動を進めます。",
    "",
])

with open("release-notes.md", "w", encoding="utf-8") as f:
    f.write(release_notes)

def copy_matches(pattern):
    copied = []
    for src in sorted(glob.glob(pattern, recursive=True)):
        if os.path.isfile(src):
            dst = os.path.join("release-upload", os.path.basename(src))
            shutil.copy2(src, dst)
            copied.append(dst)
    return copied

copy_matches("release-artifacts/macos/**/*.dmg")
mac_tars = copy_matches("release-artifacts/macos/**/*.tar.gz")
copy_matches("release-artifacts/macos/**/*.tar.gz.sig")

win_exes = copy_matches("release-artifacts/windows/**/*.exe")
copy_matches("release-artifacts/windows/**/*.exe.sig")
copy_matches("release-artifacts/windows/**/*.msi")
copy_matches("release-artifacts/windows/**/*.msi.sig")

platforms = {}

for tar_path in mac_tars:
    sig_path = tar_path + ".sig"
    if os.path.isfile(sig_path):
        with open(sig_path, "r", encoding="utf-8") as f:
            sig = f.read().strip()
        platforms["darwin-aarch64"] = {
            "signature": sig,
            "url": f"{base_url}/{os.path.basename(tar_path)}",
        }
        break

for exe_path in win_exes:
    sig_path = exe_path + ".sig"
    if os.path.isfile(sig_path):
        with open(sig_path, "r", encoding="utf-8") as f:
            sig = f.read().strip()
        platforms["windows-x86_64"] = {
            "signature": sig,
            "url": f"{base_url}/{os.path.basename(exe_path)}",
        }
        break

if platforms:
    manifest = {
        "version": version,
        "notes": changelog_md,
        "pub_date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "platforms": platforms,
    }
    with open("release-upload/latest.json", "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2, ensure_ascii=False)
    print("Generated latest.json for platforms:", list(platforms.keys()))
else:
    print("No .sig files found; skipping latest.json generation.")
