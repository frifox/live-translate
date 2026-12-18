# Live Translate

Live Translate translates Russian to English and plays translated audio live. Built for MacOS on Apple Silicon.

![Live Translate screenshot](docs/screenshot.png)

## Requirements
- MacOS on Apple Silicon (M1 or newer)
- 32 GB of memory and about 50 GB of free disk space for the standard models. Smaller models are available and may fit on smaller systems.
- Internet for initial setup. After models are downloaded - internet is no longer needed.

## How to install
- Download latest release: **[LiveTranslate-arm64.zip](https://github.com/frifox/live-translate/releases/latest/download/LiveTranslate-arm64.zip)**
- Unzip it and move **Live Translate** to your Applications folder

## Initial setup
1. Open the app and go to **Settings** (⌘,).
2. Under **Caption**, **Translate** and **Voice** pages: open the engine's tab and click **Install** to download and install appropriate models.

## Using it
- **Start and Stop:** load and start Caption, Translate, Voice engines, each on its own: Translate alone works on typed text, without the microphone.
- **Audio Devices:** point at the Caption or Voice card to show its device's name next to the title, and click the name to select the input/output device.
- **Type instead of speaking:** point at the bottom of the Russian pane and click the **⋯** that shows there, to open a text box under it. Type Russian and click **Translate** (⌘↩): it is translated, and spoken if Voice is running. Translate starts on its own if needed; the microphone isn't. **⋯** again or **Esc** closes the box.

## Voices
The app comes with three default voices. In **Settings → Voice** you can add new ones:
- **Hear a voice:** ▶ plays a short sample.
- **Delete one:** 🗑 removes it. If you delete a built-in voice, ↺ brings it back.
- **Add your own:** click **+** and give it a recording of 3 to 30 seconds of one person speaking clearly, along with the exact words they say.
- **Clone a speaker:** click mic icon next to **+** to automatically capture and prepare a custom voice for the speaker.

## Models

### Caption
**Cloud:** online, with your own API key from the company. What the microphone hears is sent to it as audio while Caption runs.
| Model | Notes |
|---|---|
| Soniox | $0.12 an hour; the steadiest, and good with singing |
| ElevenLabs Scribe v3 Live | $0.22 an hour |
| Gemini Transcribe Live | Google, $0.38 an hour; leaves out singing |
| OpenAI Live Transcribe | $1.02 an hour; the same key as GPT-6 Luna |

**Local:** on your Mac.
| Model | Notes |
|---|---|
| GigaAM Multilingual v2 | Best for Russian; also English, Romanian and 18 others |
| GigaAM-v4 | Russian, with less memory |
| Parakeet v3 | Weaker but supports more languages |

### Translate
**Cloud:** online, with your own API key from the company. Every captioned sentence is sent to it.
| Model | Notes |
|---|---|
| GPT-6 Luna | OpenAI |
| Claude Haiku 5.5 | Anthropic |
| DeepSeek V4.1 Flash | DeepSeek, in China |

**Local:** a general model on your Mac, told to translate.
| Model | Notes |
|---|---|
| Qwen4 35B-A3B (unsloth GGUF, 1-bit to BF16) | Translates each sentence with the whole sermon as context (who "she" is, which church terms were used). 23 quantizations, from 21 GB (UD-IQ1_S) to 113 GB (BF16); UD-Q4_K_XL (36 GB) is the standard, needs about 39 GB of memory for itself, so a Mac with 64 GB. |
| DeepSeek V4.1 Flash 1214 (unsloth GGUF, 1-bit, 4-bit) | 233 GB (UD-IQ1_S) or 507 GB (UD-Q4_K_XL), run partly from the disk, as it doesn't fit in memory. On an M5 Max with 128 GB, from the Mac's own disk: 1 to 2 seconds a sentence in 1-bit, about 3 in 4-bit. |

**Special:** models on your Mac that only translate.
| Model | Notes |
|---|---|
| MADLAD-400 10B, 7B, 3B | Translates each sentence on its own |
| HY-MT1.5 7B (8-bit, 4-bit) | Smallest download |
| TranslateGemma 27B, 12B | Smaller download |

### Voice
| Model | Notes |
|---|---|
| Qwen3-TTS 1.7B | Good TTS with support for voice cloning |
| Higgs TTS 3 (4B) | Voice cloning in 39 languages, Romanian among them; starts each sentence once it is all made; needs about 12 GB of memory. For non-commercial use only ([docs/voice-models.md](docs/voice-models.md)) |

Models are saved to the standard Hugging Face cache. A model you already have isn't downloaded again.

## Building from source

```bash
make                            # builds the app and puts it in /Applications
make app                        # only builds it: dist/Live Translate.app
swift test
```

Build with `make` rather than `swift run`, so the app gets the current macOS look. To sign it with a Developer ID and notarize it, copy `build/signing.env.example` to `build/signing.env`, fill it in, and add `sign`: `make app sign` or `make install sign`.

## License
Copyright © 2026 Denis G. Live Translate is free and open source under the [GNU Affero General Public License v3.0](LICENSE) (AGPL-3.0-only), without any warranty.
- **Free to use:** for any purpose. You may copy, change, share and sell it.
- **Derivatives stay open:** if you share or sell something based on it, or let people use your modified version over a network, you must give them its source code under the same license.

The models aren't covered by it: each has its own license, on its Hugging Face page.
