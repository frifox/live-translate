"""No model, for testing the app: the package test-words."""

SAMPLE_RATE = 16_000  # what the app sends


class Engine:
    """No model: one word per whole second of audio, every fourth ending a
    sentence. For testing the app's side without the model's packages."""

    WORDS = ["раз", "два", "три", "четыре"]

    def load(self, header, audio, reply, check):
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def transcribe(self, header, audio, reply, check):
        for second in range(len(audio) // SAMPLE_RATE):
            check()
            text = self.WORDS[second % 4] + ("." if second % 4 == 3 else "")
            if second % 4 == 0:
                text = text.capitalize()
            reply({"type": "word", "text": text, "start": second + 0.1, "end": second + 0.6})
