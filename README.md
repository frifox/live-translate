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
Live Translate is free for noncommercial use, under the [Live Translate License](LICENSE.md): the PolyForm Noncommercial License plus a share-alike condition.
- **Free to use:** personal use, churches, charities and schools are all fine. You may copy, change and share it.
- **Not for profit:** you may not use the app, or any part of it, commercially.
- **Derivatives stay open:** if you share something based on it, you must publish its source code under the same license.

The models aren't covered by it: each has its own license, on its Hugging Face page.
