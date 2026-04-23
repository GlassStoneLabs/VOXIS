#!/usr/bin/env python3
"""
VOXIS V4.0.0 DENSE — Model Registry (Hard-Coded Local)
Copyright © 2026 Glass Stone LLC. All Rights Reserved.
CEO: Gabriel B. Rodriguez

All models are bundled locally within the application. No downloads,
no network access, no cloud infrastructure required. Fully offline.

Model locations:
  - Dev:    trinity_engine/dependencies/models/
  - Frozen: ~/.voxis/dependencies/models/
"""

import os
import sys
import platform


# ── Base directory (frozen binary → ~/.voxis/, dev → trinity_engine/) ─────

from modules.path_utils import get_models_base


# ── Model Definitions (Hard-Coded — No Download URLs) ───────────────────────

MODELS = [
    # ── GS-PRISM (BS-RoFormer voice isolation) ─────────────────────────────
    {
        "id":          "gs_prism_bsroformer",
        "name":        "GS-PRISM (BS-RoFormer)",
        "stage":       "SEPARATE",
        "filename":    "model_bs_roformer_ep_317_sdr_12.9755.ckpt",
        "subdir":      "audio_separator",
        "size_mb":     610,
        "required":    True,
        "description": "Band-Split RoFormer transformer for vocal isolation (SDR 12.97)",
        "download_url":"https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/model_bs_roformer_ep_317_sdr_12.9755.ckpt"
    },
    {
        "id":          "gs_prism_bsroformer_yaml",
        "name":        "GS-PRISM Config",
        "stage":       "SEPARATE",
        "filename":    "model_bs_roformer_ep_317_sdr_12.9755.yaml",
        "subdir":      "audio_separator",
        "size_mb":     0.01,
        "required":    True,
        "description": "BS-RoFormer model configuration YAML",
        "download_url":"https://raw.githubusercontent.com/ZFTurbo/Music-Source-Separation-Training/main/configs/viperx/model_bs_roformer_ep_317_sdr_12.9755.yaml"
    },

    # ── GS-REFINE (Diff-HierVC vocal refinement) ──────────────────────────
    {
        "id":          "gs_refine_diffhier",
        "name":        "GS-REFINE (Diff-HierVC)",
        "stage":       "REFINE",
        "filename":    "model_diffhier.pth",
        "subdir":      "diff_hiervc",
        "size_mb":     70,
        "required":    True,
        "description": "Hierarchical diffusion model for vocal refinement",
        "download_url":"https://huggingface.co/subatomicseer/diffhiervc_checkpoints/resolve/main/ckpt/model_diffhier.pth"
    },
    {
        "id":          "gs_refine_vocoder",
        "name":        "GS-REFINE Vocoder (BigvGAN 16kHz)",
        "stage":       "REFINE",
        "filename":    "voc_bigvgan.pth",
        "subdir":      "diff_hiervc",
        "size_mb":     592,
        "required":    True,
        "description": "BigvGAN neural vocoder for Diff-HierVC (16kHz)",
        "download_url":"https://huggingface.co/subatomicseer/diffhiervc_checkpoints/resolve/main/vocoder/voc_bigvgan.pth"
    },

    # ── GS-CRYSTAL (VoiceRestore transformer-diffusion) ───────────────────
    {
        "id":          "gs_crystal_voicerestore",
        "name":        "GS-CRYSTAL (VoiceRestore)",
        "stage":       "DENOISE",
        "repo_id":     "jadechoghari/VoiceRestore",
        "filename":    "pytorch_model.bin",
        "subdir":      "voicerestore",
        "size_mb":     1100,
        "required":    True,
        "description": "Flow-matching transformer for voice restoration (301M params)",
    },
    {
        "id":          "gs_crystal_bigvgan",
        "name":        "GS-VOCODER (BigVGAN v2 24kHz)",
        "stage":       "DENOISE",
        "repo_id":     "nvidia/bigvgan_v2_24khz_100band_256x",
        "filename":    "bigvgan_generator.pt",
        "subdir":      "huggingface",
        "size_mb":     450,
        "required":    True,
        "description": "NVIDIA BigVGAN v2 vocoder for VoiceRestore output",
    },

    # ── GS-ASCEND (AudioSR latent diffusion upscaler) ─────────────────────
    {
        "id":          "gs_ascend_audiosr",
        "name":        "GS-ASCEND (AudioSR Basic)",
        "stage":       "UPSCALE",
        "repo_id":     "haoheliu/audiosr_basic",
        "filename":    "pytorch_model.bin",
        "subdir":      "huggingface",
        "size_mb":     5800,
        "required":    True,
        "description": "Latent diffusion super-resolution (44.1kHz → 48kHz)",
    },

    # ── XLS-R-300M (Wav2Vec2 content encoder for Diff-HierVC) ─────────────
    {
        "id":          "xlsr_300m",
        "name":        "XLS-R-300M (Content Encoder)",
        "stage":       "REFINE",
        "repo_id":     "facebook/wav2vec2-xls-r-300m",
        "filename":    "pytorch_model.bin",
        "subdir":      "huggingface",
        "size_mb":     1180,
        "required":    True,
        "description": "Facebook XLS-R 300M frozen content encoder",
    },

    # ── PhaseLimiter (AI mastering binary — Stage 7 MASTER) ────────────
    {
        "id":          "phaselimiter_binary",
        "name":        "PhaseLimiter AI (Mastering Engine)",
        "stage":       "MASTER",
        "source":      "phaselimiter",
        "urls": {
            "Windows": "https://github.com/ai-mastering/phaselimiter/releases/download/v0.2.0/phaselimiter-win.zip",
            "Linux":   "https://github.com/ai-mastering/phaselimiter/releases/download/v0.2.0/release.tar.xz",
            "Darwin":  "build_from_source",
        },
        "filename":    "phase_limiter",
        "subdir":      "phaselimiter",
        "size_mb":     50,
        "sha256":      None,
        "required":    True,
        "description": "AI mastering engine — phase-coherent limiter + loudness matching (bakuage.com/aimastering.com)",
    },
]


# ── Registry API ─────────────────────────────────────────────────────────────

def get_model_path(model_entry: dict) -> str:
    """Return the expected filesystem path for a model entry."""
    base = get_models_base()
    return os.path.join(base, model_entry["subdir"], model_entry["filename"])


def get_phaselimiter_install_dir() -> str:
    """Canonical install directory for the phase_limiter binary."""
    engine_dir = os.path.dirname(os.path.abspath(__file__))
    return os.path.join(engine_dir, "modules", "external", "phase", "bin", "Release")


def get_phaselimiter_binary_path() -> str:
    """Full path to the installed phase_limiter binary."""
    name = "phase_limiter.exe" if platform.system() == "Windows" else "phase_limiter"
    return os.path.join(get_phaselimiter_install_dir(), name)


def check_model_installed(model_entry: dict) -> bool:
    """Check if a model file exists at its expected path."""
    # PhaseLimiter binary (not a standard model file)
    if model_entry.get("source") == "phaselimiter":
        return _check_phaselimiter()
    # HuggingFace-cached models (BigVGAN, AudioSR, XLS-R)
    if model_entry.get("repo_id"):
        return _check_hf_model(model_entry)
    # Direct file models
    path = get_model_path(model_entry)
    return os.path.exists(path)


def _check_phaselimiter() -> bool:
    """Check if the phase_limiter binary is installed and executable."""
    binary = get_phaselimiter_binary_path()
    return os.path.isfile(binary) and os.access(binary, os.X_OK)


def _check_hf_model(model_entry: dict) -> bool:
    """Check if a HuggingFace model exists in the local cache."""
    base = get_models_base()
    repo_id = model_entry.get("repo_id", "")
    cache_name = f"models--{repo_id.replace('/', '--')}"

    # Check both possible cache locations
    for cache_root in [
        os.path.join(base, "huggingface", "hub"),
        os.path.join(base, "huggingface"),
    ]:
        cache_dir = os.path.join(cache_root, cache_name)
        if os.path.isdir(cache_dir):
            snapshots = os.path.join(cache_dir, "snapshots")
            if os.path.isdir(snapshots):
                for root, dirs, files in os.walk(snapshots):
                    if files:
                        return True
    return False


def check_all_models() -> dict:
    """Check installation status of all bundled models."""
    results = []
    total_size_mb = 0
    missing_size_mb = 0
    all_installed = True

    for model in MODELS:
        installed = check_model_installed(model)
        if not installed:
            all_installed = False
            missing_size_mb += model["size_mb"]
        total_size_mb += model["size_mb"]
        results.append({
            "id":          model["id"],
            "name":        model["name"],
            "stage":       model["stage"],
            "size_mb":     model["size_mb"],
            "installed":   installed,
            "required":    model["required"],
            "description": model["description"],
        })

    return {
        "all_installed":   all_installed,
        "models":          results,
        "total_size_mb":   total_size_mb,
        "missing_size_mb": missing_size_mb,
        "models_dir":      get_models_base(),
    }


def get_missing_models() -> list:
    """Return list of model entries that are not yet installed."""
    return [m for m in MODELS if not check_model_installed(m)]


def get_hf_cache_dir() -> str:
    """Return the HuggingFace cache directory (for setting env vars)."""
    return os.path.join(get_models_base(), "huggingface")


# ── CLI ──────────────────────────────────────────────────────────────────────

if __name__ == "__main__":
    status = check_all_models()
    print(f"Models directory: {status['models_dir']}")
    print(f"Total: {status['total_size_mb']/1024:.1f} GB")
    print(f"Missing: {status['missing_size_mb']/1024:.1f} GB")
    print(f"All installed: {status['all_installed']}\n")
    for m in status["models"]:
        icon = "OK" if m["installed"] else "✗"
        print(f"  [{icon}] {m['name']} ({m['size_mb']}MB) — {m['stage']}")
