"""Qwen4-35B-A3B on MLX, 4-bit, with thinking off: the package qwen4-35b-a3b.
The conversation and its checks are engines/_qwen4.py's.

The model's cache keeps the conversation: each line is read once. The cache can't be trimmed (its linear attention
keeps a running state), so it is copied before each reply, to go back to
(_rewind.py).

Run by mlx-lm at the commit of its pull request for the model
(ml-explore/mlx-lm#2140), until a release has it.
"""

import sys

from engines import _rewind as rewind
from engines._mlx_lm import LABEL
from engines._qwen4 import CHUNK, MOST_TOKENS, QUOTES, Conversation


class Engine(Conversation):
    def __init__(self):
        super().__init__()
        self.model = None
        self.tokenizer = None
        self.cache = None
        self.end = None
        # Tokens with a quotation mark, and with a line break: not allowed
        # when a reply is made again.
        self.quote_tokens = None
        self.break_tokens = None
        # The message opened: the model's scores after it, the cache before
        # its reply, and whether a reply was made from them.
        self.logits = None
        self.before = None
        self.replied = False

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
        self.end = self.tokenizer.encode("<|im_end|>", add_special_tokens=False)[0]
        texts = self.tokenizer._tokenizer.batch_decode([[token] for token in range(len(self.tokenizer._tokenizer))])
        self.quote_tokens = mx.array([t for t, text in enumerate(texts) if any(m in text for m in QUOTES)])
        self.break_tokens = mx.array([t for t, text in enumerate(texts) if "\n" in text])
        step("warmup")
        self.generate("Добрый день.", "ru", "en", None, lambda piece: None, lambda: None)
        self.conversation = None
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def loaded(self):
        return self.model is not None

    def open(self, prompt, new):
        import mlx.core as mx
        from mlx_lm.models.cache import make_prompt_cache

        if new or self.cache is None:
            self.cache = make_prompt_cache(self.model)
        ids = self.tokenizer.encode(prompt, add_special_tokens=False)
        for start in range(0, len(ids), CHUNK):
            self.logits = self.model(mx.array([ids[start:start + CHUNK]]), cache=self.cache)
            mx.eval(self.logits)
        self.before = rewind.take(self.cache)
        self.replied = False

    def reply(self, quotes=True, most=MOST_TOKENS):
        import mlx.core as mx

        if self.replied:
            rewind.put(self.before)
        retry = self.replied
        self.replied = True
        banned = mx.concatenate([self.break_tokens] + ([] if quotes else [self.quote_tokens])) if retry else None
        logits = self.logits
        tokens = []
        while len(tokens) < most:
            scores = logits[0, -1]
            if banned is not None:
                scores[banned] = -float("inf")
            token = mx.argmax(scores).item()
            if token == self.end:
                break
            tokens.append(token)
            if "\n" in self.tokenizer.decode(tokens).lstrip():
                break
            logits = self.model(mx.array([[token]]), cache=self.cache)
        written = self.tokenizer.decode(tokens).lstrip()
        text = LABEL.sub("", written.split("\n", 1)[0].rstrip())
        return text, text == written.rstrip()

    def keep(self, reply, kept):
        import mlx.core as mx

        if not kept:
            # The conversation keeps the translation as sent, nothing after it.
            rewind.put(self.before)
            self.model(mx.array([self.tokenizer.encode(reply, add_special_tokens=False)]), cache=self.cache)

    def length(self, text):
        return len(self.tokenizer.encode(text, add_special_tokens=False))
