"""No model, for testing the app: the package test-words."""

import os
import sys
import time

SAMPLE_RATE = 16_000  # what the app sends


class Engine:
    """No model: one word per whole second of audio, every fourth ending a
    sentence. For testing the app's side without the model's packages."""

    WORDS = ["раз", "два", "три", "четыре"]

    # Long enough to watch the steps go by; the tests set it to 0.
    STEP_S = float(os.environ.get("LT_STAND_IN_STEP_S", "1.5"))

    def load(self, header, audio, reply, check):
        for name in ("import", "warmup"):
            print(f"load: {name}", file=sys.stderr, flush=True)
            reply({"type": "progress", "progress": {"phase": "loading", "step": name}})
            time.sleep(self.STEP_S)
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def synthesize(self, header, audio, reply, check):
        """A quiet tone, a tenth of a second per character, in pieces of half a second."""
        import math
        from array import array

        rate = 24_000
        total = int(len(header.get("text") or "") * rate / 10)
        for start in range(0, total, rate // 2):
            check()
            piece = array("f", (0.1 * math.sin(2 * math.pi * 220 * i / rate) for i in range(start, min(total, start + rate // 2))))
            if sys.byteorder != "little":
                piece.byteswap()
            reply({"type": "audio", "sampleRate": rate}, piece.tobytes())

    def transcribe(self, header, audio, reply, check):
        for second in range(len(audio) // SAMPLE_RATE):
            check()
            text = self.WORDS[second % 4] + ("." if second % 4 == 3 else "")
            if second % 4 == 0:
                text = text.capitalize()
            reply({"type": "word", "text": text, "start": second + 0.1, "end": second + 0.6})
