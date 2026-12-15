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
- **Start and Stop:** load and start Caption, Translate, Voice engines.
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
| Model | Notes |
|---|---|
| GigaAM-v4 | Best for Russian |
| Parakeet v3 | Weaker but supports more languages |

### Translate
| Model | Notes |
|---|---|
| MADLAD-400 10B, 7B, 3B | Usually most accurate |
| TranslateGemma 27B, 12B | Smaller download |
| HY-MT1.5 7B (8-bit, 4-bit) | Smallest download |
| Qwen4 35B-A3B (4-bit, 6-bit, 8-bit) | Translates each sentence with the whole sermon as context (who "she" is, which church terms were used). 4-bit needs about 34 GB of memory for itself, so a Mac with 64 GB; 6-bit about 48 GB; 8-bit about 62 GB, so a Mac with 96 GB. |
| Qwen4 GGUF (Q8_0) | The same model, 8-bit, run by llama.cpp, with the same whole-sermon context. For now AtomicChat's uncensored build. Needs about 62 GB, so a Mac with 96 GB or more. Compared in [docs/qwen4-gguf-q8.md](docs/qwen4-gguf-q8.md) |

### Voice
| Model | Notes |
|---|---|
| Qwen3-TTS 1.7B | Good TTS with support for voice cloning |

Models are saved to the standard Hugging Face cache. A model you already have isn't downloaded again.

## Building from source

```bash
make app                        # builds dist/Live Translate.app
make install                    # builds it and puts it in /Applications
swift test
```

Build with `make` rather than `swift run`, so the app gets the current macOS look. To sign it with a Developer ID and notarize it, copy `build/signing.env.example` to `build/signing.env`, fill it in, and add `sign`: `make app sign` or `make install sign`.

## License
Copyright © 2026 Denis G. Live Translate is free and open source under the [GNU Affero General Public License v3.0](LICENSE) (AGPL-3.0-only), without any warranty.
- **Free to use:** for any purpose. You may copy, change, share and sell it.
- **Derivatives stay open:** if you share or sell something based on it, or let people use your modified version over a network, you must give them its source code under the same license.

The models aren't covered by it: each has its own license, on its Hugging Face page.
