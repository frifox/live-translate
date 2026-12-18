"""The translating of Qwen4 (qwen4.py runs the model), and of the cloud
translators (cloud.py asks theirs): the instructions, the conversation, and
the check on each reply.

A chat model, not a translator: it translates as the live interpreter of a
church service, told so in its instructions. Each caption line is one message
of a single conversation, its translation the reply, so every line is
translated with all that was said before it: who "she" is, what «мир» means
here, which terms were used. Each line is read once.

The app names the conversation (`context`): a new name, or none, starts a new
one. It changes when the captions are cleared or a language changes; none is
the Whole sermon patch switched off, each line on its own.

Greedy decoding. A reply is the translation only: it is checked whole before
the app gets it, so it isn't streamed. Told a reading was coming, the model could recite verses
from memory and go on "Wait, no — let me re-read." A reply with a
note to itself, a label, more quotation than the sentence has, or far more
words, is made again from before it, with quotation marks it may not open and
a length near the sentence's (`wrong`). Only the reply kept stays in the
conversation: one gone wrong, left in it, was copied. Not an engine itself:
the leading "_" keeps it out of worker.py's list.
"""

import re

# The languages' English names, as the instructions name them.
NAMES = {"en": "English", "ru": "Russian", "uk": "Ukrainian", "de": "German", "es": "Spanish",
         "fr": "French", "it": "Italian", "pt": "Portuguese", "ro": "Romanian", "pl": "Polish",
         "zh": "Chinese", "ja": "Japanese", "ko": "Korean", "ar": "Arabic", "be": "Belarusian",
         "bg": "Bulgarian", "cs": "Czech", "da": "Danish", "el": "Greek", "et": "Estonian", "fa": "Persian",
         "fi": "Finnish", "he": "Hebrew", "hi": "Hindi", "hr": "Croatian", "hu": "Hungarian",
         "hy": "Armenian", "id": "Indonesian", "ka": "Georgian", "kk": "Kazakh", "lt": "Lithuanian",
         "lv": "Latvian", "nl": "Dutch", "no": "Norwegian", "sk": "Slovak", "sl": "Slovenian",
         "sr": "Serbian", "sv": "Swedish", "tr": "Turkish", "vi": "Vietnamese"}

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

# The model talking to itself, not translating.
NOTE = re.compile(r"(?i)\blet me\b|\bre-?read\b|\bwait,? no\b|(?:^|[.!?…]\s+)(?:wait|hmm|hold on)\b"
                  r"|\bon second thought\b|\bI apologi[sz]e\b|\bas an AI\b|\b(?:the )?(?:original|source) "
                  r"(?:text|sentence|Russian)\b|\bthe speaker (?:said|says|is)\b|\b(?:translator'?s? )?note:"
                  r"|^\s*(?:translation|translated text|перевод)\s*:")
# Of those, what the speaker may say: no note when the sentence (Russian,
# Ukrainian) has it too. "You can reread this at home" was cut off at "reread".
SAID = [
    (re.compile(r"(?i)\bre-?read\b"),
     re.compile(r"(?i)перечит|перечт|(?:ещ[её] раз|снова|заново)\s+(?:\w+\s+)?\w*чита|чита\w*\s+(?:\w+\s+)?(?:ещ[её] раз|снова|заново)")),
    (re.compile(r"(?i)\blet me\b"), re.compile(r"(?i)\b(?:позволь|дозволь|разреши|дай)")),
    (re.compile(r"(?i)\b(?:wait|hold on)\b"), re.compile(r"(?i)\b(?:подожд|погоди|постой|зачекай|почекай)")),
]
QUOTES = '"“”«»„'
# A translation is at most about this many words for each of its sentence's.
MOST_WORDS_EACH = 1.8
# Made again, it may be no longer than this many tokens for each of the
# sentence's, and a few more.
RETRY_TOKENS_EACH = 1.4


def quoted_words(text):
    """The words inside quotation marks in `text`."""
    return sum(len(part.split()) for part in re.findall(r'["“«„]([^"”»“]*)["”»“]?', text))


def note(text, source):
    """Where `text` turns to a note of the model's to itself, or None."""
    for phrase, said in SAID:
        if said.search(source):
            # As long as it was: the place found is one in `text`.
            text = phrase.sub(lambda found: "_" * len(found[0]), text)
    found = NOTE.search(text)
    return found.start() if found else None


def wrong(text, source):
    """Why `text` isn't only the translation of `source`, or None."""
    if note(text, source) is not None:
        return "a note"
    if len(text.split()) > MOST_WORDS_EACH * len(source.split()) + 4:
        return "too long"
    if not any(mark in source for mark in QUOTES) and quoted_words(text) > 6:
        return "a quotation"
    return None




class Conversation:
    """The translating, for an engine that gives the model's replies: it
    `opens` each message (read after what is kept of the conversation),
    gives a `reply` to it (again from the same point when asked twice), and
    `keeps` the reply chosen."""

    NAME = "Qwen4"

    def __init__(self):
        # The conversation it holds: (its name, source, target).
        self.conversation = None

    def instructions(self, source, target):
        baptist = source == "ru" and target == "en"
        return INSTRUCTIONS.format(
            church="Russian Christian Baptist church" if baptist else "Christian church",
            source=NAMES.get(source, source), target=NAMES.get(target, target), tag=source,
            terms=BAPTIST_TERMS if baptist else "")

    def translate(self, header, audio, reply, check):
        if not self.loaded():
            raise RuntimeError(f"{self.NAME} is not loaded")
        text = (header.get("text") or "").strip()
        if text:
            self.generate(text, header.get("source") or "ru", header.get("language") or "en",
                          header.get("context"), lambda piece: reply({"type": "text", "text": piece}), check)

    def generate(self, text, source, target, context, piece, check):
        """Translates `text` from `source` into `target` (their tags), as the
        next message of the conversation `context` (none: a new one, kept for
        nothing), giving it whole once it is checked; `check` raises once the
        app cancels, and the reply is still finished, unseen (half a reply
        in the conversation, and the model answered the next message with
        the rest of it)."""
        import sys

        conversation = (context, source, target)
        new = context is None or conversation != self.conversation
        if new:
            self.conversation = conversation if context is not None else None
        self.begin(text, source, target, new)
        cancelled = None
        try:
            check()
        except Exception as error:
            cancelled = error
        reply, kept = self.reply()
        why = self.fault(reply, text) if cancelled is None else None
        if why:
            print(f"made again ({why}): {reply}", file=sys.stderr, flush=True)
            quotes = any(mark in text for mark in QUOTES)
            reply, kept = self.reply(quotes=quotes, most=int(RETRY_TOKENS_EACH * self.length(text)) + 8)
            start = note(reply, text)
            if start is not None:
                reply = reply[:start].rstrip(" ,;:—–-")
                kept = False
        self.keep(reply, kept)
        if reply and cancelled is None:
            piece(reply)
        if cancelled is not None:
            raise cancelled

    def begin(self, text, source, target, new):
        """Opens the message with `text`, of a new conversation if `new`, in
        Qwen4's chat format."""
        message = f"<|im_start|>user\n<{source}>{text}</{source}><|im_end|>\n<|im_start|>assistant\n<think></think>"
        if new:
            prompt = ("<|im_start|>system\nReasoning effort is set to off.<|im_end|>\n"
                      f"<|im_start|>system\n{self.instructions(source, target)}<|im_end|>\n" + message)
        else:
            # Closes the reply before, kept without its end mark.
            prompt = "<|im_end|>\n" + message
        self.open(prompt, new)

    def fault(self, reply, text):
        """Why `reply` is to be made again, or None."""
        return wrong(reply, text)

    # What an engine gives.

    def loaded(self):
        raise NotImplementedError

    def open(self, prompt, new):
        """Reads `prompt`, after the conversation kept, or alone if `new`."""
        raise NotImplementedError

    def reply(self, quotes=True, most=MOST_TOKENS):
        """The reply to the message opened, greedy: its first line, without a
        label; and whether the engine holds just that. Asked again, it starts
        from the same point: with `quotes` False, without quotation marks or a
        line break, and at most `most` tokens."""
        raise NotImplementedError

    def keep(self, reply, kept):
        """`reply` is the one the conversation goes on from."""
        raise NotImplementedError

    def length(self, text):
        """`text` in tokens."""
        raise NotImplementedError
