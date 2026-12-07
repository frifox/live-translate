# Plan: a native Swift app with Swift and Python model engines

Status: plan, no code yet. Updated 2026-12-06. Background research:
[native-swift-refactor.md](native-swift-refactor.md).

The Swift app lives in its own folder, `~/projects-swift/live-translate`,
not in this repository. This repository (`sts`) stays the Python app and the
specification the Swift app is ported from.

## Goal

A native macOS app written in Swift: native UI, native audio, no web server.
Three models, all on MLX:

- Speech recognition: **GigaAM-v4**
- Translation: **MADLAD-400-10B-MT**, at **full precision (bf16)**
- Voice: **Qwen3-TTS** (Base for cloning, CustomVoice for the presets)

Each model runs on one of two **engine types**:

- **Swift engine**: the model on MLX Swift, inside the app. The target for
  every model, because it integrates best.
- **Python engine**: the model on MLX in Python, in a worker process the app
  runs. Used only while no Swift version of that model matches it.

Once a model's Swift engine is as good as its Python engine, the Python engine
is removed. When the last one is gone, the app stops carrying Python.

## Decisions made (2026-12-06)

| Decision | Consequence |
|---|---|
| No phone listeners | No HTTP server, caption page, WebSockets or HTTPS certificates. No browser microphone: audio comes only from the Mac's own input devices. No remote control from another device |
| Listening may come back later | Through a dedicated app or a bare HTTP server for the output only. The design keeps one place where the finished output (captions + voice audio) passes, so a later server or app can tap it without touching the pipeline |
| MADLAD at full precision | bf16 weights, ~21 GB, the same as today. No int8/int4. Total model memory ≈ 27 GB, the same Macs as today |
| Python engine removed once Swift has the model | Each model sits behind one Swift interface, with interchangeable engines. Both engines exist side by side only during development, for comparing them. A release ships one engine per model |

## Starting engines

| Model | Swift on MLX today | Python on MLX today | Start with |
|---|---|---|---|
| GigaAM-v4 | Nothing (Swift code exists for v3 only) | `aystream/gigaam-mlx`, matches the original's output | **Python** |
| MADLAD-10B bf16 | `speech-swift`'s translator: right architecture, but its loader takes only int8/int4 weights, and 10B weights aren't published | Nothing ready: `mlx-examples/t5` would need adapting | **Swift**, if a small loader change gives bf16 that matches today's output. Otherwise Python |
| Qwen3-TTS | `speech-swift` and `mlx-audio-swift`, both ports of the Python one | `mlx-audio`, the engine in use now | **Python** |

## Where the logic lives: three layers

Most of what makes today's voice and translation good isn't the model. It's
the patches built around it: the stall and ramble cut-offs, pacing, level and
tone matching, and so on. Those patches either make a particular model work
better or work around its bugs. Another model may need different patches, or
none. So they belong to the model they patch, not to the pipeline. And they're
written in Swift, so they survive when a model's engine moves from Python to
Swift.

| Layer | What it holds | Language |
|---|---|---|
| **App** | Everything that's true whatever the model: UI, audio devices, input and output, catch-up speed, the caption, translation and voice pipelines and their queues, backlog skipping, voice states, caption timing and finalizing, Bible verses, the glossary's terms, the voice library's storage, settings, model versions and downloads | Swift |
| **Model adapter**, one per model | That model's patches and improvements: how its input is prepared, how its output is checked and corrected, and when it is stopped. Each patch is a named, separate piece that can be switched on or off and tested | Swift |
| **Engine**, one per model | Runs the model, nothing else: audio → tokens with times, text → text, text + voice prompt → streamed audio, plus cancel | Swift (MLX Swift) or Python (a worker) |

Today's patches, by the model they belong to (all from `src/sts`):

| Model adapter | Patches it starts with |
|---|---|
| Qwen3-TTS | Hold and release of streamed audio; stall and ramble cut-offs; pace history; level and tone matching; the English-reference bridge and accent donor for Russian voices; how the voice-cloning prompt is built; number spelling |
| MADLAD-400-10B | Glossary placeholders (how terms are protected so MADLAD keeps them); the repetition guard and mangled-placeholder check; sentence splitting before translation (it drops or invents text in long input); fixed translations for short replies it would otherwise turn into an invented sentence |
| GigaAM-v4 | Turning tokens into words with times; text cleaning that is specific to its output. Today's v3 patches are checked against v4 on the reference set; a patch v4 doesn't need is not carried over |

How the layers work together:

- The app calls a model only through its adapter. The adapter calls the
  engine.
- To make its checks, an adapter needs to see the model's output as it's
  produced, and be able to stop it. So every engine, Swift or Python, streams
  its output and accepts cancel.
- **A new model** gets a new adapter that starts empty. A patch from another
  model is added only if testing shows the same problem. Nothing in the app
  layer assumes a patch exists.
- **Changing a model's engine** (Python → Swift) keeps its adapter. Each patch
  is checked again against the reference set: some patches work around a bug in
  one engine, not in the model, and may no longer be needed. Those are
  removed.

## How the app talks to a Python engine

- One worker process per Python engine, started and supervised by the app,
  as sts already does today (`src/sts/worker.py`). Each process gets its own
  GPU queue. A crash restarts the worker; it doesn't take down the app.
- Messages over the worker's stdin/stdout: length-prefixed frames, a small
  JSON header plus raw float32 audio. The worker's stderr goes to the app's
  log.
- Messages: `load` (with download and loading progress), `transcribe`,
  `translate`, `synthesize` (audio streamed back in pieces), `cancel`.
- Each engine package has its own Python environment (MLX and its model's
  packages only: no PyTorch, no web server), set up by the app itself; see
  "Engine packages" below.

## Engine packages (decided 2026-12-06)

The app is downloaded from a GitHub release by people who are not technical,
onto a Mac that may have nothing installed: no Python, Homebrew, git or
developer tools. Everything an engine needs is set up from the app's own
windows, and models change over time, so each engine is a **package** kept on
its own, like a container:

- A package is one model on one engine: an id that is never reused, the model
  kind it fills (recognition, translation, voice), its Python runtime (Python
  version, requirements, worker module) or a Swift engine, its weights, its
  patches and tweaks. The catalog is part of the app; a new app version brings
  new packages. A changed `setup` number on an existing one asks for it to be
  set up again.
- On disk, under one folder the user picks (General → Files; default
  `~/Library/Application Support/LiveTranslate`): `engines/<id>/` with its
  environment, weights and setup record; `python/` for the standalone
  Pythons; `cache/` for downloaded packages. Removing a package deletes its
  folder; no package touches another's.
- Setup is three steps with progress: uv (carried in the app, signed with it)
  downloads a standalone Python, installs the requirements (prebuilt wheels or
  pure-Python archives only, never git or a compiler), then the worker
  downloads the weights. Afterwards a worker runs offline.
- A new version of a model (GigaAM-v3 → v4) or a different one (Qwen3-TTS →
  another voice model) is a new package beside the old. Both can be set up;
  the user picks which a stage runs.
- States: not set up → setting up → ready (set up) → loaded (in memory) →
  running. Shown wherever an engine is named.
- On the Live page, a click on a stage's engine name lists its enabled
  packages with their state; another can be chosen while the stage is stopped,
  and the one before is unloaded. Start loads the chosen one if it isn't.
- In Settings, each stage's page has a tab named for the stage (Start / Stop, the engine,
  the packages to turn on or off, options that hold whatever the engine) and a
  tab per package turned on (Set Up, Load / Unload, Use, Remove, its patches and
  its tweaks).
- A Swift engine is a package too, with no Python runtime: its setup is the
  weights download only.

## The plan

### 1. Specification and references (about 1 week)

- Write down the three engine interfaces (recognize, translate, synthesize)
  and the worker message protocol.
- Sort today's logic into the three layers: list every patch in `src/sts` with
  the model it belongs to, what it patches, and whether it's a model problem or
  an engine bug.
- Record a **reference set** from today's app on real sermon audio: captions
  with word times, translations, and voice output for a few voices. Every
  engine, Swift or Python, is measured against it, and so is every later
  switch of an engine from Python to Swift.

### 2. Engine spikes (2–3 weeks, the three in parallel)

- **Qwen3-TTS, Python:** a worker running today's synthesizer, and a Swift
  command-line client that plays its stream and cancels mid-sentence. Proves
  the protocol, streaming and cancelling.
- **GigaAM-v4, Python:** word times from the MLX port; compare v4 with
  today's v3 on the reference set. Check whether its preprocessing needs
  PyTorch; if it does, find an MLX replacement.
- **MADLAD-10B bf16:** convert the weights once. Try the Swift engine first
  (`speech-swift` with bf16 loading); fall back to Python if it can't match.
  Compare against today's PyTorch output on the reference set, and measure
  speed: a sentence should translate in about the same time as today
  (~1.2 s).

At the end: each model has a working engine, and the spikes confirm the time
estimates below or change them.

### 3. App core in Swift (3–4 weeks)

Audio input and output, the caption, translation and voice pipelines,
settings and model versions (the app layer), and the three model adapters
with today's patches. It runs against the engines from step 2 and is tested
against the reference set and ports of today's tests. Each patch is tested on
its own: with it on, and with it off, to show it still helps.

### 4. UI (2–3 weeks)

- Operator window: caption panes with the paused overlays, the Caption /
  Translate / Voice switches, device pickers, the voice library, timers,
  verse banners, model updates.
- Audience window: full-screen captions on a second display.

### 5. Packaging (about 1 week)

`build/make-app.sh`: the app with uv and the Python workers inside, signed
(uv too) and notarized, zipped for a GitHub release. No Python is bundled:
each engine package downloads its own when it is set up (see "Engine
packages").

### 6. Moving engines to Swift (ongoing, one model at a time)

A Python engine is replaced when a Swift engine for the same model:

1. gives the same output on the reference set (the same words for captions,
   the same translations, voice that sounds the same for the same voice and
   reference clip),
2. is at least as fast, and
3. has run the full pipeline for a real service without problems.

The model's adapter stays. Its patches are rechecked with the new engine, and
any that only worked around the old engine are removed. Then the Python
engine's package is retired: a new app version marks it unavailable, and the
user removes it. When none are left, uv and the worker protocol go too.

Candidates, most likely first: Qwen3-TTS (two Swift ports exist), then
GigaAM-v4 (when a Swift port appears, or we write one from the v3 Swift code).

## Rough total

Steps 1–5: about 2–3 months. Step 6 follows as Swift versions become good
enough.

## Still open

- Minimum macOS version: 14 with MLX Swift alone, 15 if `speech-swift` is
  used.
- MADLAD's starting engine: decided by the bf16 spike in step 2.
- Which of today's patches are model problems and which are engine bugs:
  step 1.
