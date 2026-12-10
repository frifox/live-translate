# Live Translate

Live Translate translates Russian to English and can play translated audio live. Built for MacOS on Applie Silicon (Macs with M1+ series CPUs).

![Live Translate screenshot](docs/screenshot.png)

## How to Install
Download the latest release, unzip it, and move **Live Translate** to your Applications folder:
- Download: **[Live Translate-arm64.zip](https://github.com/frifox/live-translate/releases/latest/download/LiveTranslate-arm64.zip)** 
- Previous releases: [here](https://github.com/frifox/live-translate/releases)

## Requirement
- A Mac with Apple silicon (M1 or newer)
- 32 GB of memory and about 50 GB of free disk space for the standard models. Smaller translation models are available and can fit on smaller systems.
- Internet for initial setup. After models are downloaded - internet is not needed.

## What it does
- **Caption:** transcribes Russian text as it's spoken.
- **Translate:** translates each sentence into English, German, Spanish, French, Italian, Portuguese, Chinese, Japanese or Korean.
- **Voice:** reads each translation aloud in a natural voice.

## After installing
1. Open the app and go to **Settings** (⌘,).
2. For **Caption**, **Translate** and **Voice**, open the engine's tab and click **Install**. The app will downloads models it needs automatically. A free Hugging Face token makes downloads faster. Settings → General → Hugging Face shows how to get one.
3. Back in the main window, click **Start** on Voice. Caption and Translate to start each engine.

## Using it
- **Start and Stop:** each stage has its own button. Starting a stage starts the ones before it.
- **Devices:** click the microphone or speaker icon to choose the input or output.
- **Voice:** choose a voice from the menu next to it. Click ⏸ while it's speaking to stop voice after current one finishes playing.
- **Text:** the ⚙︎ above the captions sets the font, size and layout.

## Voices
The app comes with three default voices. In **Settings → Voice** you can:
- **Hear a voice:** ▶ plays a short sample.
- **Delete one:** 🗑 removes it. If you delete a built-in voice, ↺ brings it back.
- **Add your own:** click **+** and give it a recording of 3 to 30 seconds of one person speaking clearly, along with the exact words they say.

## Models
| Stage | Model | Size |
|---|---|---|
| Caption | GigaAM-v4 | about 0.5 GB |
| Translate | MADLAD-400 10B (or 7B, 3B) | about 43 GB (3B: about 12 GB) |
| Voice | Qwen3-TTS 1.7B | about 4.5 GB |

Models are saved to the standard Hugging Face cache, so a model you already have isn't downloaded again.

## Building from source

```bash
build/make-app.sh               # builds dist/Live Translate.app
open "dist/Live Translate.app"
swift test
```

Build with `build/make-app.sh` rather than `swift run`, so the app gets the current macOS look. To make a notarized build on your Mac, copy `build/signing.env.example` to `build/signing.env`, fill it in, and run `build/make-app.sh --notarize`