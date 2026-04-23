from trinity_engine.modules.uvr_processor import GlassStoneSeparator
import os

sep = GlassStoneSeparator(device='cpu')
os.makedirs(sep.temp_dir, exist_ok=True)
open(os.path.join(sep.temp_dir, "vocal_take_1_(Instrumental)_model.wav"), 'w').close()
open(os.path.join(sep.temp_dir, "vocal_take_1_(Vocals)_model.wav"), 'w').close()

out_files = [
    "vocal_take_1_(Instrumental)_model.wav",
    "vocal_take_1_(Vocals)_model.wav"
]
print("FOUND:", sep._find_vocals(out_files))
