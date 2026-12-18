"""Whose voice it is: the speaker encoder inside Qwen3-TTS's weights, alone,
to tell one speaker from the next (the app's Participations.swift). Not an
engine package of its own: it runs in qwen3-tts-1.7b's environment, on its
weights, and takes only the encoder's few megabytes of them.
"""

import sys

# What the app sends, and what the encoder hears.
HEARD = 16_000
SAMPLE_RATE = 24_000
# Audio is taken in pieces this long, half over each other, and the pieces'
# prints are averaged: steadier than one print of it all.
PIECE = 5 * SAMPLE_RATE


class Engine:
    def __init__(self):
        self.encoder = None

    def load(self, header, audio, reply, check):
        import glob
        import json
        import os

        import mlx.core as mx
        from mlx_audio.tts.models.qwen3_tts.config import Qwen3TTSSpeakerEncoderConfig
        from mlx_audio.tts.models.qwen3_tts.speaker_encoder import Qwen3TTSSpeakerEncoder

        from engines import _hub

        folder = os.path.dirname(next(f for f in _hub.files(header.get("text")) if os.path.basename(f) == "config.json"
                                      and os.path.exists(os.path.join(os.path.dirname(f), "model.safetensors.index.json"))))
        with open(os.path.join(folder, "config.json")) as file:
            about = json.load(file).get("speaker_encoder_config") or {}
        known = Qwen3TTSSpeakerEncoderConfig.__dataclass_fields__
        encoder = Qwen3TTSSpeakerEncoder(Qwen3TTSSpeakerEncoderConfig(**{k: v for k, v in about.items() if k in known}))
        weights = {}
        for path in glob.glob(os.path.join(folder, "*.safetensors")):
            # Read as needed: the rest of the model stays on the disk.
            weights.update({k: v for k, v in mx.load(path).items() if k.startswith("speaker_encoder.")})
        encoder.load_weights(list(Qwen3TTSSpeakerEncoder.sanitize(weights).items()))
        mx.eval(encoder.parameters())
        mx.set_cache_limit(64 << 20)
        self.encoder = encoder
        print(f"voiceprint: ready, {mx.get_active_memory() / 1e6:.0f} MB", file=sys.stderr, flush=True)

    def voiceprint(self, header, audio, reply, check):
        """The audio's voice, as a vector of length 1."""
        import mlx.core as mx
        import numpy as np
        from mlx_audio.resample import resample_audio_array
        from mlx_audio.tts.models.qwen3_tts.qwen3_tts import mel_spectrogram

        heard = resample_audio_array(np.frombuffer(audio, dtype="<f4"), HEARD, SAMPLE_RATE)
        prints = []
        for start in range(0, max(1, len(heard) - PIECE + 1), PIECE // 2):
            check()
            mels = mel_spectrogram(mx.array(heard[start:start + PIECE])[None], n_fft=1024, num_mels=128,
                                   sample_rate=SAMPLE_RATE, hop_size=256, win_size=1024, fmin=0, fmax=12_000)
            one = np.array(self.encoder(mels).astype(mx.float32))[0]
            prints.append(one / np.linalg.norm(one))
        whole = np.mean(prints, axis=0)
        reply({"type": "audio"}, (whole / np.linalg.norm(whole)).astype("<f4").tobytes())
