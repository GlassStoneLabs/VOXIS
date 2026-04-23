#!/usr/bin/env bash
# VOXIS V4.0.0 DENSE — Build Script
# Copyright (c) 2026 Glass Stone LLC. All Rights Reserved.
# CEO: Gabriel B. Rodriguez
#
# This is a convenience wrapper. The canonical build script is:
#   build_scripts/build_voxis_desktop.sh
#
# Usage:
#   ./compile.sh              Full build (sidecar + Tauri DMG/EXE)
#   ./compile.sh --clean      Clean + full build
#   ./compile.sh --skip-python  Skip Python engine rebuild

set -euo pipefail
exec "$(dirname "$0")/build_scripts/build_voxis_desktop.sh" "$@"
