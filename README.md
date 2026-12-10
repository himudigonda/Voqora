# Voqora

> **Listen to the text you are already reading.**

Voqora is a native Mac app for turning selected text into natural speech and
turning long documents into resumable audiobooks. It is built for the moment when
you still need to get through the material, but do not want to keep staring at
it.

- **Private, on-device speech.** Your text is turned into speech on your Mac,
  never on a server, and it works offline. Kokoro ships in the app; Supertonic
  and Ming (with voice cloning) download once, then run offline too.
- **Unlimited.** No character quotas, no credits, no subscription.
- **Smarter audiobooks with your AI provider.** Connect OpenAI, Anthropic, xAI,
  Groq, Cerebras, Google Gemini, OpenRouter, Ollama, LM Studio, or your own
  server to clean up messy PDFs and scans before narration.
- **Free.**

Previously published as SuperSay. Its archival product history lives in the
[legacy post](https://himudigonda.me/blog/supersay); this repository documents
Voqora as it exists today.

<p align="center">
  <a href="https://github.com/himudigonda/Voqora/releases/latest"><img src="https://img.shields.io/github/v/release/himudigonda/Voqora?display_name=tag&style=flat-square" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square&logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20Silicon-native-0EA5E9?style=flat-square&logo=apple&logoColor=white" alt="Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-PolyForm%20Noncommercial-7C3AED?style=flat-square" alt="PolyForm Noncommercial"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/voqora-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/voqora-light.png">
    <img src="assets/voqora-dark.png" alt="Voqora reading selected text aloud, with the current sentence highlighted" width="900">
  </picture>
</p>

> **Voqora 2 is here.** A full redesign: one sidebar, Reading Mode, podcasts,
> voice blending and cloning, and on-device dictation, still free. See the
> [changelog](CHANGELOG.md). Feedback,
> [issues](https://github.com/himudigonda/Voqora/issues), and pull requests are
> all welcome; see [Contributing](docs/CONTRIBUTING.md).

<table>
  <tr>
    <td><img src="assets/screenshots/dashboard.png" alt="Dashboard with quick actions to read selected text, make audiobooks and podcasts, and dictate"></td>
    <td><img src="assets/screenshots/library.png" alt="Library of audiobooks with search and filters"></td>
  </tr>
  <tr>
    <td align="center">One sidebar, one place to start</td>
    <td align="center">Your audiobooks and podcasts</td>
  </tr>
  <tr>
    <td><img src="assets/screenshots/dashboard-stats.png" alt="Dashboard Stats with time saved per product and minutes listened by day"></td>
    <td><img src="assets/screenshots/voices.png" alt="Browse Voices with Kokoro, Supertonic and Ming voices and language filters"></td>
  </tr>
  <tr>
    <td align="center">Dashboard: Overview, History, and Stats kept on your Mac</td>
    <td align="center">Voices from Kokoro, Supertonic, and Ming</td>
  </tr>
  <tr>
    <td><img src="assets/screenshots/create-podcast.png" alt="Create a two-host podcast from a document or pasted text"></td>
    <td><img src="assets/screenshots/settings-engines.png" alt="Settings for installing and removing speech engines"></td>
  </tr>
  <tr>
    <td align="center">Create audiobooks, podcasts, and scripts</td>
    <td align="center">Install the engines you want, all running offline</td>
  </tr>
</table>

## Start here

<p>
  <a href="https://github.com/himudigonda/Voqora"><strong>Explore the project on GitHub</strong></a>
  &nbsp;·&nbsp;
  <a href="https://himudigonda.me/api/voqora/download?source=github_readme"><strong>Download Voqora for Mac</strong></a>
</p>

1. Download the [latest Voqora release](https://github.com/himudigonda/Voqora/releases/latest).
2. Drag Voqora to Applications.
3. Select text in a browser, PDF reader, IDE, Notes, or another app.
4. Press `Command + Shift + .`.

For a long document, open **Library**, add a PDF, TXT, DOCX, or Markdown file,
and come back to it when you are walking, commuting, or simply done looking at
a screen.

## What Voqora does

| When you need to… | Voqora gives you… |
| --- | --- |
| Listen to an article, document, or code review | A global shortcut that speaks selected text. |
| Control speech without changing apps | Global pause, stop, and export shortcuts. |
| Make long reading portable | A resumable document-to-audiobook workflow. |
| Follow along | A transcript that highlights the sentence being read. Click any sentence to jump there. |
| Find your place in a long book | Sections, scrub previews with the chapter name, and a sleep timer that stops at the end of a section. |
| Tune the experience | Voice, speed, volume, pause length, and WAV export. |
| See what you listened to | A Dashboard with an overview, searchable History, and Stats, all stored on your Mac. |
| Listen as much as you want | An on-device speech engine for Apple silicon, with no usage limits. |
| Turn books and web pages into audio | EPUB, PDF, Word, HTML, text, and web links, exported as M4B with chapters, MP3, or subtitles. |
| Make it sound like yours | Voice blends, cloned voices with Ming, and a pronunciation dictionary. |
| Understand what you read | AI summaries, questions with citations, quizzes, flashcards, and two-voice podcasts in Create. |
| Read anything on screen | Speak Text on Screen, Speak Clipboard, Services, Shortcuts actions, and media keys. |
| Talk instead of type | On-device dictation into any app, with Apple, Parakeet, or Bark engines. |
| Plug Voqora into other tools | An optional local API for apps and AI agents, Audiobookshelf upload, and a Chrome and Edge extension. |

### Shortcuts

| Action | Default |
| --- | --- |
| Speak selection | `Command + Shift + .` |
| Play / pause | `Command + Shift + /` |
| Stop | `Command + Shift + ,` |
| Export the latest clip | `Command + Shift + M` |
| Speak text on screen | `Command + Shift + 8` |
| Start / finish dictation | `Command + Shift + 9` |

All are remappable in Settings -> Shortcuts, which also offers unassigned
shortcuts for speaking the clipboard, pasting the last dictation and
summarizing a selection.

## How it works

```mermaid
flowchart LR
    A["Select text or add a document"] --> B["Voqora for macOS"]
    B --> C["Local speech engine: Kokoro, Supertonic, or Ming"]
    C --> D["Audio playback or audiobook"]
    E["Optional document cleanup with your AI provider"] -. only when chosen .-> B
```

Speech runs entirely on your Mac, so it is private, unlimited, and works
offline. Audiobooks work out of the box; connect an AI provider, cloud or local,
for cleaner text from messy PDFs and scanned pages.

## Built as a native Mac utility

The visible action is one shortcut. The work behind it is a deliberately small
native system: SwiftUI and AppKit for the Mac experience, a bundled local
FastAPI service for speech, Kokoro ONNX by default with Supertonic and Ming as
optional engines, and streaming audio
playback so listening can begin before a longer passage has fully rendered.

That split is intentional. A browser tab can make sound. A useful desktop
utility has to work with selected text in other applications, survive restarts,
remember progress, recover from permissions and engine startup, and stay out
of the way once it is set up. The [architecture guide](docs/architecture.md)
maps those boundaries; the [technical deep dive](https://himudigonda.me/blog/voqora)
explains the decisions behind them.

## Measured on the launch machine

On an Apple M2 Pro with 16 GB memory, a local benchmark run on 2026-07-30
measured **458 ms** to first audio for a mixed passage and **2.7x real-time**
generation. Medium-passage scenarios measured **2.8–2.9x real time**. These
are engine measurements after normal warm-up, not a universal
keyboard-to-speaker latency promise. The exact scenario matrix is regenerated
with `make benchmark` before a release or public performance claim.

## Install notes

Voqora is free to download, but the current release is not yet Apple-notarized.
The release notes include the short path: drag Voqora to
Applications, eject the DMG, then open Voqora from Applications. If macOS blocks
that first launch, open **System Settings -> Privacy & Security**, choose **Open
Anyway** for Voqora, then open it again.

If that button is missing or macOS keeps showing the same warning, and you
downloaded the DMG from [the official release page](https://github.com/himudigonda/Voqora/releases/latest), run the
scoped recovery command after moving the app to Applications. You can
also run this once in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/Voqora.app
open /Applications/Voqora.app
```

That command removes macOS's downloaded-file quarantine marker from that one
installed copy of Voqora. Do not use it on software you do not trust.

Reading the selected text and pasting dictation need one permission. On macOS
27.3 and later, turn Voqora on under **System Settings -> Privacy & Security ->
System & App Protection Override**; on earlier versions the same switch is under
**Accessibility**. Setup links straight to the right pane.

## Build from source

Requirements: macOS 14+, Xcode 26, SwiftLint, SwiftFormat, Python 3.11+, and
[uv](https://docs.astral.sh/uv/).

```bash
make setup
make run
```

The first backend build downloads the pinned Kokoro model and voice assets,
then verifies their checksums. The model assets are intentionally not committed
to the repository.

### Validation without waking up a fleet of app hosts

```bash
make verify       # lint + fast backend tests; does not launch a macOS test host
make test-swift   # explicit, single serial macOS test host
make test-ci      # backend + release-script guards + the serial macOS test target
```

## Documentation

- [User guide](docs/USER_GUIDE.md)
- [Architecture](docs/architecture.md)
- [Testing](docs/testing.md)
- [Contributing](docs/CONTRIBUTING.md)
- [Release process](docs/release.md)
- [Roadmap](docs/ROADMAP.md)
- [Privacy policy](PRIVACY.md)
- [Commercial licensing](COMMERCIAL-LICENSE.md)

## Release integrity

The repository keeps the source, install guidance, changelog, release process,
and signed update-feed tooling together. A candidate is not called ready just
because it compiles: it must pass the fast backend suite, the explicit serial
macOS suite, a mounted-DMG inspection, first-use validation, and an actual
update-feed check against the exact archive being shipped. See the
[release process](docs/release.md) for the full evidence checklist.

## License

Voqora has two parts with two licenses:

- **The macOS app** (`frontend/`) is source-available under
  [PolyForm Noncommercial 1.0.0](LICENSE). You may use, study, modify, and
  share it for non-commercial purposes. Commercial use requires a separate
  agreement; see [COMMERCIAL-LICENSE.md](COMMERCIAL-LICENSE.md).
- **The local speech server** (`backend/`) is free software under
  [GPL-3.0-or-later](backend/LICENSE), because it bundles GPL-licensed speech
  components. It runs as its own process and talks to the app over a private
  local connection.

Third-party components keep their own licenses; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Policies:
[Privacy](PRIVACY.md), [Terms](TERMS.md), [Security](SECURITY.md).

Copyright 2026 Himansh Mudigonda.
