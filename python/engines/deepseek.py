"""DeepSeek V4.1 Flash as GGUF files, run by llama.cpp's server as Qwen4 is
(engines/qwen4.py): the package deepseek-v4.1-flash-gguf.

The model is 507 GB, more than any Mac's memory, and runs from its files: the
experts (289 GB), of which a word uses a few, stay on the disk, and the
system keeps in memory those it read last; so does the table of n-grams (209
GB). Only the rest, 9 GB, is on the GPU. How fast it is comes down to the
disk: from a USB SSD (0.8 GB/s), on an M5 Max with 128 GB of memory, 5 minutes
to load, 4 to read the instructions, then 20 to 90 seconds a sentence, the
longer once the disk had slowed down from minutes of reading.
"""

import os

from engines import qwen4


class Engine(qwen4.Engine):
    NAME = "DeepSeek"
    END = "<｜end▁of▁sentence｜>"
    # Reading the instructions takes minutes, from a slow disk many.
    PATIENCE = 3600
    # Two a sentence of 5 MB each, all of them kept: the first is of the
    # instructions, which a new conversation goes on from, not read again.
    CHECKPOINTS = 1000

    def options(self):
        # The experts computed by the processor, straight from the files:
        # its threads read them side by side. Copied to the GPU (its default)
        # they were read a page at a time, at a quarter of the disk's speed;
        # more threads than cores were five times slower. No warm-up of the
        # server's own: it would read every expert once more.
        threads = max(4, (os.cpu_count() or 8) - 2)
        return ["--cpu-moe", "--no-op-offload", "--no-repack", "--lazy-mode", "on", "-fit", "off",
                "--no-warmup", "-t", str(threads)]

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
