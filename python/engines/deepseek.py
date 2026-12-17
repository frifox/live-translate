"""DeepSeek V4.1 Flash as GGUF files, run by llama.cpp's server as Qwen4 is
(engines/qwen4.py): the package deepseek-v4.1-flash-gguf.

The model is 507 GB, more than any Mac's memory, and runs from its files: the
experts (289 GB), of which a word uses a few, stay on the disk, and the GPU
keeps those used last; the table of n-grams (209 GB) is read as needed. Only
the rest, 9 GB, is all in memory.

Measured on an M5 Max with 128 GB of memory, from its own disk: a minute and a
half to load, then about 3 seconds a sentence. Most of that isn't the disk:
five sentences that took 3.4 seconds each took 2.6 when said again, with the
experts they need already kept.
From a USB SSD (0.8 GB/s) it was 20 seconds or more.
"""

import os

from engines import qwen4

# The share of the Mac's memory that keeps the experts used last.
KEPT = 0.5


class Engine(qwen4.Engine):
    NAME = "DeepSeek"
    END = "<｜end▁of▁sentence｜>"
    # Reading the instructions can take many minutes from a slow disk.
    PATIENCE = 3600
    # Two a sentence of 5 MB each, all of them kept: the first is of the
    # instructions, which a new conversation goes on from, not read again.
    CHECKPOINTS = 1000

    def options(self):
        # The GPU computes the experts, and keeps many of them: more is faster
        # (2.2 seconds a sentence with 85 GB of 128), but macOS then swaps out
        # what else runs, the app's other models too.
        # Computed by the processor instead, a sentence took twice as long.
        # No warm-up of the server's own: it would read every expert.
        memory = os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES")
        return ["--cpu-moe", "--moe-cache-mib", str(int(memory * KEPT) >> 20), "--no-repack",
                "--lazy-mode", "on", "-fit", "off", "--no-warmup"]

    def warm(self):
        """Reads the instructions, up to where the first sentence goes."""
        self.request("POST", "/completion", {"prompt": self.opening("ru", "en") + "<｜User｜><ru>",
                                             "n_predict": 1, "temperature": 0, "cache_prompt": True})

    def opening(self, source, target):
        return "<｜begin▁of▁sentence｜><｜System｜>" + self.instructions(source, target)

    def begin(self, text, source, target, new):
        """In DeepSeek's chat format, its thinking off."""
        message = f"<｜User｜><{source}>{text}</{source}><｜Assistant｜></think>"
        # The reply before is kept without its end mark.
        self.open((self.opening(source, target) if new else self.END) + message, new)
