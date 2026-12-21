<p align="center">
  <img src="docs/assets/kotobashu-github.svg" alt="Kotobashu" width="200" height="80">
</p>

<p align="center"><b>Speak a new language with an AI partner you control.</b></p>

<p align="center">Ultra-lightweight, local-first language practice — fast on-device AI chat, even on older budget Android phones. No cloud AI account or subscription required; online tools are optional.</p>

<p align="center"><b>Learn Japanese, Korean, German, Spanish, French, Italian, Portuguese, Russian or English.</b><br>
<i>Nine pairs built in. Add any of the 31 supported languages yourself — no code, no rebuild.</i></p>

<p align="center">
  <a href="#download-and-quick-start">Download</a> ·
  <a href="#features">Features</a> ·
  <a href="#texttutor-learn-from-any-text">TextTutor</a> ·
  <a href="#languages">Languages</a> ·
  <a href="#make-it-yours">Make it yours</a> ·
  <a href="#technical-details">Technical details</a>
</p>

<p align="center">
  <img src="docs/assets/media/hero.webp" alt="Kotobashu in action: talk, get corrected, translate, and review" width="800">
</p>

Kotobashu is a speaking-first language app. You talk, it answers in the language you are learning, and it keeps the conversation going with corrections, explanations and suggested lines. Know what you want to say but not how to say it? **How to say** turns your own-language phrase into the target language and explains how the sentence works. Want to learn from your own content instead? **TextTutor** turns any text you paste into a guided reading lesson.

Everything about that partner can be changed: prompts, personas, languages and voice. It runs on your machine with no key or subscription, fast on a 2019 laptop with no GPU.

## What you get

- **Real speaking practice** — local speech recognition, spoken replies, roleplay and suggestions when you are stuck.
- **Corrections that explain** — see what you got wrong, why, and how to say it better.
- **How to say** — type or speak what you mean in your language, get the natural target-language sentence, then a part-by-part explanation of why it works.
- **TextTutor** — paste lyrics, articles, stories or dialogue, or import a text/ebook file, then study chunk by chunk, tap words to look them up, and ask a tutor about each chunk in its own saved conversation.
- **Meaning at a tap** — tap a word in any reply for its meaning in context.
- **Review what you learn** — Anki-style cards and a bank of your own repeated mistakes.
- **Your AI, your way** — built-in offline model, your own online provider, or a model on `localhost`.
- **Any language pair** — nine built in, or create your own from 31 languages.
- **An app you can rewrite** — edit prompts in a folder and invent personas, without touching code.

## See it in action

<table>
<tr>
<td align="center" width="50%"><img src="docs/assets/media/chat.webp" alt="Conversation with corrections and suggestions" width="420"><br><b>Conversation</b></td>
<td align="center" width="50%"><img src="docs/assets/media/correct.webp" alt="A mistake with its fix and explanation" width="420"><br><b>Corrections</b></td>
</tr>
<tr>
<td align="center" width="50%"><img src="docs/assets/media/cards.webp" alt="Review cards with spaced repetition" width="420"><br><b>Review cards</b></td>
<td align="center" width="50%"><img src="docs/assets/media/lookup.webp" alt="A tapped word with its meaning in context" width="420"><br><b>Word lookup</b></td>
</tr>
</table>

## Download and quick start

| Platform | File |
|---|---|
| Android (arm64, Android 11+) | `Kotobashu-android-arm64.apk` |
| Linux | `Kotobashu-x86_64.AppImage` |
| Windows | `Kotobashu-windows-x64.zip` |
| macOS — Intel | `Kotobashu-macos-x64.dmg` |
| macOS — Apple Silicon | `Kotobashu-macos-arm64.dmg` |

Get them on the [Releases page](https://github.com/finestcrtn/kotobashu/releases).

- **macOS:** download the DMG for your chip, open it and drag `Kotobashu.app` into Applications, then launch it. If macOS blocks the first launch, go to **System Settings → Privacy & Security**, find the Kotobashu warning and click **Open Anyway**, then launch the app again.
- **Android:** download and install `Kotobashu-android-arm64.apk`. Android 11 or newer is required.
- **Windows:** unzip `Kotobashu-windows-x64.zip` and run `kotoba.exe`.
- **Linux:** make `Kotobashu-x86_64.AppImage` executable (`chmod +x`) and run it.

Then pick a language pair, model and voice. First launch downloads the models (~5.5 GB for the default setup); after that you are offline.

## Features

### Talk, don't tap

Speak and get answered in the language you are learning. Roleplay puts you in a café, a train station or a job interview instead of a worksheet.

### Corrections, explanations and suggestions

Mistakes are marked on what *you* said, with the fix and a short reason. Explanations break a reply into chunks with each chunk's meaning and role, so you build the sentence yourself. When you do not know what to say next, suggested replies put a line in your mouth — tap one and the conversation keeps going. Corrections run automatically or on a tap — your choice.

### How to say that

Know what you want to say but not how to say it? Tap **how to say** under the Speak button, type or dictate the phrase in your own language, and the app gives you the natural target-language sentence. Then it breaks that sentence down part by part so you understand why it is built that way. The microphone listens only to your native language, every word in the translation stays tappable for lookup, and one tap sends the translation into the conversation as your reply. Prefer to work it out yourself first? Turn off auto-explaining in settings and press **Explain translation** when you want it. Works for every built-in and custom language pair. Every translated phrase is also saved automatically as a **Review how to say it** card (front: your native phrase, back: the target translation) in its own category on the Cards page — it stays out of Study All and per-language card lists, and you can review the phrases separately to check what you can now say.


### TextTutor — learn from any text

**TextTutor** is a second mode inside Kotobashu for learning from content *you* choose. Switch to it from the floating **Chat | TextTutor** control at the top of the app.

- **Paste or import anything** — song lyrics, a news article, a book excerpt, a dialogue, a few sentences — or a `.txt`, EPUB, FB2, PDF, DOCX/ODT/RTF, Markdown or HTML file from your device, or a **web page link**. File import opens your system file explorer and extracts clean text (including Japanese Shift_JIS files); page import reads the page in a real web view and pulls out the main article like a browser's reader mode (not navigation, ads or widgets). Either way the text lands in the paste box for review. PDFs need a real text layer — scanned image-only PDFs are refused because there is no OCR.
- **Learn from a YouTube video** — paste a video link and the official YouTube player appears at the top of the session. Chunks come from the video's timed subtitles (manual subtitles in your study language first, or the auto-generated subtitles when the video has no created ones). Opening a chunk plays exactly that part of the video and pauses at its end; press **Replay chunk** to hear it again. The **hide/show video** button in the header lets you focus on the text, and the player keeps its 16:9 shape at any window size. YouTube's own subtitles are turned off because the chunk bubble already shows them. A **view mode** toggle plays the video continuously without pausing at chunk ends (scrubbing the video switches the visible chunk to match; Auto translate/Explain are temporarily paused without changing your settings). Chunk playback adds a short tail padding so words near subtitle edges are not cut off, and switching chunks quietly cancels any unfinished translate, explain or tutor work instead of pasting it onto the new chunk. TextTutor's new-session screen puts the sources up front — big **Text file / Web page / YouTube video / Video file / Paste text** buttons with the chunk size settings below; **Paste text** (and file/web imports) open an editable text window before you start.
- **Learn from a local video file** — import an MKV/MP4/MOV/WebM/AVI file and pick which embedded **subtitle track** and which **audio track** to use (a single track is selected for you). If the video has no usable subtitles — or they are in the wrong language — choose a subtitle file (SRT, WebVTT, ASS/SSA, TTML, MicroDVD and other FFmpeg-supported text formats); it becomes the chunk source. Playback uses the same libmpv engine on Linux, Windows, macOS and Android, and local-video sessions get the same **hide/show video**, **view mode**, chunk replay and per-chunk study tools as YouTube sessions. Nothing is uploaded: the video and subtitles stay on your device. On Linux, local-video playback needs the system `libmpv` package installed (`sudo apt install libmpv2` / `libmpv`); the rest of TextTutor works without it.
- **Chunk sizes that fit you** — choose **Small** (one sentence / lyric line per chunk), **Normal** (up to 100 characters), **Big** (up to 200) or **Huge** (up to 400). Sentences are never cut in half; lyric lines stay intact and are grouped cleanly with line breaks preserved. The size is remembered for your next session and can be changed for an existing session at any time.
- **Read one piece at a time** — step through chunks with back/forward arrows, hear a chunk spoken, and tap any word for the same instant lookup and **Add to deck** you get in chat.
- **Ask a tutor about the chunk** — questions are answered in your native language, with grammar forms unpacked and real-life examples when you ask how to use a phrase. Every chunk has its own conversation context: switch chunks and come back later and it is still there.
- **Translate and explain on demand** — get a natural translation and a clear grammar breakdown below the chunk; turn on **Auto translate** / **Auto explain** in TextTutor settings if you want each new chunk handled automatically. The TextTutor sessions panel also has a **Study cards** button that opens the same Cards page as the Speak miniapp, and its gear menu includes **Global settings** (theme, AI, voice, models, language pair, about) alongside TextTutor's own switches — so you can change voices and other app-wide settings without switching back to Speak.
- **Your sessions, your pace** — many media sessions are saved and switchable from a collapsible sessions panel, so one focus view is all you need. Translations, explanations and chat history stay attached to the chunk they belong to.
- **Speak and listen** — voice input works like the main chat, and tutor replies can be read aloud with the same multilingual voice pipeline, so mixed native + target-language answers sound right.
- **Works with every language pair** — TextTutor's prompts are universal and language-slot driven, so built-in and custom pairs work out of the box. It shares your existing models, voices, providers and lookup settings — no extra downloads or setup.

> If you want to focus, minimize the sessions panel and just read. If you want a new text or a different chunk size, it is one tap away.

### Look up any word

Tap a word in a reply for its meaning in context, then add it to your deck in one tap. Pairs with a dictionary answer offline; the others use online translation or your AI with the whole sentence for context.

### Remember what trips you up

Anki-style cards bring words back just before you forget them. A separate mistakes bank keeps the things you keep getting wrong. Both stay with the language pair they came from.

### Your AI, your rules

| Option | What it means |
|---|---|
| **Built-in** | Offline chat with Gemma 4 E2B on Android and a local llama.cpp model on desktop. Download the model once; no cloud AI account is needed. |
| **Online** | Add your own provider and key (OpenAI, OpenRouter, DeepSeek, Anthropic, others) and pick any model. Chat Completions, Anthropic Messages and Responses APIs are supported. |
| **Localhost / custom** | Point it at an OpenAI-compatible server you run yourself, on your machine or elsewhere. |

Keep several providers configured, switch in a tap, rotate keys on one endpoint. Your keys stay in your config; none are shipped with the app.

<p align="center"><img src="docs/assets/media/settings.webp" alt="Kotobashu settings: personas, voices, languages and online providers" width="640"></p>

### Voices, local or online

The offline voice runs on your computer. The optional online voice uses one multilingual persona across all languages, so a mixed reply still sounds like one person. Four personas, with previews generated on tap.

### Languages

Nine pairs ship ready to use, each with its own prompts, levels, topics and roleplay scenarios. Need another one? Create it in settings from any two of the 31 supported languages — no code edits, no rebuild.

### Personas

Write your own in plain text: a patient tutor, a sarcastic friend, a strict examiner, or something strange that only makes sense to you. Scope a persona to one pair or use it everywhere.

## Languages

English → Japanese, Russian → English, English → German, Russian → Japanese, English → Spanish, English → French, English → Korean, English → Italian and English → Portuguese (Brazilian).

Custom pairs work from any two of the 31 languages shared by the speech and translation engines. A pair belongs to its chat, so switching conversations never brings the wrong language along.

## Make it yours

Everything the app says to the AI lives in a `references/` folder in the app's data directory, one subfolder per pair. Open it with any text editor:

- `master.md` — who your partner is and how it replies
- `correct.md` — how mistakes are explained
- `explain.md` — how a reply is broken down for you
- `translate.md`, `suggest.md` — translation and reply chips
- `topics.jsonl`, `scenarios.jsonl`, `levels.json` — starters, roleplays and level rules

Edit, save, and the app uses your version on the next launch. Change the tone, difficulty or behaviour of any tool without rebuilding. Drop a dictionary zip into a pair's folder and lookups switch to it automatically.

---

## Technical details

For contributors and anyone who wants to know what is under the hood. You do not need any of this to use the app.

### What runs each part

| Part | What it uses |
|---|---|
| App | Flutter (Android, Windows, macOS, Linux) |
| Local AI | `llama-server` (llama.cpp), Vulkan on Linux/Windows, Metal on macOS, CPU fallback |
| Built-in models | Gemma 4 E4B (5.23 GB, default), Gemma 4 E2B (3.46 GB), LFM 2.5 1.2B (0.73 GB), from Hugging Face |
| Online AI | Your provider: Chat Completions, Anthropic Messages or Responses API |
| Speech recognition | Whisper small (191 MB) via `whisper-cli`, with voice-activity segmentation |
| Local speech | Supertonic 3 (145 MB) |
| Online speech | Microsoft Edge neural TTS, one multilingual persona across all languages |
| Language labels | `lid.176.ftz` fastText, restricted to the active pair's two languages |
| Word lookups | Yomitan v3 dictionaries where shipped; cached translation API or the active AI model otherwise |
| Docs | [BUILD.md](BUILD.md), [ENGINES.md](ENGINES.md), [ONLINE_TTS.md](docs/ONLINE_TTS.md), [THIRD_PARTY_NOTICES.md](docs/THIRD_PARTY_NOTICES.md) |

### Build from source

See [BUILD.md](BUILD.md) and [ENGINES.md](ENGINES.md) for per-platform instructions. Scripts in `scripts/` run the full build-and-package flow.

```bash
git clone https://github.com/finestcrtn/kotobashu.git
cd kotobashu/app
flutter pub get
flutter build linux --release   # or windows / macos

mkdir -p build/linux/x64/release/bundle/engines
cp -a /path/to/whisper-bin build/linux/x64/release/bundle/engines/whisper-bin
cp -a /path/to/llama-bin  build/linux/x64/release/bundle/engines/llama-bin
```

### Language packs and prompts

[ADDING_A_LANGUAGE_PAIR.md](docs/ADDING_A_LANGUAGE_PAIR.md) covers the contributor workflow; [CUSTOM_LANGUAGE_PAIRS.md](docs/CUSTOM_LANGUAGE_PAIRS.md) covers custom pairs in an installed app. Instructions are always in English, user-facing text in the learner's language, lesson text in the target language.

### Model files

- Linux: `~/.local/share/com.kotoba.kotoba/models/`
- Windows: `%LOCALAPPDATA%\com.kotoba.kotoba\models\`
- macOS: `~/Library/Application Support/com.kotoba.kotoba/models/`

### License

Kotobashu is free to use, change and fork. Models and engines keep their own licenses; see [THIRD_PARTY_NOTICES.md](docs/THIRD_PARTY_NOTICES.md).
