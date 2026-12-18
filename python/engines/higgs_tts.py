"""Higgs TTS 3 (Boson AI, about 4B) on MLX (mlx-audio): the package higgs-tts-3-4b.

Speaks with a cloned voice, as Qwen3-TTS does (engines/qwen3_tts.py, whose
voices, trimming and voice lookup it shares): a voice's reference clip and the
words said in it, from its folder. It reads text in any of its languages with
that voice, the clip's words always given: unlike Qwen3-TTS, it keeps a voice's
timbre without taking on the clip's language. On the M5 Max it made a sentence
in about half the time it takes to say (docs/voice-models.md).

mlx-audio makes the whole sentence before decoding any of it: no streaming,
so a sentence starts playing once it is all made, and a cancel is seen only
between sentences. The weights are for research and non-commercial use
(Boson's licence).
"""

import json
import sys
from pathlib import Path

from engines.qwen3_tts import VOICES, cloned, most_seconds, trimmed

STANDARD_VOICE = "default-1-15"
# The model's audio frames a second (HiggsAudioV2's codec), and a cap
# relative to the text that stops a runaway take.
FRAMES_PER_SECOND = 25


class Engine:
    def __init__(self):
        self.model = None
        self.sample_rate = 24_000
        self.voices = {}

    def load(self, header, audio, reply, check):
        """Reports each step as it begins: the ids are the package's
        loadSteps in the app's catalog."""

        def step(name):
            print(f"load: {name}", file=sys.stderr, flush=True)
            reply({"type": "progress", "progress": {"phase": "loading", "step": name}})

        step("import")
        import mlx.core as mx
        from huggingface_hub import snapshot_download
        from mlx_audio.tts.utils import load_model

        from engines import _hub

        print(f"mlx {mx.__version__}, device {mx.default_device()}", file=sys.stderr, flush=True)
        step("weights")
        # From Hugging Face's cache, downloaded at setup; offline now. The
        # pinned revision's folder: mlx-audio loads a folder as it is.
        repository, revision, _ = _hub.parse(header.get("text") or "")
        folder = snapshot_download(repository, revision=revision, local_files_only=True)
        read_bfloat16_with_mlx()
        self.model = load_model(folder)
        self.sample_rate = int(getattr(self.model, "sample_rate", 24_000))
        step("warmup")
        for _ in self.pieces("Good morning.", STANDARD_VOICE, check):
            pass
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def synthesize(self, header, audio, reply, check):
        if self.model is None:
            raise RuntimeError("Higgs TTS 3 is not loaded")
        text = (header.get("text") or "").strip()
        if not text:
            return
        voice = cloned(header.get("voice")) or STANDARD_VOICE
        for samples in trimmed(self.pieces(text, voice, check), self.sample_rate):
            reply({"type": "audio", "sampleRate": self.sample_rate}, samples.tobytes())

    def voice(self, name):
        """The voice's words, and its clip as the model's codes; read once."""
        if name not in self.voices:
            folder = Path(name) if Path(name).is_absolute() else VOICES / name
            if not (folder / "voice.json").is_file():
                raise RuntimeError(f"No voice named {name!r}")
            about = json.loads((folder / "voice.json").read_text())
            codes = self.model.encode_reference_audio(str(folder / "reference.wav"))
            self.voices[name] = (about["text"], codes)
        return self.voices[name]

    def pieces(self, text, voice, check):
        """`text` spoken in `voice`, as float32 samples: one piece, the whole
        sentence. `check` raises once the app cancels."""
        import numpy as np

        words, codes = self.voice(voice)
        check()
        frames = int(most_seconds(text) * FRAMES_PER_SECOND) + 25
        result = next(self.model.generate(text=text, ref_audio_codes=codes, ref_text=words,
                                          temperature=1.0, max_new_tokens=min(4096, frames)))
        check()
        samples = np.asarray(result.audio, dtype=np.float32).reshape(-1)
        if samples.size:
            yield samples.astype("<f4", copy=False)


def read_bfloat16_with_mlx():
    """mlx-audio reads the codec's tensors from the model's file with
    safetensors' "mlx" reader, which goes through NumPy and can't take
    bfloat16; then it tries PyTorch, which isn't installed (a large download
    for one read). MLX's own reader takes bfloat16, and maps the file without
    reading what isn't asked for: it stands in for that reader."""
    import mlx.core as mx
    import safetensors

    if getattr(safetensors.safe_open, "_mlx", False):
        return
    original = safetensors.safe_open

    class MLXFile:
        def __init__(self, path):
            self.tensors = mx.load(path)

        def __enter__(self):
            return self

        def __exit__(self, *_):
            self.tensors = None

        def keys(self):
            return list(self.tensors)

        def get_tensor(self, key):
            return self.tensors[key]

    def safe_open(path, framework, *args, **kwargs):
        return MLXFile(str(path)) if framework == "mlx" else original(path, framework, *args, **kwargs)

    safe_open._mlx = True
    safetensors.safe_open = safe_open
