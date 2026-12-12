"""Qwen3-TTS 1.7B Base on MLX (mlx-audio): the package qwen3-tts-1.7b.

The MLX conversion of Qwen's model (mlx-community/Qwen3-TTS-12Hz-1.7B-
Base-bf16), as the Python app ran it: there, on Apple Silicon, it generated
at about 0.25-0.29x real time, against 0.71x on PyTorch (Metal).

Speaks with a cloned voice: a reference clip and the words said in it, from
python/voices/<id> (the app's bundled voices, from the Python app). In
English the model continues from the clip and its words (in-context
cloning, the closest to the voice). In another language it takes only the
clip's timbre: continuing from an English clip, it reads German or Spanish
with English pronunciation. Audio is
streamed: a piece about every STREAM_INTERVAL seconds of speech, as it is
generated, at the model's 24 kHz.
"""

import json
import sys
import threading
from pathlib import Path

# Seconds of audio in each streamed piece: the first can play that soon.
STREAM_INTERVAL = 1.0

# The Python app's sampling: steadier delivery than the model's default
# temperature 0.9, from one sentence to the next.
SAMPLING = {"temperature": 0.6, "top_k": 30}

# The model makes about 12.5 codec frames a second, and speech takes at most
# about 0.16 s a character: a cap relative to the text stops a runaway take.
FRAMES_PER_SECOND = 12.5
MOST_SECONDS_PER_CHARACTER = 0.16
# A Chinese or Japanese character (or a Korean syllable) is a syllable or two.
MOST_SECONDS_PER_CJK_CHARACTER = 0.45

VOICES = Path(__file__).resolve().parent.parent / "voices"
STANDARD_VOICE = "default-1-15"
# The language the voices' clips are spoken in, unless voice.json names another:
# in-context cloning only for speech in it.
CLIP_LANGUAGE = "english"


class Engine:
    def __init__(self):
        self.model = None
        self.sample_rate = 24_000
        self.voices = {}

    def load(self, header, audio, reply, check):
        """Reports each step as it begins: the ids are the package's
        loadSteps in the app's catalog."""

        def step(name):
            print(f"load: {name}", file=sys.stderr, flush=True)
            reply({"type": "progress", "progress": {"phase": "loading", "step": name}})

        step("import")
        import mlx.core as mx
        from mlx_audio.tts.utils import load_model

        print(f"mlx {mx.__version__}, device {mx.default_device()}", file=sys.stderr, flush=True)
        step("weights")
        # From Hugging Face's cache, downloaded at setup; offline now.
        self.model = load_model(header.get("text"))
        self.sample_rate = int(getattr(self.model, "sample_rate", 24_000))
        install_prime_hook()
        install_ending_hook(self.model)
        step("warmup")
        for _ in self.pieces("Good morning.", "English", STANDARD_VOICE, {}, lambda: None):
            pass
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def synthesize(self, header, audio, reply, check):
        if self.model is None:
            raise RuntimeError("Qwen3-TTS is not loaded")
        text = (header.get("text") or "").strip()
        if not text:
            return
        voice = cloned(header.get("voice")) or STANDARD_VOICE
        pieces = self.pieces(text, header.get("language") or "English", voice,
                             header.get("sampling") or {}, check)
        for samples in leading(trimmed(pieces, self.sample_rate), self.sample_rate):
            reply({"type": "audio", "sampleRate": self.sample_rate}, samples.tobytes())

    def voice(self, name):
        """The voice's reference clip at the model's rate, its words, and the
        clip as codec tokens; read once."""
        if name not in self.voices:
            import mlx.core as mx
            from mlx_audio.utils import load_audio

            # The app sends a voice's folder; a bare name is one of python/voices.
            folder = Path(name) if Path(name).is_absolute() else VOICES / name
            if not (folder / "voice.json").is_file():
                raise RuntimeError(f"No voice named {name!r}")
            about = json.loads((folder / "voice.json").read_text())
            clip = load_audio(str(folder / "reference.wav"), sample_rate=self.sample_rate)
            codes = self.model.speech_tokenizer.encode(clip.reshape(1, 1, -1))
            mx.eval(codes)
            self.voices[name] = (clip, about["text"], about.get("language", CLIP_LANGUAGE), codes)
        return self.voices[name]

    def pieces(self, text, language, voice, sampling, check):
        """`text` spoken in `voice`, as float32 samples in pieces, as they are
        generated; `check` raises once the app cancels, which stops it."""
        import numpy as np

        clip, words, spoken, codes = self.voice(voice)
        options = dict(SAMPLING)
        options.update({key: sampling[key] for key in ("temperature", "top_k", "top_p") if key in sampling})
        options["top_k"] = int(options["top_k"])
        frames = int(most_seconds(text) * FRAMES_PER_SECOND) + 25
        prime.codes = codes
        ending.sampled, ending.at = 0, None
        language = language.lower()
        results = self.model.generate(
            text=text, ref_audio=clip, ref_text=words if language == spoken else None,
            lang_code=language, split_pattern="",
            max_tokens=min(4096, frames), stream=True, streaming_interval=STREAM_INTERVAL, **options,
        )
        made = 0
        last = np.zeros(0, dtype=np.float32)
        most = None
        try:
            for result in results:
                check()
                samples = np.asarray(result.audio, dtype=np.float32).reshape(-1)
                if not samples.size:
                    continue
                frame = samples.size // result.token_count
                if most is None and ending.at is not None:
                    # The model ended the take in this piece, or right before it.
                    stop = ending.at * frame
                    sound = np.concatenate([last, samples])
                    end = last.size + stop - made
                    sounding = np.abs(sound[max(0, end - frame // 4):end]).max(initial=0) > STILL_SOUNDING
                    most = stop + (ENDING_FRAMES if sounding else 1) * frame
                last = samples[-(frame // 4):]
                kept = samples if most is None else samples[:max(0, most - made)]
                made += samples.size
                if kept.size:
                    yield kept.astype("<f4", copy=False)
        finally:
            results.close()
            prime.codes = None
            ending.sampled = None


# The model starts each take with about half a second of quiet, and ends it
# with up to a fifth: between sentences that came on top of the voice's own
# pause. Speech is above LOUD. The breath before it (a peak of 0.01-0.02, up
# to 0.3 s) and the last word's fading are softer, above SOFT: they stay, as
# far from the speech as no gap in them is longer than GAP, up to MOST_SOFT.
# A cloned voice can have noise as loud as a breath where a take starts, with
# quiet between it and the speech: that goes.
LOUD = 0.02
SOFT = 0.002
GAP = 0.1
MOST_SOFT = 0.5
# Kept beyond those, before the first sound and after the last.
LEAD_IN = 0.05
LEAD_OUT = 0.1


def softly(samples, sample_rate):
    """How many of `samples`, from the first, are soft sound and not yet quiet."""
    import numpy as np

    gap = int(GAP * sample_rate)
    sound = np.flatnonzero(np.abs(samples[:int(MOST_SOFT * sample_rate)]) > SOFT)
    if sound.size == 0 or sound[0] > gap:
        return 0
    ends = np.flatnonzero(np.diff(sound) > gap)
    return int(sound[ends[0] if ends.size else -1]) + 1


def trimmed(pieces, sample_rate):
    """`pieces` without the quiet before the first sound and after the last.
    What isn't loud at the end of a piece is held back until speech follows
    it, so a pause within the sentence stays; no speech waits."""
    import numpy as np

    started = False
    held = []
    for samples in pieces:
        loud = np.flatnonzero(np.abs(samples) > LOUD)
        if loud.size == 0:
            held.append(samples)
            continue
        before = sum(piece.size for piece in held)
        samples = np.concatenate(held + [samples])
        first, end = before + loud[0], before + loud[-1] + 1
        start = 0
        if not started:
            started = True
            start = max(0, first - softly(samples[:first][::-1], sample_rate) - int(LEAD_IN * sample_rate))
        yield samples[start:end]
        held = [samples[end:]] if end < samples.size else []
    if started and held:
        tail = np.concatenate(held)
        tail = tail[:softly(tail, sample_rate) + int(LEAD_OUT * sample_rate)]
        if tail.size:
            yield tail


def leading(pieces, sample_rate, seconds=STREAM_INTERVAL):
    """`pieces`, the first held until it has `seconds` of audio (or the take
    ends). Trimmed, the first piece is about half a piece: the next, a full
    piece's generation later, came close to its end on a fast Mac, and after
    it on an M1, a gap in the voice. A full first piece plays while the next
    is made."""
    import numpy as np

    held = []
    count = 0
    for samples in pieces:
        if held is None:
            yield samples
            continue
        held.append(samples)
        count += samples.size
        if count >= seconds * sample_rate:
            yield np.concatenate(held)
            held = None
    if held:
        yield np.concatenate(held)


def most_seconds(text):
    """The longest `text` takes to say: its characters, CJK ones longer."""
    cjk = sum(1 for c in text if "\u3040" <= c <= "\u30ff" or "\u3400" <= c <= "\u9fff"
              or "\uac00" <= c <= "\ud7af" or "\uf900" <= c <= "\ufaff")
    return cjk * MOST_SECONDS_PER_CJK_CHARACTER + (len(text) - cjk) * MOST_SECONDS_PER_CHARACTER


def cloned(voice):
    """The voice of the app's VoiceChoice, as Swift encodes it:
    {"cloned": {"_0": "/path/to/voice"}}: its folder, or a name in python/voices."""
    if isinstance(voice, dict) and isinstance(voice.get("cloned"), dict):
        return voice["cloned"].get("_0")
    return None


# The Python app's fix: unstreamed, mlx-audio decodes a clone's tokens after
# the reference clip's own, so the codec decoder already has the voice when
# the sentence starts; streamed, it resets the decoder and starts cold, and
# the first second or so comes out with the pitch wavering in small, sudden
# steps. So the reset that starts a stream decodes the reference clip's
# tokens first, and throws that audio away.
prime = threading.local()


def install_prime_hook():
    import mlx.core as mx
    from mlx_audio.tts.models.qwen3_tts.speech_tokenizer import Qwen3TTSSpeechTokenizerDecoder as Decoder

    if getattr(Decoder, "_primes", False):
        return
    reset = Decoder.reset_streaming_state

    def reset_streaming_state(self):
        reset(self)
        codes, prime.codes = getattr(prime, "codes", None), None
        if codes is not None:
            mx.eval(self.streaming_step(codes))

    Decoder.reset_streaming_state = reset_streaming_state
    Decoder._primes = True


# About one take in fifty, the model ends while its last sound is still loud:
# "wake up!" stops inside the vowel. Made to go on, it finishes the sound
# within two frames (0.16 s); later come quiet and, now and then, a click. So
# it makes that many more, and `pieces` keeps both if the voice was sounding
# where the model ended, or else one, for a soft last consonant.
ENDING_FRAMES = 2
STILL_SOUNDING = 0.01
# This take's frames sampled so far, and how many there were when the model
# ended it.
ending = threading.local()


def install_ending_hook(model):
    import mlx.core as mx

    cls = type(model)
    if getattr(cls, "_finishes", False):
        return
    sample = cls._sample_token
    eos = model.config.talker_config.codec_eos_token_id

    def sample_token(self, logits, *args, **options):
        suppressed = options.get("suppress_tokens")
        # Only a frame's first token, the one that can end the take, has these.
        if not suppressed or getattr(ending, "sampled", None) is None:
            return sample(self, logits, *args, **options)
        frame = ending.sampled
        ending.sampled += 1
        if ending.at is None:
            token = sample(self, logits, *args, **options)
            if int(token[0, 0]) != eos:
                return token
            ending.at = frame
        if frame < ending.at + ENDING_FRAMES:
            options["suppress_tokens"] = suppressed + [eos]
            return sample(self, logits, *args, **options)
        return mx.full((1, 1), eos, dtype=mx.uint32)

    cls._sample_token = sample_token
    cls._finishes = True
