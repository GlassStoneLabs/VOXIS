# VOXIS V4.0.0 DENSE — STAGE 4: ADVANCED DENOISING (DeepFilterNet)
# Copyright © 2026 Glass Stone LLC. All Rights Reserved.
# CEO: Gabriel B. Rodriguez
#
# Wrapper for DeepFilterNet integration to replace VoiceRestore.
# Strictly offline-first inference.

import os
import sys
import gc
import torch
import torchaudio

from .device_utils import DeviceOptimizer
from .path_utils import get_models_base

# Ensure DeepFilterNet is in sys.path
_dfn_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "external", "dfn", "DeepFilterNet")
if _dfn_dir not in sys.path:
    sys.path.insert(0, _dfn_dir)

class DeepFilterNetWrapper:
    """
    Stage 4: DeepFilterNet Denoising.
    Provides extremely fast, high-quality noise reduction.
    """

    def __init__(self, mode: str = "HIGH", temp_manager=None):
        self.mode = mode.upper()
        self.device = DeviceOptimizer.get_optimal_device()
        self._temp_manager = temp_manager
        
        # DeepFilterNet uses attenuation limit in dB
        # High mode: 48 dB (leaves slight natural room tone)
        # Extreme mode: 100 dB (clinical silence, no noise)
        self.attenuation_db = 100.0 if self.mode == "EXTREME" else 48.0
        
        self.model = None
        self.df_state = None
        
        # Determine offline model path
        models_base = get_models_base()
        self.model_dir = os.path.join(models_base, "deepfilternet", "DeepFilterNet3")
        
        print(f"[DeepFilterNet] Mode: {self.mode} | Attenuation: {self.attenuation_db}dB | Device: {self.device}")

    def _ensure_loaded(self):
        """Lazy load the DeepFilterNet model offline."""
        if self.model is not None:
            return

        print(f"[DeepFilterNet] Loading offline weights from: {self.model_dir}")
        if not os.path.isdir(self.model_dir):
            raise RuntimeError(f"Offline model missing at: {self.model_dir}. Please run the installer.")

        try:
            from df.enhance import init_df
            # Pass absolute path to prevent JIT download attempts
            model, df_state, _, _ = init_df(
                model_base_dir=self.model_dir,
                post_filter=True, # Enable post-filter for extra suppression
                log_level="ERROR",
                config_allow_defaults=True
            )
            
            # Move model to optimal device (MPS, CUDA, or CPU)
            self.model = model.to(self.device)
            self.model.eval()
            self.df_state = df_state
            print(f"[DeepFilterNet] Model loaded successfully on {self.device}.")
            
        except ImportError as e:
            raise RuntimeError(f"[DeepFilterNet] Integration failed. DFN missing from path: {e}")
        except Exception as e:
            raise RuntimeError(f"[DeepFilterNet] Failed to load weights: {e}")

    def process(self, input_wav: str, stage: str = "") -> str:
        """Pipeline-compatible entry point (matches separator/refiner/upscaler API)."""
        return self.enhance(input_wav, stage=stage)

    @torch.no_grad()
    def enhance(self, working_wav: str, stage: str = "") -> str:
        """
        Process the audio chunk through DeepFilterNet.
        """
        self._ensure_loaded()
        
        # Setup output path
        out_name = f"stage4_denoise_{os.path.basename(working_wav)}"
        if self._temp_manager:
            out_path = os.path.join(self._temp_manager.get_stage_dir("denoise"), out_name)
        else:
            out_path = working_wav.replace(".wav", "_denoised.wav")
            
        try:
            from df.enhance import enhance as df_enhance
            from df.io import resample

            # DeepFilterNet native load
            # Note: DFN loads audio as (C, T)
            audio, info = torchaudio.load(working_wav)
            orig_sr = info
            
            # DeepFilterNet natively expects 48kHz. Resample if needed.
            target_sr = self.df_state.sr()
            if orig_sr != target_sr:
                resampler = torchaudio.transforms.Resample(orig_sr, target_sr)
                audio = resampler(audio)
            
            audio = audio.to(self.device)
            
            # Process channels independently if stereo, as DFN is mostly single-channel optimized,
            # but the df.enhance usually handles batch/channel dim if formatted correctly.
            # DFN expects shape (C, T) but often processes best as mono or independent streams.
            enhanced_channels = []
            for c in range(audio.shape[0]):
                channel_audio = audio[c:c+1, :]
                enhanced = df_enhance(
                    self.model, 
                    self.df_state, 
                    channel_audio, 
                    pad=True, 
                    atten_lim_db=self.attenuation_db
                )
                enhanced_channels.append(enhanced.cpu())
                
            final_audio = torch.cat(enhanced_channels, dim=0)
            
            # Resample back to original
            if orig_sr != target_sr:
                resampler_back = torchaudio.transforms.Resample(target_sr, orig_sr)
                final_audio = resampler_back(final_audio)
                
            torchaudio.save(out_path, final_audio, orig_sr)
            
            # Free memory
            del audio, enhanced_channels, final_audio
            if str(self.device) == "mps":
                torch.mps.empty_cache()
            elif str(self.device) == "cuda":
                torch.cuda.empty_cache()
                
            return out_path
            
        except Exception as e:
            print(f"[DeepFilterNet] Failed to process chunk: {e}")
            import traceback
            traceback.print_exc()
            # Fallback: copy input to output
            import shutil
            shutil.copy2(working_wav, out_path)
            return out_path
