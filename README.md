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
- **Context:** a translator that remembers what was said before (GPT-6 Luna, Qwen4) starts over where a song starts or ends, and where a new speaker begins after a pause (that needs Qwen3-TTS installed). A dashed line marks the place. At the start of each part, an icon at the right of the Caption pane tells a song from speech. The timer beside Translate's Stop shows how long the context goes back; a click on it starts over by hand; Settings → Translate turns the rest off.
- **Type instead of speaking:** point at the bottom of the Russian pane and click the **⋯** that shows there, to open a text box under it. Type Russian and click **Translate** (⌘↩): it is translated, and spoken if Voice is running. Translate starts on its own if needed; the microphone isn't. **⋯** again or **Esc** closes the box.

## Voices
The app comes with three default voices. In **Settings → Voice** you can add new ones:
- **Hear a voice:** ▶ plays a short sample.
- **Delete one:** 🗑 removes it. If you delete a built-in voice, ↺ brings it back.
- **Add your own:** click **+** and give it a recording of 3 to 30 seconds of one person speaking clearly, along with the exact words they say.
- **Clone a speaker:** click mic icon next to **+** to automatically capture and prepare a custom voice for the speaker.

## Models

Start with these:

| Stage | Recommended | Why |
|---|---|---|
| Caption | **GigaAM Multilingual v2** | Best for Russian; also English, Romanian and 18 others. On your Mac |
| Translate | **GPT-6 Luna** | Fast and accurate, with the whole sermon as context. Online, with your own OpenAI key |
| Voice | **Qwen3-TTS 1.7B** | Speaks in a cloned voice. On your Mac |

Others, if those don't suit:

| Stage | Model | Notes |
|---|---|---|
| Caption | GigaAM-v4 | Russian only; less memory |
| Caption | Parakeet v3 | 25 European languages; less accurate |
| Caption | Soniox, ElevenLabs, Gemini, OpenAI | Online, $0.12 to $1.02 an hour. Soniox is the steadiest, and good with singing |
| Translate | Claude Haiku 5.5, DeepSeek V4.1 Flash | Online, like Luna |
| Translate | Qwen4 35B-A3B | On your Mac, with the whole sermon as context. Standard size 36 GB, for a Mac with 64 GB |
| Translate | DeepSeek V4.1 Flash (local) | On your Mac: 233 GB, run partly from the disk; 1 to 2 seconds a sentence |
| Translate | MADLAD-400, HY-MT1.5, TranslateGemma | Translation-only models, each sentence on its own |
| Voice | Higgs TTS 3 | 39 languages, Romanian among them; about 12 GB of memory; non-commercial use only |

An online model gets what it works on: the audio for Caption, every sentence for Translate. You pay the company directly. Comparisons: [translators](docs/translators-judged.md), [voices](docs/voice-models.md).

Models are saved to the standard Hugging Face cache, or a folder you choose in Settings. A model you already have isn't downloaded again.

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
