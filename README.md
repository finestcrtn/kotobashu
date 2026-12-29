<p align="center">
  <img src="docs/assets/kotobashu-github.svg" alt="Kotobashu" width="200" height="80">
</p>

<p align="center"><b>Three language-learning apps in one — speak with an AI partner, learn from real content, and drill with exercises generated locally from any topic.</b></p>

<p align="center">Kotobashu is a free, local-first language-learning suite that runs on your own machine. It combines a real conversation partner, a guided reader/watcher for videos, books, articles and your own anime or movies, and a Duolingo-style exercise builder that can create whole lessons and courses from a topic you type. One shared deck, one dictionary, one voice setup and one model stack power all three — with no subscription and no cloud account required.</p>

<p align="center"><b>9 language pairs built in · 31 supported languages · 16 drill types · local AI · offline after first setup · no subscriptions</b></p>

<p align="center">
  <a href="#why-kotobashu">Why Kotobashu</a> ·
  <a href="#download-and-quick-start">Download</a> ·
  <a href="#speak">Speak</a> ·
  <a href="#texttutor">TextTutor</a> ·
  <a href="#customdrill">CustomDrill</a> ·
  <a href="#shared-features">Shared features</a> ·
  <a href="#how-it-compares">How it compares</a> ·
  <a href="#languages">Languages</a> ·
  <a href="#make-it-yours">Customize</a> ·
  <a href="#technical-details">Technical details</a>
</p>

<p align="center">
  <img src="docs/assets/media/speak.webp" alt="Speak — conversation practice" width="33.3%"><img src="docs/assets/media/texttutor.webp" alt="TextTutor — learn from native content" width="33.3%"><img src="docs/assets/media/customdrill.webp" alt="CustomDrill — locally generated exercises" width="33.3%">
</p>

## Why Kotobashu

Most language tools solve one slice of the problem. A chat partner talks with you but usually has no lesson path. A dictionary extension helps you read but does not teach you to speak. A media reader lets you watch or read native material but leaves you to build your own review system. A gamified course app gives you exercises but locks the content behind a subscription and cannot generate a lesson about *your* topic.

**Kotobashu puts those pieces in one local app and connects them.**

- **Three miniapps, one shared brain** — **Speak**, **TextTutor** and **CustomDrill** share the same language pair, card deck, lookup stack, voices and local models. Add a word while reading, review it later, meet it in a generated drill, and use it in conversation.
- **No subscriptions, no hearts, no energy, no paywall** — the app is free to use, and the local AI setup needs no account, API key or recurring payment. Online AI and online voices are optional add-ons you configure yourself.
- **Works offline after setup** — download the local model and engines once, and the core experience runs on your device: conversation, speech, lookup, reading lessons, generated drills and review. Your content does not have to leave your computer or phone.
- **Working out of the box** — a guided first launch selects a language pair, model and voice. No server to host, no Docker, no Python environment, no prompt engineering, no subscription checkout. The built-in local setup is ready to use.
- **Unusually customizable** — edit the prompts and personas in plain text, choose which of the 16 drill types appear in lessons, pick chunk sizes, swap local/online models, create custom language pairs from 31 languages and share individual lessons or courses as JSON files.
- **Designed for real learning, not just chatting** — corrections with explanations, “how to say” cards, dictionary lookup in context, spaced repetition, mistake tracking, listening drills, typed production, grammar choices, reading comprehension and course progress are all built in.

## Download and quick start

Get the latest builds on the [Releases page](https://github.com/finestcrtn/kotobashu/releases).

| Platform | Package | Notes |
|---|---|---|
| **Android** | `Kotobashu-android-arm64.apk` | Android 11 or newer, arm64. Install the APK directly. |
| **Linux** | `Kotobashu-x86_64.AppImage` | Make executable (`chmod +x`) and run. Local-video playback additionally uses the system `libmpv` package (`sudo apt install libmpv2` or your distro equivalent); everything else works without it. |
| **Windows** | `Kotobashu-windows-x64.zip` | Unzip and run `kotoba.exe`. |
| **macOS — Intel** | `Kotobashu-macos-x64.dmg` | Open the DMG and drag `Kotobashu.app` into Applications. |
| **macOS — Apple Silicon** | `Kotobashu-macos-arm64.dmg` | Open the DMG and drag `Kotobashu.app` into Applications. |

**First launch:** pick your language pair, model and voice. The default local setup downloads models (~5.5 GB) once; after that the core app works offline. You can also configure an online or localhost provider instead of the built-in model.

**Android note:** Android’s package installer may ask you to allow installs from your browser/file manager the first time. No Google Play account is required.

**macOS note:** on the first launch macOS may block an app that is not notarized. Right-click `Kotobashu.app` in Applications and choose **Open**; if it still refuses, go to **System Settings → Privacy & Security** and click **Open Anyway** for Kotobashu, then launch again.

## Three apps in one

| Miniapp | What it is for | What you can do |
|---|---|---|
| **Speak** | Real conversation practice | Talk or type in your target language, get corrected with explanations, use roleplay scenarios, suggested replies and the **How to say** tool. |
| **TextTutor** | Learning with native content | Turn a YouTube video, local anime/movie, book, document, web article or pasted text into a chunk-by-chunk lesson with lookup, translation, grammar explanation and tutor chat. |
| **CustomDrill** | Active practice and review | Generate a lesson or whole course from any topic with the local AI, then play a mixed set of Duolingo-style drills — or build a lesson from words already in your deck. |

Switch between them from the floating **Chat | TextTutor | CustomDrill** selector (**Chat** is the Speak miniapp). Each app keeps its own workspace, but they all read and write the same card deck, language pair and settings.

## Speak

A real speaking partner that also explains what went wrong.

- **Conversation in your target language** — speak with the microphone or type; replies are shown as text and spoken aloud. The app uses the active language pair for both understanding and speech.
- **Corrections that explain** — mistakes are marked on what you said, with a fix and a short reason. Explanations break a reply into chunks with each chunk’s meaning and role, so you build the sentence yourself instead of memorizing a canned answer.
- **Roleplay scenarios** — practise a café order, a train station, a job interview and other situations from the active pair’s scenario pack.
- **Suggested replies** — when you are stuck, get a natural line you can use next without breaking the conversation flow.
- **How to say that** — type or dictate a phrase in your native language and get a natural target-language sentence, a part-by-part breakdown, and an optional explanation. The result can be sent into the chat as your reply.
- **Review how to say it cards** — translated phrases are saved automatically in their own review-only category, with the target-language back spoken by the reviewer. They stay separate from Study All and normal vocabulary lists.
- **Tap any word for lookup** — every word in a reply, correction, translation or explanation can open the shared lookup popup, with one-tap **Add to deck**.

## TextTutor

Turn anything you love into a guided lesson. TextTutor keeps the same chunk-by-chunk flow for every source, so once you learn one source type, every other source works the same way.

### Watch a YouTube video

- Paste a link and use the embedded YouTube player at the top of the lesson.
- Chunks come from the video’s timed subtitles — manual subtitles in your study language first, auto-generated subtitles when needed.
- Opening a chunk plays that exact part of the video and pauses at its end. **Replay chunk** repeats it.
- **Hide/show video** keeps the text in focus; **view mode** plays the video continuously without chunk pauses and keeps the visible chunk in sync.
- YouTube’s own subtitles are hidden because the lesson chunk already shows them.

### Bring your own anime and movies

- Import local **MKV, MP4, MOV, WebM or AVI** files.
- Choose from the real **embedded subtitle tracks** and pick the **audio track** when a file has more than one (original, dub, commentary…). A single track is selected automatically.
- Wrong embedded subtitles or none? Load an external subtitle file: **SRT, WebVTT, ASS/SSA, TTML, MicroDVD** and other common text formats. Speaker labels, karaoke/furigana formatting and stray tags are cleaned out.
- Same controls as YouTube: chunk playback, replay, hide video, view mode, per-chunk translate/explain and tutor chat. The video never leaves your device.

### Read a book, document or web article

- **Paste text or import a file** — `.txt`, EPUB, FB2/FBZ, PDF (text layer only), DOCX/ODT/RTF, Markdown, HTML, MOBI/AZW3 and more. File import opens your system explorer and extracts clean text, including legacy Japanese encodings such as Shift_JIS.
- **Scanned image-only PDFs are refused clearly** instead of producing garbage — there is no fake OCR.
- **Import a web page by link** — it loads in a real web view and extracts the main article like a browser reader mode, stripping navigation, ads and widgets.
- **Chunk sizes** — **Small** (one sentence or lyric line), **Normal** (up to 100 characters), **Big** (200) or **Huge** (400). Sentences are never split in half, and lyric line breaks are preserved. Your choice is remembered.

### Inside every chunk

- **Tap any word** for an instant context-aware lookup and one-tap **Add to deck**.
- **Translate** the chunk for a natural translation. Failed or partial model replies are retried and never leave an empty bubble.
- **Explain** the chunk for a clear block-by-block grammar breakdown in your language.
- **Ask the tutor** — every chunk has its own saved conversation, so you can ask about nuance, get examples, and return later to exactly what you discussed.
- **Auto translate / Auto explain** can run on demand or automatically; manual mode is always available.
- **Resume exactly** — the app remembers your last chunk in every session, including video code.
- **Study cards** from the sessions panel opens the shared Cards page; the gear menu opens **Global settings** next to TextTutor’s own switches.

## CustomDrill

A locally generated exercise app for any topic you type.

### Generate a lesson from any topic

Type a topic and choose a level; the local model builds the lesson in checked stages instead of asking for one giant fragile output:

- **Word bank** — a mix of topic-specific nouns, verbs, adjectives/adverbs and expressions, with real translations in your native language. Topic word itself is filtered out, and translations are checked for script and accuracy.
- **Sentences** — short, specific sentences about the topic using the new words, with exact native translations.
- **Dialogue** — a connected short conversation about the topic.
- **Story** — a short first-person story that reuses words from the bank.
- **Conjugations** — verb forms for the lesson’s verbs where the model can supply them.
- **Graceful optional parts** — if a dialogue, story or conjugation step cannot be generated, that part is simply skipped and the rest of the lesson is still created. Failures are shown clearly instead of breaking the lesson.

Everything is generated locally with the chosen model and cached on your device. Prompts are universal across language pairs, with Japanese-specific token/script rules injected only for Japanese targets.

### 16 drill types, ordered for smooth learning

Drills are ordered from word recognition toward full sentence production and error fixing:

1. **Match pairs** — tap a word and its meaning to pair them.
2. **Multiple choice** — choose the correct meaning of a word or the correct translation of a sentence.
3. **Fill in the blank** — read the sentence and translation, then choose the missing word you just learned.
4. **Word in sentence** — see a learned word and pick the sentence that uses it.
5. **Which sentence is correct?** — pick the correctly built sentence for a translation, with wrong-word, swapped-order and dropped-word distractors.
6. **Word order** — arrange shuffled words into a sentence.
7. **Word bank** — build a sentence from a bank that includes decoy words.
8. **Listening** — hear a word or sentence and choose its meaning.
9. **Tap what you hear** — hear a sentence and tap its words in order from a word bank.
10. **Dialogue** — choose the missing line in a short conversation.
11. **Story** — fill a gap in a short story and answer a comprehension question.
12. **Particle / article** — choose the missing particle, article or preposition.
13. **Conjugation** — pick the correct conjugated verb form.
14. **Type the translation** — type the meaning of a word.
15. **Write the sentence** — type a full sentence translation.
16. **Fix the mistake** — tap the wrong word, then pick the correction.

Choose which drill types are enabled from the **Choose drills** menu; all are on by default and your selection is remembered. Each lesson starts with a short **New words** intro (up to 5 cards), includes lookup on tappable target text and text-to-speech buttons, plays correct/wrong feedback chimes, and has a thin **Skip** link to move on without counting a mistake.

### Mistakes, rounds, courses and resume

- **Mistakes retry** — failed drills come back once in a **Mistakes** pass after the original lesson; the finish screen shows both your first-try score and **Mistakes fixed**.
- **Learn deeper** — after finishing a generated lesson, the finish screen offers **Learn deeper** immediately. It creates a fresh round on the same topic with roughly half old words and half new words, plus fresh sentences/dialogue/story. Completed topics open a centered drill-round selector with **Learn it again**, scrollable **Drill 1 / Drill 2 / …** rows and **Learn deeper**.
- **Courses** — create a whole course from a course topic and level. The local AI plans fitting lesson subtopics (for example a family course can become *Family members → Home life → Family roles → Family events*), then builds every lesson with roughly half of the previous lesson’s words carried forward and the rest new. Lessons unlock one at a time; completing lesson N unlocks N+1. Course progress is saved permanently and survives restarts.
- **Next lesson** — when finishing a lesson that belongs to a course, the finish screen shows **Next lesson** to jump straight into the next unlocked lesson instead of **Learn deeper**.
- **Resume** — if you quit mid-way, only the single most recent unfinished lesson remembers your task and mistake-retry state. Starting another lesson replaces that snapshot; older, never-touched or completed lessons start from task 1.
- **From the end, no lost work** — finish screen offers **Practice again**, **Learn deeper** or **Next lesson** as appropriate, and **Back to lessons**.

### Learn from cards and shared deck

- **Learn from cards** builds a drills lesson from words already in your deck (4–8 words per run), using saved context sentences as hints. It rotates through deck words, remembers used/missed words and resurfaces missed ones first.
- **Cards added elsewhere only** — cards that CustomDrill itself auto-added are excluded from the picker, because those words already have their dedicated lesson drills.
- **Lesson words become cards** — completing a lesson automatically adds its words to the shared SRS deck under the **CustomDrill** category (existing words are skipped). They count in Study All, and the Cards page has a **Study CustomDrill cards (N)** button to isolate them with normal SRS scheduling.
- **Import / export** — share one lesson or one course as a portable JSON file from the share button next to the card-deck button. A course file includes its own lessons and progress. Importing merges courses without reducing saved progress. Whole-pair dumps are never exported.
- **Settings and pair switching** — changing the language pair in global settings updates CustomDrill immediately, with no restart needed.

## Shared features

### One card deck and review system

- Anki-style spaced repetition cards shared by Speak, TextTutor and CustomDrill.
- Study everything, study one language, isolate **CustomDrill** cards or review saved **How to say** phrases.
- **Kanji review for Japanese** — dynamically derived kanji cards from the words already in your deck: one card per distinct kanji, backs list every deck word containing it and the kanji’s full lookup entry. Adding/removing deck words updates the kanji cards automatically; they never change your vocabulary schedule.
- A separate **mistakes bank** keeps the errors you repeat.

### Look up any word

Tap a word in a reply, TextTutor chunk, translation, explanation, tutor answer or drill sentence to open the shared lookup popup. Pairs with a shipped dictionary answer offline; other pairs use cached online translation or the active AI model with full sentence context. One tap adds the word to your deck.

### AI that fits your setup

| Option | What it means |
|---|---|
| **Built-in** | Offline chat with Gemma 4 E2B on Android and a local llama.cpp model on desktop. Download the model once; no cloud account is needed. |
| **Online** | Add your own provider and key (OpenAI, OpenRouter, DeepSeek, Anthropic, others) and choose a model. Chat Completions, Anthropic Messages and Responses APIs are supported. |
| **Localhost / custom** | Point at any OpenAI-compatible server you run yourself, locally or elsewhere. |

Keep multiple providers configured, switch in a tap and rotate keys on one endpoint. Your keys stay in your config; none are shipped with the app.

### Voices

- **Offline voice** runs on your device with Supertonic 3.
- Optional **Microsoft Edge neural TTS** uses one multilingual persona across all languages, so a mixed reply still sounds like one person.
- Choose voice, speed, theme, model and language pair from **Global settings** in any miniapp; all three miniapps share the same configuration.

## How it compares

Kotobashu is not trying to be a clone of any single app. It is built for learners who want several kinds of practice in one private, local tool.

| Tool category | What they do well | What Kotobashu adds |
|---|---|---|
| **Gamified course apps (Duolingo-style)** | Large polished courses, streaks, social features, mobile-first practice. | Generate exercises from **any topic you type**, build whole courses locally, choose drill types, share lessons as files, and practise offline without subscriptions, hearts or energy. It is not a replacement for a huge professionally authored curriculum, but it fills the gap for custom, personal practice. |
| **Dictionary / reader extensions (Yomitan-style)** | Fast browser lookups and Anki integration while reading the web. | A standalone, multi-miniapp app that brings lookup into conversation, video, books, articles and generated drills, with its own SRS deck, mistake tracking and local AI — while still using Yomitan-style dictionaries where shipped. |
| **AI speaking partners** | Cloud conversation practice with strong voices and models. | Local-first conversation with local speech recognition, offline TTS, corrections that explain, roleplay, suggested replies and **How to say** cards — plus reading lessons and drills that reuse the same deck. Optional online providers are supported when you want them. |
| **Media readers / subtitle tools** | Watch or read native material with lookup support. | The same native content becomes chunk-by-chunk lessons with translation, grammar explanation, saved per-chunk tutor chat, playback controls, shared cards and generated drills for the words you meet. |
| **Custom drill / flashcard builders** | Flexible study decks and exercise templates. | Built-in local model generation of topic word lists, sentences, dialogue, stories and conjugations; 16 exercise formats; multi-round topics; sequential courses; automatic deck integration; and per-lesson/course JSON sharing. |

## Languages

Nine pairs ship ready to use, each with its own prompts, levels, topics and roleplay scenarios:

- English → Japanese
- Russian → English
- English → German
- Russian → Japanese
- English → Spanish
- English → French
- English → Korean
- English → Italian
- English → Portuguese (Brazilian)

Need another pair? Create it in settings from any two of the **31 supported languages** (Arabic, Bulgarian, Czech, Danish, German, Greek, English, Spanish, Estonian, Finnish, French, Hindi, Croatian, Hungarian, Indonesian, Italian, Japanese, Korean, Lithuanian, Latvian, Dutch, Polish, Portuguese, Romanian, Russian, Slovak, Slovenian, Swedish, Turkish, Ukrainian, Vietnamese) — no code edits or rebuild.

## Make it yours

Everything the app says to the AI lives in a `references/` folder in the app’s data directory, one subfolder per pair. Open it with any text editor:

- `master.md` — who your conversation partner is and how it replies
- `correct.md` — how mistakes are explained
- `explain.md` — how a reply is broken into chunks for you
- `translate.md`, `suggest.md` — translation and suggested-line prompts
- `topics.jsonl`, `scenarios.jsonl`, `levels.json` — starter topics, roleplay scenarios and level rules

Edit, save, and the app uses your version next time. Change the tone, difficulty or behavior of any tool without rebuilding. Drop a dictionary zip into a pair’s folder and lookups switch to it automatically.

Other customization points:

- Choose which of the 16 drill types appear.
- Create custom language pairs from 31 languages.
- Switch between built-in local AI, your own online provider or a localhost server.
- Choose local or online voices, voice, speed and theme.
- Export and import individual lessons and courses as JSON.

---

## Technical details

For contributors and anyone who wants to know what runs under the hood. You do not need any of this to use the app.

### What runs each part

| Part | What it uses |
|---|---|
| App | Flutter (Android, Linux, Windows, macOS) |
| Local AI | `llama-server` (llama.cpp), Vulkan on Linux/Windows, Metal on macOS, CPU fallback; Gemma 4 E2B through LiteRT-LM on Android |
| Built-in models | Gemma 4 E4B (5.23 GB, default), Gemma 4 E2B (3.46 GB), LFM 2.5 1.2B (0.73 GB), from Hugging Face |
| Online AI | Your provider: Chat Completions, Anthropic Messages or Responses API |
| Speech recognition | TinyASR (17 grouped language packs, ~597 MB total, plus ~4 MB tinylid and Silero VAD): pause-chunked pair-restricted LID and single-language decoding |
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
bash scripts/build-tinyasr.sh --target linux-x64
cp -a engines/tinyasr/linux-x64 build/linux/x64/release/bundle/engines/tinyasr
cp -a /path/to/llama-bin  build/linux/x64/release/bundle/engines/llama-bin
```

### Language packs and prompts

[ADDING_A_LANGUAGE_PAIR.md](docs/ADDING_A_LANGUAGE_PAIR.md) covers the contributor workflow; [CUSTOM_LANGUAGE_PAIRS.md](docs/CUSTOM_LANGUAGE_PAIRS.md) covers custom pairs in an installed app. Instructions are always in English, user-facing text in the learner’s language, lesson text in the target language.

### Model files

- Linux: `~/.local/share/com.kotoba.kotoba/models/`
- Windows: `%LOCALAPPDATA%\com.kotoba.kotoba\models\`
- macOS: `~/Library/Application Support/com.kotoba.kotoba/models/`

### License

Kotobashu is free to use, change and fork. Models and engines keep their own licenses; see [THIRD_PARTY_NOTICES.md](docs/THIRD_PARTY_NOTICES.md).
