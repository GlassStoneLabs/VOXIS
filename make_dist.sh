#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════
#  VOXIS 4.0 DENSE — Distribution Builder
#  Copyright (c) 2026 Glass Stone LLC. All Rights Reserved.
#  CEO: Gabriel B. Rodriguez
#
#  Creates a cloud-ready distribution folder for easy sharing.
#  The output folder can be uploaded to Google Drive, Dropbox, etc.
#  Recipients download the folder, double-click the installer, done.
#
#  Usage:
#    ./make_dist.sh                    Build & package everything
#    ./make_dist.sh --skip-build       Package using existing build artifacts
#    ./make_dist.sh --models-only      Only copy models (skip app build)
#
#  Output:  dist/Voxis-4.0.0-Dense/
#    ├── README.txt
#    ├── Install Voxis.command         (macOS — double-click)
#    ├── Install Voxis.bat             (Windows — double-click)
#    ├── Uninstall Voxis.command
#    ├── Uninstall Voxis.bat
#    ├── Verify Downloads.command
#    ├── Verify Downloads.bat
#    ├── App/
#    │   ├── macOS/  ← Voxis.app (lightweight) or .dmg
#    │   └── Windows/ ← Voxis-Setup.exe (NSIS)
#    ├── Engine/
#    │   └── trinity_v8_core-<triple>  (sidecar binary)
#    ├── Models/
#    │   ├── audio_separator/
#    │   ├── deepfilternet/
#    │   ├── diff_hiervc/
#    │   ├── huggingface/
#    │   └── voicerestore/
#    └── checksums.sha256
# ═══════════════════════════════════════════════════════════════════

set -euo pipefail

# ── Config ──────────────────────────────────────────────────────
VERSION="4.0.0"
PRODUCT="Voxis"
DIST_NAME="${PRODUCT}-${VERSION}-Dense"
COPYRIGHT="Copyright (c) 2026 Glass Stone LLC. All Rights Reserved."
CEO="Gabriel B. Rodriguez"

PYTHON3="/opt/homebrew/bin/python3.11"
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="${ROOT}/app"
ENGINE_DIR="${ROOT}/trinity_engine"
TAURI_DIR="${APP_DIR}/src-tauri"
MODELS_SRC="${ENGINE_DIR}/dependencies/models"
DIST_DIR="${ROOT}/dist/${DIST_NAME}"

# ── Colors ──────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'
DIM='\033[2m'

log()  { echo -e "\n${BOLD}${BLUE}>>>${NC} ${BOLD}$*${NC}"; }
ok()   { echo -e "  ${GREEN}[OK]${NC} $*"; }
warn() { echo -e "  ${YELLOW}[!]${NC} $*"; }
fail() { echo -e "  ${RED}[X] $*${NC}" >&2; exit 1; }
info() { echo -e "  ${DIM}$*${NC}"; }

# ── Platform detection ──────────────────────────────────────────
OS="$(uname -s)"
ARCH="$(uname -m)"
case "${OS}-${ARCH}" in
  Darwin-arm64)   TARGET_TRIPLE="aarch64-apple-darwin" ;;
  Darwin-x86_64)  TARGET_TRIPLE="x86_64-apple-darwin" ;;
  Linux-x86_64)   TARGET_TRIPLE="x86_64-unknown-linux-gnu" ;;
  Linux-aarch64)  TARGET_TRIPLE="aarch64-unknown-linux-gnu" ;;
  *)              TARGET_TRIPLE="${ARCH}-unknown-${OS,,}" ;;
esac

# ── Parse args ──────────────────────────────────────────────────
SKIP_BUILD=false
MODELS_ONLY=false

for arg in "$@"; do
  case "$arg" in
    --skip-build)   SKIP_BUILD=true ;;
    --models-only)  MODELS_ONLY=true; SKIP_BUILD=true ;;
    --help|-h)
      echo "Usage: $0 [--skip-build] [--models-only]"
      exit 0 ;;
  esac
done

# ── Banner ──────────────────────────────────────────────────────
echo ""
echo -e "${CYAN}  ██╗   ██╗ ██████╗ ██╗  ██╗██╗███████╗${NC}"
echo -e "${CYAN}  ██║   ██║██╔═══██╗╚██╗██╔╝██║██╔════╝${NC}"
echo -e "${CYAN}  ██║   ██║██║   ██║ ╚███╔╝ ██║███████╗${NC}"
echo -e "${CYAN}  ╚██╗ ██╔╝██║   ██║ ██╔██╗ ██║╚════██║${NC}"
echo -e "${CYAN}   ╚████╔╝ ╚██████╔╝██╔╝ ██╗██║███████║${NC}"
echo -e "${CYAN}    ╚═══╝   ╚═════╝ ╚═╝  ╚═╝╚═╝╚══════╝${NC}"
echo -e "  ${BOLD}${DIST_NAME}${NC} — Distribution Builder"
echo -e "  ${DIM}Glass Stone LLC (c) 2026 | CEO: ${CEO}${NC}"
echo -e "  ${DIM}Platform: ${OS} ${ARCH} (${TARGET_TRIPLE})${NC}"
echo ""

# ═══════════════════════════════════════════════════════════════════
# PHASE 1: BUILD (if not skipped)
# ═══════════════════════════════════════════════════════════════════

if ! $SKIP_BUILD && ! $MODELS_ONLY; then
  log "PHASE 1 — Building Voxis..."

  # Build the PyInstaller sidecar
  log "Building Trinity V8.2 sidecar (PyInstaller)..."
  cd "$ROOT"
  SPEC_FILE="${ROOT}/trinity_v8_core.spec"
  [[ -f "$SPEC_FILE" ]] || fail "Spec file not found: $SPEC_FILE"
  "$PYTHON3" -m PyInstaller --noconfirm --clean "$SPEC_FILE" 2>&1 | tail -5
  ok "Sidecar built"

  # Stage sidecar for Tauri
  SIDECAR_DIR="${TAURI_DIR}/binaries"
  mkdir -p "$SIDECAR_DIR"
  cp "${ROOT}/dist/trinity_v8_core" "${SIDECAR_DIR}/trinity_v8_core-${TARGET_TRIPLE}"
  chmod +x "${SIDECAR_DIR}/trinity_v8_core-${TARGET_TRIPLE}"
  ok "Sidecar staged: trinity_v8_core-${TARGET_TRIPLE}"

  # Build Tauri app
  log "Building Tauri desktop app..."
  cd "$APP_DIR"
  export PATH="/opt/homebrew/bin:/usr/local/bin:${PATH}"
  /opt/homebrew/bin/npm ci --silent 2>&1 | tail -1
  /opt/homebrew/bin/npm run tauri:build 2>&1 | tail -10
  ok "Tauri build complete"
  cd "$ROOT"
else
  log "PHASE 1 — Skipping build (using existing artifacts)"
fi

# ═══════════════════════════════════════════════════════════════════
# PHASE 2: CREATE DISTRIBUTION FOLDER
# ═══════════════════════════════════════════════════════════════════

log "PHASE 2 — Creating distribution folder..."

# Clean previous dist
rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"/{App/macOS,App/Windows,Engine,Models}
ok "Created: dist/${DIST_NAME}/"

# ── Copy App artifacts ──────────────────────────────────────────
if ! $MODELS_ONLY; then
  # macOS: look for .app in bundle output
  BUNDLE_DIR="${TAURI_DIR}/target/release/bundle"
  MAC_APP=""
  MAC_DMG=""

  if [[ -d "$BUNDLE_DIR/macos" ]]; then
    MAC_APP=$(find "$BUNDLE_DIR/macos" -maxdepth 1 -name "*.app" | head -1)
  fi
  if [[ -d "$BUNDLE_DIR/dmg" ]]; then
    MAC_DMG=$(find "$BUNDLE_DIR/dmg" -maxdepth 1 -name "*.dmg" | head -1)
  fi

  if [[ -n "$MAC_DMG" ]]; then
    cp "$MAC_DMG" "$DIST_DIR/App/macOS/"
    DMG_SIZE=$(du -sh "$MAC_DMG" | cut -f1)
    ok "macOS DMG copied ($DMG_SIZE)"
  elif [[ -n "$MAC_APP" ]]; then
    cp -R "$MAC_APP" "$DIST_DIR/App/macOS/"
    APP_SIZE=$(du -sh "$MAC_APP" | cut -f1)
    ok "macOS App copied ($APP_SIZE)"
  else
    warn "No macOS build found — run without --skip-build first"
  fi

  # Windows: look for NSIS .exe
  WIN_EXE=""
  if [[ -d "$BUNDLE_DIR/nsis" ]]; then
    WIN_EXE=$(find "$BUNDLE_DIR/nsis" -maxdepth 1 -name "*.exe" | head -1)
  fi
  if [[ -n "$WIN_EXE" ]]; then
    cp "$WIN_EXE" "$DIST_DIR/App/Windows/"
    EXE_SIZE=$(du -sh "$WIN_EXE" | cut -f1)
    ok "Windows installer copied ($EXE_SIZE)"
  else
    info "No Windows build found (expected — build on Windows with make_dist_win.ps1)"
  fi

  # Engine sidecar binary
  SIDECAR_BIN="${TAURI_DIR}/binaries/trinity_v8_core-${TARGET_TRIPLE}"
  if [[ -f "$SIDECAR_BIN" ]]; then
    cp "$SIDECAR_BIN" "$DIST_DIR/Engine/"
    ok "Engine sidecar copied"
  fi
fi

# ── Copy Models ─────────────────────────────────────────────────
log "Copying ML models..."
if [[ -d "$MODELS_SRC" ]]; then
  TOTAL_MODELS=$(du -sh "$MODELS_SRC" | cut -f1)
  info "Source: $MODELS_SRC ($TOTAL_MODELS)"

  # Copy each model directory with progress
  for model_dir in "$MODELS_SRC"/*/; do
    if [[ -d "$model_dir" ]]; then
      dir_name=$(basename "$model_dir")
      dir_size=$(du -sh "$model_dir" | cut -f1)
      echo -ne "  Copying ${dir_name} (${dir_size})..."
      cp -R "$model_dir" "$DIST_DIR/Models/"
      echo -e " ${GREEN}done${NC}"
    fi
  done

  # Also copy any loose files in models root
  find "$MODELS_SRC" -maxdepth 1 -type f -exec cp {} "$DIST_DIR/Models/" \;

  DIST_MODEL_SIZE=$(du -sh "$DIST_DIR/Models" | cut -f1)
  ok "Models copied ($DIST_MODEL_SIZE)"
else
  fail "Models directory not found: $MODELS_SRC"
fi

# ═══════════════════════════════════════════════════════════════════
# PHASE 3: GENERATE INSTALLER SCRIPTS
# ═══════════════════════════════════════════════════════════════════

log "PHASE 3 — Generating installer scripts..."

# ┌─────────────────────────────────────────────────────────────────┐
# │  macOS Installer (Install Voxis.command)                        │
# └─────────────────────────────────────────────────────────────────┘
cat > "${DIST_DIR}/Install Voxis.command" << 'MACOS_INSTALLER'
#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════
#  VOXIS 4.0 DENSE — macOS Installer
#  Copyright (c) 2026 Glass Stone LLC. All Rights Reserved.
#  CEO: Gabriel B. Rodriguez
#
#  Double-click this file to install Voxis on your Mac.
#  Or run from Terminal:  bash "Install Voxis.command"
# ═══════════════════════════════════════════════════════════════════

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'
DIM='\033[2m'

log()  { echo -e "\n${BOLD}${BLUE}>>>${NC} ${BOLD}$*${NC}"; }
ok()   { echo -e "  ${GREEN}[OK]${NC} $*"; }
warn() { echo -e "  ${YELLOW}[!]${NC} $*"; }
fail() { echo -e "  ${RED}[X] $*${NC}" >&2; exit 1; }

DIST_ROOT="$(cd "$(dirname "$0")" && pwd)"
MODELS_DIR="${DIST_ROOT}/Models"
INSTALL_MODELS="${HOME}/.voxis/dependencies/models"

clear
echo ""
echo -e "${CYAN}  ██╗   ██╗ ██████╗ ██╗  ██╗██╗███████╗${NC}"
echo -e "${CYAN}  ██║   ██║██╔═══██╗╚██╗██╔╝██║██╔════╝${NC}"
echo -e "${CYAN}  ██║   ██║██║   ██║ ╚███╔╝ ██║███████╗${NC}"
echo -e "${CYAN}  ╚██╗ ██╔╝██║   ██║ ██╔██╗ ██║╚════██║${NC}"
echo -e "${CYAN}   ╚████╔╝ ╚██████╔╝██╔╝ ██╗██║███████║${NC}"
echo -e "${CYAN}    ╚═══╝   ╚═════╝ ╚═╝  ╚═╝╚═╝╚══════╝${NC}"
echo -e "  ${BOLD}V4.0.0 DENSE${NC} — Installer for macOS"
echo -e "  ${DIM}Glass Stone LLC (c) 2026 | CEO: Gabriel B. Rodriguez${NC}"
echo ""

# ── Preflight checks ──────────────────────────────────────────
log "Checking system requirements..."

MAC_VER=$(sw_vers -productVersion 2>/dev/null || echo "0")
MAC_MAJOR=$(echo "$MAC_VER" | cut -d. -f1)
if [[ "$MAC_MAJOR" -lt 12 ]]; then
  fail "macOS 12 (Monterey) or later required. You have: $MAC_VER"
fi
ok "macOS $MAC_VER"

# Check disk space (rough estimate: models + app = ~20GB needed)
AVAIL_GB=$(df -g "$HOME" | tail -1 | awk '{print $4}')
if [[ "$AVAIL_GB" -lt 25 ]]; then
  warn "Low disk space: ${AVAIL_GB}GB available (25GB+ recommended)"
  echo -ne "  Continue anyway? [y/N] "
  read -r REPLY
  [[ "$REPLY" =~ ^[Yy]$ ]] || exit 0
fi
ok "Disk space: ${AVAIL_GB}GB available"

# ── Step 1: Install App ────────────────────────────────────────
log "Step 1/3 — Installing Voxis app..."

# Check for DMG first
DMG_FILE=$(find "${DIST_ROOT}/App/macOS" -name "*.dmg" -maxdepth 1 2>/dev/null | head -1)
APP_FILE=$(find "${DIST_ROOT}/App/macOS" -name "*.app" -maxdepth 1 -type d 2>/dev/null | head -1)

if [[ -n "$DMG_FILE" ]]; then
  echo -e "  Installing from DMG: $(basename "$DMG_FILE")"

  # Mount the DMG
  MOUNT_POINT=$(hdiutil attach "$DMG_FILE" -nobrowse -noautoopen 2>/dev/null | grep "/Volumes" | awk -F'\t' '{print $NF}')
  if [[ -z "$MOUNT_POINT" ]]; then
    fail "Could not mount DMG"
  fi

  # Find the .app inside
  INNER_APP=$(find "$MOUNT_POINT" -name "*.app" -maxdepth 1 -type d | head -1)
  if [[ -z "$INNER_APP" ]]; then
    hdiutil detach "$MOUNT_POINT" -quiet 2>/dev/null || true
    fail "No .app found inside DMG"
  fi

  # Copy to /Applications
  APP_NAME=$(basename "$INNER_APP")
  if [[ -d "/Applications/${APP_NAME}" ]]; then
    warn "Replacing existing installation: /Applications/${APP_NAME}"
    rm -rf "/Applications/${APP_NAME}"
  fi
  cp -R "$INNER_APP" "/Applications/"
  hdiutil detach "$MOUNT_POINT" -quiet 2>/dev/null || true
  ok "Installed: /Applications/${APP_NAME}"

elif [[ -n "$APP_FILE" ]]; then
  echo -e "  Installing from app bundle: $(basename "$APP_FILE")"
  APP_NAME=$(basename "$APP_FILE")
  if [[ -d "/Applications/${APP_NAME}" ]]; then
    warn "Replacing existing installation: /Applications/${APP_NAME}"
    rm -rf "/Applications/${APP_NAME}"
  fi
  cp -R "$APP_FILE" "/Applications/"
  ok "Installed: /Applications/${APP_NAME}"

else
  fail "No .dmg or .app found in App/macOS/"
fi

# Clear quarantine (macOS blocks apps from internet/cloud downloads)
echo -e "  Clearing macOS quarantine flags..."
xattr -cr "/Applications/${APP_NAME}" 2>/dev/null || true
ok "Quarantine cleared"

# ── Step 2: Install Models ──────────────────────────────────────
log "Step 2/3 — Installing ML models..."

if [[ ! -d "$MODELS_DIR" ]]; then
  fail "Models folder not found at: $MODELS_DIR"
fi

MODELS_SIZE=$(du -sh "$MODELS_DIR" | cut -f1)
echo -e "  Installing ${MODELS_SIZE} of ML models..."
echo -e "  ${DIM}This may take a while for large model files.${NC}"

mkdir -p "$INSTALL_MODELS"

MODEL_COUNT=0
for src_dir in "$MODELS_DIR"/*/; do
  if [[ -d "$src_dir" ]]; then
    dir_name=$(basename "$src_dir")
    dir_size=$(du -sh "$src_dir" | cut -f1)
    dest="${INSTALL_MODELS}/${dir_name}"

    # Skip if already installed and same size
    if [[ -d "$dest" ]]; then
      existing_size=$(du -sh "$dest" | cut -f1)
      if [[ "$existing_size" == "$dir_size" ]]; then
        echo -e "  ${DIM}[skip] ${dir_name} (${dir_size}) — already installed${NC}"
        MODEL_COUNT=$((MODEL_COUNT + 1))
        continue
      fi
    fi

    echo -ne "  Copying ${dir_name} (${dir_size})..."
    rm -rf "$dest"
    cp -R "$src_dir" "$dest"
    echo -e " ${GREEN}done${NC}"
    MODEL_COUNT=$((MODEL_COUNT + 1))
  fi
done

# Copy loose files
find "$MODELS_DIR" -maxdepth 1 -type f -exec cp {} "$INSTALL_MODELS/" \; 2>/dev/null || true

ok "Models installed: $MODEL_COUNT directories → $INSTALL_MODELS"

# ── Step 3: Verify ──────────────────────────────────────────────
log "Step 3/3 — Verifying installation..."

ERRORS=0
if [[ ! -d "/Applications/${APP_NAME}" ]]; then
  warn "App not found at /Applications/${APP_NAME}"
  ERRORS=$((ERRORS + 1))
fi

for required_model in audio_separator diff_hiervc huggingface voicerestore; do
  if [[ ! -d "${INSTALL_MODELS}/${required_model}" ]]; then
    warn "Model missing: ${required_model}"
    ERRORS=$((ERRORS + 1))
  fi
done

if [[ $ERRORS -gt 0 ]]; then
  warn "$ERRORS issue(s) found — the app may not work correctly"
else
  ok "All checks passed"
fi

# ── Done ────────────────────────────────────────────────────────
echo ""
echo -e "${GREEN}  ═══════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}  VOXIS 4.0 DENSE — Installation Complete!${NC}"
echo -e "${GREEN}  ═══════════════════════════════════════════════════════════${NC}"
echo ""
echo -e "  ${BOLD}To launch Voxis:${NC}"
echo -e "    Open ${CYAN}Finder → Applications → ${APP_NAME}${NC}"
echo -e "    Or run: ${CYAN}open /Applications/${APP_NAME}${NC}"
echo ""
echo -e "  ${BOLD}Installed locations:${NC}"
echo -e "    App:    /Applications/${APP_NAME}"
echo -e "    Models: ${INSTALL_MODELS}"
echo ""
echo -e "  ${BOLD}To uninstall:${NC}"
echo -e "    Double-click ${CYAN}Uninstall Voxis.command${NC}"
echo ""
echo -e "  ${DIM}(c) 2026 Glass Stone LLC — CEO: Gabriel B. Rodriguez${NC}"
echo ""
echo -ne "  Press Enter to close..."
read -r
MACOS_INSTALLER
chmod +x "${DIST_DIR}/Install Voxis.command"
ok "macOS installer"

# ┌─────────────────────────────────────────────────────────────────┐
# │  macOS Uninstaller                                              │
# └─────────────────────────────────────────────────────────────────┘
cat > "${DIST_DIR}/Uninstall Voxis.command" << 'MACOS_UNINSTALL'
#!/usr/bin/env bash
# VOXIS 4.0 DENSE — macOS Uninstaller
# Copyright (c) 2026 Glass Stone LLC. All Rights Reserved.

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BOLD='\033[1m'; CYAN='\033[0;36m'; NC='\033[0m'

echo ""
echo -e "${BOLD}VOXIS 4.0 DENSE — Uninstaller${NC}"
echo ""
echo -e "This will remove Voxis from your Mac:"
echo -e "  - /Applications/Voxis 4.0 DENSE.app"
echo -e "  - ~/.voxis/ (models and settings)"
echo ""
echo -ne "${YELLOW}Are you sure? [y/N] ${NC}"
read -r REPLY
if [[ ! "$REPLY" =~ ^[Yy]$ ]]; then
  echo "Cancelled."
  exit 0
fi

echo ""
# Remove app
APP_PATH="/Applications/Voxis 4.0 DENSE.app"
if [[ -d "$APP_PATH" ]]; then
  rm -rf "$APP_PATH"
  echo -e "  ${GREEN}[OK]${NC} Removed: $APP_PATH"
else
  echo -e "  ${YELLOW}[!]${NC} Not found: $APP_PATH"
fi

# Remove models and data
VOXIS_DATA="${HOME}/.voxis"
if [[ -d "$VOXIS_DATA" ]]; then
  DATA_SIZE=$(du -sh "$VOXIS_DATA" | cut -f1)
  echo -ne "  Remove ${DATA_SIZE} of models and data? [y/N] "
  read -r REPLY2
  if [[ "$REPLY2" =~ ^[Yy]$ ]]; then
    rm -rf "$VOXIS_DATA"
    echo -e "  ${GREEN}[OK]${NC} Removed: $VOXIS_DATA"
  else
    echo -e "  ${YELLOW}[!]${NC} Kept: $VOXIS_DATA"
  fi
fi

echo ""
echo -e "${GREEN}Voxis has been uninstalled.${NC}"
echo -e "(c) 2026 Glass Stone LLC"
echo ""
echo -ne "Press Enter to close..."
read -r
MACOS_UNINSTALL
chmod +x "${DIST_DIR}/Uninstall Voxis.command"
ok "macOS uninstaller"

# ┌─────────────────────────────────────────────────────────────────┐
# │  Windows Installer (Install Voxis.bat)                          │
# └─────────────────────────────────────────────────────────────────┘
cat > "${DIST_DIR}/Install Voxis.bat" << 'WIN_INSTALLER'
@echo off
setlocal EnableDelayedExpansion
title VOXIS 4.0 DENSE - Installer

echo.
echo   ======================================================
echo   VOXIS 4.0 DENSE - Windows Installer
echo   Glass Stone LLC (c) 2026
echo   CEO: Gabriel B. Rodriguez
echo   ======================================================
echo.

:: Get the directory this script lives in
set "DIST_ROOT=%~dp0"
set "MODELS_SRC=%DIST_ROOT%Models"
set "MODELS_DEST=%LOCALAPPDATA%\Voxis\dependencies\models"
set "VOXIS_HOME=%USERPROFILE%\.voxis\dependencies\models"

:: ── Step 1: Check for NSIS installer ──────────────────────────
echo [Step 1/3] Looking for Voxis installer...

set "NSIS_EXE="
for %%f in ("%DIST_ROOT%App\Windows\*.exe") do set "NSIS_EXE=%%f"

if defined NSIS_EXE (
    echo   Found: %NSIS_EXE%
    echo   Launching Voxis Setup...
    echo.
    start /wait "" "%NSIS_EXE%"
    echo   [OK] App installation complete.
) else (
    echo   [!] No installer found in App\Windows\
    echo   [!] Build the Windows version first, or copy the .exe here.
    echo.
)

:: ── Step 2: Install Models ────────────────────────────────────
echo.
echo [Step 2/3] Installing ML models...

if not exist "%MODELS_SRC%\" (
    echo   [X] Models folder not found: %MODELS_SRC%
    goto :verify
)

:: Create destination
if not exist "%VOXIS_HOME%\" mkdir "%VOXIS_HOME%"

:: Copy each model directory
for /d %%d in ("%MODELS_SRC%\*") do (
    set "DIRNAME=%%~nxd"
    echo   Copying !DIRNAME!...
    if exist "%VOXIS_HOME%\!DIRNAME!" rmdir /s /q "%VOXIS_HOME%\!DIRNAME!"
    xcopy "%%d" "%VOXIS_HOME%\!DIRNAME!\" /e /i /q /y >nul 2>&1
    echo   [OK] !DIRNAME!
)

echo   [OK] Models installed to: %VOXIS_HOME%

:: ── Step 3: Verify ────────────────────────────────────────────
:verify
echo.
echo [Step 3/3] Verifying installation...

set ERRORS=0
for %%m in (audio_separator diff_hiervc huggingface voicerestore) do (
    if not exist "%VOXIS_HOME%\%%m\" (
        echo   [!] Missing model: %%m
        set /a ERRORS+=1
    )
)

if %ERRORS%==0 (
    echo   [OK] All checks passed.
) else (
    echo   [!] %ERRORS% model(s) missing - app may not work correctly.
)

:: ── Done ──────────────────────────────────────────────────────
echo.
echo   ======================================================
echo   VOXIS 4.0 DENSE - Installation Complete!
echo   ======================================================
echo.
echo   To launch: Start Menu ^> Voxis 4.0 DENSE
echo   Models at: %VOXIS_HOME%
echo.
echo   To uninstall: Double-click "Uninstall Voxis.bat"
echo.
echo   (c) 2026 Glass Stone LLC - All Rights Reserved
echo.
pause
WIN_INSTALLER
ok "Windows installer"

# ┌─────────────────────────────────────────────────────────────────┐
# │  Windows Uninstaller                                            │
# └─────────────────────────────────────────────────────────────────┘
cat > "${DIST_DIR}/Uninstall Voxis.bat" << 'WIN_UNINSTALL'
@echo off
title VOXIS 4.0 DENSE - Uninstaller

echo.
echo   VOXIS 4.0 DENSE - Uninstaller
echo   Glass Stone LLC (c) 2026
echo.
echo   This will remove:
echo     - Voxis application
echo     - ML models (~18 GB)
echo     - Voxis settings
echo.

set /p CONFIRM="  Are you sure? (Y/N): "
if /i not "%CONFIRM%"=="Y" (
    echo   Cancelled.
    pause
    exit /b
)

echo.

:: Remove app via standard Windows uninstaller
echo   Checking for app uninstaller...
set "UNINST="
for %%k in (
    "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Voxis 4.0 DENSE"
    "HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Voxis 4.0 DENSE"
) do (
    for /f "tokens=2*" %%a in ('reg query %%k /v UninstallString 2^>nul') do set "UNINST=%%b"
)

if defined UNINST (
    echo   Running app uninstaller...
    start /wait "" "%UNINST%"
    echo   [OK] App removed.
) else (
    echo   [!] App uninstaller not found - may already be removed.
)

:: Remove models
set "VOXIS_HOME=%USERPROFILE%\.voxis"
if exist "%VOXIS_HOME%\" (
    echo   Removing models and data...
    rmdir /s /q "%VOXIS_HOME%"
    echo   [OK] Removed: %VOXIS_HOME%
)

set "VOXIS_LOCAL=%LOCALAPPDATA%\Voxis"
if exist "%VOXIS_LOCAL%\" (
    rmdir /s /q "%VOXIS_LOCAL%"
    echo   [OK] Removed: %VOXIS_LOCAL%
)

echo.
echo   Voxis has been uninstalled.
echo   (c) 2026 Glass Stone LLC
echo.
pause
WIN_UNINSTALL
ok "Windows uninstaller"

# ┌─────────────────────────────────────────────────────────────────┐
# │  Verification Script — macOS                                    │
# └─────────────────────────────────────────────────────────────────┘
cat > "${DIST_DIR}/Verify Downloads.command" << 'VERIFY_MAC'
#!/usr/bin/env bash
# VOXIS 4.0 DENSE — Download Integrity Verifier (macOS)
# Checks SHA-256 checksums to verify no files were corrupted during transfer.

set -euo pipefail

GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'
BOLD='\033[1m'; NC='\033[0m'

DIST_ROOT="$(cd "$(dirname "$0")" && pwd)"
CHECKSUM_FILE="${DIST_ROOT}/checksums.sha256"

echo ""
echo -e "${BOLD}VOXIS 4.0 DENSE — Verifying Download Integrity${NC}"
echo ""

if [[ ! -f "$CHECKSUM_FILE" ]]; then
  echo -e "${RED}[X] checksums.sha256 not found${NC}"
  echo "    This file should be in the same folder as this script."
  echo ""
  echo -ne "Press Enter to close..."
  read -r
  exit 1
fi

TOTAL=0
PASSED=0
FAILED=0
MISSING=0

cd "$DIST_ROOT"
while IFS='  ' read -r expected_hash filepath; do
  # Skip empty lines and comments
  [[ -z "$expected_hash" || "$expected_hash" == "#"* ]] && continue

  TOTAL=$((TOTAL + 1))

  if [[ ! -f "$filepath" ]]; then
    echo -e "  ${YELLOW}[MISSING]${NC} $filepath"
    MISSING=$((MISSING + 1))
    continue
  fi

  actual_hash=$(shasum -a 256 "$filepath" | awk '{print $1}')
  if [[ "$actual_hash" == "$expected_hash" ]]; then
    echo -e "  ${GREEN}[OK]${NC} $filepath"
    PASSED=$((PASSED + 1))
  else
    echo -e "  ${RED}[FAIL]${NC} $filepath"
    echo -e "         Expected: ${expected_hash}"
    echo -e "         Got:      ${actual_hash}"
    FAILED=$((FAILED + 1))
  fi
done < "$CHECKSUM_FILE"

echo ""
echo -e "${BOLD}Results:${NC} $PASSED passed, $FAILED failed, $MISSING missing (of $TOTAL)"

if [[ $FAILED -gt 0 ]]; then
  echo -e "${RED}Some files are corrupted. Re-download them from the source.${NC}"
elif [[ $MISSING -gt 0 ]]; then
  echo -e "${YELLOW}Some files are missing. Ensure you downloaded the complete folder.${NC}"
else
  echo -e "${GREEN}All files verified — download is intact!${NC}"
fi
echo ""
echo -ne "Press Enter to close..."
read -r
VERIFY_MAC
chmod +x "${DIST_DIR}/Verify Downloads.command"
ok "macOS verification script"

# ┌─────────────────────────────────────────────────────────────────┐
# │  Verification Script — Windows                                  │
# └─────────────────────────────────────────────────────────────────┘
cat > "${DIST_DIR}/Verify Downloads.bat" << 'VERIFY_WIN'
@echo off
setlocal EnableDelayedExpansion
title VOXIS 4.0 DENSE - Verify Downloads

echo.
echo   VOXIS 4.0 DENSE - Verifying Download Integrity
echo.

set "DIST_ROOT=%~dp0"
set "CHECKSUM_FILE=%DIST_ROOT%checksums.sha256"

if not exist "%CHECKSUM_FILE%" (
    echo   [X] checksums.sha256 not found
    echo       This file should be in the same folder as this script.
    pause
    exit /b 1
)

set TOTAL=0
set PASSED=0
set FAILED=0
set MISSING=0

cd /d "%DIST_ROOT%"
for /f "tokens=1,2 delims= " %%a in (%CHECKSUM_FILE%) do (
    set /a TOTAL+=1
    set "HASH=%%a"
    set "FPATH=%%b"

    if not exist "!FPATH!" (
        echo   [MISSING] !FPATH!
        set /a MISSING+=1
    ) else (
        for /f "tokens=1" %%h in ('certutil -hashfile "!FPATH!" SHA256 2^>nul ^| findstr /r "^[0-9a-f]"') do set "ACTUAL=%%h"
        if "!ACTUAL!"=="!HASH!" (
            echo   [OK] !FPATH!
            set /a PASSED+=1
        ) else (
            echo   [FAIL] !FPATH!
            set /a FAILED+=1
        )
    )
)

echo.
echo   Results: %PASSED% passed, %FAILED% failed, %MISSING% missing (of %TOTAL%)

if %FAILED% gtr 0 (
    echo   Some files are corrupted. Re-download them.
) else if %MISSING% gtr 0 (
    echo   Some files are missing. Download the complete folder.
) else (
    echo   All files verified - download is intact!
)
echo.
pause
VERIFY_WIN
ok "Windows verification script"

# ┌─────────────────────────────────────────────────────────────────┐
# │  README                                                         │
# └─────────────────────────────────────────────────────────────────┘
cat > "${DIST_DIR}/README.txt" << 'README'
===============================================================
  VOXIS 4.0 DENSE — Professional Audio Restoration
  Copyright (c) 2026 Glass Stone LLC. All Rights Reserved.
  CEO: Gabriel B. Rodriguez
===============================================================

  Thank you for downloading Voxis!


  QUICK START
  -----------

  macOS:
    1. Double-click "Install Voxis.command"
    2. Follow the on-screen prompts
    3. Open Voxis from Applications

  Windows:
    1. Double-click "Install Voxis.bat"
    2. Follow the on-screen prompts
    3. Open Voxis from the Start Menu


  VERIFY YOUR DOWNLOAD
  --------------------

  Large downloads can sometimes get corrupted in transit.
  To verify all files are intact:

    macOS:   Double-click "Verify Downloads.command"
    Windows: Double-click "Verify Downloads.bat"


  WHAT'S IN THIS FOLDER
  ---------------------

  Install Voxis.command    macOS installer (double-click)
  Install Voxis.bat        Windows installer (double-click)
  Uninstall Voxis.command  macOS uninstaller
  Uninstall Voxis.bat      Windows uninstaller
  Verify Downloads.*       Integrity verification scripts
  checksums.sha256         SHA-256 checksums for all files

  App/macOS/               macOS application (.dmg or .app)
  App/Windows/             Windows installer (.exe)
  Engine/                  Trinity V8.2 audio engine binary
  Models/                  ML model weights (~18 GB)
    audio_separator/       Vocal/instrument separation
    deepfilternet/         Noise reduction
    diff_hiervc/           Voice conversion
    huggingface/           Foundation models (wav2vec2, BigVGAN)
    voicerestore/          Voice restoration


  SYSTEM REQUIREMENTS
  -------------------

  macOS:
    - macOS 12 (Monterey) or later
    - Apple Silicon (M1/M2/M3/M4) or Intel
    - 25 GB free disk space
    - 16 GB RAM recommended

  Windows:
    - Windows 10 (64-bit) or later
    - 25 GB free disk space
    - 16 GB RAM recommended
    - NVIDIA GPU recommended (CUDA) but not required


  UNINSTALL
  ---------

  macOS:   Double-click "Uninstall Voxis.command"
  Windows: Double-click "Uninstall Voxis.bat"

  Or manually:
    macOS:   Delete /Applications/Voxis 4.0 DENSE.app
             Delete ~/.voxis/
    Windows: Use Add/Remove Programs
             Delete %USERPROFILE%\.voxis\


  TROUBLESHOOTING
  ---------------

  "Voxis can't be opened because it is from an unidentified developer"
    Right-click the app > Open > Open.
    Or: run the installer, which clears this automatically.

  "Models not found" error in the app
    Re-run the installer to copy models to the correct location.
    Models are stored at: ~/.voxis/dependencies/models/

  App crashes on launch
    Ensure you have enough free RAM (16 GB recommended).
    Check that all models were fully downloaded (run Verify).


  SUPPORT
  -------

  For issues or questions, contact Glass Stone LLC.


  LICENSE
  -------

  VOXIS 4.0 DENSE is proprietary software.
  Copyright (c) 2026 Glass Stone LLC. All Rights Reserved.
  Unauthorized distribution is prohibited.

  CEO: Gabriel B. Rodriguez

===============================================================
README
ok "README.txt"

# ═══════════════════════════════════════════════════════════════════
# PHASE 4: GENERATE CHECKSUMS
# ═══════════════════════════════════════════════════════════════════

log "PHASE 4 — Generating SHA-256 checksums..."

cd "$DIST_DIR"
CHECKSUM_FILE="checksums.sha256"

# Find all real files (skip dirs, symlinks, the checksum file itself)
{
  echo "# VOXIS 4.0 DENSE — SHA-256 Checksums"
  echo "# Generated: $(date -u '+%Y-%m-%d %H:%M UTC')"
  echo "# ${COPYRIGHT}"
  echo "#"

  find . -type f \
    ! -name "checksums.sha256" \
    ! -name ".DS_Store" \
    ! -name "Thumbs.db" \
    | sort \
    | while read -r filepath; do
      hash=$(shasum -a 256 "$filepath" | awk '{print $1}')
      echo "${hash}  ${filepath}"
    done
} > "$CHECKSUM_FILE"

CHECKSUM_COUNT=$(grep -c "^[0-9a-f]" "$CHECKSUM_FILE" || echo "0")
ok "Generated $CHECKSUM_COUNT checksums → checksums.sha256"

# ═══════════════════════════════════════════════════════════════════
# PHASE 5: SUMMARY
# ═══════════════════════════════════════════════════════════════════

log "Distribution ready!"
echo ""

DIST_TOTAL=$(du -sh "$DIST_DIR" | cut -f1)

echo -e "${GREEN}  ═══════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}  VOXIS 4.0 DENSE — Distribution Built Successfully!${NC}"
echo -e "${GREEN}  ═══════════════════════════════════════════════════════════${NC}"
echo ""
echo -e "  ${BOLD}Location:${NC}  dist/${DIST_NAME}/"
echo -e "  ${BOLD}Total size:${NC} ${DIST_TOTAL}"
echo ""
echo -e "  ${BOLD}Contents:${NC}"

# Show directory sizes
for subdir in App Engine Models; do
  if [[ -d "$DIST_DIR/$subdir" ]]; then
    size=$(du -sh "$DIST_DIR/$subdir" | cut -f1)
    echo -e "    $subdir/  ($size)"
  fi
done

echo ""
echo -e "  ${BOLD}To share via cloud storage:${NC}"
echo -e "    1. Upload the entire ${CYAN}dist/${DIST_NAME}/${NC} folder"
echo -e "       to Google Drive, Dropbox, OneDrive, etc."
echo -e "    2. Share the folder link with recipients"
echo -e "    3. Recipients download the folder and run:"
echo -e "       macOS:   ${CYAN}Install Voxis.command${NC} (double-click)"
echo -e "       Windows: ${CYAN}Install Voxis.bat${NC} (double-click)"
echo ""
echo -e "  ${DIM}(c) 2026 Glass Stone LLC — CEO: Gabriel B. Rodriguez${NC}"
echo ""
