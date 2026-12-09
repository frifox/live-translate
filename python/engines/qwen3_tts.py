"""Qwen3-TTS 1.7B CustomVoice on MLX (mlx-audio): the package qwen3-tts-1.7b.

The MLX conversion of Qwen's model (mlx-community/Qwen3-TTS-12Hz-1.7B-
CustomVoice-bf16), as the Python app ran it: there, on Apple Silicon, it
generated at about 0.25-0.29x real time, against 0.71x on PyTorch (Metal).

Speaks with one of the model's preset speakers ("Aiden"), steered by a short
style instruction. Audio is streamed: a piece about every STREAM_INTERVAL
seconds of speech, as it is generated, at the model's 24 kHz.
"""

import sys

# Seconds of audio in each streamed piece: the first can play that soon.
STREAM_INTERVAL = 1.0

# How the preset speaks: the Python app's, for a sermon.
STYLE = "Speak in a calm, warm, measured tone, like a gentle preacher delivering a sermon."
ACCENT = {"English": " American English accent."}

# The model makes about 12.5 codec frames a second, and speech takes at most
# about 0.16 s a character: a cap relative to the text stops a runaway take.
FRAMES_PER_SECOND = 12.5
MOST_SECONDS_PER_CHARACTER = 0.16


class Engine:
    def __init__(self):
        self.model = None
        self.sample_rate = 24_000

    def load(self, header, audio, reply, check):
        """Reports each step as it begins: the ids are the package's
        loadSteps in the app's catalog."""

        def step(name):
            print(f"load: {name}", file=sys.stderr, flush=True)
            reply({"type": "progress", "progress": {"phase": "loading", "step": name}})

        step("import")
        import mlx.core as mx
        from mlx_audio.tts.utils import load_model

        print(f"mlx {mx.__version__}, device {mx.default_device()}", file=sys.stderr, flush=True)
        step("weights")
        # From Hugging Face's cache, downloaded at setup; offline now.
        self.model = load_model(header.get("text"))
        self.sample_rate = int(getattr(self.model, "sample_rate", 24_000))
        print(f"speakers: {', '.join(self.model.get_supported_speakers())}", file=sys.stderr, flush=True)
        step("warmup")
        for _ in self.pieces("Good morning.", "English", "Aiden", {}, lambda: None):
            pass
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def synthesize(self, header, audio, reply, check):
        if self.model is None:
            raise RuntimeError("Qwen3-TTS is not loaded")
        text = (header.get("text") or "").strip()
        if not text:
            return
        speaker = preset(header.get("voice")) or "Aiden"
        for samples in self.pieces(text, header.get("language") or "English", speaker,
                                   header.get("sampling") or {}, check):
            reply({"type": "audio", "sampleRate": self.sample_rate}, samples.tobytes())

    def pieces(self, text, language, speaker, sampling, check):
        """`text` spoken by `speaker`, as float32 samples in pieces, as they
        are generated; `check` raises once the app cancels, which stops it."""
        import numpy as np

        options = {key: sampling[key] for key in ("temperature", "top_k", "top_p") if key in sampling}
        if "top_k" in options:
            options["top_k"] = int(options["top_k"])
        frames = int(len(text) * MOST_SECONDS_PER_CHARACTER * FRAMES_PER_SECOND) + 25
        results = self.model.generate_custom_voice(
            text=text, speaker=speaker, language=language, instruct=STYLE + ACCENT.get(language, ""),
            max_tokens=min(4096, frames), stream=True, streaming_interval=STREAM_INTERVAL, **options,
        )
        try:
            for result in results:
                check()
                samples = np.asarray(result.audio, dtype=np.float32).reshape(-1)
                if samples.size:
                    yield samples.astype("<f4", copy=False)
        finally:
            results.close()


def preset(voice):
    """The speaker of the app's VoiceChoice, as Swift encodes it:
    {"preset": {"_0": "Aiden"}}. None for a cloned voice: not supported yet."""
    if isinstance(voice, dict) and isinstance(voice.get("preset"), dict):
        return voice["preset"].get("_0")
    return None
