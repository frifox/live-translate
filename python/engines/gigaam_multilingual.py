"""GigaAM Multilingual v2 RNN-T on MLX, from gigaam-mlx (MIT): the package
gigaam-multilingual-v2. Speech in 21 languages, punctuated and capitalized.
It is told the language spoken (the request's `source`), which helps it, and
still hears a word of another; told none, it finds out. Chunked as
_chunked.Base does.
"""

import sys

from engines._chunked import SAMPLE_RATE, Base


class Engine(Base):
    NAME = "GigaAM Multilingual"

    def __init__(self):
        super().__init__()
        self.tokenizer = None
        self.language = "auto"

    def load(self, header, audio, reply, check):
        """Reports each step as it begins: the ids are the package's
        loadSteps in the app's catalog."""

        def step(name):
            print(f"load: {name}", file=sys.stderr, flush=True)
            reply({"type": "progress", "progress": {"phase": "loading", "step": name}})

        step("import")
        import mlx.core as mx
        import numpy as np
        from gigaam_mlx import load_model

        print(f"mlx {mx.__version__}, device {mx.default_device()}", file=sys.stderr, flush=True)
        step("weights")
        # From Hugging Face's cache, downloaded at setup; offline now.
        # Run as fp16, as stored: fp32, the library's standard, gave the same
        # words for twice the memory.
        self.model, self.tokenizer = load_model("multilingual", repo_id=header.get("text"), dtype="float16")
        step("warmup")
        # A second of faint noise (silence is skipped) warms up MLX's kernels
        # before the first caption.
        self.words((np.random.default_rng(0).standard_normal(SAMPLE_RATE) * 0.01).astype(np.float32))
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def transcribe(self, header, audio, reply, check):
        language = header.get("source") or "auto"
        if language != self.language:
            # What was heard as another language is heard again.
            self.language = language
            self.cache.clear()
        super().transcribe(header, audio, reply, check)

    def words(self, chunk):
        import mlx.core as mx
        import numpy as np
        from gigaam_mlx import compute_frame_shift, compute_mel, frames_to_words

        chunk = np.asarray(chunk, dtype=np.float32)
        if not self.audible(chunk):
            return []
        mel = compute_mel(chunk)
        if mel.shape[0] == 0:
            return []
        encoded, seq_len = self.model.encode(mx.array(mel[np.newaxis]), language=self.language)
        mx.eval(encoded)
        tokens, frames = self.model.decode_with_timestamps(encoded, int(seq_len))
        shift = compute_frame_shift(len(chunk), int(seq_len))
        return frames_to_words(self.tokenizer, tokens, frames, shift)
