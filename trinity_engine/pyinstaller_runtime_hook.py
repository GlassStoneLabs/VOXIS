# VOXIS V4.0.0 DENSE — PyInstaller Runtime Hook
# Copyright © 2026 Glass Stone LLC. All Rights Reserved.
# CEO: Gabriel B. Rodriguez
#
# This hook runs BEFORE any application code when the frozen sidecar starts.
# It patches torch.jit.script to be a no-op decorator because TorchScript's
# JIT compiler calls inspect.getsourcelines() which fails inside PyInstaller
# bundles (bytecode-only, no .py source available to the inspect module).
#
# Affected: x_transformers.attend.softclamp (the only @torch.jit.script in
# the dependency tree). The function still works — it just runs as regular
# Python instead of being JIT-compiled to TorchScript IR.

import os
import sys

if getattr(sys, 'frozen', False):
    # Ensure common tool paths are on PATH (ffmpeg, ffprobe, etc.)
    _extra_paths = ["/opt/homebrew/bin", "/usr/local/bin"]
    _current_path = os.environ.get("PATH", "")
    for _p in _extra_paths:
        if _p not in _current_path:
            _current_path = _p + os.pathsep + _current_path
    os.environ["PATH"] = _current_path

    try:
        import torch

        # Patch torch.jit.script to no-op (PyInstaller can't provide .py source)
        _original_jit_script = torch.jit.script

        def _noop_jit_script(obj=None, *args, **kwargs):
            """Pass-through decorator: returns the function/class unmodified."""
            if obj is not None:
                return obj
            return lambda fn: fn

        torch.jit.script = _noop_jit_script

        # Disable torch.compile in frozen binaries — causes recursion with CoreML
        if hasattr(torch, 'compile'):
            torch.compile = lambda model, *a, **kw: model
    except ImportError:
        pass
