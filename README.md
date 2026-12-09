# Live Translate, native macOS app

Live captions, translation and voice for a speaker, as a native macOS app in
Swift and SwiftUI. Ported from the Python app (`~/projects/sts`), which stays
the specification. The plan is [docs/hybrid-swift-python.md](docs/hybrid-swift-python.md).

```bash
build/make-app.sh                 # dist/Live Translate.app, signed for development
build/make-app.sh --notarize      # signed, notarized, and dist/LiveTranslate.zip for a release
open "dist/Live Translate.app" --args --demo
swift test
```

Build with `make-app.sh`, not `swift run`: SwiftPM records the minimum macOS as
the SDK version, and macOS then gives the app its old look, without Liquid
Glass. The script records the real SDK. `--notarize` needs `build/signing.env`
(copy `build/signing.env.example`). Everyday builds are signed with your
Apple Development identity (or `DEV_IDENTITY`), so the Keychain and the
microphone permission keep trusting the app across builds; without one,
ad-hoc. The build puts uv in the app: it takes
`UV`, else `uv` on the PATH, else `~/.local/bin/uv`.

People get the app from a GitHub release (the notarized zip) and need nothing
else: no Python, Homebrew, git or developer tools. Apple silicon only (MLX).

## Layout

| Target | Holds |
|---|---|
| `LiveTranslateKit` | The engine interfaces (`Engines.swift`), engine packages and their folder (`EnginePackages.swift`), setting one up (`EngineSetup.swift`), each package's patches (`Patches.swift`), the Python worker protocol (`WorkerProtocol.swift`) and its client (`PythonWorker.swift`), the recognizer's engine and adapter (`Recognition.swift`), caption assembly (`Transcript.swift`, `TextClean.swift`), audio capture and Core Audio devices |
| `LiveTranslate` | The app: SwiftUI pages, the session, the engines on this Mac (`EngineCenter.swift`), the menus |
| `python/worker.py` | The Python worker, standard library only: frames, requests, downloading weights |
| `python/engines/` | One module per Python engine package: `gigaam_v4`, `stand_in` |

The three layers of the plan: the **app** calls a model only through its
**adapter**, which holds that model's patches; the adapter calls the **engine**,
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
  while any runs. Each launch loads and starts Caption and Translate
  (General, App Start: any of the three, or none). **Stop All** is ⌘.
- Under each card's name, its **engine**: a click lists the stage's engines,
  each marked Not set up, Ready (set up), Loaded or Running; one setting up
  or loading shows its step, percentage and bar there too. Choose another
  while the stage is stopped; the one before is unloaded. The list also has
  Load / Unload for the chosen engine, Set Up… for one that isn't, and Manage
  Engines…. A set-up engine shows **Load** in place of its Ready badge; a loaded one has Unload under the list.
- The Caption card's microphone tile and the Voice card's speaker tile each
  open a popover to choose the input or output device (its refresh button
  looks for devices again and leaves the popover open); the tile fills from
  the bottom with the device's level.
- The Russian and translated caption panes, read only, each paused while its
  stage is stopped. The translated pane's language is a menu: the language
  translated into, from the next sentence. The Russian pane's gear sets its font, size (px), one
  sentence per line or running text, whether unfinished text shows, and a
  console: the engine's output under the captions.
- In the toolbar: **Clear Captions** (⌘K) and **Settings** (⌘,).

**Settings** is a window of its own, with a sidebar:

- **General**: App Start (the stages whose engines load, and which start,
  when the app opens: Caption and Translate unless set), **Files** (where
  everything the engines need is saved, default
  `~/Library/Application Support/LiveTranslate`; Show in Finder, move it), and
  Development (Demo mode, Show test engines).
- **Caption**, **Translate**, **Voice** (⌃⌘1–3): a page for each stage, in tabs:
  - **The stage's own tab** (named Caption, Translate or Voice): its Start / Stop and engine, its **Engines** (every
    one this version knows, each turned on or off; one turned on is offered on
    the Live page and gets a tab), and options that hold whatever the engine:
    for Caption, when a sentence is final; for Voice, the voice library.
  - **One tab per engine turned on**: Set Up (with its progress: Python, the
    engine, the model), Load / Unload, Use for the stage, Remove…, its size
    and license, then its **Patches**, each with its own switch. Its own tweaks
    go here too, as engines get them.

## Engines

An **engine package** is one model on one engine, kept on its own like a
container: its own Python environment, in `engines/<id>` of the folder
chosen in General. Its weights go to Hugging Face's own cache
(`$HF_HUB_CACHE`, else `$HF_HOME/hub`, else `~/.cache/huggingface/hub`), where
`hf` and other apps keep theirs, so a model already downloaded isn't fetched
again and none is on disk twice. Remove deletes the engine, and the model
only if asked: other apps may use it. A new version of a model
(GigaAM-v3 → v4) or another model (Qwen3-TTS → another voice) comes as a new
package in a new version of the app, beside the old one; the user sets it up
from its tab, switches on the Live page, and removes the old one when done.
The catalog is in `EnginePackages.swift`; bumping a package's `setup` number
asks for it to be set up again.

**Progress.** Setting up and loading show in the stage's engine list on the
Live page (the step, percentage and bar on the engine's row), and as a list of
steps in the engine's tab; only a failure also shows on the Live page, under
the stage cards. Each step is pending,
running (with its own bar and what it is doing: megabytes downloaded, or the
last line of output), done with its time, not needed, or failed. Loading
times are kept per engine (the last 3 loads), so the next load's bar moves
smoothly and its percentage is each step's share of the expected total, as
in the Python app's `startup_progress.py`; the first load moves step by step.
Everything uv and the worker write is kept (the last 400 lines) under
**Output**; when something fails, **Copy Report** puts the app and macOS
versions, the engine, each step with its time, the error and the output on
the clipboard for a bug report, with the home folder written as `~`.

**Hugging Face token.** Optional: models download without one, more slowly
and with lower limits. General → Hugging Face walks through getting one (a
free account, a "Read" token) and saves it in the Keychain; Check asks Hugging
Face whose it is. It is passed only to the model download. An engine's tab
suggests adding one before its first setup.

**Set Up** needs nothing on the Mac: uv, in the app, downloads a standalone
Python (into `python/`) and the package's requirements (into its environment;
prebuilt wheels or pure-Python archives, never git or a compiler), then the
package's worker downloads its weights from Hugging Face into that cache (plain downloads,
not Xet, whose files appear only when complete: a plain download grows on
disk, which is how its progress and speed are shown). After that a worker
runs offline. Moving the folder (General) makes each package need a quick Set
Up again: its environment points at the old place; the weights stay where
they are. A model deleted from the cache also asks for Set Up again.

Today: **GigaAM-v4** for Caption (gigaam-mlx, MIT; about 476 MB), **MADLAD-400-MT**
for Translate (PyTorch on Metal; 3B to 10B), **Qwen3-TTS** for Voice (the 1.7B
Base model on MLX, mlx-audio; about 4.5 GB) and **Test words** (Show
test engines: no model, one word a second).

For development, `LT_UV` and `LT_WORKER` point the app at another uv or
worker script.

## Captions

Start loads the chosen engine if it isn't, asks for the microphone, and listens
to the chosen input at 16 kHz. Every half second the audio not yet final is
recognized again, and a sentence is locked once it ends with a mark and hasn't
changed for 3 s, or after 7 s of nothing new (both set in Caption's General
tab; as in the Python app's `sts/transcript.py`). Stop locks whatever is still
open.

## Voice

Start loads Qwen3-TTS if it isn't, and speaks each translation finished from
then on, in order, on the chosen output: a sentence's audio plays as it is
generated (a piece a second; the first in about 0.3 s), after the one before.
It speaks in one of three voices from the Python app, cloned from a short
clip (`python/voices`): Default, Default 1.15 (the standard) and Default 1.25,
chosen at the translation pane's top right; a change applies from the next
sentence. Each keeps its own pause between sentences (1.0, 0.87 and 0.8 s). The
sentence being heard shows white, its Russian and its translation. While
Voice is heard, a pause button beside the voice picker stops it once the
sentence playing has finished (its Stop button reads "Pausing", in amber,
until then): nothing after that sentence is generated. Settings,
Voice lists the voices, each with a button that plays it saying Genesis 1:1
and one that deletes it. **+** adds a voice from a recording (3 to 30 s of one
person, any format macOS reads, and the words said in it), kept as 24 kHz mono
in Application Support, LiveTranslate/Voices. Deleting one of the app's own
voices only hides it: **↺** beside Voices brings them back. The "*" a fallback translation shows is not spoken. Ukrainian and
Romanian aren't among the languages it speaks.

**Demo mode** (General, or `--demo`) plays sample captions and translations to
try the window without engines.
