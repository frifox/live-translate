"""Tencent's HY-MT1.5 7B on MLX: the package hy-mt1.5-7b.

The prompts are the model card's: into Chinese its Chinese prompt, into any
other language "Translate the following segment into <language>, without
additional explanation." There is no system prompt. Greedy decoding, with the
card's repetition penalty (1.05).
"""

from engines._mlx_lm import Base

# The target languages' English names, as the prompt names them.
NAMES = {"en": "English", "de": "German", "es": "Spanish", "fr": "French", "it": "Italian",
         "pt": "Portuguese", "zh": "Chinese", "ja": "Japanese", "ko": "Korean",
         "ru": "Russian"}


class Engine(Base):
    NAME = "HY-MT1.5"
    REPETITION_PENALTY = 1.05

    def prompt(self, text, language):
        if language == "zh":
            content = f"将以下文本翻译为中文，注意只需要输出翻译后的结果，不要额外解释：\n\n{text}"
        else:
            content = (f"Translate the following segment into {NAMES.get(language, language)}, "
                       f"without additional explanation.\n\n{text}")
        return self.encode([{"role": "user", "content": content}])
