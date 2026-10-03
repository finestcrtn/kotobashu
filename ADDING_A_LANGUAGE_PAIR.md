# Adding a language pair — a guide

Written after building the second pair (`ru-en`). The first pair was built
without a guide and every mistake on the list below was made for real, in the
app, by a user. Follow this and a new pair is mostly a writing task.

**The rule that prevents most of the mistakes:**

> **Text that INSTRUCTS the model is always in English, whatever the pair.
> Text the USER reads, taps, or receives as behaviour follows the pair.**

We talk to the model in English because English is what it understands best, and
we *name* the other languages inside the instruction — *"reply in russian"*,
*"translate to russian"*, *"if the user says «да» …"*. A prompt written in
Russian is not more personal to the model; it is a worse instruction.

`test/lang/pack_language_roles_test.dart` is this rule as code. Copy the ru-en
version of that file and point it at your pack; it will tell you which file is
wrong rather than letting you find out in the app.

---

## What you are producing

`references/<pack-id>/` — a folder of **11 files**, seeded into the user's data
directory on first launch and read from there ever after. The user edits these
files directly; that is the point. Never duplicate them into Dart.

| File | Read by | Language | Size in ru-en |
|---|---|---|---|
| `master.md` | model (system prompt) | **English** | 5.5 KB |
| `correct.md` | model (proofreader) | **English** | 6.7 KB |
| `suggest.md` | model (reply chips) | **English** | 3.3 KB |
| `translate.md` | model (translate button) | **English** | 1.0 KB |
| `levels.json` | model (level ladder) | **English** | 4.0 KB |
| `tool-prompts.json` | model (2 hidden calls) | **English** | 1.6 KB |
| `roleplay.json` → `initiator` | model (first turn) | **English** | 0.6 KB |
| `roleplay.json` → `intro` | **user only** | **native** | |
| `roleplay.json` → `approve_replies` | **user only** | **native** | |
| `topics.jsonl` (45) | `question` → user, `target` → practised | native / target | 5.6 KB |
| `scenarios.jsonl` (70) | quoted in the intro | **native** | 14.5 KB |
| `user-voice.json` | `free` → user chats, `roleplay` → practised | native / target | 0.4 KB |
| `checks.json` | matched against typed text | native (+bilingual) | 1.6 KB |

`meta.json` also appears in the folder. **It is bookkeeping, not content** — do
not write it. `LanguagePack.files` is the single list that drives seeding,
placeholders and completeness; everything else is derived from it.

---

## THE LANGUAGE RULE

**Read this before writing a single file. It is the rule that gets broken.**

Every string in a pack is read by exactly one of two audiences, and which one
decides its language. There is no third case.

| Audience | Who is reading it | Language |
|---|---|---|
| **The model** | the LLM, mid-conversation | **English, always** |
| **The user** | the learner, looking at the screen or typing | **native** |
| **The app, teaching** | text the app puts in front of the learner as the thing being learned | **target** |

### Why instructions are always English

The model reads them. Its working language is English, and it is the only
language we can rely on being understood precisely. `master.md` says
*"chatting with a friend who is Russian and is learning English"* — the pack's
own languages are named **inside English instructions**. Writing
`master.md` in Russian does not make it clearer; it makes it a translation of
something that was already unambiguous.

### Why user-side text is native

The user reads it. A learner who does not yet speak the target language cannot be
handed instructions in it. `roleplay.json.intiator` is an instruction to the
model and stays English; `roleplay.json.intro` is the line the user reads when
the app proposes a scene, and it is **native**. `approve_replies` are lines the
*user types*, so they are native too — putting them in the target language means
the learner is asked to approve in a language they cannot read yet.

### The rule in one line

> **If the model will read it, English. If the user will read it, native. If it
> is the thing being taught, target.**

### The failure, and why it is easy to commit

Building `en-ru` (English speaker learning Russian) the `intro`, the `initiator`,
the `approve_replies`, the `suggestion_phrases` and the `topics.jsonl` questions
were all written **in Russian**. Every one of them was backwards, and every one
looked fine in isolation — Russian is the target language, so Russian text in a
Russian pack reads as obviously correct.

It is only wrong when you ask who is reading it. A user who does not speak
Russian cannot approve a roleplay from a line written in Russian, and cannot read
the scene the app proposes. **The test is not "is this the target language?" It
is "who is reading this line?"**

`hallucinations` in `checks.json` is the one genuinely bilingual list, because it
matches what the *model* emits — Whisper artefacts in any language.

---

## Two ways to add a pair

Both paths produce the same folder and obey the same language rule. Pick by who
is doing it, not by which is easier.

| | **Path A — the user** | **Path B — shipping with the app** |
|---|---|---|
| Who | someone using the installed app | us, in the source tree |
| Folder | `references/<id>/`, created by the app's own button | `assets/packs/<id>/`, committed |
| Code changes | **none, ever** | `language_pair.dart`, `language_pack.dart`, `pubspec.yaml` |
| New language codes | impossible — the picker only offers known codes | yes, that is step 1 |
| Ships to everyone | no, that user's install only | yes |
| Verification | `dart run tool/user_pair_check.dart` | the same tool, plus the test suite |

**Path A is not a lesser version of Path B.** It reaches the same place, and the
only thing it cannot do is introduce a language the app has never heard of. If you
are adding a pair the app already has codes for, Path A is the whole job.

---

## Path A — a user creating a pair

No code, no rebuild. The app's **Add a custom pair…** button makes
`references/<id>/` and writes placeholders; the user replaces them.

### A1. Create it

Settings → language pair → **Add a custom pair…**. Pick the two languages. The
folder is `references/<native>-<target>/` and the app refuses to create one that
already ships — that pair is already in the picker.

### A2. Fill in the 11 files

The pair is unusable until the required files are written: an unwritten file
falls back to the shipped English→Japanese text, which is worse than nothing.
`PairRegistry.isSkeleton` treats a file as unwritten while the TODO marker is in
it, so **replace the whole file** — appending below the marker does not count.

Apply the language rule above without exception. For a user who is English and is
learning Russian:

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
| `topics.jsonl` → `target` | **Russian** (target) | the phrase being taught |
| `scenarios.jsonl` (all four fields) | **English** (native) | quoted in the intro |
| `user-voice.json` (both pools) | **English** (native) | sample lines the user says |
| `checks.json` → `approval_words`, `suggestion_phrases` | **English** (native) | matched against typed text |
| `checks.json` → `hallucinations` | both languages | matched against model output |

The whole content of `master.md` describes the app speaking **Russian** to an
**English** speaker. `translate.md` is *"Translate each **English** portion … into
**Russian**"* — source first, destination second.

### A3. Add a dictionary

Drop a Yomitan **v3** zip into `references/<id>/dictionaries/`. That is the
whole procedure. No settings, no registration, no rebuild.

```
references/en-ru/dictionaries/wty-ru-en-gloss.zip
```

The direction matters and is not checked for you: for `en-ru` the learner reads
Russian and needs English, so the zip needs **Russian headwords and English
glosses**. The app will happily load the wrong one and then find nothing.

It is used the moment the pair is selected. The first selection builds a SQLite
database next to the install (tens of seconds); later selections open it. Replace
the zip with a newer one and it rebuilds, because the database is older than the
archive.

Everything the lookup does is read from the dictionary, not from the pair: case
insensitivity, plurals and other inflections, contractions, and near matching for
typos are all decided by what the archive contains.

### A4. Check it

```
dart run tool/user_pair_check.dart ~/.local/share/com.kotoba.kotoba/references <id>
```

Reports discovery, whether every prompt resolves from the folder without falling
back, the levels and roleplay content, and then imports the dictionary and
resolves real taps in the target language. Read it before telling anyone it
works.

---

## Procedure (Path B — shipping inside the app)

### 1. Pick the codes and the id

`target` is the language being **learned**. `native` is the language the user
already speaks. The id is `<native>-<target>` in the order a person says it —
`ru-en` is a Russian speaker learning English.

Add the codes to `lib/src/core/stt/language_pair.dart`, in **three** maps:

```dart
static const scriptFamily = { ..., 'de': 'latin' };   // STT cascade + hasAnyTarget
static const languageNames = { ..., 'de': 'German' };  // the "Translate to X" chip
static const supportedLanguages = [..., 'de'];         // the picker
```

**`scriptFamily` is not optional, and it is not self-documenting about the
failure.** It gates STT's language check *and* the translate button's visibility.
An unknown code falls through to `_ => p.other > 0`, which counts characters
above ASCII that belong to no recognised script. So for a **Latin-script** pair
that is not in the map, plain ASCII text scores `other == 0` — and
**the translate button never appears**, with nothing in the log to say why.

### 2. Write the 11 files into `assets/packs/<id>/`

Start from `assets/packs/ru-en/`. Every file has a `stub` string in
`LanguagePack.files` describing what it is for; read those, they are accurate.

**English instruction files** — `master.md`, `correct.md`, `suggest.md`,
`translate.md`, `levels.json`, `tool-prompts.json`, `roleplay.json.initiator`.
Write them in English and name the other languages. For `translate.md` the shape
is *"Translate each **English** portion … into **Russian**"* — source language
first, destination second, and the direction is **target → native**.

**Native files** — `roleplay.json` (`intro`, `approve_replies`),
`topics.jsonl.question`, all four fields of `scenarios.jsonl`,
`user-voice.json.free`, `checks.json` phrases.

`checks.json` needs two lists and they are load-bearing:

- **`approval_words`** — everything your learners type to say yes. **Missing
  these means no roleplay ever starts**, because every approval is read as a new
  topic. Include the informal forms too, not just the textbook ones.
- **`suggestion_phrases`** — phrases meaning "I propose something else". Keep
  these distinct from approvals; see the substring trap below.

`hallucinations` is multilingual by nature (Whisper artefacts, not language
content) — copy the shipped list unchanged.

### 3. Register the pack in Dart

One `const LanguagePack` in `lib/src/core/lang/language_pack.dart`, added to
`LanguagePack.all`. Copy `ruEn` — about 25 lines of `''` and `const {}` plus two
paths:

```dart
levelsAsset: 'assets/packs/<id>/levels.json',
assetsDir: 'assets/packs/<id>',      // ← this is what makes it asset-backed
```

Then `static const List<LanguagePack> all = [engJp, ruEn, <yourPack>];`

Everything else follows automatically: the picker iterates `all`, seeding runs
off `files`, per-file hashing runs off `files`, discovery finds the folder. **If
you find yourself editing the picker to add a pair, the pack was not registered
in `all` instead.**

### 4. Declare the assets in `pubspec.yaml`

```yaml
  assets:
    - assets/packs/ru-en/        # ← the LEAF folder, with the trailing slash
    - assets/packs/<your-id>/
```

**`assets/packs/` silently includes nothing.** It must be the leaf folder with a
trailing slash.

**No test can catch a wrong entry here.** Every pack test reads the *source tree*
(`assets/packs/<id>/…`), which is present and readable whether or not pubspec
declares it. A missing or wrong entry only shows up in the built bundle — so this
is caught by booting the release binary, not by `flutter test`. That is the
single most important reason step 6 exists.

Then **clear the build cache**, or you will test a stale binary:

```bash
rm -rf .dart_tool/flutter_build build/linux
```

### 5. Copy the pack tests

`test/lang/ru_en_pack_test.dart` → `<id>_pack_test.dart`, repointed at your
folder. It pins the file list, the language of every field, and the counts.
`test/lang/pack_language_roles_test.dart` is the one that matters most — it is
the rule above, as executable code.

Two tests in `test/lang/ru_en_direction_test.dart` are worth copying verbatim:
*"the initiator is English, once the slots are removed"* and *"no substituted
role name goes in verbatim, with nothing to inflect"*.

### 6. Verify — in this order

```bash
flutter test test/lang/                       # the static rules
flutter run tool/roleplay_ru_check.dart       # language stability, real model
flutter run tool/roleplay_approve_check.dart  # approval vs. suggestion routing
```

The two tools drive the **real Gemma** through both shipped packs and exit
non-zero on a drift. They are the reason the last three bugs were found in
minutes rather than by a user. **Rename them to include your pack, or expect
them to keep proving parity for two packs and saying nothing about the third.**

Then boot the release binary against a **copy** of a real data directory, never
the live one:

```bash
cp -a ~/.local/share/com.kotoba.kotoba /tmp/kbcheck/
XDG_DATA_HOME=/tmp/kbcheck ./build/linux/x64/release/bundle/kotoba
grep LANGPACK /tmp/run.log
```

You want all 11 files written, no `FELL BACK` lines, and a second boot
byte-identical.

---

## Mistakes we made, and how to avoid them

Every one of these shipped, was invisible to the test suite, and was found by
someone using the app.

### The pair was registered but the content never loaded

`_applyPack` called `packs.attach(levelSeed: null)` with no `seedFromBundle`.
The folder was created and left empty; every read fell back to eng-jp; the
Japanese consts then self-seeded into the Russian folder. The only symptom was a
log line.

*Avoid:* the switch and boot paths now share one function (`PackActivation.run`)
because they had drifted. **If you add a code path that activates a pack, call
that function, not `attach`.**

### A pack object was built before boot, so it was null forever

`RoleplayModeController` took `content: _content` in its constructor — in
`initState`, before any pack is loaded — and the field was `final`. Every
roleplay used the eng-jp consts: an English intro and the model told to speak
**Japanese**, which it correctly refused (*"I can only talk in English and
Russian right now"*).

*Avoid:* anything holding pack content must be updated when the pack is
activated, not only at construction. There is a gate counting
`_roleplay.setContent(` calls for exactly this reason.

### The scenario values were English while the intro quoting them was Russian

The user read *"Давай разыграем: visa appointment. Я — consular officer, ты —
applicant."* The cause was upstream: `tool-prompts.json` told the extractor to
write its output **in English**.

*Avoid:* **scenarios are written in the native language**, because the intro
quotes them verbatim — which is why eng-jp's are English. The extractor prompt
must say so explicitly; it will not follow from the pair.

### The translate prompt went the wrong way

`translate.md` translated *native → target*. For a Russian learner that is
backwards twice: the reply needing translation is English, and the language the
user can read is Russian. With the prompt inverted, the model echoed its input,
`_clean` saw `t == original` and returned null, and the caller kept the original
— **which looks exactly like a dead button**.

*Avoid:* translate is **target → native**. Always. And note that a null result
and a no-op are indistinguishable to the user.

### The output validator rejected correct translations

`_isDirty` rejected any output containing a Latin letter. Correct for a CJK
target, wrong for a Latin one — Latin is also every brand name, so *«Я работаю в
Google»*, a complete translation, was thrown away and the bubble showed the
untranslated original.

*Avoid:* for a Latin-script target, ask whether the output is still *mostly* the
source script. And gate Japanese romaji token checks to a Japanese target.

### Approving a scenario threw the scenario away

Two independent bugs, both silent:

- The suggestion-signal guard matched on **substrings**, so the suggestion phrase
  *"а давай"* ("how about") matched inside *"да давай"* ("yes, let's") — Russian
  writes the two with the same letters in the same order. The chip you tap to
  agree read as a proposal, and overrode a model that had already agreed.
- The extractor returned `{"setting":"undefined","llm_role":"undefined",…}` —
  **valid JSON with non-empty strings**, so it parsed. Because it was not null,
  the `extracted ?? picked` fallback never ran and the roleplay began with
  `scene: undefined`.

*Avoid:* this is now generic and you inherit the fix — phrase matching is on
token runs, and placeholder values are rejected. **But check your
`approval_words` and `suggestion_phrases` lists for substring collisions** — it is
a property of your language, and the guard's correctness depends on the two lists
not overlapping. `roleplay_approval_test.dart` asserts every word in each list
classifies as itself.

### Four approve chips that all meant "yes"

Offered noise, and four chances for one of them to be misread. **Ship one**, like
eng-jp.

### Language written by transliteration rather than by a speaker

*"Что ты любишь надевать?"* — `надевать` is "to put on right now"; for a standing
habit a Russian speaker says **`носить`**. Also: a question that duplicates
another, and one that is not how anyone asks.

*Avoid:* have a native speaker read the 45 topics and 70 scenarios. This is the
one part of the work a test cannot do for you. 115 short lines is an hour of
someone's time and it is the difference between a usable pack and a textbook.

### "It is a small model" as an explanation

Used to excuse a prompt that had not been run. The model is
**gemma-4-E4B-it-QUASAR-Q4_0**. Stale comments in `lib/` said "1.2B" because
they were written when the app ran LFM2.5-1.2B.

*Avoid:* **run it.** `roleplay_ru_check.dart` takes about two minutes and settles
what an argument cannot.

---

## Things that need no work

Do not touch these when adding a pair:

- **The mistake bank** — pair-scoped already, and records with no `pair` show for
  every pair.
- **Voice previews** — the voices are language-neutral style vectors; one shared
  set is deliberate.
- **The UI chrome** — English whatever the pair, a product decision recorded in
  `PLAN.md`, not an oversight.
- **TTS, STT and the SRS scheduler** — already pair-agnostic.
- **The lookup engine** — already pair-agnostic. It no longer knows what language
  it is looking at; see below.

## Dictionaries

**A pair's dictionary is optional, and the pair decides it.** There is nothing to
write in Dart and no language to declare.

- Shipped: `assets/packs/<pair>/dictionaries/*.zip` — a **Yomitan v3** archive
  (`index.json` at the root, `term_bank_N.json` in 8 positional columns).
- The learner's own: `references/<pair>/dictionaries/*.zip`, which wins over the
  bundled one, so a dictionary can be replaced without touching the install.
- Neither folder present, or no zip in them: **lookup is inert and the tap does
  nothing.** That is a supported state, not an error, and it is what a pair
  without a dictionary looks like.

The archive's own headwords decide what can be looked up. The engine records the
characters that appear in them and expands a tap through those — so a Japanese
dictionary answers for kana and kanji, an English one for Latin letters, and
Cyrillic resolves to nothing in an English dictionary. **Nothing needs declaring
per language**: no script table, no `target == 'ja'` check, no deinflector gate.

Two things that will bite:

- **Declare the leaf folder in `pubspec.yaml`, not the pack folder.** Flutter does
  not recurse into a declared asset directory: `assets/packs/<pair>/` bundles its
  immediate children only, and `dictionaries/x.zip` is silently dropped. The build
  succeeds and says nothing. Declare `assets/packs/<pair>/dictionaries/`.
- **Ship the zip, not the database.** The SQLite is roughly 16× the archive
  (38 MB in, 617 MB out for Jitendex) and is built on the learner's machine on
  first launch, into `dictionaries/<pair>/`. Bundling it would tax every install
  to make one lookup fast.

To check a dictionary before shipping it:

```
dart run tool/dict_pair_probe.dart path/to/dictionary.zip
```

It imports the archive, prints the alphabet it derived, and resolves taps in
sample text — including taps on scripts the dictionary has no headwords for, which
must come back empty.

---

## Reference

| Where | What |
|---|---|
| `assets/packs/ru-en/` | the worked example, all 11 files |
| `assets/packs/ru-en/README.md` | the file-by-file language classification |
| `lib/src/core/lang/language_pack.dart` | `LanguagePack`, `files` (the one list), `all` |
| `lib/src/core/lang/pack_activation.dart` | the single function that activates a pack |
| `lib/src/core/lang/pack_content.dart` | how the 11 files become usable content |
| `test/lang/pack_language_roles_test.dart` | the rule above, as tests |
| `test/lang/roleplay_approval_test.dart` | the approval-routing traps |
| `tool/roleplay_ru_check.dart` | language stability, real model, both packs |
| `tool/roleplay_approve_check.dart` | approve vs. suggestion, real model |
| `tool/pack_switch_sim.dart` | end-to-end switch on a temp dir |
| `current_state.md` §14 | the full history, including why each rule exists |

Commit before starting.
