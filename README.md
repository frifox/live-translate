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
| Model | Languages | Size |
|---|---|---|
| GigaAM-v4 | Russian | about 0.5 GB |
| Parakeet v3, optional | 25 European languages, including English, Spanish, Romanian and Ukrainian | about 2.5 GB |

GigaAM is the standard caption engine, and the only one turned on at first. To caption another language, turn on and install Parakeet v3 under **Settings → Caption**, then pick it in the Caption card's engine menu. Choose the language being spoken from the Caption pane's title.

### Translate
| Model | Size |
|---|---|
| MADLAD-400 10B (or 7B, 3B) | about 43 GB (3B: about 12 GB) |
| TranslateGemma 12B (or 27B), optional | about 7 GB (27B: about 15 GB) |
| HY-MT1.5 7B, 8-bit (or 4-bit), optional | about 8 GB (4-bit: about 4 GB) |

MADLAD is the standard translator, and the only one turned on at first. To try another, turn it on and install it under **Settings → Translate**, then pick it in the Translate card's engine menu. HY-MT1.5's license doesn't cover the EU, the UK or South Korea.

### Voice
| Model | Size |
|---|---|
| Qwen3-TTS 1.7B | about 4.5 GB |

Models are saved to the standard Hugging Face cache. A model you already have isn't downloaded again.

## Building from source

```bash
make app                        # builds dist/Live Translate.app
make install                    # builds it and puts it in /Applications
swift test
```

Build with `make` rather than `swift run`, so the app gets the current macOS look. To sign it with a Developer ID and notarize it, copy `build/signing.env.example` to `build/signing.env`, fill it in, and add `sign`: `make app sign` or `make install sign`.