#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════
#  VOXIS 4.0 DENSE — One-Command Setup
#  Copyright (c) 2026 Glass Stone LLC. All Rights Reserved.
#  CEO: Gabriel B. Rodriguez
#
#  Installs everything needed to build and run Voxis as a native app.
#  After this script completes, you have a working .dmg or .deb.
#
#  Usage:
#    chmod +x setup.sh && ./setup.sh
#
#  What it does:
#    1. Installs system deps (Python 3.11, FFmpeg, Rust, Node.js)
#    2. Creates Python venv + installs all ML dependencies
#    3. Verifies bundled model weights (~9.7 GB)
#    4. Builds the Trinity V8.2 sidecar binary (PyInstaller)
#    5. Installs frontend dependencies (React + Tauri)
#    6. Builds the native desktop app (DMG / DEB / EXE)
# ═══════════════════════════════════════════════════════════════════

set -euo pipefail

# ── Colors ────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

log()  { echo -e "\n${BOLD}${BLUE}>>>${NC} ${BOLD}$*${NC}"; }
ok()   { echo -e "  ${GREEN}[OK]${NC} $*"; }
warn() { echo -e "  ${YELLOW}[!]${NC} $*"; }
fail() { echo -e "  ${RED}[X] $*${NC}"; exit 1; }

ROOT="$(cd "$(dirname "$0")" && pwd)"
VENV="$ROOT/venv"
ENGINE="$ROOT/trinity_engine"
APP="$ROOT/app"
TAURI="$APP/src-tauri"

# ── Detect platform ──────────────────────────────────────────────
OS="$(uname -s)"
ARCH="$(uname -m)"
IS_MAC=false; IS_LINUX=false
[[ "$OS" == "Darwin" ]] && IS_MAC=true
[[ "$OS" == "Linux" ]] && IS_LINUX=true

case "${OS}-${ARCH}" in
  Darwin-arm64)   TARGET_TRIPLE="aarch64-apple-darwin" ;;
  Darwin-x86_64)  TARGET_TRIPLE="x86_64-apple-darwin" ;;
  Linux-x86_64)   TARGET_TRIPLE="x86_64-unknown-linux-gnu" ;;
  Linux-aarch64)  TARGET_TRIPLE="aarch64-unknown-linux-gnu" ;;
  *)              TARGET_TRIPLE="${ARCH}-unknown-${OS,,}" ;;
esac

echo ""
echo -e "${CYAN}  ██╗   ██╗ ██████╗ ██╗  ██╗██╗███████╗${NC}"
echo -e "${CYAN}  ██║   ██║██╔═══██╗╚██╗██╔╝██║██╔════╝${NC}"
echo -e "${CYAN}  ██║   ██║██║   ██║ ╚███╔╝ ██║███████╗${NC}"
echo -e "${CYAN}  ╚██╗ ██╔╝██║   ██║ ██╔██╗ ██║╚════██║${NC}"
echo -e "${CYAN}   ╚████╔╝ ╚██████╔╝██╔╝ ██╗██║███████║${NC}"
echo -e "${CYAN}    ╚═══╝   ╚═════╝ ╚═╝  ╚═╝╚═╝╚══════╝${NC}"
echo -e "  ${BOLD}V4.0.0 DENSE${NC} | Glass Stone LLC (c) 2026"
echo -e "  CEO: Gabriel B. Rodriguez"
echo -e "  Platform: ${OS} ${ARCH} (${TARGET_TRIPLE})"
echo ""

# ═══════════════════════════════════════════════════════════════════
# STEP 1: System Dependencies
# ═══════════════════════════════════════════════════════════════════
log "STEP 1/6 — Installing system dependencies..."

# Homebrew (macOS)
if $IS_MAC && ! command -v brew &>/dev/null; then
  warn "Homebrew not found. Installing..."
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi

# Python 3.11 (hard-coded — required for ML dependency compatibility)
PYTHON3="/opt/homebrew/bin/python3.11"
if [[ ! -x "$PYTHON3" ]]; then
  warn "Python 3.11 not found at $PYTHON3 — installing via Homebrew..."
  if $IS_MAC; then
    brew install python@3.11
  elif $IS_LINUX; then
    sudo apt-get update && sudo apt-get install -y python3.11 python3.11-venv
    PYTHON3="python3.11"
  else
    fail "Python 3.11 required. Install from: https://python.org/downloads/"
  fi
fi
ok "Python: $("$PYTHON3" --version)"

# FFmpeg
if ! command -v ffmpeg &>/dev/null; then
  if $IS_MAC; then
    brew install ffmpeg
  elif $IS_LINUX; then
    sudo apt-get install -y ffmpeg
  else
    fail "FFmpeg required. Install manually."
  fi
fi
ok "FFmpeg: $(ffmpeg -version 2>&1 | head -1 | awk '{print $3}')"

# Node.js
if ! command -v node &>/dev/null; then
  if $IS_MAC; then
    brew install node
  elif $IS_LINUX; then
    curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
    sudo apt-get install -y nodejs
  else
    fail "Node.js required. Install from nodejs.org"
  fi
fi
ok "Node.js: $(node --version)"

# Rust
if ! command -v cargo &>/dev/null; then
  warn "Rust not found. Installing via rustup..."
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
  source "$HOME/.cargo/env"
fi
ok "Rust: $(rustc --version 2>/dev/null | awk '{print $2}' || echo 'installed')"

# Linux: Tauri system deps
if $IS_LINUX; then
  sudo apt-get install -y libwebkit2gtk-4.1-dev libappindicator3-dev librsvg2-dev patchelf 2>/dev/null || true
  ok "Linux Tauri deps installed"
fi

# ═══════════════════════════════════════════════════════════════════
# STEP 2: Python Virtual Environment + ML Dependencies
# ═══════════════════════════════════════════════════════════════════
log "STEP 2/6 — Setting up Python environment..."

if [ ! -d "$VENV" ]; then
  "$PYTHON3" -m venv "$VENV"
  ok "Virtual environment created"
else
  ok "Virtual environment exists"
fi
source "$VENV/bin/activate"

"$PYTHON3" -m pip install --upgrade pip wheel --quiet
"$PYTHON3" -m pip install "setuptools==69.5.1" --quiet
"$PYTHON3" -m pip install -r "$ROOT/requirements.txt" --quiet
"$PYTHON3" -m pip install --no-deps audiosr==0.0.7 --quiet
"$PYTHON3" -m pip install pyinstaller --quiet
ok "All Python dependencies installed"

# ═══════════════════════════════════════════════════════════════════
# STEP 3: Verify Bundled Models
# ═══════════════════════════════════════════════════════════════════
log "STEP 3/6 — Verifying bundled ML models..."

MODELS_DIR="$ENGINE/dependencies/models"
if [ -d "$MODELS_DIR" ]; then
  MODEL_SIZE=$(du -sh "$MODELS_DIR" 2>/dev/null | cut -f1)
  ok "Models directory: $MODELS_DIR ($MODEL_SIZE)"
  cd "$ENGINE" && "$PYTHON3" model_registry.py 2>/dev/null || true
  cd "$ROOT"
else
  warn "Models not found at $MODELS_DIR"
  warn "Models will be looked for at ~/.voxis/dependencies/models/ at runtime"
fi

# ═══════════════════════════════════════════════════════════════════
# STEP 4: Build Trinity V8.2 Sidecar (PyInstaller)
# ═══════════════════════════════════════════════════════════════════
log "STEP 4/6 — Building Trinity V8.2 engine (PyInstaller)..."

cd "$ROOT"
SPEC_FILE="$ROOT/trinity_v8_core.spec"
if [ ! -f "$SPEC_FILE" ]; then
  fail "PyInstaller spec not found: $SPEC_FILE"
fi

"$PYTHON3" -m PyInstaller --noconfirm --clean "$SPEC_FILE"

BIN_OUT="$TAURI/binaries"
mkdir -p "$BIN_OUT"
cp "$ROOT/dist/trinity_v8_core" "$BIN_OUT/trinity_v8_core-${TARGET_TRIPLE}"
chmod +x "$BIN_OUT/trinity_v8_core-${TARGET_TRIPLE}"
ok "Sidecar: $BIN_OUT/trinity_v8_core-${TARGET_TRIPLE}"

# ═══════════════════════════════════════════════════════════════════
# STEP 5: Install Frontend Dependencies
# ═══════════════════════════════════════════════════════════════════
log "STEP 5/6 — Installing frontend dependencies..."

export PATH="/opt/homebrew/bin:${HOME}/.cargo/bin:/usr/local/bin:${PATH}"
cd "$APP"
/opt/homebrew/bin/npm ci
ok "Frontend ready"

# ═══════════════════════════════════════════════════════════════════
# STEP 6: Build Tauri Desktop App
# ═══════════════════════════════════════════════════════════════════
log "STEP 6/6 — Building native desktop app (Tauri)..."

cd "$APP"
if $IS_MAC; then
  /opt/homebrew/bin/npm run tauri:build:mac
elif $IS_LINUX; then
  npm run tauri:build
fi
ok "Tauri build complete"

# ═══════════════════════════════════════════════════════════════════
# Done!
# ═══════════════════════════════════════════════════════════════════
BUNDLE_DIR="$TAURI/target/release/bundle"
echo ""
echo -e "${GREEN}  ═══════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}  [OK] VOXIS 4.0 DENSE — Build Complete!${NC}"
echo -e "${GREEN}  ═══════════════════════════════════════════════════════════${NC}"
echo ""

if [ -d "$BUNDLE_DIR" ]; then
  echo -e "  ${BOLD}Installers:${NC}"
  find "$BUNDLE_DIR" \( -name "*.dmg" -o -name "*.deb" -o -name "*.AppImage" \) 2>/dev/null | while read -r f; do
    SIZE=$(du -sh "$f" | cut -f1)
    echo -e "    ${GREEN}>${NC} $(basename "$f")  ($SIZE)"
  done
  echo ""
fi

echo -e "  ${BOLD}To install:${NC}"
if $IS_MAC; then
  DMG=$(find "$BUNDLE_DIR" -name "*.dmg" 2>/dev/null | head -1)
  if [ -n "$DMG" ]; then
    echo -e "    ${CYAN}open${NC} \"$DMG\""
  fi
fi
echo ""
echo -e "  ${BOLD}To run in dev mode:${NC}"
echo -e "    ${CYAN}make dev${NC}"
echo ""
echo -e "  (c) 2026 Glass Stone LLC — CEO: Gabriel B. Rodriguez"
echo ""
