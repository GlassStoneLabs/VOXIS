#!/usr/bin/env python3
"""
VOXIS V4.0.0 DENSE — Model & Asset Verifier
Copyright (c) 2026 Glass Stone LLC. All Rights Reserved.
CEO: Gabriel B. Rodriguez
"""

import os
import sys

def download_missing_models() -> bool:
    """
    Deprecated central downloader. Models are now decentralized.
    We instantiate the pipeline wrappers to naturally trigger their JIT JIT downloads.
    """
    print("Voxis Models are now decentralized and downloaded JIT by each pipeline component.")
    print("Pre-warming pipeline components to trigger downloads...\n")
    
    # Add engine directory to path
    engine_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "trinity_engine")
    if engine_dir not in sys.path:
        sys.path.insert(0, engine_dir)
        
    try:
        from modules.uvr_processor import GlassStoneSeparator
        from modules.diffhiervc_wrapper import DiffHierVCWrapper
        from modules.voicerestore_wrapper import VoiceRestoreWrapper
        from modules.upsampler import TrinityUpscaler
        
        print("\n[1/4] Warming SEPARATE model...")
        GlassStoneSeparator(device='cpu')
        
        print("\n[2/4] Warming REFINE model...")
        diff = DiffHierVCWrapper()
        diff._ensure_loaded()
        
        print("\n[3/4] Warming DENOISE model...")
        vr = VoiceRestoreWrapper()
        vr._initialize_model()
        
        print("\n[4/4] Warming UPSCALE model...")
        TrinityUpscaler(device='cpu', quality="FAST")
        
        print("\nAll models verified and secured for offline execution!")
        return True
    except Exception as e:
        print(f"\n[ERROR] Failed to warm pipeline models: {e}")
        return False

if __name__ == "__main__":
    success = download_missing_models()
    sys.exit(0 if success else 1)
