# VOXIS V4.0.0 DENSE — Windows Build Script
# Copyright (c) 2026 Glass Stone LLC. All Rights Reserved.
# CEO: Gabriel B. Rodriguez
#
# Builds the full VOXIS desktop app on Windows:
#   1. Python engine -> frozen binary via PyInstaller
#   2. Stages binary -> app/src-tauri/binaries/
#   3. Tauri app -> NSIS installer (.exe)
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File compile_win.ps1

$ErrorActionPreference = "Stop"

$ROOT = Split-Path -Parent $MyInvocation.MyCommand.Path
$APP_DIR = Join-Path $ROOT "app"
$ENGINE_DIR = Join-Path $ROOT "trinity_engine"
$TAURI_DIR = Join-Path $APP_DIR "src-tauri"
$BIN_OUT = Join-Path $TAURI_DIR "binaries"

Write-Host ""
Write-Host "  VOXIS 4.0 DENSE — Windows Build" -ForegroundColor Cyan
Write-Host "  Glass Stone LLC (c) 2026" -ForegroundColor Cyan
Write-Host ""

# ── Preflight ────────────────────────────────────────────────────
Write-Host ">> Checking prerequisites..." -ForegroundColor Blue
$pythonCmd = Get-Command python -ErrorAction SilentlyContinue
if (-not $pythonCmd) { Write-Error "Python not found"; exit 1 }
$nodeCmd = Get-Command node -ErrorAction SilentlyContinue
if (-not $nodeCmd) { Write-Error "Node.js not found"; exit 1 }
$cargoCmd = Get-Command cargo -ErrorAction SilentlyContinue
if (-not $cargoCmd) { Write-Error "Rust/Cargo not found. Install via rustup.rs"; exit 1 }
Write-Host "  [OK] Prerequisites found" -ForegroundColor Green

# ── Step 1: Build Python Engine ──────────────────────────────────
Write-Host ""
Write-Host ">> STEP 1/3 — Building Trinity V8.2 Engine (PyInstaller)..." -ForegroundColor Blue

Push-Location $ROOT
python -m pip install --upgrade pip wheel --quiet
python -m pip install "setuptools==69.5.1" "numpy<2.0" --quiet
python -m pip install -r requirements.txt --quiet
python -m pip install pyinstaller --quiet

$specFile = Join-Path $ROOT "trinity_v8_core_win.spec"
if (-not (Test-Path $specFile)) {
    Write-Error "PyInstaller spec not found: $specFile"
    exit 1
}
pyinstaller --noconfirm --clean $specFile
Pop-Location

# Stage sidecar for Tauri
New-Item -ItemType Directory -Force -Path $BIN_OUT | Out-Null
$srcExe = Join-Path $ROOT "dist\trinity_v8_core.exe"
if (-not (Test-Path $srcExe)) {
    $srcExe = Join-Path $ROOT "dist\trinity_v8_core\trinity_v8_core.exe"
}
$destExe = Join-Path $BIN_OUT "trinity_v8_core-x86_64-pc-windows-msvc.exe"
Copy-Item $srcExe $destExe -Force
Write-Host "  [OK] Sidecar staged: $destExe" -ForegroundColor Green

# ── Step 2: Build Tauri App ──────────────────────────────────────
Write-Host ""
Write-Host ">> STEP 2/3 — Building Tauri desktop app..." -ForegroundColor Blue

Push-Location $APP_DIR
npm ci
npm run tauri:build:win
Pop-Location

# ── Step 3: Report ───────────────────────────────────────────────
Write-Host ""
Write-Host ">> STEP 3/3 — Build complete!" -ForegroundColor Green
$bundleDir = Join-Path $TAURI_DIR "target\release\bundle"
if (Test-Path $bundleDir) {
    Write-Host "  Output:" -ForegroundColor White
    Get-ChildItem -Path $bundleDir -Recurse -Include "*.exe","*.msi" | ForEach-Object {
        $sizeMB = [math]::Round($_.Length / 1MB)
        Write-Host "    [OK] $($_.Name) ($sizeMB MB)" -ForegroundColor Green
    }
}
Write-Host ""
Write-Host "  COPYRIGHT (c) 2026 GLASS STONE LLC — ALL RIGHTS RESERVED" -ForegroundColor Gray
Write-Host ""
