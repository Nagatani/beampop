#Requires -Version 5.1
$ErrorActionPreference = "Stop"

# Builds standalone BeamPop.exe and NSIS/MSI installers for Windows (includes bundled Elixir release).

$RootDir = Split-Path -Parent $PSScriptRoot
$ServerDir = Join-Path $RootDir "server"
$DesktopDir = Join-Path $RootDir "desktop"
$ResourcesServerDir = Join-Path $DesktopDir "src-tauri\resources\server"

Write-Host "==> [1/3] Building Elixir production release (MIX_ENV=prod)..."
Push-Location $ServerDir
try {
    $env:MIX_ENV = "prod"
    mix deps.get --only prod
    mix release --overwrite
}
finally {
    Pop-Location
}

Write-Host "==> [2/3] Copying Elixir release into Tauri bundle resources..."
if (Test-Path $ResourcesServerDir) {
    Remove-Item -Recurse -Force $ResourcesServerDir
}
New-Item -ItemType Directory -Force -Path $ResourcesServerDir | Out-Null
Copy-Item -Recurse -Force (Join-Path $ServerDir "_build\prod\rel\beampop\*") $ResourcesServerDir

Write-Host "==> [3/3] Building Tauri Windows bundle (.exe / NSIS / MSI)..."
Push-Location $DesktopDir
try {
    if (-not (Test-Path "node_modules")) {
        npm install
    }
    if ($env:TAURI_SIGNING_PRIVATE_KEY) {
        Write-Host "==> Signing key detected: building with updater artifacts (.exe + .sig)..."
        npm run build -- --config src-tauri/tauri.updater.conf.json
    }
    else {
        npm run build
    }
}
finally {
    Pop-Location
}

Write-Host ""
Write-Host "==> Build complete!"
Write-Host "    Standalone .exe: $(Join-Path $DesktopDir 'src-tauri\target\release\beampop.exe')"
Write-Host "    NSIS Installer:  $(Join-Path $DesktopDir 'src-tauri\target\release\bundle\nsis\')"
Write-Host "    MSI Installer:   $(Join-Path $DesktopDir 'src-tauri\target\release\bundle\msi\')"
