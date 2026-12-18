"""The cloud captioners: Soniox, ElevenLabs, Gemini and OpenAI, each heard
over its own WebSocket with the user's API key. The packages soniox-captions,
elevenlabs-captions, gemini-captions and openai-captions; which one, the app
says when it loads it ("soniox:stt-rt-v6"). What is heard goes to that company,
as audio.

The app captions by recognizing again, every half second, the audio not final
yet, and wants each word with its time (engines/_chunked.py does that on this
Mac). A service instead hears a stream once, and keeps revising the words of
its latest moments. So one stream stays open while Caption runs: each request
sends the stream the audio it hasn't had, and answers with the words heard so
far in the request's audio, final or not. The request says when its audio
begins (`start`, seconds since Caption started); its audio starting earlier
than the last one's is a new start (the captions were cleared).

Soniox gives each word its time. The others give times for none of their
words (Gemini, OpenAI), or only once final (ElevenLabs): the words of a piece
are spread over the audio it covers, as long as each is to say.

A dropped connection opens a new one, from the audio after it; a key that
isn't accepted, an account without credit, or no internet at all
(engines/_online.py, checked before starting and at each drop) stops Caption
with that said.
Gemini ends a stream after 10 minutes: a new one begins at a quiet moment
before that.
"""

import asyncio
import base64
import json
import math
import os
import re
import sys
import threading
import time
import urllib.parse

from engines import _online

RATE = 16_000
# Seconds of audio a message.
STEP = 0.1
# Gemini's streams are 10 minutes at most: a new one at a quiet moment after the first of these.
GEMINI_TURN = (8.5 * 60, 9.5 * 60)
# OpenAI is told where a piece of speech ends: at a pause, after the first of these, or at the second.
OPENAI_PIECE = (6.0, 20.0)
# Dropped connections in a row, each opened again, before Caption stops.
MOST_RETRIES = 4


class Refused(Exception):
    """The service won't go on: a key it doesn't accept, no credit, or another
    of its own reasons. Said as it is."""


def address(service, real):
    """`real`, or a stand-in for the services, for tests: LT_STT_URL."""
    stand_in = os.environ.get("LT_STT_URL")
    return f"{stand_in}/{service}" if stand_in else real


def connect(url, headers=None):
    import websockets

    return websockets.connect(url, additional_headers=headers or {}, max_size=None, open_timeout=15, ping_interval=10)


def spread(text, start, end, known=()):
    """`text`'s words over `start`…`end` seconds, each as long as its letters.
    The first of them already in `known` (a version before, its words with
    their times) keep their times; only the rest are spread, after them. A
    word's time moving would move it in or out of a sentence the app locked."""
    words = text.split()
    kept = []
    for word, old in zip(words, known):
        if word != old[0] and len(kept) < len(words) - 1 and words[len(kept) + 1:len(kept) + 2] != [old[0]]:
            # Another word in its place: still the same place in the speech.
            pass
        kept.append([word, old[1], old[2]])
    words = words[len(kept):]
    if not words:
        return kept
    start = max(start, kept[-1][2] if kept else start)
    end = max(end, start + 0.05 * len(words))
    sizes = [len(w) + 2 for w in words]
    total, at, out = sum(sizes), start, []
    for word, size in zip(words, sizes):
        length = (end - start) * size / total
        out.append([word, at, at + length])
        at += length
    return kept + out


class Stream:
    """One open stream to a service. `audio` gets PCM16 bytes and the second of
    the whole stream they begin at; `final` and `partial` hold the words heard,
    [text, start, end], in the stream's seconds."""

    def __init__(self, key, model, language, origin):
        self.key, self.model, self.language = key, model, language
        # Where this connection's own second 0 is in the whole stream.
        self.origin = origin
        self.sent = origin
        self.final, self.partial = [], []
        self.queue = asyncio.Queue()
        self.ended = False
        # Where the piece being heard begins, for a service that gives no times.
        self.begun = origin
        # How loud each message was: (its second, its level).
        self.levels = []
        # Words of the piece being heard that were said before the captions
        # were cleared: left out of it.
        self.skip = 0

    def clear(self):
        """The captions were cleared: what was heard is forgotten, and what the
        piece being heard said so far is left out of it."""
        self.skip = len(self.partial)
        self.final, self.partial, self.begun = [], [], self.sent

    def push(self, data, at):
        self.queue.put_nowait((data, at))
        level = sum(abs(int.from_bytes(data[i:i + 2], "little", signed=True)) for i in range(0, len(data), 32)) / (len(data) / 32)
        self.levels.append((at, level))
        del self.levels[:-3000]

    def onset(self, after):
        """When speech begins after `after`: the first message loud enough. A
        piece of words begins there, not in the silence before it."""
        levels = sorted(level for _, level in self.levels[-600:])
        if not levels:
            return after
        loud = levels[len(levels) // 2] * 0.6 + levels[len(levels) * 9 // 10] * 0.15 + 30
        return next((at for at, level in self.levels if at >= after and level >= loud), after)

    def piece(self, text, known=()):
        """The words of the piece being heard, spread from where its speech began to now."""
        return spread(" ".join(text.split()[self.skip:]), self.onset(self.begun), self.sent - 0.3, known)

    def commit(self, words):
        """`words` are final: the next piece begins after them."""
        self.final = self.final + words
        self.partial = []
        self.skip = 0
        if words:
            self.begun = words[-1][2]

    def end(self):
        self.ended = True
        self.queue.put_nowait(None)

    async def chunks(self):
        while (item := await self.queue.get()) is not None:
            data, at = item
            self.sent = at + len(data) / 2 / RATE
            yield data

    async def run(self):
        raise NotImplementedError

    def heard(self):
        """Its words, final first."""
        return self.final + self.partial


def refusal(name, status, said):
    """What a service's refusal means for the user, from its status and words."""
    said = (said or "").strip()[:300]
    lower = said.lower()
    if status == 402 or any(s in lower for s in ("balance", "credit", "quota", "insufficient", "payment")):
        return Refused(f"The {name} account has no credit left: add some on its website")
    if status in (401, 403) or any(s in lower for s in ("api key", "api_key", "unauthori", "invalid key", "authentication")):
        return Refused(f"{name} doesn't accept the API key: check it in Settings")
    return Refused(f"{name}: {said}" if said else f"{name} answered {status}")


class Soniox(Stream):
    NAME = "Soniox"
    URL = "wss://stt-rt.soniox.com"

    async def run(self):
        async with connect(address("soniox", "wss://stt-rt.soniox.com/transcribe-websocket"),
                           {"Authorization": f"Bearer {self.key}"}) as socket:
            await socket.send(json.dumps({"model": self.model, "audio_format": "pcm_s16le", "sample_rate": RATE,
                                          "num_channels": 1, "language_hints": [self.language]}))

            async def speak():
                async for data in self.chunks():
                    await socket.send(data)
                await socket.send("")

            async def listen():
                async for message in socket:
                    event = json.loads(message)
                    if event.get("error_code") or event.get("error_message"):
                        raise refusal(self.NAME, event.get("error_code"), event.get("error_message"))
                    tokens = [t for t in event.get("tokens", []) if not re.fullmatch(r"<\w+>", t.get("text", ""))]
                    final = self.words(self.final, [t for t in tokens if t.get("is_final")])
                    # A piece not final yet may go on the last final word: shown with it.
                    whole = self.words(final[-1:], [t for t in tokens if not t.get("is_final")])
                    self.final, self.partial = final, whole if whole[:1] != final[-1:] else whole[1:]
                    if event.get("finished"):
                        return

            await together(speak(), listen())

    def heard(self):
        # The last final word, gone on with by a piece not final yet, is that piece's.
        if self.partial and self.final and self.partial[0][1] == self.final[-1][1]:
            return self.final[:-1] + self.partial
        return self.final + self.partial

    def words(self, words, tokens):
        """`words` and `tokens` after them: a token without a space before it
        goes on the word before (a piece of it, or its punctuation)."""
        words = [list(w) for w in words]
        for token in tokens:
            text = token["text"]
            start = self.origin + token.get("start_ms", 0) / 1000
            end = self.origin + token.get("end_ms", token.get("start_ms", 0)) / 1000
            if (text[:1].isspace() or not words) and text.strip():
                words.append([text.strip(), start, end])
            elif text.strip():
                words[-1][0] += text.strip()
                words[-1][2] = max(words[-1][2], end)
        return words


class ElevenLabs(Stream):
    NAME = "ElevenLabs"
    URL = "wss://api.elevenlabs.io"

    async def run(self):
        # Its words' times come late, once a piece is final, and moved the words
        # the app had placed by the spread ones: so the spread ones stay.
        query = {"model_id": self.model, "audio_format": f"pcm_{RATE}", "language_code": self.language,
                 "commit_strategy": "vad", "vad_silence_threshold_secs": "0.8"}
        url = address("elevenlabs", "wss://api.elevenlabs.io/v1/speech-to-text/realtime") + "?" + urllib.parse.urlencode(query)
        async with connect(url, {"xi-api-key": self.key}) as socket:

            def message(data, commit=False):
                return json.dumps({"message_type": "input_audio_chunk", "sample_rate": RATE, "commit": commit,
                                   "audio_base_64": base64.b64encode(data).decode()})

            async def speak():
                async for data in self.chunks():
                    await socket.send(message(data))

            async def listen():
                async for raw in socket:
                    event = json.loads(raw)
                    kind = event.get("message_type", "")
                    if kind == "partial_transcript":
                        self.partial = self.piece(event.get("text", ""), self.partial)
                    elif kind == "committed_transcript":
                        self.commit(self.piece(event.get("text", ""), self.partial))
                    elif "error" in kind or "error" in event:
                        status = 401 if "auth" in kind else 402 if "quota" in kind else None
                        raise refusal(self.NAME, status, event.get("error") or kind)

            await together(speak(), listen())


GEMINI_CODES = {"ru": "ru-RU", "en": "en-US", "ro": "ro-RO", "uk": "uk-UA", "de": "de-DE", "es": "es-US", "fr": "fr-FR",
                "it": "it-IT", "pl": "pl-PL", "pt": "pt-BR"}


class Gemini(Stream):
    NAME = "Google"
    URL = "wss://generativelanguage.googleapis.com"

    async def run(self):
        url = address("gemini", "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta."
                                "GenerativeService.BidiGenerateContent") + "?" + urllib.parse.urlencode({"key": self.key})
        async with connect(url) as socket:
            setup = {"model": "models/" + self.model, "generationConfig": {"responseModalities": ["TEXT"]},
                     "inputAudioTranscription": {"languageCodes": [GEMINI_CODES.get(self.language, self.language)]}}
            await socket.send(json.dumps({"setup": setup}))

            async def speak():
                async for data in self.chunks():
                    await socket.send(json.dumps({"realtimeInput": {"audio": {
                        "data": base64.b64encode(data).decode(), "mimeType": f"audio/pcm;rate={RATE}"}}}))
                await socket.send(json.dumps({"realtimeInput": {"audioStreamEnd": True}}))

            async def listen():
                while True:
                    try:
                        raw = await asyncio.wait_for(socket.recv(), 8 if self.ended else 3600)
                    except TimeoutError:
                        return  # ended, and nothing more came
                    event = json.loads(raw)
                    if "error" in event:
                        error = event["error"]
                        raise refusal(self.NAME, error.get("code"), error.get("message", str(error)))
                    content = event.get("serverContent") or {}
                    if text := (content.get("inputTranscription") or {}).get("text"):
                        self.commit(self.piece(text, self.partial))
                    if text := (content.get("interimInputTranscription") or {}).get("text"):
                        self.partial = self.piece(text, self.partial)

            await together(speak(), listen())


class OpenAI(Stream):
    NAME = "OpenAI"
    URL = "wss://api.openai.com"

    async def run(self):
        import numpy as np

        async with connect(address("openai", "wss://api.openai.com/v1/realtime?intent=transcription"),
                           {"Authorization": f"Bearer {self.key}"}) as socket:
            await socket.send(json.dumps({"type": "session.update", "session": {"type": "transcription", "audio": {"input": {
                "format": {"type": "audio/pcm", "rate": 24_000}, "turn_detection": None,
                "transcription": {"model": self.model, "languages": [self.language], "delay": "low"}}}}}))
            # Each piece of speech: [start, end or None while open], in the order sent; and its item's.
            pieces, items, text, done, placed = [[self.origin, None]], [], {}, set(), {}
            self.gone = set()
            loud = []

            def settle():
                # What is final stays in the order said: a piece not done yet holds back those after it.
                for n, item in enumerate(items):
                    if item in self.gone:
                        placed[item] = []
                    elif n < len(pieces):
                        placed[item] = spread(text.get(item, ""), self.onset(pieces[n][0]), (pieces[n][1] or self.sent) - 0.2,
                                              placed.get(item, ()))
                spread_ = [placed.get(item, []) for item in items]
                first_open = next((n for n, item in enumerate(items) if item not in done), len(items))
                self.final = [w for words in spread_[:first_open] for w in words]
                self.partial = [w for words in spread_[first_open:] for w in words]

            async def speak():
                since = still = 0.0
                async for data in self.chunks():
                    samples = np.frombuffer(data, "<i2").astype(np.float32)
                    wider = np.interp(np.arange(len(samples) * 3 // 2) / 1.5, np.arange(len(samples)), samples)
                    await socket.send(json.dumps({"type": "input_audio_buffer.append",
                                                  "audio": base64.b64encode(wider.astype("<i2").tobytes()).decode()}))
                    level = float(np.abs(samples).mean())
                    loud.append(level)
                    del loud[:-600]
                    quiet = sorted(loud)[len(loud) * 3 // 5] * 0.35 + 1
                    since += STEP
                    still = still + STEP if level < quiet else 0.0
                    if (since >= OPENAI_PIECE[0] and still >= 0.4) or since >= OPENAI_PIECE[1]:
                        await socket.send(json.dumps({"type": "input_audio_buffer.commit"}))
                        pieces[-1][1] = self.sent
                        pieces.append([self.sent, None])
                        since = still = 0.0
                if since >= 0.2:
                    await socket.send(json.dumps({"type": "input_audio_buffer.commit"}))
                    pieces[-1][1] = self.sent

            async def listen():
                while True:
                    try:
                        raw = await asyncio.wait_for(socket.recv(), 8 if self.ended else 3600)
                    except TimeoutError:
                        return
                    event = json.loads(raw)
                    kind, item = event.get("type", ""), event.get("item_id")
                    if kind == "error":
                        error = event.get("error") or {}
                        raise refusal(self.NAME, 401 if "auth" in str(error.get("code", "")) else None,
                                      error.get("message", str(error)))
                    if not kind.startswith("conversation.item.input_audio_transcription.") or not item:
                        continue
                    if item not in items:
                        items.append(item)
                    self.items = items
                    if kind.endswith(".delta"):
                        text[item] = text.get(item, "") + event.get("delta", "")
                    elif kind.endswith(".completed"):
                        text[item] = event.get("transcript", "")
                        done.add(item)
                    elif kind.endswith(".failed"):
                        raise refusal(self.NAME, None, str(event.get("error")))
                    settle()

            await together(speak(), listen())


SERVICES = {"soniox": Soniox, "elevenlabs": ElevenLabs, "gemini": Gemini, "openai": OpenAI}


async def together(speak, listen):
    """Both, until both end; either failing ends the other, the listener's
    reason first (a service says why it stopped)."""
    speaking, listening = asyncio.create_task(speak), asyncio.create_task(listen)
    try:
        await asyncio.wait([speaking, listening], return_when=asyncio.FIRST_EXCEPTION)
        for task in (listening, speaking):
            if task.done() and not task.cancelled() and task.exception():
                raise task.exception()
        await asyncio.gather(speaking, listening)
    finally:
        speaking.cancel()
        listening.cancel()


def why(error, name):
    """A connection's failure as the user sees it, or None to open it again."""
    if isinstance(error, Refused):
        return error
    response = getattr(error, "response", None)
    if response is not None:  # refused at connecting
        body = (getattr(response, "body", b"") or b"").decode(errors="replace")
        status = getattr(response, "status_code", None)
        if status and status not in (408, 429) and status < 500:
            return refusal(name, status, body)
    closed = getattr(error, "rcvd", None)
    if closed is not None and closed.code in (1007, 1008) and closed.reason:
        return refusal(name, None, closed.reason)
    return None


class Engine:
    NAME = "cloud captions"

    def __init__(self):
        self.loop = None
        self.kind = self.key = self.model = None
        self.language = None
        self.streams = []  # the one heard now last; one ending before it
        self.lock = threading.Lock()
        self.failure = None
        self.retries = 0
        self.failed_at = 0.0
        # Where the captions' second 0 is in the whole stream, the last request's start, and the audio sent.
        self.origin = 0.0
        self.last_start = 0.0
        self.sent = 0.0
        self.final = []  # words of streams that ended, in the whole stream's seconds

    def load(self, header, audio, reply, check):
        """Opens a stream, and waits a moment for the service to refuse it: a
        wrong key shows now, not once Caption runs. The ids are the
        package's loadSteps in the app's catalog."""
        print("load: connect", file=sys.stderr, flush=True)
        reply({"type": "progress", "progress": {"phase": "loading", "step": "connect"}})
        kind, self.model = (header.get("text") or "").split(":", 1)
        self.kind = SERVICES[kind]
        self.NAME = self.kind.NAME
        self.key = (header.get("key") or "").strip()
        if not self.key:
            raise RuntimeError("There is no API key: add it in Settings")
        if not _online.reachable(self.url):
            raise RuntimeError(_online.offline(f"{self.NAME} can't be reached"))
        self.loop = asyncio.new_event_loop()
        threading.Thread(target=self.loop.run_forever, daemon=True).start()
        self.call(self.open("ru"))
        # A second of silence: a stream that refuses the key closes in it.
        silence = bytes(int(RATE * STEP) * 2)
        for n in range(10):
            self.call(self.send(silence))
        deadline = time.monotonic() + 4
        while time.monotonic() < deadline and self.failure is None:
            time.sleep(0.1)
        if self.failure:
            raise RuntimeError(str(self.failure))
        # Caption's second 0 is after that second.
        self.origin, self.final = self.sent, []
        self.streams[-1].final, self.streams[-1].partial, self.streams[-1].begun = [], [], self.sent
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    @property
    def url(self):
        return os.environ.get("LT_STT_URL") or self.kind.URL

    def call(self, coroutine):
        return asyncio.run_coroutine_threadsafe(coroutine, self.loop).result()

    async def open(self, language):
        """A new stream, from the audio sent so far; the one before ends."""
        if self.streams:
            self.streams[-1].end()
        self.language = language
        stream = self.kind(self.key, self.model, language, self.sent)
        self.streams.append(stream)
        asyncio.get_running_loop().create_task(self.keep(stream))

    async def keep(self, stream):
        try:
            await stream.run()
        except Exception as error:
            print(f"{self.NAME}: {type(error).__name__}: {error}", file=sys.stderr, flush=True)
            if stream is not self.streams[-1]:
                return  # one that was ending: what it heard is kept
            failure = why(error, self.NAME)
            # Counted in a row: a drop an hour after the last is a first one.
            if time.monotonic() - self.failed_at > 120:
                self.retries = 0
            self.failed_at = time.monotonic()
            if failure is None and not await asyncio.to_thread(_online.reachable, self.url):
                failure = Refused(_online.offline(f"{self.NAME} can't be reached"))
            if failure is not None or self.retries >= MOST_RETRIES:
                self.failure = failure or Refused(f"{self.NAME} can't be reached")
                return
            self.retries += 1
            if self.streams and self.streams[-1] is stream:
                await asyncio.sleep(0.5)
                await self.open(self.language)
        finally:
            with self.lock:
                if stream in self.streams and stream is not self.streams[-1]:
                    self.final += stream.heard()
                    self.streams.remove(stream)

    async def send(self, data):
        stream = self.streams[-1]
        # Gemini's stream is renewed before its 10 minutes, at a quiet moment.
        if self.kind is Gemini:
            age = self.sent - stream.origin
            quiet = max(abs(int.from_bytes(data[i:i + 2], "little", signed=True)) for i in range(0, len(data), 64)) < 600
            if age > GEMINI_TURN[1] or (age > GEMINI_TURN[0] and quiet):
                await self.open(self.language)
                stream = self.streams[-1]
        stream.push(data, self.sent)
        self.sent += len(data) / 2 / RATE

    def transcribe(self, header, audio, reply, check):
        import numpy as np

        if self.loop is None:
            raise RuntimeError(f"{self.NAME} is not loaded")
        if self.failure:
            raise RuntimeError(str(self.failure))
        samples = np.frombuffer(audio, dtype="<f4")
        start = float(header.get("start") or 0)
        language = header.get("source") or "ru"
        if start < self.last_start - 0.01:
            # Cleared: what comes now begins the captions again.
            self.origin, self.final = self.sent - start, []
            with self.lock:
                for stream in self.streams:
                    stream.clear()
                    if isinstance(stream, OpenAI):
                        stream.gone = set(getattr(stream, "items", ()))
        self.last_start = start
        if language != self.language:
            self.call(self.open(language))
        begin = self.origin + start
        end = begin + len(samples) / RATE
        new = samples[max(0, int(round((self.sent - begin) * RATE))):]
        pcm = (np.clip(new, -1, 1) * 32767).astype("<i2").tobytes()
        size = int(RATE * STEP) * 2
        for at in range(0, len(pcm), size):
            self.call(self.send(pcm[at:at + size]))
        with self.lock:
            words = self.final + [w for s in self.streams for w in s.heard()]
        for text, first, last in words:
            if begin <= (first + last) / 2 <= end + 0.5:
                reply({"type": "word", "text": text, "start": max(0.0, first - begin), "end": max(0.0, last - begin)})
