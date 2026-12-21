<p align="center">
  <img src="docs/assets/kotobashu-github.svg" alt="Kotobashu" width="200" height="80">
</p>

<p align="center"><b>Learn a language from anything you love — with an AI partner you control.</b></p>

<p align="center">Talk with a real AI speaking partner. Turn YouTube videos, your favourite books, web articles and your own anime or movie collection into guided lessons. Tap any word to look it up, get a chunk translated and explained, ask a tutor about it, and review it all with spaced repetition — local-first, private, and fast enough for a budget phone.</p>

<p align="center">No cloud AI account or subscription required; online tools are optional.</p>

<p align="center"><b>Learn Japanese, Korean, German, Spanish, French, Italian, Portuguese, Russian or English.</b><br>
<i>Nine pairs built in. Add any of the 31 supported languages yourself — no code, no rebuild.</i></p>

<p align="center">
  <a href="#download-and-quick-start">Download</a> ·
  <a href="#what-you-get">Features</a> ·
  <a href="#learn-from-anything">TextTutor</a> ·
  <a href="#speak-for-real">Speak</a> ·
  <a href="#languages">Languages</a> ·
  <a href="#make-it-yours">Make it yours</a> ·
  <a href="#technical-details">Technical details</a>
</p>

<p align="center">
  <img src="docs/assets/media/hero.webp" alt="Kotobashu in action: talk, get corrected, translate, and review" width="800">
</p>

**Kotobashu is a complete local-first language-learning app — not just a speaking practice tool.** It has two halves that share the same models, dictionary, voices and card deck:

- **Speak** — a real conversation partner that talks with you in the language you are learning, corrects your mistakes with explanations, suggests what to say next, puts you in roleplays, and turns “how do I say this?” into a natural target-language sentence you can study and save.
- **TextTutor** — a guided reading and watching mode that turns *anything* into a lesson: a **YouTube video**, a **book or ebook**, a **web article**, or **your own anime and movie files** with embedded or external subtitles. You study one chunk at a time, look up any word in context, translate and explain each chunk, and ask a tutor about it in a saved per-chunk conversation.

Everything runs on your machine: local AI, local speech recognition, local text-to-speech and a local dictionary. Your content never has to leave your device.

## What you get

- **Learn from anything you love** — YouTube videos, ebooks and documents, web articles, pasted lyrics or dialogue, and local MKV/MP4 anime and movies with timed subtitles.
- **Watch and learn** — chunk-by-chunk video playback for YouTube and local files, with subtitle and audio track selection, replay, hide-video and view mode.
- **Read anything** — EPUB, FB2, PDF (text layer), DOCX/ODT/RTF, Markdown, HTML, MOBI/AZW3 and plain text, plus a reader-mode web extractor that strips ads and menus.
- **Never stuck on a word** — tap any word in a reply, chunk, translation, explanation or tutor answer for an instant context-aware lookup and one-tap **Add to deck**.
- **Understand every chunk** — natural translation plus a clear grammar breakdown, on demand or automatic; when that is not enough, ask the tutor anything about the chunk in your native language.
- **Speak for real** — local speech recognition, spoken replies, roleplay scenarios, suggested lines when you are stuck, and a **How to say** tool that translates your own phrase and explains how it is built.
- **Remember it all** — Anki-style spaced-repetition cards shared across the whole app, a separate **Review how to say it** category for saved phrases, and a bank of your own repeated mistakes.
- **Your AI, your way** — built-in offline model, your own online provider, or a model on `localhost`. No key or subscription needed for the built-in setup.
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
- **Linux:** make `Kotobashu-x86_64.AppImage` executable (`chmod +x`) and run it. Local-video playback additionally uses the system `libmpv` package (`sudo apt install libmpv2` / `libmpv`); everything else works without it.

Then pick a language pair, model and voice. First launch downloads the models (~5.5 GB for the default setup); after that you are offline.

## Features

### Learn from anything

**TextTutor** is the second half of Kotobashu: your content, turned into a guided lesson. Switch to it from the floating **Chat | TextTutor** control at the top of the app. Every source lands in the same chunk-by-chunk study flow — so once you know how to study one video, book or article, every other source works exactly the same way.

#### Watch a YouTube video

Paste a link and the official YouTube player appears at the top of the session. Chunks come from the video’s timed subtitles — manual subtitles in your study language first, or auto-generated ones when the video has no created subtitles. Opening a chunk plays exactly that part of the video and pauses at its end; press **Replay chunk** to hear it again. The **hide/show video** button keeps the text in focus, and **view mode** plays the video continuously without chunk pauses — scrub the video and the visible chunk follows. YouTube’s own subtitles are hidden because the chunk bubble already shows them.

#### Bring your own anime and movies

Import a local **MKV, MP4, MOV, WebM or AVI** file. Kotobashu reads the real tracks inside it:

- Pick which **embedded subtitle track** to study from — and when the video has more than one **audio track** (original Japanese, a dub, commentary…), pick the one you want to hear. A single track is selected for you.
- Wrong embedded subtitles or none at all? Choose an external subtitle file instead: **SRT, WebVTT, ASS/SSA, TTML, MicroDVD** and other common text formats become the chunk source. Speaker labels, karaoke/furigana readings and stray formatting are cleaned out, so chunks contain the dialogue you actually hear.
- Same study controls as YouTube: chunk playback, replay, hide/show video, **view mode**, per-chunk translate/explain and tutor chat. The video stays on your device — nothing is uploaded.

#### Read a book, document or web article

- **Paste text or import a file** — `.txt`, EPUB, FB2/FBZ, PDF (text layer only), DOCX/ODT/RTF, Markdown, HTML, MOBI/AZW3 and more. File import opens your system explorer and extracts clean text, including legacy Japanese encodings such as Shift_JIS. Scanned image-only PDFs are refused clearly instead of producing garbage — there is no fake OCR.
- **Import a web page** by link — it loads in a real web view and extracts the main article like a browser’s reader mode, dropping navigation, ads and widgets.
- **Choose a chunk size** — **Small** (one sentence or lyric line per chunk), **Normal** (up to 100 characters), **Big** (200) or **Huge** (400). Sentences are never cut in half, and lyric lines keep their line breaks. The size is remembered and can be changed for any session.

#### What you can do with every chunk

- **Tap any word** for an instant lookup with the sentence as context — and add it to your deck without leaving the lesson.
- **Translate the chunk** for a natural translation. Failed or partial model answers are retried and never leave an empty bubble.
- **Explain the chunk** for a clear, block-by-block grammar breakdown in your language.
- **Ask the tutor** — if a nuance is still unclear, or you want an example, ask in chat and the local AI answers in your native language. Every chunk has its own saved conversation, so going back to it restores exactly what you asked.
- **Study on your schedule** — turn on **Auto translate** / **Auto explain**, or work manually; the app remembers your last chunk in every session, including video code, so you continue exactly where you stopped. Switching chunks or sessions cancels unfinished AI work so old answers never leak into the wrong place.
- **Open your cards from anywhere** — the sessions panel has a **Study cards** button that opens the same Cards page as the Speak miniapp. The gear menu opens **Global settings** (theme, AI, voice, models, language pair) next to TextTutor’s own switches (Speak answers, Auto translate, Auto explain).

### Speak for real

Real conversation practice, not worksheets. Speak and get answered in the language you are learning; **roleplay** puts you in a café, a train station or a job interview; **suggested replies** put a line in your mouth when you get stuck.

### Corrections that explain

Mistakes are marked on what *you* said, with the fix and a short reason. Explanations break a reply into chunks with each chunk’s meaning and role, so you build the sentence yourself. Corrections run automatically or on a tap — your choice.

### How to say that

Know what you want to say but not how to say it? Tap **how to say** under the Speak button, type or dictate the phrase in your own language, and the app gives you the natural target-language sentence, then breaks it down part by part. The microphone listens only to your native language, every word stays tappable for lookup, and one tap sends the translation into the conversation as your reply. Prefer to work it out yourself? Turn off auto-explaining and press **Explain translation**.

Every translated phrase is saved automatically as a **Review how to say it** card — front is your native phrase, back is the target translation. These cards stay in their own category on the Cards page (never mixed into Study All or a language’s card list), and the reviewer speaks the **target-language back** so you practise saying what you actually wanted to say.

### Look up any word

Tap a word in a reply for its meaning in context, then add it to your deck in one tap. Pairs with a dictionary answer offline; the others use online translation or your AI with the whole sentence for context. The same lookup works in TextTutor chunks, translations, explanations and tutor answers.

### Remember what trips you up

Anki-style cards bring words back just before you forget them. The same deck is shared between Speak and TextTutor, and the Cards page lets you study everything, study one language, or review your saved **How to say** phrases. A separate mistakes bank keeps the things you keep getting wrong. Both stay with the language pair they came from.

### Your AI, your rules

| Option | What it means |
|---|---|
| **Built-in** | Offline chat with Gemma 4 E2B on Android and a local llama.cpp model on desktop. Download the model once; no cloud AI account is needed. |
| **Online** | Add your own provider and key (OpenAI, OpenRouter, DeepSeek, Anthropic, others) and pick any model. Chat Completions, Anthropic Messages and Responses APIs are supported. |
| **Localhost / custom** | Point it at an OpenAI-compatible server you run yourself, on your machine or elsewhere. |

Keep several providers configured, switch in a tap, rotate keys on one endpoint. Your keys stay in your config; none are shipped with the app.

<p align="center"><img src="docs/assets/media/settings.webp" alt="Kotobashu settings: personas, voices, languages and online providers" width="640"></p>

### Voices, local or online

The offline voice runs on your computer. The optional online voice uses one multilingual persona across all languages, so a mixed reply still sounds like one person. Four personas, with previews generated on tap. Change voice, speed, theme or model from **Global settings** in any miniapp — Speak and TextTutor share the same app-wide configuration.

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
| Local AI | `llama-server` (llama.cpp), Vulkan on Linux/Windows, Metal on macOS, CPU fallback; Gemma 4 E2B through LiteRT-LM on Android |
| Built-in models | Gemma 4 E4B (5.23 GB, default), Gemma 4 E2B (3.46 GB), LFM 2.5 1.2B (0.73 GB), from Hugging Face |
| Online AI | Your provider: Chat Completions, Anthropic Messages or Responses API |
| Speech recognition | Whisper small (191 MB) via `whisper-cli`, with voice-activity segmentation |
| Local speech | Supertonic 3 (145 MB) |
| Online speech | Microsoft Edge neural TTS, one multilingual persona across all languages |
| Language labels | `lid.176.ftz` fastText, restricted to the active pair’s two languages |
| Word lookups | Yomitan v3 dictionaries where shipped; cached translation API or the active AI model otherwise |
| Web pages | Real WebView reader mode via `webview_all` + `html_readability`, with a pure-Dart fallback |
| Local video | `media_kit` (libmpv) playback, audio/subtitle track selection and external subtitles on Linux, Windows, macOS and Android |
| Subtitles | `ffmpeg_kit_flutter_new_min` (FFmpeg) converts embedded tracks and SRT/VTT/ASS/SSA/TTML/MicroDVD files to timed cues |
| Files | `unseal` + `charset` for ebook/document text extraction (no OCR) |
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
