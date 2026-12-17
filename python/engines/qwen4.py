"""Qwen4-35B-A3B as a GGUF file, run by llama.cpp's server: the package
qwen4-35b-a3b-gguf. The conversation and its checks are engines/_qwen4.py's.

The server is the program the package downloads when it is set up
(llama-<build>/llama-server, in the package's folder), started on load on a
socket in a private folder, never a network port. It keeps the conversation:
each request sends all of it, and the server reads only what it hasn't, going
back to a checkpoint of its own where a reply was made again (one at every
request: `-cms 0`).

A shell watches the worker and stops the server once the worker is gone, even
killed: a server left behind would hold its 40 GB.
"""

import atexit
import glob
import http.client
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time

from engines import _hub
from engines._mlx_lm import LABEL
from engines._qwen4 import MOST_TOKENS, Conversation

# Room for a two-hour sermon: about 75,000 tokens.
CONTEXT = 131_072
# A reply may hold none of these, made again.
GRAMMAR_NO_BREAK = 'root ::= [^\\n]*'
GRAMMAR_NO_QUOTES = 'root ::= [^\\n"“”«»„]*'


class _Connection(http.client.HTTPConnection):
    """HTTP over the server's socket file."""

    def __init__(self, path, timeout):
        super().__init__("localhost", timeout=timeout)
        self.path = path

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self.path)


class Engine(Conversation):
    """Qwen4; DeepSeek's (engines/deepseek.py) differs in what is here and in
    its chat format."""

    # What ends a message.
    END = "<|im_end|>"
    # The server's checkpoints of the conversation, one a request, to go back to.
    CHECKPOINTS = 4
    # How long a request may take, in seconds.
    PATIENCE = 600

    def options(self, model):
        """The server's options for the model in the file `model`."""
        return []

    def warm(self):
        self.generate("Добрый день.", "ru", "en", None, lambda piece: None, lambda: None)

    def __init__(self):
        super().__init__()
        self.server = None
        self.folder = None
        self.socket = None
        # What the conversation kept, and the message opened after it.
        self.kept = ""
        self.prompt = ""

    def load(self, header, audio, reply, check):
        """Reports each step as it begins: the ids are the package's
        loadSteps in the app's catalog."""

        def step(name):
            print(f"load: {name}", file=sys.stderr, flush=True)
            reply({"type": "progress", "progress": {"phase": "loading", "step": name}})

        step("weights")
        program = self.program()
        model = _hub.files(header.get("text") or "")
        model = [path for path in model if path.endswith(".gguf") and "mmproj" not in os.path.basename(path)]
        if not model:
            raise RuntimeError("The model's files aren't downloaded: set it up again")
        self.folder = tempfile.mkdtemp(prefix="lt-llama-")
        self.socket = os.path.join(self.folder, "server.sock")
        command = [program, "-m", model[0], "-c", str(CONTEXT), "-np", "1", "-ngl", "999", "-fa", "on",
                   "-ctxcp", str(self.CHECKPOINTS), "-cms", "0", "--host", self.socket, "--no-webui", "--offline",
                   *self.options(model[0])]
        print("$ " + " ".join(command), file=sys.stderr, flush=True)
        guard = ('"$@" & server=$!; '
                 f'while kill -0 {os.getpid()} 2>/dev/null && kill -0 $server 2>/dev/null; do sleep 1; done; '
                 'kill $server 2>/dev/null; wait $server')
        self.server = subprocess.Popen(["/bin/sh", "-c", guard, "sh", *command],
                                       stdout=2, stderr=2, start_new_session=True)
        atexit.register(self.stop)
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
        while True:
            check()
            if self.server.poll() is not None:
                raise RuntimeError(f"llama.cpp's server stopped (exit {self.server.returncode})")
            try:
                if self.request("GET", "/health", None, timeout=2).get("status") == "ok":
                    break
            except (OSError, ValueError, RuntimeError, http.client.HTTPException):
                # Not listening yet, or still reading the model (503).
                pass
            time.sleep(0.5)
        step("warmup")
        self.warm()
        self.conversation = None
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    @staticmethod
    def program():
        """The server the package's setup unpacked: in the package's folder,
        which holds this Python's environment (venv)."""
        found = sorted(glob.glob(os.path.join(os.path.dirname(sys.prefix), "llama-*", "llama-server")))
        if not found:
            raise RuntimeError("llama.cpp's server isn't installed: set the engine up again")
        return found[-1]

    def stop(self):
        if self.server is not None and self.server.poll() is None:
            # The shell and the server are a group of their own.
            try:
                os.killpg(self.server.pid, signal.SIGTERM)
                self.server.wait(timeout=10)
            except (ProcessLookupError, subprocess.TimeoutExpired):
                pass
        self.server = None
        if self.folder:
            shutil.rmtree(self.folder, ignore_errors=True)
            self.folder = None

    def request(self, method, path, body, timeout=None):
        connection = _Connection(self.socket, timeout or self.PATIENCE)
        try:
            connection.request(method, path, json.dumps(body) if body is not None else None,
                               {"Content-Type": "application/json"})
            response = connection.getresponse()
            data = json.loads(response.read() or b"{}")
            if response.status != 200:
                raise RuntimeError(f"llama.cpp's server: {data.get('error', data)}")
            return data
        finally:
            connection.close()

    def loaded(self):
        return self.server is not None and self.server.poll() is None

    def open(self, prompt, new):
        if new:
            self.kept = ""
        self.prompt = self.kept + prompt

    def reply(self, quotes=True, most=MOST_TOKENS):
        body = {"prompt": self.prompt, "n_predict": most, "temperature": 0, "cache_prompt": True,
                "stop": ["\n", self.END]}
        if most != MOST_TOKENS:
            body["grammar"] = GRAMMAR_NO_BREAK if quotes else GRAMMAR_NO_QUOTES
        written = self.request("POST", "/completion", body)["content"].lstrip()
        text = LABEL.sub("", written.split("\n", 1)[0].rstrip())
        return text, text == written.rstrip()

    def keep(self, reply, kept):
        self.kept = self.prompt + reply

    def length(self, text):
        return len(self.request("POST", "/tokenize", {"content": text})["tokens"])
