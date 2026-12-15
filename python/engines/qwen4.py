"""Qwen4-35B-A3B on MLX, 4-bit, with thinking off: the package qwen4-35b-a3b.

A chat model, not a translator: it translates as the live interpreter of a
church service, told so in its instructions. Each caption line is one message
of a single conversation, its translation the reply, so every line is
translated with all that was said before it: who "she" is, what «мир» means
here, which terms were used. The model's cache keeps the conversation: each
line is read once, and a two-hour sermon (about 75,000 tokens) took 0.43 s a
sentence at the end against 0.22 s at the start, with under 2 GB more memory.

The app names the conversation (`context`): a new name, or none, starts a new
one. It changes when the captions are cleared or a language changes; none is
the Whole sermon patch switched off, each line on its own.

Greedy decoding. A reply is the translation only: it is checked whole
before the app gets it, so it isn't streamed. Told a reading was coming, the model
recited verses from memory and went on "Wait, no — let me re-read." A
reply with a note to itself, a label, more quotation than the sentence has,
or far more words, is made again from before it, with quotation marks it
may not open and a length near the sentence's (`checked`). Only the reply
kept stays in the conversation: one gone wrong, left in it, was copied. Run by mlx-lm at the commit of its pull
request for the model (ml-explore/mlx-lm#2140), until a release has it.
"""

import re
import sys

from engines import _rewind as rewind
from engines._mlx_lm import LABEL

# The languages' English names, as the instructions name them.
NAMES = {"en": "English", "ru": "Russian", "uk": "Ukrainian", "de": "German", "es": "Spanish",
         "fr": "French", "it": "Italian", "pt": "Portuguese", "ro": "Romanian", "pl": "Polish",
         "zh": "Chinese", "ja": "Japanese", "ko": "Korean"}

INSTRUCTIONS = """You are the live interpreter at a {church} service. Each message is the next sentence of one speaker, in {source}, transcribed by speech recognition, which can mishear or add filler words. Reply with the {target} translation of that sentence only: one line, no notes, no quotes around it.

- Translate what is said, completely. Add nothing, not even to a Bible quotation cut short.
- When the speaker quotes or retells Scripture, translate only the words actually said, even if they differ from the Bible text or stop midway. Never add, finish or correct a verse from memory, and never comment on the text.
- Use the earlier sentences to work out who is meant (he, she, it), what a word means here, and which terms were used before.{terms}
- Capitalize He, Him and His for God.
- Leave out hesitations.
- Each message is the {source} between <{tag}> and </{tag}>."""

# The words of Russian-speaking evangelical Baptists, in English.
BAPTIST_TERMS = """
- Use the words of evangelical Baptists: пресвитер = elder, вечеря Господня = the Lord's Supper, крещение по вере = believer's baptism, братский совет = church council, регент = choir director, дом молитвы = house of prayer, покаяться = repent, благодать = grace."""

# A reply is about as long as its sentence; this stops a runaway one.
MOST_TOKENS = 400
CHUNK = 2048

# The model talking to itself, not translating.
NOTE = re.compile(r"(?i)\blet me\b|\bre-?read\b|\bwait,? no\b|(?:^|[.!?…]\s+)(?:wait|hmm|hold on)\b"
                  r"|\bon second thought\b|\bI apologi[sz]e\b|\bas an AI\b|\b(?:the )?(?:original|source) "
                  r"(?:text|sentence|Russian)\b|\bthe speaker (?:said|says|is)\b|\b(?:translator'?s? )?note:"
                  r"|^\s*(?:translation|translated text|перевод)\s*:")
QUOTES = '"“”«»„'
# A translation is at most about this many words for each of its sentence's.
MOST_WORDS_EACH = 1.8
# Made again, it may be no longer than this many tokens for each of the
# sentence's, and a few more.
RETRY_TOKENS_EACH = 1.4


def quoted_words(text):
    """The words inside quotation marks in `text`."""
    return sum(len(part.split()) for part in re.findall(r'["“«„]([^"”»“]*)["”»“]?', text))


def wrong(text, source):
    """Why `text` isn't only the translation of `source`, or None."""
    if NOTE.search(text):
        return "a note"
    if len(text.split()) > MOST_WORDS_EACH * len(source.split()) + 4:
        return "too long"
    if not any(mark in source for mark in QUOTES) and quoted_words(text) > 6:
        return "a quotation"
    return None


class Engine:
    NAME = "Qwen4"

    def __init__(self):
        self.model = None
        self.tokenizer = None
        self.cache = None
        # The conversation the cache holds: (its name, source, target).
        self.conversation = None
        self.end = None
        # Tokens with a quotation mark, and with a line break: not allowed
        # when a reply is made again.
        self.quote_tokens = None
        self.break_tokens = None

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

    def translate(self, header, audio, reply, check):
        if self.model is None:
            raise RuntimeError("Qwen4 is not loaded")
        text = (header.get("text") or "").strip()
        if text:
            self.generate(text, header.get("source") or "ru", header.get("language") or "en",
                          header.get("context"), lambda piece: reply({"type": "text", "text": piece}), check)

    def instructions(self, source, target):
        baptist = source == "ru" and target == "en"
        return INSTRUCTIONS.format(
            church="Russian Christian Baptist church" if baptist else "Christian church",
            source=NAMES.get(source, source), target=NAMES.get(target, target), tag=source,
            terms=BAPTIST_TERMS if baptist else "")

    def generate(self, text, source, target, context, piece, check):
        """Translates `text` from `source` into `target` (their tags), as the
        next message of the conversation `context` (none: a new one, kept for
        nothing), giving it whole once it is checked; `check` raises once the
        app cancels, and the reply is still finished, unseen."""
        import mlx.core as mx
        from mlx_lm.models.cache import make_prompt_cache

        conversation = (context, source, target)
        message = f"<|im_start|>user\n<{source}>{text}</{source}><|im_end|>\n<|im_start|>assistant\n<think></think>"
        if context is None or conversation != self.conversation or self.cache is None:
            self.cache = make_prompt_cache(self.model)
            self.conversation = conversation if context is not None else None
            prompt = ("<|im_start|>system\nReasoning effort is set to off.<|im_end|>\n"
                      f"<|im_start|>system\n{self.instructions(source, target)}<|im_end|>\n" + message)
        else:
            # Closes the reply before: it ended at its line break, or when
            # cancelled, without its end mark.
            prompt = "<|im_end|>\n" + message
        ids = self.tokenizer.encode(prompt, add_special_tokens=False)
        for start in range(0, len(ids), CHUNK):
            logits = self.model(mx.array([ids[start:start + CHUNK]]), cache=self.cache)
            mx.eval(logits)
        # Cancelled, the reply is still finished, unseen, and then the
        # cancel goes on: half a reply in the conversation and the model
        # answered the next message with the rest of it.
        cancelled = None
        try:
            check()
        except Exception as error:
            cancelled = error
        source_text = text
        before = rewind.take(self.cache)
        text, kept = self.reply(logits)
        why = wrong(text, source_text) if cancelled is None else None
        if why:
            print(f"made again ({why}): {text}", file=sys.stderr, flush=True)
            rewind.put(before)
            banned = [self.break_tokens]
            if not any(mark in source_text for mark in QUOTES):
                banned.append(self.quote_tokens)
            most = int(RETRY_TOKENS_EACH * len(self.tokenizer.encode(source_text, add_special_tokens=False))) + 8
            text, kept = self.reply(logits, banned=mx.concatenate(banned), most=most)
            note = NOTE.search(text)
            if note:
                text = text[:note.start()].rstrip(" ,;:—–-")
                kept = False
        if not kept:
            # The conversation keeps the translation as sent, nothing after it.
            rewind.put(before)
            self.model(mx.array([self.tokenizer.encode(text, add_special_tokens=False)]), cache=self.cache)
        if text and cancelled is None:
            piece(text)
        if cancelled is not None:
            raise cancelled

    def reply(self, logits, banned=None, most=MOST_TOKENS):
        """The model's reply from `logits` on, greedy, without the tokens
        `banned`: its first line, without a label; and whether the
        conversation's cache holds just that (not when a label or a line
        after it was cut off)."""
        import mlx.core as mx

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
        line = written.split("\n", 1)[0].rstrip()
        text = LABEL.sub("", line)
        return text, text == written.rstrip()
