"""What the translation engines on mlx-lm share: loading, warming up and
generating, greedily, streamed piece by piece. Each engine's module gives its
own prompt (`prompt`), from its model card. Not an engine itself: the leading
"_" keeps it out of worker.py's list.

Output is the translation only: generation stops at the first line break
(a sentence in, one line out; what a model adds after one is commentary),
and a label such as "Translation:" before it is dropped.
"""

import re
import sys

LABEL = re.compile(r"^\s*(translation|translated text|перевод)\s*:\s*", re.IGNORECASE)


class Base:
    # Set by each engine: its name, for messages.
    NAME = "model"
    # Sampling's repetition penalty, if the model card recommends one.
    REPETITION_PENALTY = None
    # Tokens that end the model's reply, besides those its config names.
    END_TOKENS = []

    def __init__(self):
        self.model = None
        self.tokenizer = None
        # The language translated from (its tag), as the request names it.
        self.source = "ru"

    def prompt(self, text, language):
        """The model's prompt, as token ids, translating `text`, in
        `self.source`, into `language` (its tag, "en")."""
        raise NotImplementedError

    def encode(self, messages):
        """`messages` through the model's chat template, as token ids: the
        template writes the special tokens itself."""
        text = self.tokenizer.apply_chat_template(messages, tokenize=False, add_generation_prompt=True)
        return self.tokenizer.encode(text, add_special_tokens=False)

    def load(self, header, audio, reply, check):
        """Reports each step as it begins: the ids are the package's
        loadSteps in the app's catalog."""

        def step(name):
            print(f"load: {name}", file=sys.stderr, flush=True)
            reply({"type": "progress", "progress": {"phase": "loading", "step": name}})

        step("import")
        import mlx.core as mx
        import mlx_lm

        print(f"mlx {mx.__version__}, mlx-lm {mlx_lm.__version__}, device {mx.default_device()}",
              file=sys.stderr, flush=True)
        step("weights")
        # From Hugging Face's cache, downloaded at setup; offline now.
        self.model, self.tokenizer = mlx_lm.load(header.get("text"))
        for token in self.END_TOKENS:
            self.tokenizer.add_eos_token(token)
        step("warmup")
        self.generate("Добрый день.", "en", lambda piece: None, lambda: None)
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def translate(self, header, audio, reply, check):
        if self.model is None:
            raise RuntimeError(f"{self.NAME} is not loaded")
        text = (header.get("text") or "").strip()
        self.source = header.get("source") or "ru"
        if text:
            self.generate(text, header.get("language") or "en",
                          lambda piece: reply({"type": "text", "text": piece}), check)

    def generate(self, text, language, piece, check):
        """Translates `text` into `language`, giving each piece of the
        translation as it is decoded; `check` raises once the app cancels,
        which stops generating."""
        from mlx_lm import stream_generate
        from mlx_lm.sample_utils import make_logits_processors, make_sampler

        prompt = self.prompt(text, language)
        processors = (make_logits_processors(repetition_penalty=self.REPETITION_PENALTY)
                      if self.REPETITION_PENALTY else None)
        shown = ""
        written = ""

        def show(line):
            nonlocal shown
            if len(line) > len(shown) and line.startswith(shown):
                piece(line[len(shown):])
                shown = line

        for response in stream_generate(
            self.model, self.tokenizer, prompt,
            # A translation is about as long as its source; a cap relative to
            # it stops a runaway loop early (CJK takes more tokens a word).
            max_tokens=min(512, len(prompt) * 3 + 20),
            sampler=make_sampler(temp=0.0),
            logits_processors=processors,
        ):
            check()
            written += response.text
            line = written.lstrip()
            cut = "\n" in line
            line = LABEL.sub("", line.split("\n", 1)[0]).rstrip()
            # The start is held back until a label it may begin is ruled out.
            if cut:
                break
            if len(line) >= 20:
                show(line)
        show(line if written else "")
