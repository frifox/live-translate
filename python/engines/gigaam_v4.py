"""GigaAM-v4 RNN-T on MLX, from gigaam-mlx (MIT): the package gigaam-v4-mlx.
Chunked as _chunked.Base does."""

import sys

from engines._chunked import SAMPLE_RATE, Base


class Engine(Base):
    NAME = "GigaAM"

    def __init__(self):
        super().__init__()
        self.tokenizer = None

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
        self.model, self.tokenizer = load_model("v4_rnnt", repo_id=header.get("text"))
        step("warmup")
        # A second of faint noise (silence is skipped) warms up MLX's kernels
        # before the first caption.
        self.words((np.random.default_rng(0).standard_normal(SAMPLE_RATE) * 0.01).astype(np.float32))
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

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
        encoded, seq_len = self.model.encode(mx.array(mel[np.newaxis]))
        mx.eval(encoded)
        tokens, frames = self.model.decode_with_timestamps(encoded, int(seq_len))
        shift = compute_frame_shift(len(chunk), int(seq_len))
        return frames_to_words(self.tokenizer, tokens, frames, shift)
