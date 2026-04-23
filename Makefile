# VOXIS V4.0.0 DENSE — Build System
# Copyright (c) 2026 Glass Stone LLC. All Rights Reserved.
# CEO: Gabriel B. Rodriguez
#
# Usage:
#   make install    — Install all dependencies (Python + Node.js + Rust)
#   make build      — Build the full desktop app (DMG / EXE)
#   make dev        — Run the app in development mode
#   make engine     — Build only the Python sidecar binary
#   make frontend   — Build only the React frontend
#   make check      — Verify models + pipeline imports
#   make clean      — Remove build artifacts

.PHONY: install build dev engine frontend check clean dist help

SHELL := /bin/bash
ROOT  := $(shell pwd)
APP   := $(ROOT)/app
ENGINE := $(ROOT)/trinity_engine

# Auto-detect platform
UNAME_S := $(shell uname -s)
UNAME_M := $(shell uname -m)
ifeq ($(UNAME_S)-$(UNAME_M),Darwin-arm64)
  TARGET_TRIPLE := aarch64-apple-darwin
  SPEC := trinity_v8_core.spec
else ifeq ($(UNAME_S)-$(UNAME_M),Darwin-x86_64)
  TARGET_TRIPLE := x86_64-apple-darwin
  SPEC := trinity_v8_core.spec
else ifeq ($(UNAME_S),Linux)
  TARGET_TRIPLE := $(UNAME_M)-unknown-linux-gnu
  SPEC := trinity_v8_core.spec
else
  TARGET_TRIPLE := x86_64-pc-windows-msvc
  SPEC := trinity_v8_core_win.spec
endif

PYTHON      := /opt/homebrew/bin/python3.11
PIP         := $(PYTHON) -m pip
PYINSTALLER := $(PYTHON) -m PyInstaller
NODE        := /opt/homebrew/bin/node
NPM         := PATH=/opt/homebrew/bin:$(HOME)/.cargo/bin:$$PATH /opt/homebrew/bin/npm
CARGO       := $(HOME)/.cargo/bin/cargo
RUSTC       := $(HOME)/.cargo/bin/rustc

SIDECAR_DIR := $(APP)/src-tauri/binaries
SIDECAR     := $(SIDECAR_DIR)/trinity_v8_core-$(TARGET_TRIPLE)

help: ## Show this help
	@echo ""
	@echo "  VOXIS 4.0 DENSE — Build System"
	@echo "  Glass Stone LLC (c) 2026"
	@echo ""
	@grep -E '^[a-zA-Z_-]+:.*##' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'
	@echo ""

install: ## Install all dependencies (Python 3.11 + Node.js)
	@echo ">> Python: $(PYTHON)"
	@$(PYTHON) --version
	@echo ">> Installing Python dependencies..."
	$(PIP) install --upgrade pip wheel
	$(PIP) install "setuptools==69.5.1"
	$(PIP) install -r requirements.txt
	$(PIP) install --no-deps audiosr==0.0.7
	$(PIP) install pyinstaller
	@echo ">> Installing Node.js dependencies..."
	cd $(APP) && $(NPM) install
	@echo ""
	@echo "[OK] All dependencies installed."

engine: ## Build the Python sidecar binary (PyInstaller)
	@echo ">> Building Trinity V8.2 Engine ($(TARGET_TRIPLE))..."
	$(PYINSTALLER) --noconfirm --clean $(SPEC)
	mkdir -p $(SIDECAR_DIR)
	cp dist/trinity_v8_core$(if $(findstring windows,$(TARGET_TRIPLE)),.exe,) $(SIDECAR)$(if $(findstring windows,$(TARGET_TRIPLE)),.exe,)
	chmod +x $(SIDECAR)$(if $(findstring windows,$(TARGET_TRIPLE)),.exe,) 2>/dev/null || true
	@echo "[OK] Sidecar staged: $(SIDECAR)"

frontend: ## Build the React frontend (Vite)
	cd $(APP) && $(NPM) run build

build: engine ## Build the full desktop app (sidecar + Tauri bundle)
	@echo ">> Building Tauri desktop app..."
	cd $(APP) && PATH=/opt/homebrew/bin:$(HOME)/.cargo/bin:$$PATH /opt/homebrew/bin/npm ci && PATH=/opt/homebrew/bin:$(HOME)/.cargo/bin:$$PATH /opt/homebrew/bin/npm run tauri:build
	@echo ""
	@echo "[OK] Build complete. Installers:"
	@find $(APP)/src-tauri/target/release/bundle -name "*.dmg" -o -name "*.exe" -o -name "*.deb" -o -name "*.AppImage" 2>/dev/null | while read f; do echo "  $$f"; done
	@echo ""

dev: ## Run the app in development mode (hot-reload)
	cd $(APP) && PATH=/opt/homebrew/bin:$(HOME)/.cargo/bin:$$PATH /opt/homebrew/bin/npm run tauri:dev

check: ## Verify bundled models + pipeline imports
	@echo ">> Checking models..."
	cd $(ENGINE) && $(PYTHON) model_registry.py
	@echo ""
	@echo ">> Verifying pipeline imports..."
	cd $(ENGINE) && $(PYTHON) -c "\
	import sys; \
	modules = [ \
	    'modules.ingest', 'modules.device_utils', 'modules.pipeline_cache', \
	    'modules.retry_engine', 'modules.error_telemetry', \
	    'modules.spectrum_analyzer', 'modules.uvr_processor', \
	    'modules.voicerestore_wrapper', 'modules.upsampler', \
	    'modules.mastering_phase' \
	]; \
	failed = 0; \
	[(__import__(m), print(f'  [OK] {m}')) if True else None for m in modules]; \
	" 2>&1 || echo "[WARN] Some modules failed — models may not be installed yet"
	@echo "[OK] Check complete."

dist: build ## Build shareable distribution folder (for cloud storage)
	@echo ">> Creating distribution package..."
	./make_dist.sh --skip-build
	@echo ""

clean: ## Remove build artifacts
	rm -rf dist/ build/ $(ROOT)/*.egg-info
	rm -rf $(APP)/dist $(APP)/src-tauri/target/release/bundle
	rm -f $(SIDECAR_DIR)/trinity_v8_core-*
	@echo "[OK] Cleaned."
