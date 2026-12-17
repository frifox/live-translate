"""A Python engine's worker: runs one model for the Swift app, which starts it
and talks to it in frames over stdin and stdout (see the app's
WorkerProtocol.swift):

    uint32 big-endian  header length
    header             UTF-8 JSON: {"id", "type", ...}
    uint32 big-endian  payload length
    payload            float32 little-endian samples

    python worker.py gigaam_v4   GigaAM-v4 RNN-T on MLX (gigaam-mlx)
    python worker.py gigaam_multilingual   GigaAM Multilingual v2, 21 languages
    python worker.py madlad      MADLAD-400-10B-MT on PyTorch (Metal), bf16
    python worker.py cloud_stt   Soniox, ElevenLabs, Gemini or OpenAI captions, over the internet
    python worker.py cloud       Claude Haiku, GPT Luna or DeepSeek, over the internet
    python worker.py qwen3_tts   Qwen3-TTS 1.7B CustomVoice on MLX (mlx-audio)
    python worker.py stand_in    no model: canned words, for testing the app

Each engine package has a module in engines/ and its own Python environment,
which the app set up; the worker runs with that environment's Python. Only
the standard library is imported here: an engine imports what it needs.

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
                if header["type"] == "fetch":
                    fetch(header["text"], getattr(self.engine, "FETCH_IGNORE", None))
                    write_frame({"id": request_id, "type": "done"})
                    continue
                handler = getattr(self.engine, header["type"], None)
                if handler is None:
                    raise ValueError(f"{type(self.engine).__name__} does not do {header['type']}")
                handler(header, audio,
                        lambda reply, samples=b"": write_frame({"id": request_id, **reply}, samples),
                        lambda: self.check(request_id))
                write_frame({"id": request_id, "type": "done"})
            except Cancelled:
                write_frame({"id": request_id, "type": "done"})
            except Exception as error:  # reported to the app, which shows it
                traceback.print_exc()
                # A RuntimeError is an engine saying what is wrong, in words.
                name = "" if type(error) is RuntimeError else f"{type(error).__name__}: "
                write_frame({"id": request_id, "type": "error", "text": f"{name}{error}"})


def fetch(locator, ignore=None):
    """Downloads a package's weights into Hugging Face's cache (HF_HUB_CACHE,
    which the app set), shared with other apps; done at setup. Loading then
    reads them offline. `locator` may pin a revision and files
    (engines/_hub.py); `ignore`: the engine's patterns of files it doesn't
    need."""
    from huggingface_hub import snapshot_download

    from engines import _hub

    repository, revision, patterns = _hub.parse(locator)
    snapshot_download(repository, revision=revision, allow_patterns=patterns, ignore_patterns=ignore)


def engine_class(name: str):
    """python/engines/<name>.py's Engine: one module per engine package."""
    import importlib

    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    return importlib.import_module(f"engines.{name}").Engine


if __name__ == "__main__":
    names = sorted(f[:-3] for f in os.listdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), "engines"))
                   if f.endswith(".py") and not f.startswith("_"))
    if len(sys.argv) != 2 or sys.argv[1] not in names:
        sys.exit(f"usage: worker.py {{{'|'.join(names)}}}")
    Worker(engine_class(sys.argv[1])()).run()
    # The app is done with it: gone at once. Python's own teardown released
    # a big model's GPU memory a piece at a time, for a second at full CPU,
    # holding up the GPU for other apps: the screen stuttered after quitting.
    sys.stdout.flush()
    sys.stderr.flush()
    os._exit(0)
