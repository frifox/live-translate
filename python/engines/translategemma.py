"""TranslateGemma (Google's Gemma 3 tuned for translation) on MLX, 4-bit:
the package translategemma.

The prompt is the model's own chat template (chat_template.jinja in its
repository), which takes the source and target languages as codes and writes
Google's instruction: "Produce only the <language> translation, without any
additional explanations or commentary." Greedy decoding, ending at <end_of_turn>.
"""

from engines._mlx_lm import Base


class Engine(Base):
    NAME = "TranslateGemma"
    # mlx-community's config doesn't name it, so the reply would run on.
    END_TOKENS = ["<end_of_turn>"]

    def prompt(self, text, language):
        messages = [{"role": "user", "content": [{
            "type": "text", "source_lang_code": self.source, "target_lang_code": language, "text": text}]}]
        return self.encode(messages)
