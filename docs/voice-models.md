# Voice engines beyond Qwen3-TTS: English first, then Russian and Romanian

Researched on 2026-12-17, from published sources only: nothing here was run on this Mac. The goal: a voice-cloning engine at least as good as Qwen3-TTS 1.7B Base (the app's Voice engine), English most of all, that also speaks Russian and Romanian. Qwen3-TTS speaks 10 languages; Romanian isn't one of them.

## The numbers

From [Higgs-Multilingual](https://github.com/boson-ai/Higgs-Multilingual-Eval) (Boson AI, 2026-12-02): every model clones voices from the same reference clips and reads the same text, in 110 languages. WER is the share of words a speech recognizer (Omnilingual ASR 7B) got wrong listening to the result, in %: lower is clearer. SIM is how alike the voice sounds to its clip (WavLM speaker verification, 0–1): higher is closer. The reference clips themselves scored a WER of 0.35 (English), 0.22 (Russian) and 0.63 (Romanian).

| Model | Weights | English WER / SIM | Russian WER / SIM | Romanian WER / SIM |
|---|---|---|---|---|
| **Qwen3-TTS 1.7B** (the app's) | open, Apache-2.0 | 7.85 / 0.595 | 0.68 / 0.792 | not supported: 39.5 / 0.676 |
| **OmniVoice** (k2-fsa, 0.6B) | open, CC-BY-NC | 1.88 / **0.662** | 0.93 / **0.797** | 6.01 / **0.718** |
| **Higgs TTS 3** (Boson AI, ~4B) | open, research and non-commercial | 2.04 / 0.567 | 0.90 / 0.781 | 6.47 / 0.655 |
| VoxCPM2 (OpenBMB, 2B) | open, Apache-2.0 | 11.27 / 0.643 | 1.26 / 0.818 | not supported: 40.2 |
| ZONOS3-Mini (Zyphra) | open weights | 29.42 / 0.588 | 2.31 / 0.754 | 15.37 / 0.667 |
| Fish Audio Drama 3 (35B MoE) | open | 1.57 / 0.486 | 0.76 / 0.747 | 8.06 / 0.595 |
| Fish Audio S2 Pro (5B) | Fish Audio research license | 3.11 / 0.517 | 1.66 / 0.757 | 28.08 / 0.602 |
| Higgs TTS 3.1 | not released | 1.06 / 0.568 | 0.85 / 0.779 | 7.58 / 0.658 |
| Fish S3 Pro | cloud | 1.78 / 0.425 | 0.95 / 0.726 | 6.04 / 0.598 |
| Cartesia Sonic 3.6 | cloud | 0.95 / 0.530 | 0.83 / 0.779 | 7.06 / 0.660 |
| Inworld TTS-2 | cloud | 2.15 / 0.448 | 0.73 / 0.643 | 8.22 / 0.526 |
| Voxtral TTS 3 (preview) | cloud | 4.20 / 0.427 | 1.95 / 0.750 | 9.52 / 0.587 |

Caveats:
- **Boson made the benchmark and two of the models in it.** Its own models come out near the top. OmniVoice, a competitor's, still beats them on voice likeness in every language here.
- **Neither number is naturalness.** A voice can be clear and alike, yet flat or oddly paced. No source gives a listening score (MOS) for these models in English against Qwen3-TTS. Boson's own [listening comparison](https://huggingface.co/bosonai/higgs-tts-3-4b) (Emergent TTS, model against model) has Higgs TTS 3 at 53.7%, OmniVoice 40.8% and Qwen3-TTS 38.8%.
- **Qwen3-TTS's English WER of 7.85 is high next to the others'.** The benchmark's settings may not suit it: in the app, it continues from the clip and its words in English, which it scores well with on Qwen's own tests. It needs checking by ear before it counts against Qwen3-TTS.

## The candidates

**OmniVoice** ([model](https://huggingface.co/k2-fsa/OmniVoice), [code](https://github.com/k2-fsa/OmniVoice)): the best fit on paper.
- Clearer English than Qwen3-TTS in the benchmark, and a voice closer to the clip in all three languages; Romanian supported (it claims 600+ languages).
- Small (0.6B, on Qwen3-0.6B) and fast: an H100 makes speech 11–40 times faster than it plays. No Mac figures published.
- Runs on mlx-audio, which the Voice engine uses already: `mlx-community/OmniVoice-bf16`. It needs the clip's words, which the app's voices have.
- **No streaming:** it makes the whole sentence at once (a diffusion model, 16–32 steps), so a sentence starts playing only once it's all made. Qwen3-TTS starts after its first second.
- **Licence:** the weights are CC-BY-NC, for non-commercial use only, because of their training data. Fine for a church's own services. Someone selling the app (which the AGPL allows) couldn't ship it with these weights.

**Higgs TTS 3** ([model](https://huggingface.co/bosonai/higgs-tts-3-4b)): the second choice.
- About as clear as OmniVoice, a little less like the clip, and preferred by listeners in Boson's own comparison. Romanian and Russian in its top tier.
- Bigger (~4B, 5B with its audio parts): slower, and more memory.
- On mlx-audio as `bosonai/higgs-audio-v3-tts-4b`, though its page and the model's page name it differently.
- Streams, but only in Boson's own server; not documented in mlx-audio.
- **Licence:** research and non-commercial; a product needs a paid licence.

**Not suitable:**
- **VoxCPM2** (Apache-2.0, on mlx-audio): no Romanian, and less clear in English than Qwen3-TTS.
- **Chatterbox Multilingual** (MIT, on mlx-audio): its 23 languages include Russian, but Romanian isn't listed. It isn't in the benchmark either.
- **ZONOS3-Mini:** unclear in English (WER 29).
- **Fish Drama 3:** 35B, too big for a voice beside a translator. **Fish S2 Pro:** weak in Romanian.
- **Voxtral TTS:** no Romanian on mlx-audio, and no cloning there.

## Tried on this Mac

On 2026-12-17, on the M5 Max: four English sentences, two Russian and two Romanian, each in the app's default voice (Default 1.15). Qwen3-TTS ran as the app runs it; OmniVoice (`mlx-community/OmniVoice-bf16`) and Higgs TTS 3 (`bosonai/higgs-tts-3-4b`) with mlx-audio 0.6.12's defaults. The samples are in `docs/voice-samples/index.html`, not in the repository.

| | Qwen3-TTS | OmniVoice | Higgs TTS 3 |
|---|---|---|---|
| English sentence, made in | 1.7–3.3 s | 0.5–0.9 s | 0.9–3.8 s |
| First sound after | 0.8–1.4 s (streamed) | the whole sentence: 0.5–0.9 s | the whole sentence: 0.9–3.8 s |
| Russian / Romanian sentence | 3.7–4.4 s / none | 1.0–1.1 s / 1.5–1.7 s | 3.4–4.0 s / 3.1–4.9 s |
| Memory at its peak | 8.1 GB | 3.5 GB | 11.5 GB |

Whisper (large-v3-turbo) heard every sample say its sentence. Its one slip: OmniVoice's second Romanian sentence, where "piară" was heard as "piar". Which sounds best is for the ear: these numbers say only that all three are clear, and that OmniVoice is fast enough not to need streaming.
