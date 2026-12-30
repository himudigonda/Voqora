# Voqora user guide

This guide covers Voqora 2. If something is confusing or broken, please
[open an issue](https://github.com/himudigonda/Voqora/issues).

## What you need

Voqora runs on Apple-silicon Macs with macOS 14 or newer. Download the DMG from
the [release page](https://github.com/himudigonda/Voqora/releases/latest), drag
Voqora to Applications, and open it.

If macOS blocks the first launch, open **System Settings -> Privacy & Security**
and choose **Open Anyway** for Voqora. If that option does not appear and you
downloaded Voqora from the official release page, you can clear the download
marker from the installed app in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/Voqora.app
open /Applications/Voqora.app
```

Do not run this on software from an untrusted source.

## First launch

Setup has eight steps. Privacy, Dictation and AI Provider are optional:

1. Welcome
2. Privacy (optional): analytics and your name and email
3. Permissions: the macOS permissions Voqora asks for
4. Voice: the speech engine, your speaking voice, and audiobook defaults
5. Shortcuts
6. Dictation (optional)
7. AI Provider (optional)
8. Finish: appearance and a summary of anything still to do

Kokoro is marked Recommended in the engine step. Accessibility is needed to
speak selected text from other apps. You can skip it and turn it on later from
the reminder on the Dashboard or from **Settings -> General -> Permissions**.
Analytics stay off unless you turn them on. Run setup again from
**Settings -> General**.

## Where things are

The sidebar has six entries:

- **Dashboard**: Overview, History and Stats.
- **Library**: your audiobooks and podcasts.
- **Inbox**: saved web articles.
- **Create**: Audiobook, Podcast and Scripts.
- **Voices**: Browse Voices, My Voices and Pronunciations.
- **Dictation**: dictation history and dictation settings.

**Settings** and **Help** are at the bottom. Help holds About and Send Feedback.

Settings has eight pages: **General** (startup, updates, Permissions and
Appearance), **Voices** (speaking voice, pause length, and Audiobooks),
**Reading Mode**, **Dictation**, **Engines**, **Shortcuts**, **AI & Integrations**
(AI providers, Integrations, and Audiobookshelf), and **Privacy & Data**.
Open Settings with `Command + ,`.

## Speak selected text

1. Select text in the app you are reading: a browser, a PDF reader, an IDE,
   Notes, or another native Mac app.
2. Press `Command + Shift + .`.
3. Voqora reads the selection with your current voice and speed.

### Default shortcuts

| Action | Default shortcut |
| --- | --- |
| Speak selection | `Command + Shift + .` |
| Play / pause | `Command + Shift + /` |
| Stop | `Command + Shift + ,` |
| Export the latest clip to your Desktop | `Command + Shift + M` |
| Speak text on screen | `Command + Shift + 8` |
| Start or finish dictation | `Command + Shift + 9` |
| Speak clipboard | Not set |
| Summarize selection and speak | Not set |
| Translate selection and speak | Not set |
| Paste last dictation | Not set |

Change any shortcut in **Settings -> Shortcuts**. If a selection does not arrive,
click back into the source app, select the text again, and retry.

### Media keys and headphones

With **Respond to Media Keys** on (**Settings -> Shortcuts**), the play/pause key,
headphone controls and Control Center play, pause and skip Voqora. Skip moves
15 seconds. Dragging the Control Center progress bar seeks. Playback pauses when
the output device you were listening on disconnects. Turn off **Respond to Media
Keys** to leave media keys to Music or another app.

## Other ways to start speech

- **Text on screen.** Press `Command + Shift + 8` and drag over the area you want
  read, such as an image or an app that does not allow selecting text. Press
  Escape to cancel. The first use asks for Screen Recording access, which you
  turn on in **System Settings -> Privacy & Security -> Screen Recording**. The
  captured image is deleted once it has been read.
- **Clipboard.** Assign a shortcut to **Speak Clipboard** in **Settings ->
  Shortcuts** to hear the text you last copied.
- **Services menu.** Select text, then choose **Speak with Voqora**, **Add to
  Voqora Library** or **Save to Voqora Inbox** from the right-click menu or the
  **Services** submenu of the app menu. If the items are missing, turn them on in
  **System Settings -> Keyboard -> Keyboard Shortcuts -> Services**.
- **Shortcuts app.** Voqora adds **Speak Text** (with an optional voice), **Speak
  Clipboard**, **Pause or Resume Speech**, and **Stop Speech** actions.

## Read web pages in Chrome or Edge

The Voqora extension in `extensions/chromium` sends page text to Voqora on this
Mac. It does not send page text anywhere else.

1. In Voqora, open **Settings -> AI & Integrations -> Integrations** and turn on
   **Local API**. Note the port and copy the key.
2. In the browser, open `chrome://extensions` (or `edge://extensions`), turn on
   **Developer mode**, choose **Load unpacked**, and pick the `extensions/chromium`
   folder.
3. On the extension's options page, enter the port and key, then choose **Test
   Connection**.

Select text and choose **Read selection with Voqora** from the right-click menu,
or press `Option + Shift + R`. Choose **Read this page with Voqora** to read the
page's text. `Option + Shift + S` stops speech. Text longer than 50,000 characters
is sent in parts, read in order.

Browsers do not let extensions read their own pages, such as `chrome://` pages.

## Save articles to your Inbox

Open **Inbox** in the sidebar to keep web articles for later. Voqora saves the
readable text of each article on this Mac.

- **Add an article.** Paste a link into the field at the top and press Return.
  When the Inbox is empty, `Command + V` on the empty page also works. You can
  drop a link or a `.webloc` file onto the window.
- **From any app.** Select a link or text containing one, then choose **Save to
  Voqora Inbox** from the Services menu.
- **Listen.** Choose **Listen Now** to hear the article with its transcript, at
  your voice and speed. Voqora remembers your place.
- **Make an audiobook.** Choose **Make Audiobook** to add the article to the
  Library as an audiobook. Links to PDFs can only become audiobooks.
- **More actions.** From a row's menu or right-click menu you can open the original
  page, copy the text, and archive it or move it back to the Inbox.

Switch between **Unread**, **Archived** and **All**, or search by title or site.
The Inbox keeps up to 500 articles. When it is full, the oldest archived articles
are removed first. Voqora opens only public websites and tells you when a page is
paywalled, too large, a PDF, or has no readable text. **Erase All Local Data**
removes the Inbox too.

## Dictate into any app

1. Click where you want the text, in any app.
2. Press `Command + Shift + 9`, then speak. A small panel shows the level and the
   words as Voqora hears them. Voqora pauses any speech while you dictate.
3. Press `Command + Shift + 9` again to finish. Press Escape to cancel. If you
   turn on auto-stop (below), dictation also ends after the silence you chose.

Voqora pastes the transcript where your cursor is, then puts your clipboard back.
If nothing accepts the paste, the transcript stays on the clipboard.

The first use asks for Microphone access. Speech Recognition access is needed only
for the Apple engine. If you said no, the panel offers **Open System Settings**.

Pasting needs Accessibility access. On macOS 27.3 and later, Voqora is listed under
**Privacy & Security -> System & App Protection Override** instead. Without it,
Voqora copies the transcript so you can paste it yourself and shows an
**Accessibility is off** notice.

Open **Dictation** in the sidebar to change:

- **Insertion**: **Paste into App** (default) or **Copy Only**.
- **Auto-stop**: **Off** (default), or after 1, 1.5, 2, 3 or 5 seconds of silence.
- **Tidy with AI**: off by default. When on, each transcript goes to your AI
  provider first to fix punctuation and filler words. If that fails, your original
  words are inserted.
- **Allow Server Recognition**: off by default. When on, languages without
  on-device support send audio to Apple. Without it, Voqora tells you the language
  is not supported on device.

The page keeps your last 200 transcripts on this Mac, with search, copy and delete.
**Erase All Local Data** removes them too.

### Recognition engines

The top of **Settings -> Dictation** lists four engines. The default is Apple.

| Engine | Best for | Download |
| --- | --- | --- |
| Apple | Many languages, nothing to download | Built in |
| Parakeet | 25 European languages | about 470 MB |
| Bark | English, keeps every word including "um" and repeats | about 440 MB |
| Bark Clean | English, leaves out "um", "uh", false starts and repeats | about 450 MB |

A local engine is used once its download has finished. Until then, dictation keeps
using the engine you had.

## Choose a voice and speed

Open **Settings -> Voices** to choose the speaking voice, speed, volume and pause
length. Voqora includes 28 Kokoro voices in eight languages, grouped by language
in the voice picker. The play button next to the picker plays a sample.

| Language | Voices |
| --- | --- |
| English (US) | Bella, Sarah, Heart, Nicole, Aoede, Kore, Adam, Michael, Fenrir, Puck |
| English (UK) | Emma, Isabella, George, Lewis, Fable |
| Spanish | Dora, Alex |
| French | Siwis |
| Italian | Sara, Nicola |
| Portuguese (Brazil) | Dora, Alex |
| Hindi | Aanya, Diya, Arjun, Kabir |
| Mandarin (beta) | Xiaoxiao, Yunyang |

Voqora starts with Bella. Turn on **Auto-detect Language** to switch to a voice in
the text's language when it differs from your voice's language.

### Speech engines

Kokoro is built in. **Settings -> Engines** also offers two optional engines.

**Supertonic** has 10 voices (Male 1 to 5 and Female 1 to 5) and speaks 31
languages, including English, Korean, Japanese, Arabic, German, French and Spanish.
It is a one-time download of about 400 MB. Choose **Download** and wait for it to
finish. Its voices then appear in the speaking and audiobook voice pickers, but not
in the podcast voice picker. Choose **Remove** to delete the download; anything set
to a Supertonic voice switches to Bella. The Supertonic model weights are released
under the OpenRAIL-M license, which carries use restrictions.

**Ming** has 117 voices in English and Chinese, and speaks Japanese, Korean, German,
French and Spanish. It is a one-time download of about 3.7 GB, and Voqora sets up
its own private runtime during the download. Voqora warns when a Mac has less than
16 GB of memory, where Ming may render very slowly. If your Mac cannot render as
fast as it speaks, Voqora shows **Buffering** with a percentage and starts once it
can read to the end without stopping; press Play to start sooner.

If you installed Ming before its faster runtime, its card in
**Settings -> Engines** shows **Update**. The update replaces the runtime only and
keeps your voices and the downloaded model.

Ming voices accept delivery controls, set in **Settings -> Voices** or on the New
Audiobook page when a Ming voice narrates a book:

- **Emotion**: neutral, happy, sad, angry, fearful, disgusted or surprised.
- **Style**: a free sentence of up to 300 characters, such as "a calm bedtime
  storyteller".
- **Pace** (slow, normal, fast), **pitch** (low, normal, high) and **dialect**
  (Cantonese or Sichuanese). A dialect takes priority over the other controls.
  Without a pace, a speed of 0.85 or lower reads slowly and 1.2 or higher reads
  fast.

Add sounds with these tags: `[Breathing]`, `[Cough]`, `[Sigh]`, `[Laughter]`,
`[Uhm]`, `[Surprise-ah]`, `[Surprise-oh]`, `[Dissatisfaction-hnn]`,
`[Confirmation-en]`, `[Question-ei]`, `[Question-ah]`, `[Question-en]`,
`[Question-oh]`, `[Question-huh]`.

Ming stops itself after five minutes without a request, to free memory. The first
use of a built-in voice takes a little longer while Voqora renders its reference
clip.

## Voices

The **Voices** section of the sidebar has three pages.

### Browse Voices

**Browse Voices** lists the built-in voices of every engine, grouped by language.
Filter with the engine chips (**All**, **Kokoro**, **Supertonic**, **Ming**), the
language menu and search. An engine you have not installed shows an install card
instead of its voices. Choose the play button to hear a sample, then choose **For
Speech** or **For Audiobooks**.

### My Voices

**My Voices** holds the voices you made, each labeled **Blend**, **Designed** or
**Cloned**. Choose **New Voice** (`Shift + Command + N`):

- **Blend voices** mixes two to four built-in voices. Set a weight for each; the
  percentage shows how much of each voice you hear. **Preview** plays the mix and
  **Save Voice** keeps it. You can save up to 50 blends.
- **Describe a voice** (Ming) creates a voice from a written description.
- **Clone a voice** (Ming) creates a voice from a 3 to 30 second recording (WAV,
  FLAC, AIFF or MP3) that you have the right to use, plus the words spoken in it.

Describe and Clone show **Needs Ming** until Ming is installed. Blends use Kokoro
voices only. If you delete a voice that is in use, Voqora switches to a fallback
voice.

### Pronunciations

Teach Voqora how to say names, acronyms and jargon. Choose **Add Rule**, enter the
text Voqora sees and what it should say (for example "SQL" as "sequel"). Leave
**Say** empty to skip the text. **Whole word only** stops "cat" matching inside
"concatenate". **Match case** keeps "US" separate from "us".

- **Applies to** chooses whether a rule applies everywhere or to one audiobook. In
  the player, the **More** menu has **Pronunciations for This Book** for rules
  that only one book needs.
- **Test your rules** speaks a sentence so you can hear the result.
- **Import…** and **Export…** save or load your list as a file.

Changes apply to speech and to audiobooks narrated from then on. Pages already
narrated keep their audio.

### Pause length

**Settings -> Voices -> Pause Length** sets the pauses between sentences and
paragraphs, from 0.5x to 2x. The New Audiobook page has the same slider for a book.

## Turn a document into an audiobook

1. Open **Create** in the sidebar and choose **Audiobook**, or choose **New
   Audiobook** in the Library.
2. Under **Source**, choose a file (PDF, EPUB, HTML, plain text, DOCX or Markdown),
   paste a web page link, or paste text. You can drop a document on the page.
   EPUB books bring their own title, author, cover and chapters. DRM-protected
   EPUBs cannot be opened.
3. Choose a voice and pause length, and review the estimate. Choose **Create
   Audiobook**.
4. When the book is ready, choose **Listen Now**. **Continue Listening** on the
   Dashboard Overview picks up where you left off.

### Listening to a book

The player has three panels: **Transcript**, **Chapters** and **Assistant**.

- The transcript highlights the sentence being read. Click any sentence to play from
  it. **Current Line** returns to the sentence being read.
- **Chapters** jumps to a heading. Chapters come from the headings in Word and
  Markdown files and from the PDF outline. A document without them is split into
  parts.
- The speed control changes the playback speed. The sleep timer stops playback
  after a set time or at the end of the current section.
- Choose the Reading Mode button to open Reading Mode.
- When you leave the player, a mini player stays at the bottom of the window.

Voqora keeps the source document, extracted text, generated audio, transcript and
progress locally until you delete the book. Closing the app does not restart a book
from the beginning.

### Export

Choose the export button in the player, or right-click a book in the Library and
choose **Export**:

- **Audiobook (M4B)**: chapters, cover art and title, for audiobook players.
- **Audio (MP3)**: plays almost anywhere.
- **Audio Only (WAV)**: the raw narration.
- **Subtitles (SRT)** and **Subtitles (WebVTT)**: timed captions of the transcript.

**Cancel Export** stops an export in progress. M4B quality is set in **Settings ->
Voices -> Audiobooks** and is one of 48, 64, 96 or 128 kbps (default 64). MP3 quality
is one of 64 to 192 kbps (default 96).

### Add a web article

In **Create -> Audiobook**, choose **Link**, paste the address of an article or
PDF, and choose **Fetch**. Voqora fetches the page, keeps the article text and its
headings, and shows the same estimate as a file. If Voqora cannot add a page, it
says why. It does not open addresses on your Mac or your local network. For a page
behind a sign-in, save it from your browser as a web page and add the HTML file.

## Optional AI cleanup

Most documents can be handled locally. If extraction is poor, you can use an AI
provider you connect: OpenAI, Anthropic, xAI, Groq, Cerebras, Google, OpenRouter,
Ollama, LM Studio, or a Custom OpenAI-compatible server.

1. Open **Settings -> AI & Integrations -> AI** and choose **Add Provider**. Pick a
   provider, enter its API key (Ollama and LM Studio need none) and model, and
   choose **Connect**. Voqora checks the connection before saving.
2. If you connect more than one, choose the one under **Used for audiobooks**.
3. On the New Audiobook page, turn on **Clean up with AI** in the optional step.
   The summary shows the **AI cleanup** cost. Local providers are free.

Your API key is stored in your macOS login Keychain. Voqora sends it only to its
own service on your Mac, with each cleanup request, and from there to the provider
you connected. Removing a provider asks you to confirm, deletes its key from the
Keychain, and explains what happens to audiobooks that use it.

A Custom server needs an `https://` address when you set an API key, unless it runs
on this computer. Without a key, `http://` works only for servers on this computer
or your local network.

A scanned PDF needs a provider and model that can read images. Scanned pages
inside a text PDF are read the same way. This sends the relevant pages to the
provider you chose; Ollama, LM Studio and local Custom servers keep them on your
Mac.

If a page cannot be cleaned, Voqora narrates its local text instead and marks the
page for retry. If cleanup stops because of a provider problem, such as a rejected
key or an unavailable model, the book shows the reason. Choose **Fix** and the
provider name to correct the connection, then **Resume**. To continue without AI,
choose **Finish Without AI**; the remaining pages are narrated from local text.

## AI tools

With an AI provider connected, the audiobook player's **Assistant** panel offers
these tools. The book's text goes to the provider used for audiobooks; Ollama, LM
Studio and local Custom servers keep it on your Mac.

- **Summary**: choose Short, Medium or Detailed and an output language, then
  **Summarize Book**.
- **Ask**: type a question and press Return. Answers list the passages they come
  from; choose a citation to play from that sentence.
- **Quiz**: choose a difficulty and a number of questions. Each answer shows whether
  you were right and why.
- **Flashcards**: choose **Create Flashcards**, flip a card by clicking it, move with
  **Previous** and **Next** (`Command + Left` and `Command + Right`), and choose
  **Mark Known** (`Command + K`).

Every result can be copied or spoken with your speech voice.

Two global shortcuts work in any app. They have no keys by default; assign them in
**Settings -> Shortcuts**:

- **Summarize Selection and Speak** summarizes the selected text and speaks the
  summary.
- **Translate Selection and Speak** translates the selection and speaks it. Choose
  the language under **Translate Selection Into** in **Settings -> AI & Integrations
  -> AI**. It starts as the first language in your Mac's language list that Voqora
  has a voice for, or Spanish.

Selections for translation can be up to 20,000 characters. If a request fails, for
example because of a rate limit or a size limit, Voqora says so.

## Create a podcast

Podcasts turn a source into a conversation between one or two hosts, or a debate
between two.

1. Open **Create -> Podcast** and choose **New Podcast**.
2. Choose the source: an item from your Library, or text. Paste text, choose
   **Paste from Clipboard**, or choose **Use Last Spoken Text**.
3. Choose a style: **Deep Dive** and **Brief** use one or two hosts, **Debate** uses
   two, and **Lecture** uses one. Set the length (2 to 30 minutes) and the language,
   then name the hosts and pick their voices. Podcasts use Kokoro voices and your
   voice blends.
4. Choose **Generate Script** (`Command + Return`). Writing the script sends the
   source text to the AI provider you connected in **Settings -> AI & Integrations
   -> AI**.

### Edit the script

- Each turn has a speaker, its text (up to 2,000 characters) and a pause after it
  (up to 3 seconds).
- A script can have up to four speakers and 600 turns.
- Scripts save on your Mac as you edit. `Command + S` saves right away.
- **New Blank Script** (`Shift + Command + B`) starts an empty script you write
  yourself. Rendering it needs no AI provider.

### Render and listen

Choose **Render Podcast** (`Command + R`). Voqora narrates each turn with its
speaker's voice on your Mac. The podcast appears in the Library with a **Podcast**
badge. The transcript shows who is speaking.

To edit a podcast later, right-click it in the Library and choose **Edit Script**,
or open it under **Rendered podcasts** on the Scripts page. Right-click a finished
audiobook and choose **Make a Podcast…** to start a script from it.

## Reading Mode

Reading Mode shows the text being read, from a selection or an audiobook, in its own
window. It is built for focus, dyslexia and low vision.

- Open it from the Reading Mode button in the player, the Dashboard, or the menu
  bar icon. Press Escape to close it.
- The sentence being read is highlighted. **Reading Ruler** dims everything else.
  **Word-by-Word Emphasis** marks each word as it is spoken.
- Press Space to pause or resume. Click any sentence to play from it.
- Choose a font (System, Rounded, Serif or Mono), a text size from 14 to 48 pt, line
  height, letter spacing and word spacing. Choose a Paper, Sepia, Dark or High
  Contrast theme.
- Reading Mode follows the macOS Reduce Motion and Increase Contrast settings.

These settings are in **Settings -> Reading Mode**, with a live preview.

## Dashboard: Overview, History and Stats

**Overview** shows your recent activity, Continue Listening, and quick actions.

**History** keeps a local record of the text you listened to with the speech
shortcut. Search it, filter to **Starred**, and play any passage again.
`Command + Shift + M` saves the latest clip to your Desktop as a WAV file.

**Stats** shows listening time, voices, streaks and library totals for the last 7
days, 30 days, 90 days, a year, or all time. Its tabs are Overview, Read Aloud,
Dictation, Audiobooks, Podcasts and AI. **Reset Stats** clears them.

Stats stay in a file on your Mac, and the file is never uploaded. If you have turned
on analytics, Voqora also sends a daily count of your activity for the previous day
(listening minutes, speech count, dictation words, AI requests). It never includes
text. **Erase All Local Data** clears Stats.

## Run Voqora from the menu bar

Turn on **Settings -> General -> Startup and presence -> Hide from Dock & App
Switcher** to keep Voqora in the menu bar only.

## Integrations

Open **Settings -> AI & Integrations -> Integrations**.

### Local API for apps and AI tools

Turn on **Local API** to let apps and AI tools on this Mac use Voqora's voices. It
is off until you turn it on, and it accepts connections only from this Mac.

- **Port.** The default is 51851. Enter any port from 1024 to 65535 and press
  Return.
- **API key.** Choose **Create Key** the first time. The key is kept in your
  Keychain. **Regenerate…** replaces it, and apps using the old key stop working
  until you give them the new one.
- **Setup snippets.** Copy a `curl` command for the speech endpoint
  (`/v1/audio/speech`), a `claude mcp add` command for Claude Code, or an
  `mcpServers` entry for other MCP clients. Each includes your port and key.

A speak request plays through Voqora with your current voice unless the request
names one. A request replaces the speech playing unless it asks to queue. A stop
request stops speech and clears the queue. The speech endpoint accepts up to 4,096
characters per request.

### Audiobookshelf

Send finished audiobooks to your own Audiobookshelf server.

1. Enter the server address, such as `https://abs.example.com`. Voqora shows a
   warning for a plain `http` address.
2. In Audiobookshelf, create an API key, paste it into **API Token**, and choose
   **Save**. The token is kept in your Keychain.
3. Choose **Test Connection**, then pick the library (and folder) for uploads.

Then open a finished book's export menu and choose **Upload to Audiobookshelf**.
**Cancel Upload** stops an upload. **Disconnect** removes the address and deletes
the token.

## Shortcuts and Services

The Shortcuts actions and Services menu items are listed under Integrations and
described in [Other ways to start speech](#other-ways-to-start-speech).

## Permissions

**Settings -> General -> Permissions** lists Accessibility, Notifications,
Microphone, Speech Recognition and Screen Recording, in two groups: **Needed for
the basics** and **Turn on as you need them**. A permission that is not granted
links to its System Settings page.

## Updates

Voqora checks for a new release when it launches, at most once every six hours, and
tells you when one is available. You can also choose **Check for Updates** in
**About Voqora**, in **Settings -> General**, or from the menu bar icon.

Choose **Download Latest Version** to download the DMG and open it in Finder. Drag
the new version to Applications. Voqora does not replace itself automatically.

## Privacy and data

**Settings -> Privacy & Data** has these sections:

- **Analytics**: off by default. When on, Voqora sends counts, durations, the speech
  engine and built-in voice, and the names of features you use. It never sends your
  text, documents, audio, file names, titles, app names, API keys, or voices you
  recorded. Set `VOQORA_DISABLE_TELEMETRY=1` to disable it entirely.
- **Data**: **Export Last Clip**, **Export Debug Logs**, and **Erase All Local Data**.

**Erase All Local Data** removes your audiobooks, their sources and audio, history,
dictation transcripts, Inbox articles, Stats, settings, your name and email, the
telemetry outbox, the anonymous identifier, and saved AI provider keys. Voqora quits
when the erase finishes.

Your optional name and email are used only to reply to your feedback.

## About and feedback

Choose **About Voqora** from the app menu to see the version, check for updates and
find the developer's links. Choose **Send Feedback…** from the **Help** menu.

## Troubleshooting

### Voqora is still starting

Voqora starts a bundled local speech service on first launch. Give it a moment, then
reopen Voqora if it stays unavailable. If you build from source, `make run` builds the
bundled server before launching the app.

### The shortcut does nothing

Check that Voqora has the macOS permission it needs to read selected text, in
**Settings -> General -> Permissions**. Then check that another utility has not
claimed the shortcut in **Settings -> Shortcuts**.

### A document needs cleaner text

Try the local flow first. If the document is scanned or extraction is poor, use
optional AI cleanup with a local provider, or with a cloud provider only if you are
comfortable sending that material to it with your own key.

### Where are the logs?

Choose **Settings -> Privacy & Data -> Data -> Export Debug Logs**. Voqora copies
`backend.log`, `backend.prev.log` and `frontend.log` to your Desktop, named
`Voqora_<file>_<timestamp>.log`, so you can attach them to a
[GitHub issue](https://github.com/himudigonda/Voqora/issues). The originals are in
`~/Library/Application Support/com.himudigonda.Voqora/`, with `frontend.prev.log`
beside them.
