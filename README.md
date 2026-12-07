# Live Translate, native macOS app

Live captions, translation and voice for a speaker, as a native macOS app in
Swift and SwiftUI. Ported from the Python app (`~/projects/sts`), which stays
the specification. The plan is [docs/hybrid-swift-python.md](docs/hybrid-swift-python.md).

```bash
uv venv --python 3.12 .venv       # once: GigaAM's Python engine
uv pip install --python .venv/bin/python -r python/requirements.txt
build/make-app.sh                 # dist/Live Translate.app, ad-hoc signed
build/make-app.sh --notarize      # signed with a Developer ID and notarized
open "dist/Live Translate.app" --args --demo
swift test
```

Build with `make-app.sh`, not `swift run`: SwiftPM records the minimum macOS as
the SDK version, and macOS then gives the app its old look, without Liquid
Glass. The script records the real SDK. `--notarize` needs `build/signing.env`
(copy `build/signing.env.example`).

## Layout

| Target | Holds |
|---|---|
| `LiveTranslateKit` | The engine interfaces (`Engines.swift`), each model's fixes (`Fixes.swift`), the Python worker protocol (`WorkerProtocol.swift`) and its client (`PythonWorker.swift`), GigaAM's engine and adapter (`GigaAM.swift`), caption assembly (`Transcript.swift`, `TextClean.swift`), audio capture and Core Audio devices |
| `python/worker.py` | A Python engine's worker: GigaAM-v4 on MLX (`gigaam`), or canned words (`stand-in`) |
| `LiveTranslate` | The app: SwiftUI pages, the session, the menus |

The three layers of the plan: the **app** calls a model only through its
**adapter**, which holds that model's fixes; the adapter calls the **engine**,
Swift (MLX Swift) or Python (a worker). Engines stream their output and stop
when the stream's reader stops.

## Interface

The same look as hidbridge's native app: a translucent window with glass cards,
always dark. Liquid Glass needs macOS 26; older systems get plain materials,
and Reduce Transparency makes the window opaque.

The main window is the **Live** page:

- Caption, Translate and Voice cards, each with a green **Start** or red
  **Stop** (⌥⌘1–3). These are the only controls of what runs: starting one
  starts those before it, stopping one stops those after it, and the app listens
  while any runs. Every launch starts with all stopped. **Stop All** is ⌘.
- The Caption card has a microphone button and the Voice card a speaker
  button, each opening a popover to choose the input or output device; its
  refresh button looks for devices again and leaves the popover open; a thin bar under each shows its level.
- The Russian and translated caption panes, read only, each paused while its
  stage is stopped.
- In the toolbar: **Clear Captions** (⌘K) and **Settings** (⌘,).

**Audience Display** (Window menu, ⇧⌘A) is a window of large captions on black, to put full screen
on a second display. No network.

**Settings** is a window of its own, with a sidebar:

- **Caption**, **Translate**, **Voice** (⌃⌘1–3): a page for each stage:
  - **Overview**: one card with the stage's Start / Stop and the model that runs
    it (the engine it starts on, its state, Load), then a **Fixes** section:
    that model's fixes, every one with its own switch, marked as a model
    problem, an engine bug or not yet sorted.
  - **Voices** (Voice only, a second tab): the voice library, empty until the
    Qwen3-TTS engine runs.
- **General**: target language, captions, audience display, Demo mode.

## Captions

Caption runs GigaAM-v4 (RNN-T, the MLX port `gigaam-mlx`, MIT) on its Python
engine: a worker process the app starts with the project's `.venv`, which
`make-app.sh` records in the app (`LTPython`). The first Load downloads the
weights, about 476 MB, from `aystream/GigaAM-v4-e2e-rnnt-mlx`. Start loads the
model if it isn't, asks for the microphone, and listens to the chosen input at
16 kHz. Every half second the audio not yet final is recognized again, and a
sentence is locked once it ends with a mark and hasn't changed for 3 s, or
after 7 s of nothing new (as in the Python app's `sts/transcript.py`). Stop
locks whatever is still open.

To run against another Python or script, or without the model:
`LT_PYTHON`, `LT_WORKER`, and `LT_RECOGNIZER=stand-in` (one Russian word per
second, no packages needed).

Translate and Voice have no engines yet. **Demo mode** (General, or `--demo`)
plays sample captions and translations to try the window with.
