<div align="center">

<img src="docs/assets/kotobashu-github.svg" alt="Kotobashu" width="200">

# Learn languages your way.

**Speak with an AI partner. Learn from real content. Create your own lessons.**

A free, local-first language-learning suite that brings three powerful tools together in one app. Practice conversations, study your favorite books and videos, and generate entire courses about anything you want.

No subscriptions. No mandatory cloud AI. No accounts. Your learning stays on your device.

**Any pair of 31 supported languages · Universal prompts · Duolingo-style exercises · Works offline**

[Download](#download) · [How it's different](#how-kotobashu-is-different) · [Features](#features) · [Languages](#languages) · [Customization](#make-it-yours) · [Technical details](#technical-details)

</div>

<p align="center">
  <img src="docs/assets/media/speak.webp" width="33.3%" alt="Speak"><img src="docs/assets/media/texttutor.webp" width="33.3%" alt="TextTutor"><img src="docs/assets/media/customdrill.webp" width="33.3%" alt="CustomDrill">
</p>

## Three ways to learn. One shared app.

| Miniapp | What it does |
| --- | --- |
| **Speak** | Practice real conversations with an AI partner that corrects and explains your mistakes. |
| **TextTutor** | Learn from YouTube, anime, movies, books, documents and articles. |
| **CustomDrill** | Generate personalized lessons, exercises and entire courses about any topic. |

All three share the same vocabulary deck, dictionary, language settings, voices and AI models.

Learn a word in a video, review it with flashcards, encounter it in an exercise, and use it in a conversation.

## Features

### Speak — Your personal AI conversation partner

<p align="center">
  <img src="docs/assets/media/speak.webp" width="33.3%" alt="Speak interface">
</p>

Practice speaking naturally instead of memorizing isolated phrases.

- **Voice and text conversations** — Speak or type and receive natural replies in your target language, with spoken responses.
- **Smart corrections** — Mistakes are highlighted with corrected versions and explanations.
- **Sentence breakdowns** — Understand how sentences are constructed, piece by piece.
- **Roleplay** — Practice real-life situations like ordering at a café, traveling or attending a job interview.
- **Suggested replies** — Get natural suggestions when you don't know what to say next.
- **How to say** — Describe something in your native language and get a natural translation, breakdown and explanation.
- **Phrase review** — Automatically save translated phrases for later practice.
- **Instant word lookup** — Tap any word in conversations, corrections or explanations to see its meaning and save it.

### TextTutor — Learn from what you actually enjoy

<p align="center">
  <img src="docs/assets/media/texttutor.webp" width="33.3%" alt="TextTutor interface">
</p>

Turn authentic content into interactive language lessons. Watch, read and learn without constantly switching between apps.

**YouTube**

- Paste a video link and study using its subtitles.
- Follow the video chunk by chunk, with synchronized playback.
- Replay individual chunks or watch continuously.

**Anime and movies**

- Import local MKV, MP4, MOV, WebM and AVI videos.
- Select embedded audio and subtitle tracks.
- Load external subtitles, including SRT, WebVTT, ASS/SSA, TTML and MicroDVD.
- Watch and study entirely offline.

**Books, documents and articles**

- Import EPUB, FB2/FBZ, PDF (text-based), DOCX, ODT, RTF, Markdown, HTML, MOBI/AZW3 and TXT.
- Paste text directly.
- Open web articles in an integrated reader that extracts the main content without advertisements and unnecessary page elements.
- Supports Japanese legacy encodings such as Shift_JIS.

**Learn with every sentence**

- Tap words for contextual dictionary lookup.
- Translate entire chunks.
- Get grammar and sentence-structure explanations.
- Ask an AI tutor questions about individual chunks and revisit previous discussions.
- Adjust text chunk sizes and font sizes to suit your learning style.
- Automatically translate or explain content, or do it manually.
- Resume exactly where you left off.

### CustomDrill — Create your own language courses

<p align="center">
  <img src="docs/assets/media/customdrill.webp" width="33.3%" alt="CustomDrill interface">
</p>

Why follow a fixed curriculum when you can learn exactly what interests you?

Enter any topic, choose a level from Beginner to Advanced, and let the local AI build a complete lesson.

**Generated lessons include:**

- Vocabulary with translations.
- Example sentences using newly learned words.
- Dialogues based on the topic.
- Short stories that reuse lesson vocabulary.
- Verb conjugations where supported.

**Grammar mode** — pick the “Grammar” tab and type any grammar point (modal verbs, the potential form, beginner grammar). Kotobashu explains how it works with key patterns and examples, then builds focused practice: pick the correct sentence, fill in the right grammar form, arrange words, fix mistakes and type the missing form. No level selection or word bank — just grammar practice, similar to JLPT-style questions.

**Duolingo-style exercises** — match words and meanings, fill in blanks, arrange sentences, listen and type, fix mistakes, and more. You can choose which exercise formats appear in your lessons.

**Go beyond individual lessons**

- Generate entire courses with AI-created subtopics and sequentially unlocked lessons.
- Learn deeper with additional rounds that combine previously learned and new vocabulary.
- Retry mistakes after completing a lesson.
- Generate exercises from words already in your vocabulary deck.
- Resume unfinished lessons.
- Choose which exercise types appear in your lessons.
- Export and import individual lessons and courses as portable JSON files.

### Shared learning tools

All three miniapps contribute to one learning system.

- **Spaced repetition** — Anki-style flashcards help you review vocabulary at the right time.
- **Mistake tracking** — Keep a separate collection of mistakes you repeatedly make.
- **Contextual dictionary** — Look up words throughout the entire app and add them to your deck with one tap.
- **Kanji review** — Automatically generate kanji cards from your Japanese vocabulary, including their readings and associated words.
- **How to say review** — Practice phrases saved from translations separately from your regular vocabulary.
- **Text-to-speech** — Hear vocabulary and sentences while studying.

## Your AI, your choice

Kotobashu doesn't lock you into a particular AI provider.

| Setup | Description |
| --- | --- |
| **Built-in local AI** | Run models directly on your device. No account, API key or subscription. |
| **Online AI** | Connect your own provider and API key, choosing from available models. |
| **Localhost / custom** | Connect to an OpenAI-compatible server running on your machine or elsewhere. |

Supported online providers include OpenAI, OpenRouter, DeepSeek, Anthropic and others.

Supported API formats:

- Chat Completions
- Anthropic Messages
- Responses API

Configure multiple providers, switch between them instantly and rotate API keys on the same endpoint. Your API keys are stored in your configuration and are never bundled with the app.

## Voices

- **Offline TTS** — Generate speech locally using Supertonic 3.
- **Online TTS** — Optional Microsoft Edge neural voices.
- **Multilingual voices** — Online voices use a consistent voice persona across supported languages, including mixed-language replies.
- **Customization** — Select your voice and adjust speech speed.

## Download

Get the latest version for your platform from the [GitHub Releases page](https://github.com/finestcrtn/kotobashu/releases).

| Platform | Download | Requirements |
| --- | --- | --- |
| Android | `Kotobashu-android-arm64.apk` | Android 11+, ARM64 |
| Linux | `Kotobashu-x86_64.AppImage` | x86_64 |
| Windows | `Kotobashu-windows-x64.zip` | x64 |
| macOS (Intel) | `Kotobashu-macos-x64.dmg` | Intel |
| macOS (Apple Silicon) | `Kotobashu-macos-arm64.dmg` | Apple Silicon |

### Getting started

1. Download the package for your operating system.
2. Install or launch Kotobashu.
3. Choose your language pair, AI model and voice.
4. Let the app download the required models and engines.
5. Start learning!

The app downloads the local AI model, speech recognition packs and voice engine you choose during setup. Once setup is complete, the core learning experience works offline.

**Platform-specific notes**

- **Android:** Install the APK directly. You may need to allow installations from your browser or file manager.
- **Windows:** Extract the ZIP and run `kotoba.exe`.
- **Linux:** Make the AppImage executable with `chmod +x Kotobashu-x86_64.AppImage` and launch it. Local video playback additionally requires `libmpv` (for example, `sudo apt install libmpv2`).
- **macOS:** Open the DMG and drag Kotobashu into Applications. If macOS blocks the first launch, right-click the app and select Open, or use System Settings → Privacy & Security → Open Anyway.

## How Kotobashu is different

| Compared with | What Kotobashu offers |
| --- | --- |
| Gamified learning apps | Generate your own lessons and courses about any topic, without subscriptions, hearts or energy systems. |
| AI conversation partners | Local conversation practice with corrections, roleplay, speech and vocabulary review. |
| Dictionary extensions | A complete standalone learning environment that connects reading, conversations and exercises. |
| Video and book readers | Turn authentic content into interactive lessons with translations, explanations and saved tutor conversations. |
| Flashcard and drill builders | Generate vocabulary, sentences, dialogues, stories and Duolingo-style exercises with local AI. |

Kotobashu isn't intended to replace every specialized language-learning tool. It's meant to bring the most useful parts together in one customizable, private learning environment.

## Languages

**Every pair of the 31 supported languages works out of the box.** Pick the language you speak and the language you are learning in Settings → Language pair — no pair files, downloads or setup are needed.

Arabic, Bulgarian, Czech, Danish, German, Greek, English, Spanish, Estonian, Finnish, French, Hindi, Croatian, Hungarian, Indonesian, Italian, Japanese, Korean, Lithuanian, Latvian, Dutch, Polish, Portuguese, Romanian, Russian, Slovak, Slovenian, Swedish, Turkish, Ukrainian and Vietnamese.

Prompts are universal across pairs. Language-specific rules (for example Japanese kana/kanji and no-romaji rules) are injected automatically when that language is the target, and can be edited in Settings → Prompts.

## Make it yours

Kotobashu adapts to you, not the other way around. Every part of the app's "brain" can be shaped from inside the app — no code, config files or rebuilding required.

**Customize every AI interaction**

- Make the conversation partner more patient, more direct, more formal, more casual, or a persona you invent.
- Tune how corrections, sentence explanations, translations, suggested replies and word lookups are written and explained.
- Refine TextTutor's translations, explanations and tutor replies, and CustomDrill's lesson generation tools for the style and difficulty you want.
- Add your own reusable instructions for every language pair, only your target language, or only your native language.
- Create and save personas for the whole app or for the languages you are learning.
- If something doesn't work the way you like, edit the prompt in **Settings → Prompts** and get a better result. Reset anything — or everything — back to the defaults with one tap.

**More ways to make it yours**

- Choose any pair from the 31 supported languages.
- Choose which exercise types appear in lessons.
- Adjust TextTutor chunk sizes and font sizes.
- Switch between local, online and custom AI providers.
- Choose voices, speech speed and themes.
- Add your own Yomitan-compatible dictionary ZIP files for a pair; pairs without a dictionary fall back to online or LLM lookup.
- Export and import individual lessons and courses.

---

## Technical details

For developers, contributors and anyone interested in how the app works.

### Technology stack

| Component | Technology |
| --- | --- |
| Application | Flutter (Android, Linux, Windows, macOS) |
| Desktop local AI | `llama-server` (llama.cpp), Vulkan, Metal and CPU fallback |
| Android local AI | Gemma 4 E2B through LiteRT-LM |
| Built-in models | Gemma 4 E4B (5.23 GB), Gemma 4 E2B (3.46 GB), Qwen3.5 0.8B (0.56 GB) |
| Online AI | Chat Completions, Anthropic Messages and Responses APIs |
| Speech recognition | TinyASR, 17 grouped language packs (~597 MB total), TinyLID and Silero VAD |
| Local TTS | Supertonic 3 |
| Online TTS | Microsoft Edge neural TTS |
| Language identification | fastText `lid.176.ftz`, restricted to the active language pair |
| Dictionaries | Yomitan v3 dictionaries, cached translation API or active AI model |
| Web reader | `webview_all`, `html_readability`, pure-Dart fallback |
| Video playback | `media_kit` / libmpv |
| Subtitle processing | FFmpeg via `ffmpeg_kit_flutter_new_min` |
| Document extraction | `unseal` and `charset` |

### Build from source

See the dedicated documentation for complete platform-specific instructions:

- [BUILD.md](BUILD.md)
- [ENGINES.md](ENGINES.md)
- [Online TTS](docs/ONLINE_TTS.md)
- [Third-party notices](docs/THIRD_PARTY_NOTICES.md)

Basic Linux build example:

```bash
git clone https://github.com/finestcrtn/kotobashu.git
cd kotobashu/app

flutter pub get
flutter build linux --release

mkdir -p build/linux/x64/release/bundle/engines

bash scripts/build-tinyasr.sh --target linux-x64

cp -a engines/tinyasr/linux-x64 \
  build/linux/x64/release/bundle/engines/tinyasr

cp -a /path/to/llama-bin \
  build/linux/x64/release/bundle/engines/llama-bin
```

### Model storage

Models are stored in the following locations:

| Platform | Directory |
| --- | --- |
| Linux | `~/.local/share/com.kotoba.kotoba/models/` |
| Windows | `%LOCALAPPDATA%\com.kotoba.kotoba\models\` |
| macOS | `~/Library/Application Support/com.kotoba.kotoba/models/` |

### Language support

Prompts are universal and language-pair agnostic: the active pair's language names are injected at runtime, together with any language-specific rule injections. Any two of the 31 supported languages work without adding files. Non-prompt content (topics, scenarios, roleplay text, approval words) is organised per language and paired at runtime; dictionaries remain optional per pair and fall back to online or LLM lookup.

### License

Kotobashu is free to use, modify and fork.

Individual AI models, speech engines and third-party components retain their respective licenses. See [THIRD_PARTY_NOTICES.md](docs/THIRD_PARTY_NOTICES.md) for details.

---

<div align="center">

**Learn what you want. The way you want.**

[Download Kotobashu](https://github.com/finestcrtn/kotobashu/releases) · [Explore the source code](https://github.com/finestcrtn/kotobashu)

</div>
