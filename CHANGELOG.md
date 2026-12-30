# Changelog

## [2.2.1] - 2027-01-10

Voqora 2 is a full redesign and the first public release since 1.2.6. It is
free, and speech still runs entirely on your Mac.

### New design

- One sidebar with six places: Dashboard, Library, Inbox, Create, Voices and
  Dictation, with Settings and Help pinned at the bottom
- Hub pages with tabs, eight settings pages, and an eight-step setup you can
  skip through and run again
- Layouts reflow cleanly from the smallest window to full screen, in light and
  dark

### Listen

- Reading Mode with word-by-word highlighting, a reading ruler, and font,
  spacing and theme controls
- Audiobooks from EPUB, PDF, Word, HTML, text and web links, exported as M4B
  with chapters and cover, MP3, WAV, SRT or WebVTT
- An Inbox for saving articles to hear later
- Speak Text on Screen, Speak Clipboard, macOS Services, Shortcuts actions,
  media keys and Now Playing

### Voices

- Browse Voices, blends, designed and cloned voices, and a pronunciation
  dictionary
- Supertonic and Ming as optional engines beside the built-in Kokoro
- Speech starts about twice as fast with Kokoro and Supertonic, with even
  pauses between sentences
- Ming starts speaking in under a second and renders faster than real time
- **Buffering** shows a percentage when your Mac cannot keep up, and an idle
  speech engine frees its memory

### Create and understand

- Two-voice podcasts from any text, with an editable script
- Summaries, questions with citations, quizzes and flashcards, using an AI
  provider you connect

### Dictation

- On-device dictation into any app, with Apple, Parakeet, Bark and Bark Clean
  engines

### Integrations

- An optional local API compatible with the OpenAI speech API, plus MCP
- Audiobookshelf upload and a Chrome and Edge extension

### Fixed

- Reading Mode text no longer scrolls under the title bar, keeps one appearance
  with its title visible, and an empty window is no longer restored at launch
- Outlined buttons, chips and segmented controls no longer show stray marks at
  their ends
- The speech engine banner clears promptly when Voqora starts in the background
- Voqora says so when it cannot start audio output, instead of staying silent
- Dragging the playback slider no longer drops audio that is still arriving
- Restarting the speech service no longer freezes the window
- A new dictation engine is used only once its download has finished
- The player's keys and buttons act only on the book you are looking at
- A title you type for a new audiobook is kept, including for EPUBs that declare
  their own
- Voice cloning explains a recording it cannot read or that is too short or long
- Long documents in Chinese and Japanese split into normal pages, and amounts
  such as "CHF 5.50" keep their cents
- The browser extension reads selections inside frames, and stopping a long
  page stops the rest of it

## [2.1.15] - Internal build (unreleased) - 2026-12-09

### Changed

- Create pages scroll their header away in narrow windows, and hub tabs stay put when switching pages
- Engine install cards, voice pickers, permission rows, feedback cards and settings controls stack instead of clipping
- Toasts appear at the bottom of the window
- Copy uses one sentence case, and small buttons have larger hit areas

### Fixed

- The sidebar toggle no longer overlaps the Dashboard row, and is hidden during setup and launch
- Setup content no longer scrolls under the window buttons
- Selecting a dictation engine row no longer starts a download
- My Voices and Pronunciations show an offline state instead of an empty list

## [2.1.14] - Internal build (unreleased) - 2026-12-07

### Changed

- Voice previews no longer appear in History
- Stats show Recovered and Failed dictations as their own outcomes
- The Reading settings popover fits shorter screens

### Fixed

- A dictation that failed after hearing words now counts those words in Stats
- A dictation recovered after a crash is counted once
- Quitting stops a backend that ignores the normal shutdown signal
- A launch-at-login error stays visible instead of clearing itself
- The daily usage ping catches up days the app was closed, never days with analytics off
- Reading selected text from a frozen app no longer freezes Voqora

## [2.1.13] - Internal build (unreleased) - 2026-12-07

### Changed

- Every page fits an 800 x 600 window: page headers, settings rows, engine cards, chips and buttons wrap or stack instead of clipping
- Settings switches to an icon rail in narrow windows
- Quick actions and feedback cards keep even heights
- The Stats footer says a daily total is shared when analytics is on

### Fixed

- Dictation no longer types a phrase twice when the recognizer revises it after a pause
- Removing the selected dictation model switches dictation back to Apple
- The dictation notice can be dismissed
- Speech volume and pause length update live
- A failed engine list in setup offers Try Again instead of spinning
- A finished book leaves Up Next and keeps its Finished state
- Deleting a book clears its saved position
- A podcast brief drops a book that was deleted
- The audiobook form keeps its state when you switch tabs
- Script edits show Saved only after the file is written
- Large imports and draft saves no longer block the window
- History keeps starred items within a limit and saves on quit
- Stats are computed once per change instead of on every redraw
- Cover images that do not exist are not retried

## [2.1.12] - Internal build (unreleased) - 2026-12-07

### Fixed

- macOS 27.3: setup points to System & App Protection Override, and paste falls back to the clipboard when key events are blocked
- Stats count read-aloud you actually heard; seeking to the end no longer finishes a book
- Failed AI replies, imported history and render time no longer inflate stats
- Logs keep error causes and the previous session's frontend log
- Telemetry no longer sends the name of the app that relayed speech
- Open Voqora restores a minimised window
- About no longer says "Up to date" when the check failed
- Inbox Playing button pauses instead of restarting
- The Library offline error shows once

## [2.1.11] - Internal build (unreleased) - 2026-12-07

### Changed

- Settings has 8 pages; links to a former page scroll to its section
- Setup has 8 steps; voice and audiobook defaults share the Voice step
- Selecting a Ming voice loads Ming in the background
- Voice previews play while they render
- Engines has a Browse Voices button per engine
- One notice banner style across the app

### Fixed

- Backend errors carry a stable code; an engine worker crash returns 503
- Deleting a book mid-render no longer leaves its folder behind
- A briefly locked library database is no longer treated as corrupt
- A failed paste no longer reports "Copied"
- Failed dictations are no longer counted as cancelled
- Closing the clone sheet cancels the clone

## [2.1.10] - Internal build (unreleased) - 2026-12-03

### Fixed

- Reopening a podcast script while it renders no longer renders a duplicate
- Edit Script on a rendered podcast can be cancelled instead of locking the list
- Regenerating right after Cancel no longer gets "already writing" (429)
- Voice previews report an error when playback does not start
- An Inbox index that cannot be read is never overwritten; Try Again merges it back
- A finished audiobook leaves its progress ring immediately
- Leaving the Library mid-refresh no longer shows a false load error
- Opening another book while one is still loading now opens it
- Escape closes the Reading settings popover, not the whole Reading window
- Citations no longer jump to an earlier short line that the quote happens to contain
- An interrupted scrub no longer freezes transcript following
- Audiobook card actions are reachable with VoiceOver
- WAV export no longer blocks the main thread

## [2.1.9] - Internal build (unreleased) - 2026-12-03

### Fixed

- `VOQORA_DISABLE_TELEMETRY=1` now stops every analytics upload, not only the
  launch event and the flush timer.
- The analytics flush timer runs only while Share Usage Analytics is on, so
  the app no longer wakes every 30 seconds for people who never opted in.
- Erase Local Data no longer leaves analytics silently off until relaunch
  while the toggle still reads on.
- Closing or removing a provider while its connection check runs no longer
  saves the key afterwards and brings the provider back.
- Find Models reports why it found nothing instead of keeping the previous
  server's model list.
- Settings > Engines shows a load failure with Try Again instead of a
  loading placeholder that never ends.
- Engine download progress backs off while the engine is unreachable instead
  of retrying every second.
- Saving more than 100 scripts no longer deletes the oldest script.
- Deleting a second custom voice while the first deletion runs no longer
  drops the second request.
- `/v1/audio/speech` rejects `instructions` longer than 4,096 characters.

## [2.1.8] - Internal build (unreleased) - 2026-12-03

### Fixed

- Long text whose sentences continue in lowercase no longer stalls the
  engine while it is split (3.5 s to 10 ms for 50,000 characters).
- Removing a voice engine deletes its files off the event loop, so health
  checks keep answering and the app does not restart the engine mid-removal.
- The OpenAI-compatible speech endpoint stops generating when the client
  disconnects, freeing the voice for the next request.
- Disconnecting Audiobookshelf while a connection test runs no longer
  brings the server address back.
- Start at Login reflects approval granted in System Settings when you
  return, instead of staying off until relaunch.
- Asking for Screen Recording access registers Voqora with macOS first, so
  it appears in System Settings to switch on.
- A name without an email now asks for the email instead of reporting an
  invalid address.

### Changed

- The README lists all default shortcuts, the testing guide states the
  current suite sizes, and the benchmark script writes to the working
  directory or `VOQORA_BENCHMARK_DIR`.

## [2.1.7] - Internal build (unreleased) - 2026-12-03

### Fixed

- Launch no longer re-hashes the 600 MB bundled runtime on every cold start;
  a verified runtime is remembered with a keyed fingerprint that tampering
  or a forged record invalidates.
- Importing a book no longer stalls the engine: upload staging, fsync and
  the library size check run off the event loop.
- Assembling a finished audiobook copies audio off the event loop, checks
  for room first, and leaves no partial file when the disk fills.
- A podcast script request whose window was closed frees its generation
  slot instead of holding it until the model answers.
- The audio engine idles down after launch instead of staying active until
  the first playback.
- Audiobook progress stops reconnecting to a book that already finished,
  and keeps retrying when the engine is briefly unreachable.
- Saving a secret updates it in place instead of deleting it first.
- Erasing all data while the library refreshes no longer brings books back.
- The clipboard check for a copied passage runs only while the speech model
  is not yet loaded.
- An unreadable dictation history is kept aside instead of overwritten.
- Parakeet recovers a pause segment it failed to decode in the final pass.
- Apple dictation reports microphone audio it cannot convert instead of
  recording silence.
- Tests no longer leave a preferences file behind per run.
- Dictation no longer ends sentences at thinking pauses. Apple's on-device
  recognizer puts a full stop and a capital at every pause ("we should.
  Probably move the launch"); stops after words that cannot end a sentence
  ("because.", "the team needs. A little") are now removed, inside one
  result and across pauses, while real sentence ends, questions and names
  are kept. English only; other languages are left as recognized.
- Fillers (um, uh, hmm) and accidental repeats ("I I think", "the the")
  are removed from pasted dictation, with capitals repaired.
- Parakeet dictation decodes the whole utterance once more at the end
  instead of stitching separately decoded pause segments, so words cut at
  a pause are recognized with their context.
- Apple dictation no longer asks for fast, less accurate results.

### Changed

- The dictation overlay is a compact pill at the bottom center of the
  screen with cancel and finish buttons, a live waveform, an elapsed timer,
  a one-line live preview, and a finishing state.

## [2.1.6] - Internal build (unreleased) - 2026-11-22

### Fixed

- Legacy dictation no longer keeps the recognizer alive through a retain
  cycle until each recognition task ends.
- Usage and metrics models are plain value types again rather than
  main-actor isolated, so background metrics code no longer crosses actors
  to add up counters; the Release build drops from 27 compiler concurrency
  warnings to 2 (both in App Intents, kept deliberately).
- The metrics flush timer hops to the main actor explicitly.

## [2.1.5] - Internal build (unreleased) - 2026-11-22

### Fixed

- The speech engine now starts at launch instead of when the main window
  first appears. Login-item and hidden-from-Dock launches that never showed
  the window left every shortcut failing with "could not reach the local
  speech engine" until the window was opened.
- A damaged audiobook library database (for example after a hard reboot or
  power loss) no longer breaks the library permanently. The damaged file is
  kept aside, every readable book is recovered, and the library keeps
  working.

### Changed

- The full lint gate (ruff, black, SwiftLint --strict, SwiftFormat) passes.

## [2.1.4] - Internal build (unreleased) - 2026-11-22

### Fixed

- Live dictation no longer pastes the whole transcript a second time when a
  pause is healed after a word like "and" (a regression in 2.1.3).
- Long passages with no punctuation (tables of contents, lists flattened into
  one line, number-heavy sentences) are no longer dropped as silence; whole
  audiobook pages could come out blank.
- A full stop after an abbreviation no longer splits a sentence: "See Fig. 3",
  "pp. 12-14", "No. 5", "5 p.m. tomorrow" and "Apple Inc. announced" are read
  as one sentence, with the abbreviation expanded.
- Emoji are skipped instead of read aloud by name.
- Money reads naturally: "$10-$20" is "ten to twenty dollars", "$0.002" keeps
  its value, "-$45" is "negative forty-five dollars", and ₹, ₩, ₽, ₪, CAD $,
  US$, C$, A$, JPY, CHF and CNY amounts are spoken, including Indian digit
  grouping ("₹1,04,000").
- Fractions ("two fifths", "seven eighths"), ratings ("four out of five"), IP
  addresses ("one nine two dot one six eight..."), versions ("version two point
  four point one"), durations ("one hour, twenty-three minutes...") and early
  years ("in ten sixty-six") are read the way a person says them.
- "Lake Dr." is "Lake Drive", "Mr. and Mrs." keeps both titles, and an
  abbreviation that ends a sentence keeps the sentence's falling intonation.
- Common mispronunciations fixed: CLI, AWS, IDE, UX, IoT, ONNX, SaaS, plural
  initialisms ("CPUs", "IDs"), "pencil lead", "please excuse me" and "I read
  it yesterday".
- Pausing, then connecting or disconnecting AirPods, no longer skips audio on
  resume.
- Paste and copy shortcuts work on Dvorak, Workman and other keyboard layouts.
- A speech engine failure partway through is reported instead of ending as if
  the sentence were complete; audio already received still plays out.
- Quitting during a Ming engine install no longer leaves a download running in
  the background.
- The sleep-timer fade still pauses if the volume is changed during the fade.
- A scrub cancelled mid-drag no longer silences all later speech.
- Lower idle energy: login-item launches poll at the background rate, the
  offline heartbeat backs off, and the clipboard is checked only when it
  changes.
- The backend relaunch integrity check no longer runs on the main thread.

### Security and privacy

- Child processes no longer inherit the IPC token or the IPC socket.
- Dictation debug traces never record partial transcripts unless text capture
  is on.
- Caller-supplied correlation IDs are validated before they reach the logs.

## [2.1.3] - 2026-11-13

### Fixed

- Dictation no longer puts a full stop at every pause: the app waits 1.5 seconds
  before splitting, and rejoins sentences that a pause cut after words like
  "and" or "but".
- Dictation drops a lone "okay" or "yeah" that the model adds over a breath or
  room noise.
- AI tidy now repairs pause full stops, adds question marks and writes
  spelled-out letters as one acronym.

## [2.1.2] - 2026-11-13

### Changed

- Read-aloud now speaks whole sentences instead of restarting the voice every
  five words, so intonation flows naturally. Long text still starts quickly.
- Pauses follow punctuation: commas are a short breath, ellipses and dashes
  hang longer, and one- or two-word replies get a shorter gap.
- Written forms are spoken the way people say them before synthesis: money such
  as $1,253.50, dates, times and ranges, phone numbers, units, abbreviations
  like Dr. and St., roman numerals, years, web addresses and more.
- Stats is redesigned around Voqora's products. Tiles across the top switch
  between Overview, Read Aloud (text to speech), Dictation (speech to text),
  Audiobooks, Podcasts and AI, each with its own color and its own numbers.
- Each product page has a short summary and one explorer card you switch
  between views, so the charts no longer stack into a long page.
- Read-aloud time and audiobook listening are now counted separately, including
  their time-of-day charts. Days recorded before this update split that chart
  by each product's share of the day, so older patterns are estimates.
- Stats now counts the words sent to and returned by your AI provider. Only the
  counts are stored, never the text.

### Fixed

- Dictation on Macs without SpeechAnalyzer keeps listening through a run of
  recognition errors, retrying with growing pauses instead of ending the
  session after three quick failures.
- A faster AI response or fewer cancelled dictations no longer shows as a
  warning in Stats.
- Voqora no longer crashes at launch when built with Xcode 27.2 on macOS 27.2.
- The speech engine gets three minutes to start before Voqora treats it as
  stuck, so slower Macs no longer restart it over and over on first launch.
- A speech engine that keeps failing now retries less often, and the log from
  the previous attempt is kept and included when you export logs.
- A microphone that changes format while dictation starts, such as a Bluetooth
  headset, now shows an error instead of crashing Voqora.
- Dictation stops with an error instead of restarting forever when an audio
  device keeps changing.
- Dictation now hears a microphone on any input of a multichannel audio
  interface, instead of only the first input.
- A local speech model that fails to load now tells you to reinstall it or
  switch to Apple, instead of asking you to try again later.
- Voqora checks for free disk space before unpacking its speech engine, and
  cleans up an unpack that was interrupted.
- The speech engine now unpacks correctly on accounts with a restrictive umask.
- **Start at Login** shows why it couldn't turn on instead of looking enabled.
- Starting dictation no longer freezes the app while a slow Bluetooth microphone
  wakes up.
- Opening Voqora while an earlier copy is frozen now offers to force quit it,
  instead of appearing to do nothing.
- Ming warns before its download on Macs with less than 16 GB of memory.
- Stats product colors stay the same whichever accent you pick, and were checked
  for color-blind readers in light and dark mode.

## [2.1.1]

### Fixed

- Dictation with a local engine no longer looks stuck after an app update.
  Voqora loads the model when it opens, and if you dictate before macOS has
  finished preparing it, the microphone records right away and your words
  appear once the model is ready.
- The dictation panel only says "Start speaking" once the microphone is on.
- Picking a local engine that isn't installed yet now says so instead of
  quietly switching to Apple and asking for Speech Recognition access.
- A model that fails to load shows **Repair**, which checks every file and
  downloads only damaged ones. Parakeet no longer re-downloads on its own.
- Only the engine you selected stays loaded in memory.
- Parakeet download progress no longer stalls at 50% while the model compiles.
- A failed download can be removed, so partial files don't stay on disk.
- When a dictation ends on its own after a pause, the paste is reported
  correctly and your previous clipboard is restored.
- A microphone that drops mid-dictation keeps the speech already captured.
- Microphone problems with a local engine are reported as microphone problems,
  not as a broken model.
- The dictation panel no longer disappears when you start dictating right after
  pasting the last transcript.
- With live insertion, switching apps before you stop copies the whole
  transcript, not just the last part.
- Bark Clean is marked Recommended only when your dictation language is
  English.

## [2.1.0]

### New

- Dictation: two new on-device engines, Bark and Bark Clean (Underdog Bark 3.0 by
  Conway Research). Bark is the most accurate engine on conversational speech and
  meetings; Bark Clean also leaves out "um", "uh", false starts and repeats, so
  dictated text reads cleanly without Tidy with AI. Both are English only and
  download once (about 440 MB for Bark, 450 MB for Bark Clean), with every file checked against a pinned
  SHA-256.
- Dictation engine picker in onboarding and at the top of Settings -> Dictation,
  with download, progress and remove for each local engine.

## [2.0.0]

### New

- Voices: a new sidebar section with the Voice Catalog of all 28 voices and
  their samples, My Voices for blending two to four voices into your own, and
  a Pronunciations dictionary with search, a Test field, JSON import and
  export, and per-book entries from the player's More menu. Your voices appear
  in every voice picker under My Voices.
- Pause Length in Preferences -> Speech and in the New Audiobook sheet makes
  pauses between sentences shorter or longer, from 0.5x to 2x.
- AI reading tools: the audiobook player has an Assistant panel next to
  Transcript and Sections. Summarize the book (short, medium, or detailed, in
  any app language), ask questions with citations that jump to the passage,
  take a multiple choice quiz, or study flip-card flashcards. Results can be
  copied or spoken aloud. Two new shortcuts, Summarize Selection and Speak and
  Translate Selection and Speak, work in any app; assign them in Preferences ->
  Shortcuts and choose the translation language in Preferences -> AI. They use
  the AI provider you connected.
- Studio: turn a Library item or pasted text into a podcast. Pick Deep Dive,
  Brief, Debate, or Lecture, a length from 2 to 30 minutes, the language, and
  one or two hosts with their own voices. Your AI provider writes the script,
  you edit every turn, and Voqora renders it on your Mac. Podcasts appear in
  the Library with a Podcast badge and a transcript that names each speaker.
  You can also write a script for up to four voices yourself with New Blank
  Script.
- Dictation: press `Control + Option + Space` in any app, speak, and press it
  again (or pause for two seconds). Voqora transcribes on your Mac, pastes the
  text where your cursor is, and puts your clipboard back. Choose the language,
  paste or copy only, and the auto-stop pause on the new Dictation page, where
  your last 200 transcripts are kept. Audio is sent to Apple only if you allow
  server recognition for a language without on-device support.
- Other apps and AI agents can use Voqora's voices through an optional local
  API. It is off until you turn it on, listens only on this Mac, and needs the
  key you set. It speaks the OpenAI speech API, can ask Voqora to read text
  aloud, and includes an MCP server with speak, stop, and list voices tools.
- Voqora for Chrome and Edge: a browser extension in `extensions/chromium`
  reads the selection or the main text of a page aloud through Voqora, from
  the right-click menu, its toolbar button, or `Option + Shift + R` (stop with
  `Option + Shift + S`). It talks only to the local API on your Mac.
- Preferences -> Integrations turns the local API on and off, sets its port,
  and creates, shows, copies, or replaces its key in your Keychain. It shows
  ready-to-copy setup for OpenAI-compatible clients, Claude Code, and other
  MCP clients. Speech those tools request plays through Voqora with your
  current voice, and a short note names the app that asked when it says so.
- Upload to Audiobookshelf: connect your server and pick a library in
  Preferences -> Integrations, then choose Upload to Audiobookshelf from a
  finished book's Export menu. Voqora makes the M4B and uploads it with
  progress. The API token stays in your Keychain.
- AI cleanup works with ten providers: OpenAI, Anthropic, xAI, Groq, Cerebras,
  Google Gemini, OpenRouter, Ollama, LM Studio, and Custom (any
  OpenAI-compatible server). Connect them in Preferences -> AI or
  during setup. Voqora checks each connection before saving it. Existing
  Gemini keys move to Google automatically.
- Keys are stored in your macOS login Keychain, one per provider. They go only
  to the Voqora service on your Mac, with each request, and from there to the
  provider you connected. Ollama and LM Studio keep page text on your Mac.
- Preferences -> AI has a "Used for audiobooks" chooser, and the New
  Audiobook sheet has a provider menu. Removing a provider asks first and says
  what will happen to audiobooks that use it.
- When cleanup fails, the book shows the reason. Choose Fix Provider to correct
  the key or model, then Resume, or choose Finish Without AI to narrate the
  remaining pages from local text.
- Custom servers need https when an API key is set, unless the server is on
  this computer. Custom servers on your own computer or local network are
  priced as free.
- Hide from Dock & App Switcher in Preferences -> General keeps Voqora in the
  menu bar only.
- Turning off Share Usage Analytics now asks you to confirm.
- Stats page in the sidebar: listening time, voices, streaks, and library
  totals. Stats are kept only on your Mac, never sent, and can be reset from
  the page. Erase All Local Data clears them too.
- 28 voices in eight languages: English (US and UK), Spanish, French, Italian,
  Portuguese (Brazil), Hindi, and Mandarin (beta). Voices are grouped by
  language in the picker, and you can play a short sample of each.
- Auto-detect Language in Preferences switches to a voice in the text's
  language when it differs from your voice's language.
- Drop several files on Library at once to add them together.
- Chapter lists come from Word and Markdown headings and from PDF outlines.
  Documents without headings get "Part N" sections.
- Media keys, AirPods and headphone controls, and Control Center now play,
  pause, skip 15 seconds, and jump between sentences or chapters. Now Playing
  shows the book, chapter, and cover. Turn this off with "Respond to media
  keys" in Preferences -> Shortcuts. Playback pauses when headphones
  disconnect.
- More ways to start speech: press `Command + Shift + 8` and drag over any
  part of the screen to hear the text in it, assign a shortcut to Speak
  Clipboard, use Speak with Voqora or Add to Voqora Library from the Services
  menu, and run Speak Text, Speak Clipboard, Pause or Resume Speech, and Stop
  Speech from the Shortcuts app.
- Reading Mode opens the current transcript in its own window with large,
  adjustable text, Paper, Sepia, Dark, and High Contrast themes, soft tints,
  and a reading ruler that dims everything but the sentence being read. Open
  it from the player or the menu bar, and set it up in Preferences -> Reading.
- Export a finished audiobook as an M4B file with chapters, cover art, title,
  and narrator, ready for Apple Books and other audiobook players. Choose
  Export from the book's right-click menu or the player. WAV export is still
  there, and Preferences -> Audiobooks sets the M4B quality.
- Library imports EPUB books and HTML pages. EPUB chapters come from the
  book's table of contents, and the title, author, and cover come from the
  book itself. DRM-protected EPUBs are refused with a clear message.
- Voice blends: mix two to four voices into a named custom voice and use it
  anywhere you pick a voice, including audiobooks.
- Pronunciation dictionary: tell Voqora how to say a word, for all reading or
  for one audiobook. Transcripts keep the original words.
- Pause length setting for reading and audiobooks makes the breaks between
  phrases shorter or longer.
- The speech server can export a finished audiobook as SRT or WebVTT
  subtitles, as an MP3 (64 to 192 kbps), and as a chapter list for M4B files.
  It can also convert a single WAV clip to MP3.
- Transcripts can include estimated per-word timings.
- Add from URL in the Library (`Command + Shift + U`): paste a link to an
  article or a PDF and Voqora turns it into an audiobook with the same voice,
  speed, estimate, and cleanup choices as a file. Blocked, paywalled, and
  unreadable pages are refused with a clear reason.
- The Library's open panel and drag and drop accept EPUB and HTML files, and
  book cards and the player show the author. Search matches authors too.
- Export a finished audiobook as MP3, with the quality set in Preferences ->
  Audiobooks, or as SRT or WebVTT subtitles. M4B chapters now start exactly
  where each chapter's narration starts.
- Reading Mode marks each word as an audiobook reads it when Word-by-Word
  Emphasis is on.
- AI reading tools use the provider you connected to summarize, translate,
  answer questions about a book with page citations, and make quizzes and
  flashcards. Each result shows its token count and estimated cost.
- Read web articles: paste a link to hear the article without menus, ads, or
  cookie banners, or add it to Library as an audiobook with its headings as
  sections. Links to PDFs are added like a PDF file. Voqora only opens public
  websites and tells you when a page is paywalled, too large, or not readable.
- AI podcasts: turn a document or pasted text into a deep dive, brief, debate
  or lecture with one or two hosts, then listen to it in Library. You can also
  write your own script for up to four voices. Podcasts show who is speaking
  in the transcript and can be cancelled and resumed like audiobooks.
- Inbox in the sidebar saves articles to listen to later. Paste or drop a link
  or a .webloc file, or choose Save to Voqora Inbox from the Services menu.
  Listen now, make an audiobook, filter by Unread or Archived, and see how long
  each article takes at your speed. Up to 500 articles stay on this Mac.

### Changed

- British voices now use British English pronunciation.
- The cleanup tiles on the New Audiobook sheet read "Cleanup Tokens" and
  "Cleanup Cost" instead of naming Gemini.

### Fixed

- Scanned pages inside text PDFs are now read with OCR instead of being
  skipped.
- Chapter lists from Word, Markdown, and PDF headings no longer repeat
  sections.
- Blank pages are skipped instead of sent to OCR.
- Leftover temporary files from an interrupted run are removed at launch.
- Files that contain only whitespace are rejected with a clear message, and
  cancelling an upload no longer races with the next one.

### Privacy

- Usage analytics are now off until you turn them on in Preferences.
- Name and email in setup are optional; leave both blank to skip.
- New Privacy Policy, Terms of Use, and Security Policy.

### Licensing

- The local speech server is now licensed GPL-3.0-or-later because it bundles
  GPL speech components. The app keeps its PolyForm Noncommercial license.
  Third-party notices now credit those projects and explain where to get the
  source.

## [1.2.6] - 2026-10-12

### Fixed

- Narration no longer pauses or starts a new transcript line after
  abbreviations such as "Dr." and "Mr.", or splits a sentence that ends in a
  closing quote or bracket.
- Text and Markdown books keep their structure when read aloud: bold or
  all-caps title lines, wrapped list items, definition lists, image captions,
  line breaks, and Word tables with their headers. Bare links are read as
  their site name.
- Covers for text, Markdown, and Word books wrap long titles and use a bold
  title face. Older covers are redrawn the next time they are shown.
- Book and section titles show underscores as spaces.
- Progress captions no longer read "page 0", and narration shows its page
  count as soon as it starts.
- Headings in the transcript are larger than the text around them.
- Seeking, stopping, and changes to the audio output no longer replay earlier
  audio or cut off the end of a clip, and the playback position no longer runs
  ahead when audio is still being generated.
- Volume above 100% no longer clips.
- The audio engine stops after 30 seconds of being paused, so it uses less
  energy while idle.
- The speed menu and the [ and ] keys show and change the speed you hear for
  selected-text speech.
- With Music Ducking on and no music app running, Voqora checks for one at
  most every 10 seconds.

## [1.2.5] - 2026-10-06

### New

- Share Usage Analytics switch in Preferences -> General.
- Privacy Policy link in setup and About.

### Fixed

- Adding a PDF while another book was being narrated could reject a valid
  PDF as unreadable, or fail the book in progress.
- A plain text file with no blank lines became a single huge page, which
  could stall narration for hours and use many gigabytes of memory. Long
  paragraphs are now split into normal pages.
- Text with many unmatched square brackets could freeze the speech engine,
  and the frozen book resumed and froze it again after every restart.
- Restarting Voqora during narration of a Gemini-cleaned book replaced its
  chapters with a single section.
- Speech volume was applied twice, so 50% sounded like 25%.
- The "Voqora is speaking" notification showed the selected text.
- Closing the window during first launch left the shortcut unable to speak
  until the window was reopened.
- Books longer than the 24-hour limit failed only after narration finished;
  narration now stops with a clear message, and also stops before the disk
  fills up.
- Deleting a book while its chapters were being detected could leave its
  files behind.
- Voqora checks GitHub for updates at most every six hours at launch, and
  backs off when the analytics server is unavailable.
- Downloaded audiobook audio is cached for the two most recent books instead
  of every book ever played.
- The Vault keeps your starred entries plus the 500 most recent, and a damaged
  history file is set aside instead of being overwritten.
- A failed text grab no longer leaves the selection on your clipboard when
  the app copies late.
- Error messages show your current Speak Selection shortcut.

### Security

- The in-app installer only accepts DMGs from Voqora's own GitHub releases.
- Stricter limits on Word documents and upload sizes, checked before the file
  is read.
- The bundled speech engine's integrity cache detects files rewritten in
  place, and a stuck engine is force-stopped on restart.

## [1.2.4] - 2026-10-04

### Player and transcript

- New transcript view: the line being read is highlighted and kept in view,
  lines fade and blur with distance, and clicking any line plays from there.
  Scrolling pauses follow mode; it resumes after a few seconds or from
  Current Line.
- New audiobooks record exact per-sentence timings during narration, and the
  current line fills word by word. Pages narrated before this change are
  timed from the pauses in their audio the first time the transcript opens.
- Clicking a sentence in selected-text speech starts at that sentence. Its
  timing comes from the pauses in the generated audio instead of an estimate.
- The player shows artwork and controls beside the transcript, and stacks
  them in narrow windows. Scrubbing previews the transcript position.
- Now Playing shows the audiobook player whenever an audiobook is active,
  and shows the spoken text for selected-text speech.

### Fixed

- Pausing and resuming doubled the elapsed time, so the position, the saved
  resume point, and the transcript highlight all drifted.
- Scrubbing and skipping from Now Playing did nothing during audiobooks.
- Clicking the mini player did not open the playing audiobook.
- After a seek, the transcript highlight and auto-scroll could stop updating.
- Playing again after a book or clip finished was silent.
- The resume point is saved every few seconds instead of only on pause or stop.
- Retrying a finished book kept playing the old cached audio.
- PDF text extraction dropped spaces between words on many papers.
- The selected-text mini player showed the previous clip's text.
- After opening an audiobook, choosing The Vault, Preferences, or About left
  the player on screen.
- Pages narrated with local cleanup were shown dimmed as "Not narrated", so
  the highlighted line disappeared after scrubbing into them.
- Local cleanup read PDF tables, figure labels, page numbers, and reference
  lists aloud. It now skips them and keeps headings as their own lines.
  Retry Failed Pages re-reads those pages from the PDF.
- Changing playback speed also changed the narration speed of the next book,
  so new books played back faster twice over.
- A book waiting for cost approval stayed stuck on its progress caption.
- Stopping selected-text speech and pressing Play resumed mid-clip.
- A Gemini capacity rejection kept its budget reservation, so later pages hit
  the cost cap early.
- Opening the player near the end of a paper could freeze the app with the
  CPU pinned, while the transcript scrolled to the current line.
- Local cleanup read figure axis labels aloud before captions, such as
  "Input-Input Layer5".
- Right after launch, Now Playing said the speech engine was unavailable
  while it was still starting.
- The Vault saved the cleaned-up text (numbers spelled out, lines joined)
  instead of what you selected, and repeated clips piled up as duplicates.
- About one in four clicks on a transcript line was ignored while the
  transcript was scrolling to the current line.
- The Play button on a Vault entry opened the entry instead of playing it.
- The End of Section sleep timer counted down while paused and drifted at
  any speed other than 1x. It now follows the playback position, and every
  sleep timer fades out and pauses instead of closing the book.
- A page that Gemini stopped partway through (token limit or recitation
  filter) was narrated with the rest of the page missing. The page now falls
  back to local cleanup and is marked for retry.
- Books narrated without Gemini reported a Gemini cost when they finished.
- Preferences always offered to download the latest release, even when this
  build was newer. It now shows Check for Updates unless an update exists,
  and says so when the check fails. The menu bar's Check for Updates no
  longer stays disabled.
- Text, Markdown, and Word documents get a cover that shows their title and
  opening text instead of a blank placeholder.
- Deleting the last-played book hid Continue Listening even when another
  book had saved progress.
- A finished book read "0 sec left" in the library; it now reads Finished.
- The Clean Up with Gemini option was scrolled out of sight in the New
  Audiobook sheet. It is now a switch pinned above Create Audiobook, with an
  Add Key button when no Gemini key is saved.
- Preferences could show a Gemini key as verified even when saving it to the
  Keychain failed, leaving Gemini cleanup unavailable. Saving is now checked.
- A book that is finishing up read "Narrating page 11 of 11" at 100%; it now
  reads "Finishing up…". An uploaded book that was never started reads "Not
  started" instead of "Waiting…" and no longer polls for progress.
- After an update, the Clean Up with Gemini switch could stay hidden until
  macOS granted the new build access to the saved key. Voqora now checks
  that a key is saved without reading it, and reads it only when needed.

### Player and library

- Selected-text speech uses the same player as audiobooks: artwork, scrubber,
  transport, volume, and the transcript side by side.
- Papers without detected chapters get sections from their headings, used by
  the Sections list, the scrubber markers, and Previous/Next Section.
- The library loads at launch, so Continue Listening appears right away, and
  Nothing Playing offers to resume the last book.
- The mini player no longer covers the bottom of the page it sits on.
- Delete All Audiobooks moved from the toolbar into the View Options menu.
- The Vault shows voice names, plays an item on double-click, and uses
  consistent labels.
- Both players have a speed menu. In selected-text speech it changes the
  clip that is playing and sets the speed for the next one.
- Nothing Playing explains both features, with Hear a Sample and Add a
  Document buttons. Onboarding introduces audiobooks and ends with a sample.
- Hovering or dragging the scrubber previews the time and chapter under the
  pointer. While selected text is still being generated, the scrubber shows
  how much is ready and doesn't seek past it.
- Library cards show listening progress, time left, and how many pages need
  a retry.
- Preferences start with Speech and Shortcuts; theme and fonts moved into
  Appearance, and updates and data each have their own section.

## [1.2.3] - 2026-09-27

### Onboarding

- Name and email are required during onboarding. Analytics is always on.
- New Customize step for accent color and app icon.

### Fixed — audio

- Narration could turn thin and robotic after the audio output device or its
  format changed — plugging in headphones, connecting to a display, a screen
  share taking the device — and stayed that way until Voqora was relaunched.
  The audio graph is now rebuilt when the output format actually moves.
- Opening Voqora a second time (or launching a local build beside the
  installed copy) started a second speech backend, so two copies of the model
  ran at once and both answered the same keyboard shortcut. A second copy now
  activates the running one and exits.

### Fixed — launch reliability

- Voqora could fail to launch entirely on some Macs, due to a code-signing
  conflict between the Hardened Runtime and the bundled Sparkle updater
  framework. Launching now succeeds consistently.
- A bundled-runtime integrity check could falsely report a healthy install as
  corrupted, causing a working copy of Voqora to refuse to start until it was
  reinstalled. The check now correctly recognizes an intact install.
- The local speech backend could fail to start on launch due to how its
  listening socket was handed off internally, leaving Voqora's window open
  with no working narration.
- Voqora could freeze completely on launch, before its window ever appeared,
  while silently reapplying a previously chosen app icon — with no error and
  no way to recover except a force-quit. The app-icon preference is now
  applied without touching the app's own signed files, so it can neither
  hang nor conflict with the app's code signature.
- A first launch on some machines could fail during voice setup because a
  very long install path silently truncated internally, causing the speech
  engine to look for its voice data in the wrong place. Voqora now detects
  and works around this automatically.

### Fixed — playback and navigation

- Switching tabs while the full audiobook player was open could leave
  navigation stuck showing the audiobook player no matter which tab was
  selected afterward.
- Opening the Now Playing view while an audiobook was playing could show two
  overlapping playback surfaces at once.
- Stopping an audiobook from its mini player could leave a stale, unrelated
  "Paused" indicator showing on other tabs afterward.
- A brief, incorrect mini-player flash could appear for a fraction of a
  second when leaving the full audiobook player from certain tabs.
- Fixed a layout bug in the audiobook player where the scrub bar, sleep-timer
  button, and export button could visually overlap.

### Fixed — preferences and appearance

- The speech-speed and volume sliders now move in steady 0.05 steps, and the
  speed reading shows two decimals, so the value shown is the value set.
- Accent-filled buttons — the Accessibility banner's **Open Settings**, and
  the library's **Choose a File** and **Try Again** — now use the app's own
  button styles. Their labels previously rendered white on the coloured fill,
  which measures around 2.1:1 against every accent in dark mode and 2.6:1 on
  the red fill; the app's own ink measures at least 7:1.
- The accent color chosen in Preferences applies consistently everywhere it
  should, including a permissions banner that previously always showed a
  fixed color regardless of the chosen accent.
- Several controls throughout the app now have proper VoiceOver labels.
- Turning on Music Ducking without Spotify installed prompted macOS to ask
  "Where is Spotify?" on every spoken utterance. Ducking now only ever
  touches an app that is actually installed.

### Improved

- App launch is meaningfully faster: redundant verification of the bundled
  runtime has been eliminated, and the remaining check now runs off the main
  thread, so Voqora's window and controls stay responsive during startup.
- The app no longer re-verifies its own bundled runtime every few seconds
  while waiting for the local speech backend to come up, which could make
  the whole app feel sluggish if the backend was slow to start.
- Exported diagnostics name the request route again instead of hiding it, so
  a support log is actually diagnosable. Document content, file paths, and
  credentials stay redacted.
- Starting Voqora no longer replaces the diagnostic log file on disk, so a
  log being watched or collected stays readable across a restart.

### Security and release hardening

- The desktop app and bundled local backend now use a fresh, authenticated
  private connection for every launch. A process that merely occupies a known
  localhost port can no longer impersonate Voqora's speech service.
- The packaged local inference runtime is now sealed by a deterministic
  manifest. Voqora validates the bundled archive before extraction and checks
  every extracted runtime file, hash, mode, and path before it can run.
- Release builds keep hardened-runtime library validation enabled. The release
  preflight now rejects missing or mismatched backend integrity manifests in
  both the source tree and the mounted DMG.
- Document imports now stream to a staged file and enforce content-based file
  checks plus page, archive, expansion, raster, duration, library-size, and
  free-disk limits. Unsafe or incomplete imports are removed rather than
  becoming partial library entries.
- Exportable diagnostics redact document content, file paths, provider errors,
  credentials, and local transport secrets. Source documents remain on this
  Mac until their audiobook is deleted; the library also has an explicit
  delete-all control with a clear scope.

### Release and permissions

- Releases can no longer be built without a real signing certificate. An
  ad-hoc signature changes the app's identity on every build, which made
  macOS silently drop the Accessibility permission on each update while
  System Settings still showed the toggle switched on. The release check now
  refuses such a build outright.

### Audiobooks and interaction

- Repeated starts for the same book are rejected instead of creating duplicate
  processing jobs or duplicate provider work.
- Gemini cleanup no longer silently escalates from Flex to a higher-priced
  tier. The app discloses a conservative per-book cost envelope and reserves
  cleanup capacity before concurrent work begins. If Flex capacity would
  require Standard-tier work beyond the selected cap, the book pauses for an
  explicit new-cap approval or a finish-locally choice; it never spends first
  and asks later.
- Preferences now offers an intentional **Erase all local Voqora data** flow.
  It stops active work, deletes every local book and source artifact, history,
  settings, caches, local telemetry/email outbox, identifiers, and Gemini
  credentials, then quits. It does not make an unrequested remote deletion.
- Completed audiobooks can be exported through a normal Save panel from the
  validated on-disk WAV; this is separate from the short-clip export action.
- Music ducking is opt-in for new installs, restores each affected player's
  exact prior volume, and reports automation permission failures.
- A focused text editor keeps normal editing-shortcut precedence over Voqora's
  global actions.

## [1.2.2] - 2026-09-10

### Fixed — narration no longer reads formatting aloud

- Audiobooks and the Speak Selection shortcut could read formatting symbols
  out loud — a heading narrated as "hash hash hash", bold text as "asterisk",
  a table as a run of "pipe". This affected any Markdown source, and could
  appear partway through a book that had otherwise narrated correctly.

  The cause was a timeout: v1.2.1 moved AI text cleanup to Google's slower
  "Flex" tier without extending how long the app waits for it, so cleanup
  routinely timed out and fell back to narrating the raw source. Two related
  problems made it stick — the pages affected were the only ones the "Retry
  failed pages" button could not see, so retrying changed nothing, and only
  some of the cleanup paths stripped formatting at all.

  Cleaning now happens in one place that every path goes through, so no
  failure can bypass it, and it is checked automatically before any text is
  narrated.

- Text could be silently deleted from a narration. A sentence containing "<"
  or ">" (an inequality, a generic type) lost everything between them — "If
  x < y then swap them. Otherwise if a > b, stop." was narrated as "If x b,
  stop." Identifiers like `get_user_name` were narrated as "getusername", and
  multiplication signs were dropped from "5 * 3". A fenced code block split
  across a page boundary destroyed prose on both sides of the split.

- Chapter titles in the Sections list showed raw formatting, e.g.
  "**Chapter _One_**".

- Scanned-page OCR had no instruction to remove formatting at all.

- An invalid Gemini API key could be misreported as a temporary error, so the
  app silently degraded every page instead of telling you to fix the key.

### Improved — transcripts are formatted properly

- Bulleted and numbered lists render as separate items instead of collapsing
  into one dense paragraph, and table rows appear one per line. Headings are
  now visibly headings rather than the same size as body text. Text wrapped
  mid-sentence by the source document is rejoined instead of breaking.

- Both AI cleanup prompts were rewritten to produce a properly structured
  narration script.

### Fixed — playback and library

- The transcript now scrolls to follow the sentence being narrated. It
  previously only scrolled once per page — every two to three minutes — so
  the highlighted sentence drifted off screen and stayed there. Scrolling
  manually pauses the follow for twelve seconds, then resumes.

- The sleep timer no longer loses your place. When it fired it skipped saving
  your position and left the player in a state where pressing play showed
  progress but produced no sound.

- A text-to-speech engine crash no longer interferes with audiobook playback,
  which is unrelated to it.

- The library now updates while a book is generating. Previously a single
  book in progress froze the whole library: newly added books did not appear,
  deletions did not apply, and a book left in a stale state stayed unopenable
  until the app was restarted.

- The transcript panel updates as pages are generated instead of freezing at
  whatever had loaded when it opened.

- Starting the same audiobook twice in quick succession no longer queues it
  twice.

- An invalid narration voice, speed, or engine is now rejected when the book
  is added, instead of producing a book full of silence later.

- The Save Clip button no longer appears for audiobooks, where it could only
  fail.

### Privacy

- Diagnostic logs no longer include fragments of the text you asked Voqora to
  speak.

## [1.2.1] - 2026-09-10

### Fixed

- Audiobook creation (text cleaning, OCR, and chapter detection) could fail
  outright for some Gemini API keys, because the app was still requesting a
  model Google had discontinued for new accounts. Switched to Google's
  current Gemini Flash model.

### Reliability & cost

- Gemini processing now runs on Google's lower-cost "Flex" inference tier by
  default, cutting the AI-processing cost of building an audiobook by up to
  50%. If that tier is temporarily overloaded, the app automatically retries
  and falls back to full-price processing rather than stalling or failing —
  checking your API key in Preferences always uses the reliable tier so it
  stays fast.

## [1.2.0] - 2026-09-09

### Redesign

- Voqora has a new look throughout, matching the warm, minimal
  "Anthropic/Claude" design language: a new default accent color (a warm
  clay/orange, replacing the previous teal), a new minimalist wave app
  icon in two variants — pick your favorite in Preferences → App Icon,
  and it updates the Dock and Finder icon immediately — and Google Sans
  as the new default typeface. Every screen was restyled: the dashboard,
  audiobook library and player, history, and settings.
- Added a proper About screen (Preferences' neighbor in the sidebar):
  version and build number, developer credits and links with room to
  read them, and an explicit "Check for Updates" button that didn't
  exist anywhere in the app before now. It opens automatically right
  after first-run setup finishes, and again after any future update.
- Removed the audiobook player's colored ambient background glow — a
  leftover from before this redesign that no longer matched the rest of
  the app.
- The first-run setup wizard now matches the rest of the redesign too:
  its progress bar and icons use your actual accent color instead of
  the old teal, and its text uses whichever typeface you've chosen in
  Preferences instead of always falling back to the system font.

### Fixed

- Playback could get stuck reporting "Speaking" indefinitely, with the
  time display climbing past its actual length with nothing audible
  playing. Could be triggered by an audio-device change mid-playback
  (Bluetooth connecting/disconnecting, a screen share starting, AirPods
  switching), and separately, more commonly, by scrubbing the progress
  bar or using the ±10 second skip buttons — either could leave playback
  silently stuck until forced to stop.
- If you'd already granted (or explicitly declined) permission to read
  selected text, the app no longer force-opens System Settings on every
  single launch — that's now a quiet, in-app indicator instead of an
  unprompted interruption you have to dismiss every time.
- If notifications were denied at the OS level, the setup wizard's
  "Allow notifications" button now takes you to System Settings to fix
  it, instead of silently doing nothing (macOS itself never re-prompts
  after a denial).
- A redundant Keychain read during startup could, in rare cases (a
  locked or out-of-sync login keychain, an iCloud Keychain resync),
  leave the whole app hanging before a window ever appeared. That read
  now happens in the background and can never block startup.

### Installer

- The DMG installer's background artwork now matches the app's own new
  look instead of the previous cyan/purple theme.

## [1.1.3] - 2026-09-06

### Performance

- Fixed a regression that made the "speak selected text" shortcut take
  3-4 seconds instead of well under a second, and made the backend burn
  CPU on every use. A privacy fix in 1.1.1 had removed the mechanism that
  kept the speech engine warm ahead of time, so almost every use paid a
  full cold-start reload. Restored a warm-ahead-of-time trigger that
  still never reads clipboard content — it only notices *that* something
  was copied, the same privacy guarantee as before, just fixed to
  actually keep the engine warm for real usage.
- Reduced CPU use in the audiobook player: the currently-playing page's
  sentence highlight was being fully rebuilt ten times a second during
  playback, even on ticks where the highlighted sentence hadn't actually
  changed. It's now only rebuilt when the highlight actually moves.

### Security

- The local backend accepted requests from any source that could reach
  it on the Mac, including any webpage open in a browser. A malicious
  site could have silently triggered real speech-synthesis work in the
  background — no audio would have been heard and no personal data was
  exposed, but it could run up CPU/battery use without the user's
  knowledge. The backend now only accepts requests from the Voqora app
  itself.

## [1.1.2] - 2026-08-31

### Audiobooks — player redesign

- Rebuilt the audiobook player's layout from the ground up. It previously
  used two independent width breakpoints that combined into dead ends: the
  Sections list vanished entirely below 1000pt with no replacement, and a
  closed transcript left most of a tall or wide window as empty space with
  nothing able to grow into it.
- Transcript and Sections are now two tabs of a single panel that is always
  present and always fills whatever vertical space the window has — there is
  no longer a state where the lower half of the player is empty.
- The transport and reading column is now capped and centered on very wide
  windows instead of stretching the scrubber and transcript edge to edge.
- Narrowing the window below the cover-art breakpoint no longer drops the
  book title and chapter label entirely — a compact inline header replaces
  the full cover art instead of just disappearing.

### Audiobooks — narration quality

- The Gemini cleanup prompt now explicitly formats its output as a real
  script — paragraphs, headings, lists, and tables are separated by blank
  lines — instead of "reflow into paragraphs" with no actual paragraph
  structure, which produced one dense wall of text.
- Fixed the currently-playing page in the transcript losing every paragraph
  break: its sentence-level highlighting used to flatten the whole page and
  rejoin it with single spaces, making the one page you're actually reading
  along with the worst-formatted row in the transcript. Paragraph structure
  is now preserved while still highlighting the current sentence.
- Every transcript page — not just the current one — is now reflowed
  consistently, so a raw line break left over from extraction no longer
  renders as a stray mid-sentence break.
- The local (no-Gemini) cleanup path now forces a paragraph break after a
  heading, list, or table even when the source Markdown had none, matching
  the Gemini path's formatting.

## [1.1.1] - 2026-08-31

### Selected-text speech

- Fixed the "speak selected text" shortcut reading raw Markdown syntax
  aloud — headings, emphasis, links, lists, and code fences from things
  like READMEs and notes are now stripped to natural speech instead of
  being read as literal symbols.
- The language field on a speak request is no longer silently discarded —
  it was always hardcoded to English phonemization regardless of what was
  actually requested.
- Repeatedly pressing the shortcut with nothing selected in an app that
  can't expose its text (canvas-rendered PDF viewers, games) now names the
  app and says it may not support this, instead of repeating the same
  generic message forever.

### Audiobooks — narration quality

- Fixed the local (no-Gemini, the default) cleanup path narrating raw
  Markdown syntax verbatim — headings, bold/italic markers, links, and table
  pipes were being read aloud as literal symbols instead of natural speech.
  Lists and tables are now converted into real spoken sentences instead of
  disjoint fragments.
- Extended the same Markdown handling to the optional Gemini cleanup prompt,
  which previously had no rules for Markdown source documents at all.
- Fixed DOCX table content being silently dropped during import — table
  cells were never read by the previous paragraph-only extraction.
- Markdown documents processed without Gemini cleanup now get real chapter
  detection from their headings, instead of always collapsing into one
  section covering the whole book.
- A binary file renamed to look like a supported text document is now
  rejected up front instead of narrating replacement-character noise.
- Re-uploading the exact same file is now flagged as a duplicate instead of
  silently creating an independent copy.
- PDFs now open once per book instead of once per page during import — a
  meaningful speedup on longer documents.

### Audiobooks — reliability

- Fixed a race where deleting a book while a pipeline phase was still
  running could resurrect it afterward as an empty ghost entry.
- A transcript that failed to write to disk no longer leaves a book stuck
  in a falsely "done" state with a permanently broken transcript; it's now
  a retryable failure.
- Added a runtime cap on Gemini cleanup spending per book, tracked against
  actual usage (not just the upfront estimate). Once a book crosses the
  cap, remaining pages fall back to local narration instead of the book
  failing outright — you still get a finished audiobook.
- Selected-text speech interrupting audiobook playback no longer leaves a
  sleep timer running in the background — it previously kept counting down
  and could silently stop whatever played next with no explanation.
- Error messages from a failed document upload are now clear and actionable
  instead of occasionally surfacing raw internal detail.
- Deleting an audiobook now asks for confirmation, matching history's
  existing "clear" confirmation.
- Fixed the transcript-skip keyboard shortcut moving 15 seconds while its
  own on-screen button and tooltip both said 30.
- Backend failures are now logged with a full stack trace instead of a
  single truncated line — including audiobook processing failures, which
  previously logged nothing useful for diagnosing what actually broke.

### Audiobooks — accessibility & UX

- Added VoiceOver labels to the playback, transport, and sleep-timer
  controls in the audiobook player, the mini player, and the main
  dashboard's play/pause/skip controls.
- Fixed the transcript's auto-scroll-pause not responding to normal
  trackpad or scroll-wheel scrolling, which is how most people actually
  scroll on a Mac — it only recognized click-and-drag before.
- The transcript now highlights the sentence currently being read instead
  of the entire page.
- History's empty and no-results states are now visible instead of a blank
  screen.

## [1.1.0] - 2026-08-20

### Selection & shortcuts

- Restored the clipboard-based fallback for "select text in any app."
  Terminal, VS Code, browsers, and most Electron apps never expose selected
  text through Accessibility, so the shortcut silently did nothing in them.
  Your clipboard is saved and restored around the fallback, so it works
  everywhere without touching what you last copied.
- The "read selection" shortcut now points you straight to System Settings
  when it silently can't work because Accessibility isn't granted.

### Notifications

- Fixed system notifications never prompting for permission on current macOS
  versions (an off-by-one version check silently disabled the request).
- Notifications now cover audiobook-ready, speaking-started, and
  update-available, with a way to enable them from Preferences at any time.

### Playback

- Fixed the audiobook playback-speed picker so choosing a speed actually
  changes how fast the book plays, instead of only relabeling itself.

### First run & updates

- Quitting the first-run setup partway through now resumes where you left
  off instead of starting over.
- Added a lightweight check that lets you know when a newer Voqora release
  is available on GitHub, without downloading or installing anything
  automatically.

### Audiobooks — reliability

- Fixed a cluster of race conditions in book processing: cancelling and
  immediately deleting a book could resurrect the deleted row, retrying a
  failed book could re-clean files that were never dirty, and a completion
  summary could be attributed to the wrong session.
- TTS cancellation is now checked between every audio segment instead of
  only between pages, so cancelling actually stops promptly.
- Fixed TTS progress stalling when a page's cleaned text was missing; pages
  that failed TTS or were duplicated are now clearly marked in the
  transcript, along with the page status the backend actually reports.
- The transcript view is reactive again after it stopped picking up state
  changes, and no longer fights you over scroll position while it loads.
- Toast dismiss duration now differs by kind, so error toasts stay up
  longer than routine info/success ones.

### Audiobooks — library & UI

- Library search and its "no results" state are wired up.
- Reconciled inconsistent modal and card/grid sizing across the library.
- Added a distinct error state for when the library itself fails to load.
- Error toasts are no longer truncated to two lines.
- "Start Processing" is now correctly disabled when no Gemini API key is
  configured, instead of failing silently later.
- Swept accessibility labels across the audiobook UI.
- Fixed the processing card's context menu being blocked by an overlapping
  hit-testing gate.

### Performance

- Backend TTS synthesis now paces itself instead of running unthrottled,
  and disables ONNX Runtime's intra-op spinning to cut idle CPU use.
- Voqora now recognizes when it's backgrounded and widens its heartbeat and
  audiobook-library polling intervals accordingly, reducing background
  CPU and battery use.
- Bounded the backend's internal worker and SSE subscriber queues to
  prevent unbounded memory growth during long audiobook sessions.

## [1.0.0] - 2026-07-30

Initial public release of Voqora for Apple-silicon Macs running macOS 14 or
newer.

- Turn selected text into speech with a global shortcut.
- Choose a voice, adjust speed and volume, pause, resume, stop, and export.
- Turn supported documents into resumable audiobooks.
- Keep the primary speech path local to the Mac.
- Offer anonymous product metrics and optional email identity separately.
- Use a clear, manual DMG installation and update flow while the project is
  validating product-market fit without Apple notarization.

[1.2.6]: https://github.com/himudigonda/Voqora/releases/tag/v1.2.6
[1.2.5]: https://github.com/himudigonda/Voqora/releases/tag/v1.2.5
[1.2.4]: https://github.com/himudigonda/Voqora/releases/tag/v1.2.4
[1.2.3]: https://github.com/himudigonda/Voqora/releases/tag/v1.2.3
[1.2.2]: https://github.com/himudigonda/Voqora/releases/tag/v1.2.2
[1.2.1]: https://github.com/himudigonda/Voqora/releases/tag/v1.2.1
[1.2.0]: https://github.com/himudigonda/Voqora/releases/tag/v1.2.0
[1.1.3]: https://github.com/himudigonda/Voqora/releases/tag/v1.1.3
[1.1.2]: https://github.com/himudigonda/Voqora/releases/tag/v1.1.2
[1.1.1]: https://github.com/himudigonda/Voqora/releases/tag/v1.1.1
[1.1.0]: https://github.com/himudigonda/Voqora/releases/tag/v1.1.0
[1.0.0]: https://github.com/himudigonda/Voqora/releases/tag/v1.0.0
