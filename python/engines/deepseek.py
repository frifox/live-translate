"""DeepSeek V4.1 Flash as GGUF files, run by llama.cpp's server as Qwen4 is
(engines/qwen4.py): the package deepseek-v4.1-flash-gguf.

The model is bigger than any Mac's memory (233 GB in 1 bit, 507 GB in 4), and
runs from its files. Its table of n-grams (111 and 209 GB) is read from the
disk as needed. Of its experts (115 and 289 GB), of which a word uses a few,
the GPU keeps as many in memory as there is room for. Only the rest, 7 to 9
GB, is always in memory.

Measured on an M5 Max with 128 GB of memory, from its own disk: in 1 bit, 1.6
seconds a sentence with captions and the voice running, about 1 alone; in 4
bits about 3 alone, of which most isn't the disk (five sentences that took 3.4
seconds each took 2.6 when said again, with the experts they need already
kept). From a USB SSD (0.8 GB/s) 4 bits took 20 seconds or more.
"""

import os

from engines import qwen4

LAYERS = 40
# The experts' bytes in the quantizations where most may fit in memory.
EXPERTS = {"UD-IQ1_S": 115_200_000_000}
# Shares of the Mac's memory: for the experts used last, when most don't fit;
# for all the experts in memory when most do, and, of that, for those used
# last of the layers that aren't there whole.
KEPT = 0.5
WHOLE = 0.6
SOME = 0.11
# (With 0.66 of 128 GB, captions and the voice ran slower and macOS swapped.)
# How much bigger than that the experts may be, for most to fit.
MOST_OVER = 1.5


class Engine(qwen4.Engine):
    NAME = "DeepSeek"
    END = "<｜end▁of▁sentence｜>"
    # Reading the instructions can take many minutes from a slow disk.
    PATIENCE = 3600
    # Two a sentence of 5 MB each, all of them kept: the first is of the
    # instructions, which a new conversation goes on from, not read again.
    CHECKPOINTS = 1000

    def options(self, model):
        # No warm-up of the server's own: it would read every expert.
        return self.layout(model) + ["--no-repack", "--lazy-mode", "on", "-fit", "off", "--no-warmup"]

    @staticmethod
    def layout(model, memory=None):
        """Where the experts are: the GPU computes them all, and has as many
        in memory as the Mac has room for beside the app's other models."""
        memory = memory or os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES")
        experts = EXPERTS.get(os.path.basename(os.path.dirname(model)))
        if experts and experts <= MOST_OVER * WHOLE * memory:
            # Most of them fit: whole layers, which is faster than keeping
            # those used last, and the rest of the layers that way.
            kept = SOME * memory
            whole = int((WHOLE * memory - kept) / (experts / LAYERS))
            return ["--n-cpu-moe", str(max(0, LAYERS - whole)), "--moe-cache-mib", str(int(kept) >> 20)]
        # Those used last: more is faster (2.2 seconds a sentence with 85 GB
        # of 128), but macOS then swaps out what else runs. Computed by the
        # processor instead, a sentence took twice as long.
        return ["--cpu-moe", "--moe-cache-mib", str(int(memory * KEPT) >> 20)]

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
