"""GigaAM-v4 RNN-T on MLX, from gigaam-mlx (MIT): the package gigaam-v4-mlx."""

import sys

SAMPLE_RATE = 16_000  # what the app sends


class Engine:
    """GigaAM-v4 RNN-T on MLX. Audio longer than the model takes is cut into
    chunks at the quietest moment near each limit, chosen from the start of
    the audio onward: re-recognizing a growing buffer then puts the same cuts
    in the same places, so a complete chunk comes out the same every time and
    is cached (from the Python app's sts/asr/gigaam_asr.py)."""

    MIN_CHUNK_S = 14.0
    MAX_CHUNK_S = 22.0
    PAUSE_S = 0.3
    FRAME = SAMPLE_RATE // 50
    CACHE_SIZE = 256

    def __init__(self):
        self.model = None
        self.tokenizer = None
        self.cache = {}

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
        # From the package's HF_HOME, downloaded at setup; offline now.
        self.model, self.tokenizer = load_model("v4_rnnt", repo_id=header.get("text"))
        step("warmup")
        # A second of faint noise (silence is skipped) warms up MLX's kernels
        # before the first caption.
        self.words((np.random.default_rng(0).standard_normal(SAMPLE_RATE) * 0.01).astype(np.float32))
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def transcribe(self, header, audio, reply, check):
        import hashlib

        import numpy as np

        if self.model is None:
            raise RuntimeError("GigaAM is not loaded")
        samples = np.frombuffer(audio, dtype="<f4")
        bounds = self.chunk_bounds(samples)
        for start, end in zip(bounds, bounds[1:]):
            check()
            chunk = samples[start:end]
            if end == len(samples):  # still open: more audio may join it
                words = self.words(chunk)
            else:
                key = hashlib.blake2b(chunk.tobytes(), digest_size=16).digest()
                if key not in self.cache:
                    self.cache[key] = self.words(chunk)
                    if len(self.cache) > self.CACHE_SIZE:
                        self.cache.pop(next(iter(self.cache)))
                words = self.cache[key]
            offset = start / SAMPLE_RATE
            for word in words:
                reply({"type": "word", "text": word["text"],
                       "start": word["start"] + offset, "end": word["end"] + offset})

    def words(self, chunk):
        import mlx.core as mx
        import numpy as np
        from gigaam_mlx import compute_frame_shift, compute_mel, frames_to_words

        chunk = np.asarray(chunk, dtype=np.float32)
        if len(chunk) < SAMPLE_RATE // 10 or float(np.max(np.abs(chunk))) < 1e-4:
            return []
        mel = compute_mel(chunk)
        if mel.shape[0] == 0:
            return []
        encoded, seq_len = self.model.encode(mx.array(mel[np.newaxis]))
        mx.eval(encoded)
        tokens, frames = self.model.decode_with_timestamps(encoded, int(seq_len))
        shift = compute_frame_shift(len(chunk), int(seq_len))
        return frames_to_words(self.tokenizer, tokens, frames, shift)

    def chunk_bounds(self, audio):
        """Sample offsets [0, cut1, ..., len(audio)], each chunk at most MAX_CHUNK_S.
        A cut is judged over PAUSE_S of audio, not one 20 ms frame, which could be
        the silence inside a word ("в Нём" came out as "в Н" that way)."""
        import numpy as np

        n = len(audio)
        longest, shortest = int(self.MAX_CHUNK_S * SAMPLE_RATE), int(self.MIN_CHUNK_S * SAMPLE_RATE)
        bounds = [0]
        while n - bounds[-1] > longest:
            start = bounds[-1]
            window = audio[start + shortest: start + longest]
            frames = window[: len(window) // self.FRAME * self.FRAME].reshape(-1, self.FRAME)
            span = max(1, int(self.PAUSE_S * SAMPLE_RATE / self.FRAME))
            energy = np.convolve(np.mean(frames ** 2, axis=1), np.ones(span) / span, mode="same")
            bounds.append(start + shortest + int(np.argmin(energy)) * self.FRAME + self.FRAME // 2)
        bounds.append(n)
        return bounds
