# Voqora architecture

Voqora is a native SwiftUI Mac app that talks to a bundled Python service on a
loopback socket. The service runs the speech engines, the audiobook pipeline, the
AI integrations and the local API. The app owns the interface, global shortcuts,
playback, dictation and local stores.

## System map

```mermaid
flowchart LR
    U["Selected text, screen text, dictation, documents"] --> M["Voqora for macOS"]
    M --> L["LaunchManager and BackendService"]
    L --> S["Bundled VoqoraServer (FastAPI, inherited listener)"]
    S --> T["Kokoro ONNX, Supertonic, Ming"]
    T --> S
    S --> A["Audio stream, audiobook files, M4B / MP3 / WAV / SRT / VTT"]
    A --> M
    M -. optional, user-chosen provider .-> P["AI provider or local server (Ollama, LM Studio, Custom)"]
    E["Other apps, AI tools, Chrome/Edge extension"] -. Local API, bearer key, 127.0.0.1 .-> S
    M -. opt-in counts and durations .-> H["himudigonda.me events endpoint"]
```

## Native app

`BackendConnection` creates the loopback listener for each backend launch. It
binds `127.0.0.1` on port 0, so the kernel picks an ephemeral port, and generates
a 32-byte random token with `SecRandomCopyBytes`. The child process receives the
listener as its standard input with `VOQORA_IPC_LISTENER_FD=0`, and receives the
token as `VOQORA_IPC_TOKEN`. Every request from the app carries the token in the
`X-Voqora-IPC-Token` header. The backend's `IPCAuthenticationMiddleware` compares
it in constant time and fails closed when the launch token is empty.

`LaunchManager` extracts the bundled server archive into the Application Support
directory for the app's bundle identifier. `BackendService` starts the executable,
waits for `health`, and writes the backend's output to `backend.log`.

The app also runs its own local services: `AudioService` for playback,
`NowPlayingCoordinator` for media keys and Now Playing, `AudioOutputRouteMonitor`
(pauses playback when the output device is lost), `SelectionManager` and
`ScreenTextCapture` for input, `DictationController` for dictation, and
`MetricsService` for telemetry.

## Backend

`backend/app/main.py` builds the FastAPI app and registers the routers in `app/api`:
TTS, Ming, audiobooks, voices, pronunciations, export, AI, articles, podcasts and
integrations. `app/api/public_app.py` builds a second app for the Local API. It
uses bearer-key authentication (`public_middleware.py`) and serves the
OpenAI-compatible speech endpoint, `/v1/voqora/speak` and `/v1/voqora/stop`, and
the MCP endpoint `/mcp`.

Every error from the local backend has the body `{"detail": ..., "code": ...}`.
Routes raise `ApiError` (`app/api/errors.py`) for an explicit code. Other HTTP
errors get a code derived from the status (`error_code_for_status`). A failed
engine worker returns 503 with `code: "engine_unavailable"`
(`_engine_worker_error_handler` in `main.py`).

Configuration is in `app/core/config.py`. Data directories are under
`~/Library/Application Support/com.himudigonda.Voqora`.

## Speech path

1. The app sends selected text, or screen text, to `POST /speak`.
2. `EngineManager` (`app/services/engine_manager.py`) picks the engine from the
   voice ID and runs the shared pipeline below. The response is a WAV stream
   (`SpeechStreamResponse` in `app/services/speech_stream.py`).
3. The app schedules the received buffers in `AudioService`. `StreamPrebuffer`
   starts playback at once when the engine keeps ahead of it, and otherwise holds
   back enough audio to finish without a stall, shown as "Buffering 42%".

Every engine is a `SpeechEngine` (`app/services/speech_engine.py`) that declares
its `EngineCapabilities`: interactive and offline workers, and whether it streams. The
pipeline has no engine-specific branches:

1. `speech_segments.py` splits the text. Reads open with a short phrase and grow
   from there; audiobooks and exports use full segments. The pause policy for every
   engine is in the same file.
2. Text preparation runs on one thread, because espeak-ng is not thread safe.
3. `speak_segments` (`speech_pipeline.py`) synthesizes with the engine's worker
   count and a bounded lookahead, trims the silence at each segment's edges, adds
   the pause, and yields in order. Closing the generator cancels what is left.
   When the Mac is too busy for the second segment to arrive in time, the first one
   waits for it.

Reads hold `interactive_tts_lock`, one at a time. Audiobook and export work yields
to them between segments.

The app calls `POST /prewarm` when the selected voice changes, when text is copied
and when Voqora becomes active, so the engine is in memory before it is needed.
`GET /health` lists the loaded engines. An idle engine unloads: Kokoro and
Supertonic after 900 seconds, Ming after 300. The app starts the backend with
`MallocLargeCache=0`, without which macOS keeps an unloaded model's memory.

## Speech engines and voices

- **Kokoro** (built in): `app/services/tts.py`, `languages.py`. The catalog has 28
  voices in eight languages. The first letter of a voice ID selects the espeak-ng
  language (`a` en-us, `b` en-gb, `e` es, `f` fr-fr, `h` hi, `i` it, `p` pt-br,
  `z` cmn), so requests carry no language field.
- **Supertonic**: `supertonic_engine.py`, `supertonic_catalog.py`,
  `supertonic_installer.py`. Ten style voices (M1 to M5, F1 to F5). The model is
  about 401 MB, downloaded from a pinned revision.
- **Ming**: `ming_engine.py`, `ming_catalog.py`, `ming_installer.py`,
  `ming_voices.py`, and the worker in `app/engines/ming/worker.py`. 117 voices. The
  download is about 3.7 GB (model, private runtime and code). The worker runs the
  model with MLX (`mlx_ming.py`) and streams audio as it is decoded. An install
  from before MLX keeps working through PyTorch until the user chooses **Update**,
  which reinstalls only the runtime.

`engine_manager.py` lists engines, their installed status and default voices.
Voice blends (`voice_blends.py`) combine two to four Kokoro voices with weights,
up to 50 per library. Pronunciation rules are in `pronunciation.py`.

## Audiobook pipeline

Routes are in `app/api/audiobook.py`. The client creates a book, starts it, and
subscribes to `GET /audiobook/{id}/events`, a `text/event-stream` of progress
events. `AudiobookService` emits `phase_started`, `page_done`, `page_failed` and
`phase_finished` for these phases, in order: `extracting`, `sectioning`
(chapters from DOCX and Markdown headings, PDF outline, or "Part N"), `cleaning`
(optional, with a connected provider), `tts`, and `concatenating`.

Local extraction is the default. Optional LLM cleanup and OCR run only when the
user has connected a provider and chosen that workflow. Provider code is in
`llm_providers.py` (the registry, URL checks, OpenAI-compatible and Anthropic
transports) and `llm_cleaner.py` (the Gemini SDK path). Provider keys live in the
macOS Keychain on the app side and are sent with each cleanup request as headers.
The backend does not persist them.

Book state lives in `audiobooks.db` (SQLite, through `AudiobookStore`), with source
files, transcripts, and per-page audio in one directory per book. Deleting a book
while a job runs removes its database row at once; `_finish_job` removes its folder
when the job ends.

Export routes are in `app/api/export.py`. The app-side `M4BExporter` and
`AudiobookExportController` drive exports and Audiobookshelf uploads.

## Dictation pipeline

1. `DictationController` receives the shortcut and tracks state
   (`DictationStateMachine`).
2. `SpeechRecognition` picks an engine. A local model (Parakeet, Bark or Bark Clean,
   run by `ParakeetSpeechRecognizer` through FluidAudio) is used when installed.
   Otherwise the Apple `SpeechAnalyzer` is used, falling back to
   `LegacySpeechRecognizer` (SFSpeechRecognizer) if it fails to start.
3. `DictationLedger` merges partial and final results and repairs punctuation at
   pauses.
4. `TranscriptInserter` pastes with a Command-V event and restores the previous
   clipboard. If the paste cannot be sent or is not read, the transcript stays on the
   clipboard and the Accessibility notice is shown.
5. `DictationTranscriptStore` keeps the last 200 transcripts in
   `dictation-transcripts.json`.

Optional AI tidying and server recognition are off by default (see
`DictationPreferences.swift`).

## Stats ledger

`UsageStatsStore` records events into a day-keyed ledger (`UsageLedger`) and
persists it to `usage-stats.json`. Aggregates for each range (7 days, 30 days, 90
days, year, all) are computed by `StatsAggregates`. `aggregates(for:now:)` caches the
result per range and reuses it while the ledger revision and the day are unchanged.
Erase All Local Data clears this file. The app's Stats pages are in
`Views/Stats/`.

When analytics are on, `MetricsService` sends one daily record for the previous day
(`dailyUsageProps`). The file itself is never sent.

## Telemetry

`MetricsService` is opt-in. It is off unless the user turns on analytics, and
`VOQORA_DISABLE_TELEMETRY=1` disables it. Events are counts, durations, engine and
built-in voice names, and feature names. Text, file names, titles, app names, API
keys and recorded voices are not in the payload. Events are queued in an outbox
(persisted, with an anonymous identifier), sent over HTTPS to
`https://himudigonda.me/api/voqora/events`, and retried with backoff. Permanent
rejections are dropped.

## Local stores

App Support directory `~/Library/Application Support/<bundle id>/`, where the bundle
id is `com.himudigonda.Voqora` in release builds:

| File or folder | Owner | Contents |
| --- | --- | --- |
| `history.json` | `HistoryManager` | Spoken selections, with favorites |
| `usage-stats.json` | `UsageStatsStore` | Day ledger for Stats |
| `studio-drafts.json` | `StudioDraftStore` | Script drafts |
| `dictation-transcripts.json` | `DictationTranscriptStore` | Last 200 dictation transcripts |
| `Inbox/` | `InboxStore` | Saved articles |
| `frontend.log`, `frontend.prev.log`, `backend.log`, `backend.prev.log` | `VoqoraApp`, `BackendService` | Logs, rotated at launch |
| `VoqoraServer/` | `LaunchManager` | Extracted bundled backend |
| `audiobooks/` | Backend `AudiobookStore` | `audiobooks.db` and one folder per book |
| `voice_blends.json`, `ming_voices.json`, `ming_voices/` | Backend | Blends and Ming custom voices |
| `pronunciations.json` | Backend | Pronunciation rules |
| `models/` | Backend | Downloaded engine models |

API keys are in the Keychain (`KeychainService`), not in these files.

## Module map

Frontend (`frontend/Voqora/Voqora/`):

| Folder | Contents |
| --- | --- |
| `VoqoraApp.swift`, `AppDelegate.swift` | App entry, menu bar, shortcut registration, Services provider |
| `Models/` | Value types: stats, voices, podcast scripts, Inbox items, AI reading |
| `ViewModels/` | Observable view models per area (dashboard, audiobook, studio, AI assistant) |
| `Services/` | Backend clients, engines, audio, dictation (`Services/Dictation/`), stores, updater, telemetry |
| `Views/` | Screens by area: `Home`, `Dictation`, `Voices`, `Create`, `Audiobook`, `Reading`, `Stats`, `Settings`, `Onboarding`, `Inbox`, `Integrations`, `Providers` |
| `DesignSystem/` | Theme, components, page scaffold, buttons, forms |
| `Utilities/` | Shortcuts, keyboard layouts, selection and screen helpers, snapshot harness (DEBUG only) |
| `Resources/` | Fonts and bundled assets |

Backend (`backend/app/`):

| Folder | Contents |
| --- | --- |
| `main.py` | App factory, exception handlers, middleware, `uvicorn` startup |
| `api/` | Routers and middleware (IPC auth, Local API auth, error shapes) |
| `core/` | Settings (`config.py`) and logging |
| `engines/ming/` | Ming worker and its requirements |
| `services/` | Engine logic, audiobook pipeline, LLM providers, articles, podcasts, export, voices |

Other top-level folders: `extensions/chromium/` (browser extension), `scripts/`
(packaging, release, benchmarks), `script/` (local build-and-run),
`backend/tests/` and `frontend/Voqora/VoqoraTests/` (test suites).
