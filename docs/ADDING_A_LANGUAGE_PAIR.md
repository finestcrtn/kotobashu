# Adding a language pair

This guide covers both ways to add a language pair to Kotobashu: creating one in
the installed app, and shipping one inside the source tree. It is written to be
platform-independent; where commands differ, both PowerShell (Windows) and POSIX
(macOS/Linux) forms are given.

## The one rule that prevents most mistakes

> **Text that INSTRUCTS the model is always in English, whatever the pair.
> Text the USER reads, taps, or receives as behaviour follows the pair.**

The model understands English best. The other languages are *named inside*
English instructions — "reply in German", "translate to German", "if the user
says «ja» …". A prompt written in the target language is not more personal to
the model; it is a worse instruction.

Every string in a pack is read by exactly one of three audiences, and that
decides its language:

| Audience | Who reads it | Language |
|---|---|---|
| The model | the LLM, mid-conversation | **English, always** |
| The user | the learner, looking at the screen or typing | **native** |
| The lesson | text the app puts in front of the learner as the thing being taught | **target** |

The test is never "is this the target language?" — it is **"who is reading this
line?"** A learner who does not speak German cannot approve a roleplay from a
line written in German, and cannot read a scene description in German.

`test/lang/pack_language_roles_test.dart` is this rule as executable code. Use
it for any new pack.

---

## What you are producing

`references/<pack-id>/` — a folder of **11 files**, seeded into the user's data
directory on first launch and read from there ever after. Users edit these files
directly; that is the point. Never duplicate their content into Dart.

| File | Read by | Language |
|---|---|---|
| `master.md` | model (system prompt) | **English** |
| `correct.md` | model (proofreader) | **English** |
| `suggest.md` | model (reply chips) | **English** |
| `translate.md` | model (translate button) | **English** |
| `levels.json` | model (level ladder) | **English** |
| `tool-prompts.json` | model (two hidden calls) | **English** |
| `roleplay.json` → `initiator` | model (first turn) | **English** |
| `roleplay.json` → `intro` | user only | **native** |
| `roleplay.json` → `approve_replies` | user only | **native** |
| `topics.jsonl` → `question` | user | **native** |
| `topics.jsonl` → `target` | practised | **target** |
| `scenarios.jsonl` (all fields) | quoted in the intro | **native** |
| `user-voice.json` → `free` | user chats | **native** |
| `user-voice.json` → `roleplay` | practised | **target** |
| `checks.json` → phrases | matched against typed text | **native** (+ bilingual) |

`meta.json` also appears in the folder. It is bookkeeping, not content — do not
write it. `LanguagePack.files` is the single list that drives seeding,
placeholders and completeness; everything else is derived from it.

---

## Two ways to add a pair

Both produce the same folder and obey the same rule. Pick by who is doing it.

| | **Path A — the user** | **Path B — shipping with the app** |
|---|---|---|
| Who | someone using the installed app | a contributor in the source tree |
| Folder | `references/<id>/`, created by the app's own button | `assets/packs/<id>/`, committed |
| Code changes | none, ever | `language_pair.dart`, `language_pack.dart`, `pubspec.yaml` |
| New language codes | impossible — the picker offers known codes only | yes, that is step 1 |
| Ships to everyone | no, that install only | yes |

Path A reaches the same place as B. The only thing it cannot do is introduce a
language the app has never heard of.

---

## Path A — a user creating a pair

### A1. Create it

Settings → language pair → **Add a custom pair…**. Pick the two languages. The
folder is `references/<native>-<target>/`; the app refuses to create one that
already ships.

### A2. Fill in the 11 files

The pair is unusable until the required files are written: an unwritten file
falls back to the shipped English→Japanese text, which is worse than nothing.
`PairRegistry.isSkeleton` treats a file as unwritten while the TODO marker is in
it, so **replace the whole file** — appending below the marker does not count.

For an English speaker learning German:

| File | Write it in | Because |
|---|---|---|
| `master.md` | **English** | model instruction |
| `correct.md`, `suggest.md`, `translate.md` | **English** | model instructions |
| `levels.json` | **English** | model instruction |
| `tool-prompts.json` | **English** | model instructions |
| `roleplay.json` → `initiator` | **English** | model instruction |
| `roleplay.json` → `intro` | **English** (native) | the user reads it |
| `roleplay.json` → `approve_replies` | **English** (native) | the user types it |
| `topics.jsonl` → `question` | **English** (native) | the user reads it |
| `topics.jsonl` → `target` | **German** (target) | the phrase being taught |
| `scenarios.jsonl` | **English** (native) | quoted in the intro |
| `user-voice.json` → `free` | **English** (native) | sample lines the user says |
| `user-voice.json` → `roleplay` | **German** (target) | phrases the user practises |
| `checks.json` → phrases | **English** + German | matched against typed/model output |

`master.md` describes the app chatting in **German** to an **English** speaker.
`translate.md` says "Translate each **German** portion … into **English**" —
source first, destination second; the direction is always **target → native**.

### A3. Add a dictionary

Drop a Yomitan **v3** zip into `references/<id>/dictionaries/`. No settings, no
registration, no rebuild:

```
references/en-de/dictionaries/wty-de-en.zip
```

Direction matters and is not checked: for `en-de` the learner reads German and
needs English, so the archive needs **German headwords and English glosses**
(`sourceLanguage: de`, `targetLanguage: en` in `index.json`). The app will load
the wrong one happily and then find nothing.

### A4. Check it

```sh
dart run tool/user_pair_check.dart <references-dir> <pack-id>
```

On Windows, replace `<references-dir>` with the app's data directory plus
`references` (the app prints `AppPaths(data=…)` at startup). The tool reports
discovery, prompt resolution, levels, roleplay content, and real dictionary taps.

---

## Path B — shipping inside the app

### 1. Pick the codes and the id

`target` is the language being **learned**; `native` is the one the user already
speaks. The id is `<native>-<target>` in the order a person says it — `en-de` is
an English speaker learning German.

Add the codes to `lib/src/core/stt/language_pair.dart`, in **three** maps:

```dart
static const languageNames = { ..., 'de': 'German' };     // the "Translate to X" chip
static const scriptFamily = { ..., 'de': 'latin' };       // STT script + translate gate
static const supportedLanguages = [..., 'de'];            // the picker
```

`scriptFamily` is not optional. An unknown Latin-script code falls through to
the generic "other" bucket, and the translate button never appears with nothing
in the log to say why. The list of offered codes is the intersection of all
three engines — see the comment on `supportedLanguages` before extending it.

### 2. Write the 11 files into `assets/packs/<id>/`

Start from `assets/packs/ru-en/` or `assets/packs/en-de/`. Every file has a
`stub` in `LanguagePack.files` describing its purpose; read those.

**English instruction files:** `master.md`, `correct.md`, `suggest.md`,
`translate.md`, `levels.json`, `tool-prompts.json`, `roleplay.json.initiator`.
Name the other languages inside the English text. `translate.md` is
"Translate each **German** portion … into **English**" — target → native, always.

**Native files:** `roleplay.json` (`intro`, `approve_replies`),
`topics.jsonl.question`, all four fields of `scenarios.jsonl`,
`user-voice.json.free`, `checks.json` phrases.

**Target files:** `topics.jsonl.target`, `user-voice.json.roleplay`.

`checks.json` needs two load-bearing lists:

- **`approval_words`** — everything learners type to say yes, including
  informal forms. Missing these means no roleplay ever starts, because every
  approval is read as a new topic.
- **`suggestion_phrases`** — phrases meaning "I propose something else". Keep
  them distinct from approvals; see the substring trap below.

`hallucinations` is multilingual by nature (speech-model artefacts, not
language content) — copy the shipped list unchanged.

### 3. Register the pack in Dart

Add one `const LanguagePack` in `lib/src/core/lang/language_pack.dart` and append
it to `LanguagePack.all`:

```dart
static const LanguagePack enDe = LanguagePack(
  id: 'en-de',
  title: 'English → Deutsch',
  target: 'de',
  native: 'en',
  // asset-backed packs leave the Dart content fields empty
  warmupProbe: 'Guten Tag.',
  levelsAsset: 'assets/packs/en-de/levels.json',
  assetsDir: 'assets/packs/en-de',
);
static const List<LanguagePack> all = [engJp, ruEn, enDe];
```

Everything else follows automatically: the picker iterates `all`, seeding runs
off `files`, per-file hashing runs off `files`, discovery finds the folder. If
you find yourself editing the picker to add a pair, the pack was not registered
in `all` instead.

### 4. Declare the assets in `pubspec.yaml`

```yaml
  assets:
    - assets/packs/en-de/
    - assets/packs/en-de/dictionaries/
```

Both lines are needed. `assets/packs/` alone silently includes nothing, and
Flutter does not recurse into a declared directory — `assets/packs/en-de/`
bundles immediate children only and drops `dictionaries/wty-de-en.zip`. No unit
test catches this: pack tests read the source tree, which is present whether or
not pubspec declares it. A wrong entry only shows up in the built bundle.

Then clear the build cache so you do not test a stale binary:

```sh
flutter clean          # Windows and POSIX alike
# or, to target just the build outputs:
# PowerShell: Remove-Item -Recurse -Force .dart_tool/flutter_build, build/windows
# POSIX:      rm -rf .dart_tool/flutter_build build/linux
```

### 5. Copy the pack tests

`test/lang/ru_en_pack_test.dart` → `<id>_pack_test.dart`, repointed at your
folder. It pins the file list, the language of every field, and the dictionary
direction. `test/lang/pack_language_roles_test.dart` is the rule above as tests;
`test/lang/roleplay_approval_test.dart` covers the approval-routing traps.

Two direction tests are worth copying verbatim: *"the initiator is English,
once the slots are removed"* and *"no substituted role name goes in verbatim,
with nothing to inflect"*.

### 6. Verify — in this order

```sh
flutter test test/lang/
dart run tool/user_pair_check.dart <references-dir> <id>
```

The second command drives the real resolver and dictionary. Rename the roleplay
QA tools (`tool/roleplay_ru_check.dart`, `tool/roleplay_approve_check.dart`) to
include your pack, or they will keep proving parity for the older packs and say
nothing about yours.

Then boot the **release** build against a **copy** of a real data directory,
never the live one. The app logs its data root as `AppPaths(data=…)` on every
launch. Temporarily move the real directory aside, put a copy in its place, run
the release binary, and inspect the log for `LANGPACK`:

- all 11 files should be written,
- no `FELL BACK` lines,
- a second boot should be byte-identical.

Windows release binary:

```powershell
.\build\windows\x64\runner\Release\kotoba.exe
```

POSIX equivalents:

```sh
./build/linux/x64/release/bundle/kotoba      # Linux
open build/macos/Build/Products/Release/kotoba.app   # macOS
```

---

## Dictionaries

A pair's dictionary is optional, and the pair decides it. Nothing is written in
Dart and no language is declared.

- Shipped: `assets/packs/<pair>/dictionaries/*.zip` — a **Yomitan v3** archive
  (`index.json` at the root, `term_bank_N.json` rows in 8 positional columns).
- The learner's own: `references/<pair>/dictionaries/*.zip`, which wins over the
  bundled one.
- Neither folder present: **lookup is inert and the tap does nothing.** That is
  a supported state, not an error.

The archive's own headwords decide what can be looked up. Its `sourceLanguage`
is the language the learner reads; `targetLanguage` is the gloss language. The
engine derives the alphabet from the headwords, so no per-language script table
or deinflector gate is needed.

Two things that will bite:

- **Declare the leaf folder in `pubspec.yaml`, not the pack folder** (see step 4).
- **Ship the zip, not the database.** SQLite is roughly 16× the archive and is
  built on the learner's machine on first launch.

To check a dictionary before shipping it:

```sh
dart run tool/dict_pair_probe.dart path/to/dictionary.zip
```

---

## Common pitfalls

These are all silent in the test suite and only show up when someone uses the
app.

- **The pack was registered but the content never loaded.** Call the single
  activation function (`PackActivation.run`) from any new code path, not
  `attach` directly — the two drifted once and left a folder empty.
- **A pack object was built before boot, so it was null forever.** Anything
  holding pack content must be updated when the pack is activated, not only in
  a constructor.
- **Scenario values written in the target language while the intro quoting
  them is native.** Scenarios are native because the intro quotes them verbatim;
  the extractor prompt must say so explicitly.
- **The translate prompt went the wrong way.** Direction is always
  target → native. With it inverted, the model echoes its input, the cleaner
  returns null, and the caller keeps the original — which looks exactly like a
  dead button.
- **The output validator rejected correct translations.** For a Latin-script
  target, ask whether the output is still *mostly* the source script; strict
  "any Latin letter" rules throw away brand names and correct translations.
- **Approving a scenario threw the scenario away.** Phrase matching is on token
  runs and placeholder JSON values are rejected — but check your own
  `approval_words` and `suggestion_phrases` for **substring collisions**; it is
  a property of your language and the guard depends on the two lists not
  overlapping.
- **Several approve chips that all mean "yes".** Ship one.
- **Language written by transliteration rather than by a speaker.** Have a
  native speaker read the topics and scenarios; a test cannot do this part.
- **"It is a small model" as an explanation for an unrun prompt.** Run the QA
  tools; they settle in minutes what an argument cannot.

---

## Things that need no work

Do not touch these when adding a pair:

- the mistake bank — pair-scoped already;
- voice previews — the voices are language-neutral style vectors;
- the UI chrome — English whatever the pair, a product decision;
- TTS, STT and the SRS scheduler — already pair-agnostic;
- the lookup engine — it derives everything from the dictionary.

## Reference

| Where | What |
|---|---|
| `assets/packs/ru-en/`, `assets/packs/en-de/` | worked examples, all 11 files |
| `assets/packs/en-de/README.md`-style file-by-file notes | language classification |
| `lib/src/core/lang/language_pack.dart` | `LanguagePack`, `files`, `all` |
| `lib/src/core/lang/pack_activation.dart` | the single activation function |
| `lib/src/core/lang/pack_content.dart` | how the 11 files become usable content |
| `lib/src/core/stt/language_pair.dart` | code names, scripts, picker list |
| `test/lang/pack_language_roles_test.dart` | the language rule as tests |
| `test/lang/roleplay_approval_test.dart` | approval-routing traps |
| `tool/user_pair_check.dart` | discover, activate, resolve real dictionary taps |
| `tool/dict_pair_probe.dart` | import a dictionary and probe it headlessly |
| `tool/pack_switch_sim.dart` | end-to-end switch on a temp directory |

Commit before starting.
