# ═══════════════════════════════════════════════════════════════════
#  VOXIS 4.0 DENSE — Distribution Builder
#  Copyright (c) 2026 Glass Stone LLC. All Rights Reserved.
#  CEO: Gabriel B. Rodriguez
#
#  Creates a cloud-ready distribution folder for easy sharing.
#  Models are now fully embedded in the Tauri app bundle.
#
#  Usage:
#    ./make_dist.sh                    Build & package everything
#    ./make_dist.sh --skip-build       Package using existing build artifacts
#
#  Output:  dist/Voxis-4.0.0-Dense/
#    ├── macOS/  ← Voxis.app (lightweight) or .dmg
#    └── Windows/ ← Voxis-Setup.exe (NSIS)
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
mkdir -p "$DIST_DIR"/{macOS,Windows}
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
    cp "$MAC_DMG" "$DIST_DIR/macOS/"
    DMG_SIZE=$(du -sh "$MAC_DMG" | cut -f1)
    ok "macOS DMG copied ($DMG_SIZE)"
  elif [[ -n "$MAC_APP" ]]; then
    cp -R "$MAC_APP" "$DIST_DIR/macOS/"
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
    cp "$WIN_EXE" "$DIST_DIR/Windows/"
    EXE_SIZE=$(du -sh "$WIN_EXE" | cut -f1)
    ok "Windows installer copied ($EXE_SIZE)"
  else
    info "No Windows build found (expected — build on Windows with make_dist_win.ps1)"
  fi

  # Engine sidecar binary
  SIDECAR_BIN="${TAURI_DIR}/binaries/trinity_v8_core-${TARGET_TRIPLE}"
  if [[ -f "$SIDECAR_BIN" ]]; then
    cp "$SIDECAR_BIN" "$DIST_DIR/"
    ok "Engine sidecar copied"
  fi
fi

echo ""
echo -e "${GREEN}  ═══════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}  VOXIS 4.0 DENSE — Distribution Ready!${NC}"
echo -e "${GREEN}  ═══════════════════════════════════════════════════════════${NC}"
echo ""
echo -e "  Files are ready in: ${DIST_DIR}"
echo ""
