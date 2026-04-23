from audio_separator.separator import Separator
import logging

sep = Separator(log_level=logging.WARNING)
sep.load_model_data_from_yaml("/Users/gabrielrodriguez/Documents/Voxis-V4.0.0-Dense/trinity_engine/dependencies/models/audio_separator/model_bs_roformer_ep_317_sdr_12.9755.yaml")
sep.load_model("model_bs_roformer_ep_317_sdr_12.9755.ckpt")
print(sep.model_instance.primary_stem)
print(sep.model_instance.secondary_stem)
