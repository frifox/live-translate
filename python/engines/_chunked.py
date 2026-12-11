"""What the speech recognition engines share: audio longer than a model takes
well is cut into chunks at the quietest moment near each limit, chosen from
the start of the audio onward. Re-recognizing a growing buffer then puts the
same cuts in the same places, so a complete chunk comes out the same every
time and is cached (from the Python app's sts/asr/gigaam_asr.py). Each
engine's module gives its own `words(chunk)`. Not an engine itself: the
leading "_" keeps it out of worker.py's list.
"""

import hashlib

SAMPLE_RATE = 16_000  # what the app sends


class Base:
    # Set by each engine: its name, for messages.
    NAME = "model"
    MIN_CHUNK_S = 14.0
    MAX_CHUNK_S = 22.0
    PAUSE_S = 0.3
    FRAME = SAMPLE_RATE // 50
    CACHE_SIZE = 256

    def __init__(self):
        self.model = None
        self.cache = {}

    def words(self, chunk):
        """The words said in `chunk` (float32 samples), each a dict of its
        text and its start and end in seconds into the chunk."""
        raise NotImplementedError

    def transcribe(self, header, audio, reply, check):
        import numpy as np

        if self.model is None:
            raise RuntimeError(f"{self.NAME} is not loaded")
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

    @staticmethod
    def audible(chunk):
        """Long and loud enough to hold a word: silence is skipped."""
        import numpy as np

        return len(chunk) >= SAMPLE_RATE // 10 and float(np.max(np.abs(chunk))) >= 1e-4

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
