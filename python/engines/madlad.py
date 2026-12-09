"""MADLAD-400-10B-MT on PyTorch (Metal), in bf16: the package madlad-400-10b.

The weights are Google's own (google/madlad400-10b-mt, fp32 on disk), cast to
bf16 as they load, as the Python app did: not fp16, which T5 was not trained
in and whose activations overflow. Generation is greedy, at most about twice
the source's length. Not the Python app's "no 4-gram repeated": it mangled a
phrase said twice in one sentence ("I don't…, I don's appreciate it"); a
runaway loop is stopped by the length cap and the app's repetition patch.
"""

import sys


class Engine:
    # The repository also has GGUF files, for llama.cpp: not needed here.
    FETCH_IGNORE = ["*.gguf"]

    def __init__(self):
        self.model = None
        self.tokenizer = None
        self.device = None

    def load(self, header, audio, reply, check):
        """Reports each step as it begins: the ids are the package's
        loadSteps in the app's catalog."""

        def step(name):
            print(f"load: {name}", file=sys.stderr, flush=True)
            reply({"type": "progress", "progress": {"phase": "loading", "step": name}})

        step("import")
        import torch
        import transformers
        from transformers import T5ForConditionalGeneration, T5Tokenizer

        self.device = "mps" if torch.backends.mps.is_available() else "cpu"
        print(f"torch {torch.__version__}, transformers {transformers.__version__}, device {self.device}",
              file=sys.stderr, flush=True)
        step("weights")
        # From Hugging Face's cache, downloaded at setup; offline now.
        repository = header.get("text")
        self.tokenizer = T5Tokenizer.from_pretrained(repository)
        dtype = torch.bfloat16 if self.device != "cpu" else torch.float32
        self.model = T5ForConditionalGeneration.from_pretrained(repository, dtype=dtype).to(self.device)
        self.model.eval()
        step("warmup")
        self.generate("Добрый день.", "en", lambda piece: None, lambda: None)
        reply({"type": "progress", "progress": {"phase": "ready", "fraction": 1}})

    def translate(self, header, audio, reply, check):
        if self.model is None:
            raise RuntimeError("MADLAD is not loaded")
        text = (header.get("text") or "").strip()
        if text:
            self.generate(text, header.get("language") or "en",
                          lambda piece: reply({"type": "text", "text": piece}), check)

    def generate(self, text, language, piece, check):
        """Translates `text` into `language` (MADLAD's tag: "en"), giving each
        piece of the translation as it is decoded; `check` raises once the app
        cancels, which stops generating."""
        import torch
        from transformers import StoppingCriteria, StoppingCriteriaList, TextStreamer

        class Pieces(TextStreamer):
            def on_finalized_text(self, text, stream_end=False):
                if text:
                    piece(text)

        class Cancel(StoppingCriteria):
            def __call__(self, input_ids, scores, **kwargs):
                check()
                return False

        # MADLAD detects the source language itself; only the target is named.
        inputs = self.tokenizer(f"<2{language}> {text}", return_tensors="pt").to(self.device)
        length = inputs["input_ids"].shape[1]
        with torch.inference_mode():
            self.model.generate(
                **inputs,
                # Translations are about as long as their source; a cap
                # relative to the input stops a runaway loop early.
                max_new_tokens=min(256, length * 2 + 10),
                do_sample=False,
                num_beams=1,
                streamer=Pieces(self.tokenizer, skip_prompt=True, skip_special_tokens=True),
                stopping_criteria=StoppingCriteriaList([Cancel()]),
            )
