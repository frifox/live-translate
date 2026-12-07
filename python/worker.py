"""A Python engine's worker: runs one model for the Swift app, which starts it
and talks to it in frames over stdin and stdout (see the app's
WorkerProtocol.swift):

    uint32 big-endian  header length
    header             UTF-8 JSON: {"id", "type", ...}
    uint32 big-endian  payload length
    payload            float32 little-endian samples

    python worker.py gigaam      GigaAM-v4 RNN-T on MLX (gigaam-mlx)
    python worker.py stand-in    no model: canned words, for testing the app

Requests are handled one at a time, in order; `cancel` stops the named
request at its next chunk. Anything written to stdout by a library goes to
stderr instead, which the app logs.
"""

import json
import os
import queue
import struct
import sys
import threading
import traceback
from array import array

# Frames get their own copy of stdout; fd 1 then points at stderr, so a stray
# print, warning or progress bar can't break the framing. Done before any
# other import.
_FRAMES_OUT = os.fdopen(os.dup(1), "wb", buffering=0)
os.dup2(2, 1)
sys.stdout = sys.stderr
_FRAMES_IN = sys.stdin.buffer
_write_lock = threading.Lock()

SAMPLE_RATE = 16_000


def _read_exact(n: int) -> bytes:
    data = b""
    while len(data) < n:
        piece = _FRAMES_IN.read(n - len(data))
        if not piece:
            raise EOFError
        data += piece
    return data


def read_frame() -> tuple[dict, array]:
    (header_length,) = struct.unpack(">I", _read_exact(4))
    header = json.loads(_read_exact(header_length))
    (payload_length,) = struct.unpack(">I", _read_exact(4))
    audio = array("f")
    audio.frombytes(_read_exact(payload_length))
    if sys.byteorder != "little":
        audio.byteswap()
    return header, audio


def write_frame(header: dict, audio: bytes = b"") -> None:
    data = json.dumps(header, ensure_ascii=False).encode()
    with _write_lock:
        _FRAMES_OUT.write(struct.pack(">I", len(data)) + data + struct.pack(">I", len(audio)) + audio)


class Cancelled(Exception):
    pass


class Worker:
    def __init__(self, engine):
        self.engine = engine
        self.requests: queue.Queue = queue.Queue()
        self.cancelled: set[int] = set()
        self.lock = threading.Lock()

    def check(self, request_id: int) -> None:
        with self.lock:
            if request_id in self.cancelled:
                self.cancelled.discard(request_id)
                raise Cancelled

    def read_loop(self) -> None:
        """On its own thread, so a cancel arrives while a request runs."""
        try:
            while True:
                header, audio = read_frame()
                if header["type"] == "cancel":
                    with self.lock:
                        self.cancelled.add(header["id"])
                else:
                    self.requests.put((header, audio))
        except EOFError:
            pass
        self.requests.put(None)  # the app closed stdin: done

    def run(self) -> None:
        threading.Thread(target=self.read_loop, daemon=True).start()
        while (item := self.requests.get()) is not None:
            header, audio = item
            request_id = header["id"]
            try:
                self.check(request_id)
                handler = getattr(self.engine, header["type"], None)
                if handler is None:
                    raise ValueError(f"{type(self.engine).__name__} does not do {header['type']}")
                handler(header, audio, lambda reply: write_frame({"id": request_id, **reply}),
                        lambda: self.check(request_id))
                write_frame({"id": request_id, "type": "done"})
            except Cancelled:
                write_frame({"id": request_id, "type": "done"})
            except Exception as error:  # reported to the app, which shows it
                traceback.print_exc()
                write_frame({"id": request_id, "type": "error", "text": f"{type(error).__name__}: {error}"})


class GigaAM:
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
        reply({"type": "progress", "progress": {"phase": "loading"}})
        from gigaam_mlx import load_model

        # A local folder of weights, or the Hugging Face repo, downloaded once.
        self.model, self.tokenizer = load_model("v4_rnnt", repo_id=header.get("text"))
        import numpy as np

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


class StandIn:
    """No model: one word per whole second of audio, every fourth ending a
    sentence. For testing the app's side without the model's packages."""

    WORDS = ["раз", "два", "три", "четыре"]

    def load(self, header, audio, reply, check):
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def transcribe(self, header, audio, reply, check):
        for second in range(len(audio) // SAMPLE_RATE):
            check()
            text = self.WORDS[second % 4] + ("." if second % 4 == 3 else "")
            if second % 4 == 0:
                text = text.capitalize()
            reply({"type": "word", "text": text, "start": second + 0.1, "end": second + 0.6})


ENGINES = {"gigaam": GigaAM, "stand-in": StandIn}

if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ENGINES:
        sys.exit(f"usage: worker.py {{{'|'.join(ENGINES)}}}")
    Worker(ENGINES[sys.argv[1]]()).run()
