# Live Translate

Live Translate is designed to translate Russian to English and play translated audio live. Built for MacOS on Applie Silicon (Macs with M1+ series CPUs).

![Live Translate screenshot](docs/screenshot.png)

## Requirement
- MacOS on Apple Silicon (M1 or newer)
- 32 GB of memory and about 50 GB of free disk space for the standard models. Smaller models are available and may fit on smaller systems.
- Internet for initial setup. After models are downloaded - internet is no longer needed.

## How to install
- Download latest release: **[Live Translate-arm64.zip](https://github.com/frifox/live-translate/releases/latest/download/LiveTranslate-arm64.zip)**
- Unzip it and move **Live Translate** to your Applications folder

## Initial setup
1. Open the app and go to **Settings** (⌘,).
2. Under **Caption**, **Translate** and **Voice** pages: open the engine's tab and click **Install** to download and install appropriate models.

## Using it
- **Start and Stop:** load and start Caption, Translate, Voice engines.
- **Audio Devices:** click the microphone icon in Caption card or speaker icon in Voice card to select input/output device.

## Voices
The app comes with three default voices. In **Settings → Voice** you can add new ones:
- **Hear a voice:** ▶ plays a short sample.
- **Delete one:** 🗑 removes it. If you delete a built-in voice, ↺ brings it back.
- **Add your own:** click **+** and give it a recording of 3 to 30 seconds of one person speaking clearly, along with the exact words they say.

## Models
| Stage | Model | Size |
|---|---|---|
| Caption | GigaAM-v4 | about 0.5 GB |
| Translate | MADLAD-400 10B (or 7B, 3B) | about 43 GB (3B: about 12 GB) |
| Voice | Qwen3-TTS 1.7B | about 4.5 GB |

Models are saved to the standard Hugging Face cache. A model you already have isn't downloaded again.

## Building from source

```bash
build/make-app.sh               # builds dist/Live Translate.app
open "dist/Live Translate.app"
swift test
```

Build with `build/make-app.sh` rather than `swift run`, so the app gets the current macOS look. To make a notarized build on your Mac, copy `build/signing.env.example` to `build/signing.env`, fill it in, and run `build/make-app.sh --notarize`