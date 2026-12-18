"""The cloud translators: Claude Haiku, GPT Luna and DeepSeek, each asked by
its company's own library (OpenAI's, for DeepSeek, as DeepSeek says to), with
the user's API key. The packages claude-haiku, gpt-luna and deepseek-flash;
which one, the app says when it loads it ("anthropic:claude-haiku-5-5"). What
is said goes to that company.

They translate as Qwen4 does (engines/_qwen4.py): the same instructions, one
conversation for the sermon, the same checks, but for added quotation marks,
which these models put around speech, rightly.
Thinking is off: it would add seconds to every sentence.

A sentence that can't be had (a busy service, a refusal) is tried once more,
then left out: `Skipped`, which the app shows and goes on from. With no
internet at all (engines/_online.py), starting stops at once and says so, and
a sentence is left out without waiting on timeouts, until the service
answers again. The libraries' own retries are off: they could hold up the sermon for
minutes. A key that isn't accepted, or an account without credit, stops it.
"""

import os
import sys
import time

from engines import _online
from engines._mlx_lm import LABEL
from engines._qwen4 import MOST_TOKENS, NAMES, Conversation, wrong

# Seconds to wait for a reply, and at most for a service that says how long it is busy.
TIMEOUT = 10
MOST_WAIT = 3
# Put before a sentence asked again. It doesn't speak of the reply before:
# told of it, Haiku answered that, not the sentence.
AGAIN = "Reply with only the {target} translation of this sentence, on one line:\n"


class Skipped(Exception):
    """This sentence can't be translated; the next may be. The app knows it
    by its name. `why`: the reason alone, for starting, when no sentence was
    left out."""

    def __init__(self, why):
        super().__init__(f"{why}: a sentence was left out")
        self.why = why


def options(key, path=""):
    """What each library's client is made with. LT_CLOUD_URL: a stand-in for
    the services, for tests."""
    stand_in = os.environ.get("LT_CLOUD_URL")
    return {"api_key": key, "timeout": TIMEOUT, "max_retries": 0, **({"base_url": stand_in + path} if stand_in else {})}


class Anthropic:
    NAME = "Anthropic"
    URL = "https://api.anthropic.com"

    def __init__(self, key):
        import anthropic

        self.library = anthropic
        self.client = anthropic.Anthropic(**options(key))

    def ask(self, model, instructions, messages):
        """The reply, and whether the model declined."""
        answer = self.client.messages.create(
            model=model, max_tokens=MOST_TOKENS, system=instructions, messages=messages,
            thinking={"type": "disabled"}, output_config={"effort": "low"},
            # The cache's mark moves along with the conversation.
            cache_control={"type": "ephemeral"})
        return ("".join(block.text for block in answer.content if block.type == "text"),
                answer.stop_reason == "refusal")


class OpenAI:
    NAME = "OpenAI"
    URL = "https://api.openai.com"

    def __init__(self, key):
        import openai

        self.library = openai
        self.client = openai.OpenAI(**options(key, "/v1"))

    def ask(self, model, instructions, messages):
        answer = self.client.responses.create(
            model=model, instructions=instructions, input=messages, max_output_tokens=MOST_TOKENS,
            reasoning={"effort": "none"}, store=False)
        return answer.output_text, any(
            part.type == "refusal" for item in answer.output if item.type == "message" for part in item.content)


class DeepSeek:
    NAME = "DeepSeek"
    URL = "https://api.deepseek.com"

    def __init__(self, key):
        import openai

        self.library = openai
        self.client = openai.OpenAI(**{"base_url": "https://api.deepseek.com", **options(key)})

    def ask(self, model, instructions, messages):
        answer = self.client.chat.completions.create(
            model=model, messages=[{"role": "system", "content": instructions}, *messages],
            max_tokens=MOST_TOKENS, temperature=0, extra_body={"thinking": {"type": "disabled"}})
        choice = answer.choices[0]
        return choice.message.content or "", choice.finish_reason == "content_filter"


COMPANIES = {"anthropic": Anthropic, "openai": OpenAI, "deepseek": DeepSeek}


class Engine(Conversation):
    def __init__(self):
        super().__init__()
        self.company = None
        self.model = None
        self.system = ""
        # What the conversation kept, and the message opened after it.
        self.messages = []
        self.message = None
        self.target = "en"
        self.asked = False
        self.first = ""
        # The service couldn't be reached last time: checked before asking.
        self.down = False

    def load(self, header, audio, reply, check):
        """Asks for one short translation: a wrong key shows now, not at the
        first sentence. The ids are the package's loadSteps in the app's
        catalog."""
        print("load: connect", file=sys.stderr, flush=True)
        reply({"type": "progress", "progress": {"phase": "loading", "step": "connect"}})
        company, model = (header.get("text") or "").split(":", 1)
        key = (header.get("key") or "").strip()
        if not key:
            raise RuntimeError("There is no API key: add it in Settings")
        self.company, self.model = COMPANIES[company](key), model
        self.NAME = self.company.NAME
        if not _online.reachable(self.url):
            self.company = None
            raise RuntimeError(_online.offline(f"{self.NAME} can't be reached"))
        try:
            self.generate("Добрый день.", "ru", "en", None, lambda piece: None, lambda: None)
        except Exception as error:
            self.company = None
            # Not loaded, whatever it was: said as it is, not as a sentence left out.
            raise RuntimeError(error.why if isinstance(error, Skipped) else str(error)) from None
        self.conversation = None
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def loaded(self):
        return self.company is not None

    def begin(self, text, source, target, new):
        if new:
            self.messages = []
            self.system = self.instructions(source, target)
        self.target = target
        self.message = {"role": "user", "content": f"<{source}>{text}</{source}>"}
        self.asked, self.first = False, ""

    def fault(self, reply, text):
        why = "empty" if not reply else wrong(reply, text)
        return None if why == "a quotation" else why

    def reply(self, quotes=True, most=MOST_TOKENS):
        message = self.message
        if self.asked:
            order = AGAIN.format(target=NAMES.get(self.target, self.target))
            message = {**message, "content": order + message["content"]}
        again, self.asked = self.asked, True
        try:
            began = time.perf_counter()
            written, declined = self.ask([*self.messages, message])
            print(f"{self.model}: {time.perf_counter() - began:.2f} s", file=sys.stderr, flush=True)
            if declined:
                raise Skipped(f"{self.NAME} declined")
        except Skipped:
            # Asked again and not answered: the reply before is better than none.
            if again and self.first:
                return self.first, True
            raise
        self.first = LABEL.sub("", written.strip().split("\n", 1)[0].rstrip())
        return self.first, True

    def keep(self, reply, kept):
        if reply:
            self.messages += [self.message, {"role": "assistant", "content": reply}]

    def length(self, text):
        return len(text)  # only for `most`, which a hosted model isn't held to

    @property
    def url(self):
        return os.environ.get("LT_CLOUD_URL") or self.company.URL

    def ask(self, messages):
        """The service's reply, asked once more if it is lost. With no
        internet, none: the sentence is left out at once."""
        library = self.company.library
        if self.down and not _online.reachable(self.url):
            raise Skipped("No internet connection")
        self.down = False
        why = None
        for attempt in (0, 1):
            wait = 0
            try:
                return self.company.ask(self.model, self.system, messages)
            except library.APIConnectionError as error:  # a timeout too
                print(f"{self.NAME}: {type(error).__name__}", file=sys.stderr, flush=True)
                if not _online.reachable(self.url):
                    self.down = True
                    raise Skipped("No internet connection") from None
                why = f"{self.NAME} can't be reached"
            except library.APIStatusError as error:
                status, said = error.status_code, str(error)[:300]
                print(f"{self.NAME} answered {status}: {said}", file=sys.stderr, flush=True)
                # Anthropic's 400, OpenAI's 429, DeepSeek's 402.
                if status == 402 or any(sign in said.lower() for sign in (
                        "credit balance", "insufficient_quota", "insufficient balance")):
                    raise RuntimeError(f"The {self.NAME} account has no credit left: add some on its website") from None
                if status in (401, 403):
                    raise RuntimeError(f"{self.NAME} doesn't accept the API key: check it in Settings") from None
                if status not in (408, 409, 429) and status < 500:
                    raise RuntimeError(f"{self.NAME} answered {status}: {said}") from None
                why = f"{self.NAME} is busy"
                try:
                    wait = float(error.response.headers.get("retry-after") or 0.5)
                except ValueError:
                    wait = 0.5
            if attempt == 0:
                time.sleep(min(max(wait, 0), MOST_WAIT))
        raise Skipped(why)
