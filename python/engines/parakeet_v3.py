"""NVIDIA's Parakeet TDT 0.6B v3 on MLX, from parakeet-mlx (Apache-2.0): the
package parakeet-tdt-0.6b-v3. Speech in 25 European languages, punctuated and
capitalized; the language isn't named, the model hears it. Chunked as
_chunked.Base does.
"""

import sys

from engines._chunked import SAMPLE_RATE, Base


class Engine(Base):
    NAME = "Parakeet"

    def load(self, header, audio, reply, check):
        """Reports each step as it begins: the ids are the package's
        loadSteps in the app's catalog."""

        def step(name):
            print(f"load: {name}", file=sys.stderr, flush=True)
            reply({"type": "progress", "progress": {"phase": "loading", "step": name}})

        step("import")
        import mlx.core as mx
        import numpy as np
        import parakeet_mlx

        from importlib.metadata import version

        print(f"mlx {mx.__version__}, parakeet-mlx {version('parakeet-mlx')}, device {mx.default_device()}",
              file=sys.stderr, flush=True)
        step("weights")
        # From Hugging Face's cache, downloaded at setup; offline now. Stored
        # as fp32, run as bf16.
        self.model = parakeet_mlx.from_pretrained(header.get("text"))
        step("warmup")
        # A second of faint noise (silence is skipped) warms up MLX's kernels
        # before the first caption.
        self.words((np.random.default_rng(0).standard_normal(SAMPLE_RATE) * 0.01).astype(np.float32))
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def words(self, chunk):
        import mlx.core as mx
        import numpy as np
        from parakeet_mlx.audio import get_logmel

        chunk = np.asarray(chunk, dtype=np.float32)
        if not self.audible(chunk):
            return []
        mel = get_logmel(mx.array(chunk), self.model.preprocessor_config)
        result = self.model.generate(mel)[0]
        return self.joined(result.tokens)

    @staticmethod
    def joined(tokens):
        """Its tokens as words: a token that begins with a space begins a
        word; any other, punctuation too, belongs to the word before it."""
        words = []
        for token in tokens:
            if token.text.startswith(" ") or not words:
                text = token.text.strip()
                if text:
                    words.append({"text": text, "start": token.start, "end": token.end})
            else:
                words[-1]["text"] += token.text
                words[-1]["end"] = token.end
        return words
