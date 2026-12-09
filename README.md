# Live Translate

Live Translate listens to someone speaking Russian, shows what they say as captions, translates it, and reads the translation aloud. It's a Mac app made for live talks and sermons.

![Live Translate: Russian captions on the left, the English translation on the right, the sentence being spoken in white](docs/screenshot.png)

## Download

**[Download Live Translate](https://github.com/frifox/live-translate/releases/latest/download/LiveTranslate-arm64.zip)** for Macs with Apple silicon. Unzip it and move **Live Translate** to your Applications folder. ([All releases](https://github.com/frifox/live-translate/releases))

## What it does

- **Caption:** writes down the Russian as it's spoken.
- **Translate:** translates each sentence into English, German, Spanish, French, Italian, Portuguese, Ukrainian or Romanian.
- **Voice:** reads each translation aloud in a natural voice. The sentence being read is shown in white.

Everything runs on your Mac. Nothing you say is sent anywhere.

## What you need

- A Mac with Apple silicon (M1 or newer)
- 32 GB of memory and about 50 GB of free disk space for the standard models. With the smaller 3B translation model, 16 GB of memory and about 20 GB of disk are enough.
- A microphone, or another audio input carrying the speaker

## Getting started

1. Open the app and go to **Settings** (⌘,).
2. For **Caption**, **Translate** and **Voice**, open the engine's tab and click **Install**. The app downloads what it needs. This takes a while the first time.
3. Back in the main window, click **Start** on Voice. Caption and Translate start with it.

From then on the app loads and starts Caption and Translate by itself when it opens. You can change that in Settings → General → App Start.

## Using it

- **Start and Stop:** each stage has its own button. Starting a stage starts the ones before it.
- **Language:** click the language name above the translation to pick another.
- **Voice:** choose a voice from the menu next to it. Click ⏸ while it's speaking, and it stops once the current sentence is finished.
- **Devices:** click the microphone or speaker icon to choose the input or output.
- **Text:** the ⚙︎ above the captions sets the font, size and layout.

## Voices

The app comes with three voices. In **Settings → Voice** you can:

- **Hear a voice:** ▶ plays a short sample.
- **Add your own:** click **+** and give it a recording of 3 to 30 seconds of one person speaking clearly, along with the exact words they say.
- **Delete one:** 🗑 removes it. If you delete a built-in voice, ↺ brings it back.

## Models

| Stage | Model | Size |
|---|---|---|
| Caption | GigaAM-v4 | about 0.5 GB |
| Translate | MADLAD-400 10B (or 7B, 3B) | about 43 GB (3B: about 12 GB) |
| Voice | Qwen3-TTS 1.7B | about 4.5 GB |

Models are saved to the standard Hugging Face cache, so a model you already have isn't downloaded again. A free Hugging Face token makes downloads faster. Settings → General → Hugging Face shows how to get one.

## Building from source

```bash
build/make-app.sh               # builds dist/Live Translate.app
open "dist/Live Translate.app"
swift test
```

Build with `build/make-app.sh` rather than `swift run`, so the app gets the current macOS look. To make a notarized build on your Mac, copy `build/signing.env.example` to `build/signing.env`, fill it in, and run `build/make-app.sh --notarize`.

To publish a release, push a tag named after the day, such as `git tag 2026-12-09 && git push origin 2026-12-09`. GitHub then builds, signs and notarizes the app and attaches it to a release. The repository needs the five secrets listed at the top of `.github/workflows/release.yml`.
