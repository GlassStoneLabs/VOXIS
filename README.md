# VOXIS 4.0 DENSE

**Powered by Trinity V8.2 | Built by Glass Stone LLC**
**CEO: Gabriel B. Rodriguez | © 2026**
The code was assisted by Claude 4.6 opus, and Google Gemini was used to prototype the UI. The majority of the development was done manually.

## Overview

Voxis 4.0 DENSE is a professional-grade desktop application for audio restoration and
enhancement. It transforms degraded, low-quality audio into clean, high-resolution
stereo output through a multi-stage AI pipeline driven by the Trinity V8.2 engine.

The interface follows the **Hudson Design Language v4** ("v5 Dense") — a layered glass
aesthetic (Glassy · Liquid Glass · E‑Ink) with the Hudson palette, restrained motion,
and an information-dense working surface.

---

## The Trinity V8.2 Pipeline

| Step | Module | Technology |
|------|--------|------------|
| 1 | **Ingest** | FFmpeg universal decoder (WAV, MP3, MP4, MOV, MKV) |
| 2 | **Separate** | Glass Stone Separator — BS-RoFormer vocal extraction |
| 3 | **Analyze** | Spectrum & RMS noise profiling with Auto-EQ detection |
| 4 | **Denoise** | DeepFilterNet3 — HIGH (48dB) or EXTREME (100dB) |
| 5 | **Upscale** | AudioSR latent diffusion → 48kHz stereo |
| 6 | **Master** | Phase Limiter + Stereo Width (Pedalboard) |
| 7 | **Export** | 24-bit WAV or FLAC |

---

## Installing on a New Device

### Option A — DMG Installer (End Users, macOS)

1. Download `Voxis 4.0 DENSE-4.0.0-arm64.dmg` from the [Releases](../../releases) page
2. Open the DMG and drag **Voxis 4.0 DENSE** to `/Applications`
3. On first launch, right-click → Open (bypasses Gatekeeper on first run)
4. No additional dependencies required — everything is bundled

> **Note:** First launch may take 10–30 seconds while the Trinity Engine unpacks.
> Requires macOS 12.0+ and Apple M-series chip.

---

### Option B — Build from Source (Developers, macOS)

#### 1. System Prerequisites

```bash
# Install Homebrew (if not installed)
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# Install required system tools
brew install python@3.11 node ffmpeg git

# Verify
python3 --version   # must be 3.11+
node --version      # must be 20+
ffmpeg -version
```

#### 2. Clone Repository

```bash
git clone --recurse-submodules https://github.com/GlassStoneLabs/VOXIS.git
cd VOXIS
```

#### 3. Install Python Dependencies

```bash
# Pin versions required for binary compatibility
pip3 install "setuptools==69.5.1" "numpy<2.0"
pip3 install -r trinity_engine/requirements.txt
pip3 install pyinstaller
```

#### 4. Run the Automated Build

```bash
./build_scripts/build_voxis_desktop.sh
```

This will:
- Compile `trinity_v8_core` binary via PyInstaller (~5–15 min, requires GPU memory)
- Stage the sidecar into `app/src-tauri/binaries/`
- Build the Tauri frontend + native bundle (`npm run tauri:build`)
- Output DMG to `app/src-tauri/target/release/bundle/`

#### 5. Skip Python build (if binary already exists)

```bash
./build_scripts/build_voxis_desktop.sh --skip-python
```

---

### Option C — Dev Mode (Hot Reload)

```bash
cd app
npm install
npm run tauri:dev   # Vite dev server + Tauri shell with hot reload
```

> Requires the `trinity_v8_core` sidecar in `app/src-tauri/binaries/` for engine
> features. Build it once with `./compile.sh --skip-python` first.

---

## Known Build Notes

| Issue | Fix |
|-------|-----|
| `pkg_resources.NullProvider` crash | Pin `setuptools==69.5.1` before PyInstaller build |
| `numpy.core._multiarray_umath` crash | Pin `numpy<2.0` before PyInstaller build |
| First launch slow | Normal — Trinity Engine unpacks on first run |
| Gatekeeper blocks on macOS | Right-click → Open on first launch |

---

## Platforms

| Platform | Status | Installer |
|----------|--------|-----------|
| macOS M-Series | ✓ Primary | `.dmg` |
| Windows x86_64 | Planned | `.exe` (NSIS) |

---

## Architecture

```
Voxis V4.0.0 DENSE
├── app/                         Desktop app (Tauri 2 + React 19 / TypeScript)
│   ├── src/
│   │   ├── App.tsx              Main UI (Hudson v4 "v5 Dense")
│   │   ├── App.css              Design-token system + layout
│   │   ├── updater.ts           Auto-update client
│   │   └── components/
│   │       └── UpdateBanner.tsx Update-notification UI
│   └── src-tauri/               Rust host
│       ├── src/lib.rs           Commands, sidecar launch, IPC events
│       ├── src/supervisor.rs    Sidecar health/crash watchdog
│       ├── src/license.rs       AES license activation/validation
│       └── tauri.conf.json      App + updater configuration
├── trinity_engine/              Python backend — Trinity V8.2 engine
│   ├── trinity_core.py          7-stage pipeline orchestrator
│   ├── model_registry.py        Bundled-model registry (source of truth)
│   └── modules/                 Stage wrappers (separator, diff_hiervc,
│                                dfn_wrapper, audiosr, mastering_phase, …)
├── build_scripts/ · compile.sh · Makefile   Build automation
└── trinity_v8_core.spec         PyInstaller freeze spec
```

> **Binary note:** `trinity_v8_core` (~630MB) is not tracked in git.
> Build via `./build_scripts/build_voxis_desktop.sh` or download from Releases.

---

## Auto-Updates

Voxis ships a built-in updater (Tauri v2). On launch it silently checks GitHub
Releases; when a newer **signed** build is available, a banner offers
**Install & Relaunch**. Click the header version line any time to check manually.
Updates are cryptographically verified against the public key in
`app/src-tauri/tauri.conf.json`; the matching private key lives only in CI secrets.

## Cutting a Release

1. Build the platform sidecars and upload them to a `vX.Y.Z-binaries` **pre-release**
   (too large for git — see `build_scripts/`).
2. Bump the version in `app/package.json`, root `package.json`,
   `app/src-tauri/Cargo.toml` and `app/src-tauri/tauri.conf.json`.
3. Ensure repo secrets `TAURI_SIGNING_PRIVATE_KEY` and
   `TAURI_SIGNING_PRIVATE_KEY_PASSWORD` are set.
4. Tag and push: `git tag vX.Y.Z && git push --tags`.

`.github/workflows/release.yml` then builds + signs each platform, publishes the
GitHub Release, and uploads `latest.json` so installed apps auto-update.

## Copyright

Copyright © 2026 Glass Stone LLC. All Rights Reserved.
CEO: Gabriel B. Rodriguez | 


See `LICENSE.md` for full terms.

---

*VOXIS .*
