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

`references/<pack-id>/` — a folder of **12 files**, seeded into the user's data
directory on first launch and read from there ever after. Users edit these files
directly; that is the point. Never duplicate their content into Dart.

| File | Read by | Language |
|---|---|---|
| `master.md` | model (system prompt) | **English** |
| `correct.md` | model (proofreader) | **English** |
| `suggest.md` | model (reply chips) | **English** |
| `translate.md` | model (translate button) | **English** |
| `explain.md` | model (explain button) | **native** — its output is the learner's language |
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

The complete, user-facing walkthrough — folder locations, a worked
Russian → German example, dictionary rules, a troubleshooting table and the
list of things not to do — lives in
[CUSTOM_LANGUAGE_PAIRS.md](CUSTOM_LANGUAGE_PAIRS.md). The summary below is for
contributors who need to know what a user can and cannot change.

### A1. Create it

Settings → language pair. The picker has two separate sections:

- **Ready-made pairs** — choose **I speak** then **I am learning** from the
  languages that actually occur in shipped pairs. Selecting the target activates
  that pair immediately. No scrolling through every installed combination, and
  no invalid combinations in the list.
- **Custom language pairs** — two selectors over all 31 languages, a
  **Create custom pair** button, and an expandable guide. A combination that
  already ships is refused here with a pointer to the section above. Creating a
  pair writes an empty folder under `references/<native>-<target>/`; it is not
  activated until its files are written and it is selected again.

A pair belongs to a **chat**, not to the app globally. Changing the pair in
settings starts a new chat with that pair (an empty chat is simply retagged),
and switching back to an older chat reapplies the pair it was created with. This
is why a Japanese transcript never silently continues in German.

### A2. Fill in the 12 files

The pair is unusable until the required files are written: an unwritten file
falls back to the shipped English→Japanese text, which is worse than nothing.
`PairRegistry.isSkeleton` treats a file as unwritten while the TODO marker is in
it, so **replace the whole file** — appending below the marker does not count.

For an English speaker learning German:

| File | Write it in | Because |
|---|---|---|
| `master.md` | **English** | model instruction |
| `correct.md`, `suggest.md`, `translate.md` | **English** | model instructions |
| `explain.md` | **native** | the breakdown is written for the learner |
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
`explain.md` is the exception to "instructions in English": it must both instruct
and answer in the **native** language, because the user reads it and the target
words appear only as the quoted words being explained.

### A3. Add a dictionary

Drop a Yomitan **v3** zip into `references/<id>/dictionaries/`. No settings, no
registration, no rebuild. A discovered (user-created) pack declares the online
backend by default, but the app switches it to the local dictionary as soon as
a zip is present in that folder — a shipped pack keeps its declared backend.
This makes the folder contract true for custom pairs:

```
references/en-de/dictionaries/en-de.zip
```

Direction matters and is not checked. A German-headword / English-gloss archive
answers taps on German chat text with English meanings; an English-headword /
German-gloss archive does the reverse. Pick the one matching the text you want
to tap. The app loads either one happily, so the wrong direction simply finds
nothing — check `index.json` (`sourceLanguage` / `targetLanguage` when present)
and sample a headword before trusting it.

`index.json` must sit at the archive **root**, with `term_bank_N.json` files
beside it. Archives that wrap everything in a top-level folder are rejected.

**Replacing a dictionary:** a zip in the user folder overrides the bundled one
with no rebuild, but the SQLite is cached by *zip filename*. Dropping a new zip
under the same name silently reuses the old database. Give the replacement a
**different filename**, or delete
`<data-dir>/dictionaries/<pair>/<old-name>.db` (and its `-wal`/`-shm` files),
to force a fresh import. For a **bundled** dictionary you must also rebuild the
app, and delete the previously extracted copy from
`<data-dir>/dictionaries/<pair>/`, since bundled zips are extracted only when
absent.

### A4. Check it

```sh
dart run tool/user_pair_check.dart <references-dir> <pack-id>
```

On Windows, replace `<references-dir>` with the app's data directory plus
`references` (the app prints `AppPaths(data=…)` at startup). The tool is generic:
pass any `<pack-id>`, including one the app never shipped. It reports discovery,
prompt resolution, levels, roleplay content, and the lookup the pair actually
uses — a real dictionary import plus headword taps when a zip is present, or
the API resolver, curated seed and cached taps when it is not.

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

### 2. Write the 12 files into `assets/packs/<id>/`

Start from `assets/packs/ru-en/` or `assets/packs/en-de/`. Every file has a
`stub` in `LanguagePack.files` describing its purpose; read those.

**English instruction files:** `master.md`, `correct.md`, `suggest.md`,
`translate.md`, `levels.json`, `tool-prompts.json`, `roleplay.json.initiator`.
Name the other languages inside the English text. `translate.md` is
"Translate each **German** portion … into **English**" — target → native, always.

**THE TRAP THAT BROKE `ru-jp` — read this before copying anything.** "Instruction
file in English" means the *prose that tells the model what to do* is English.
It does **not** mean the examples, the language the model is told to speak, or
the level rules may be English. For a Russian-native pair:

- `levels.json` is **pair-specific**, even though eng-jp happens to use
  `assets/levels.json`. The root file says "speak mostly in English", which is
  correct only for English-native pairs. A Russian-native pair MUST ship its own
  `levels.json` saying "speak mostly in RUSSIAN … fall back to RUSSIAN". The level
  block is injected into `{level}` AFTER the master prompt's own rules, so a
  copied English level block silently overrides the pair and makes the model
  answer in the wrong language.
- `suggest.md` chips are what the learner taps to SPEAK: they must be in the
  TARGET language (Japanese for ru-jp), with kana/kanji only. Every `Friend:`,
  `BAD:`, `GOOD:` example must be in the native or target language. A blind
  English→Japanese replace leaves "Use contractions: yeah, nah, idk" and
  "When writing Japanese, use Latin letters ONLY" behind — both are wrong.
- `master.md` examples of what the user or assistant says must be Russian and/or
  Japanese. Keep the English strings only in the "NEVER say things like …"
  rule lists, where they are explicitly negative examples.
- `correct.md` explanations, `explain.md`, `roleplay.json` intro/approve chips,
  `topics.jsonl.question`, `scenarios.jsonl`, `user-voice.json.free`,
  `checks.json` approval words and `translation_seed.json` POS tags all follow
  the native/target rule. A "some Cyrillic somewhere" test is not enough: a
  Russian question asking "Why are you learning English?" passes such a test
  while being wrong. Check EVERY row and assert the third language is absent.

No language other than native and target is allowed in anything the user can
see or the model can speak. English is permitted only as instruction prose.

**Fixing a shipped file after release:** the first launch copies each bundled
file into `references/<pack>/`, and `meta.json` records that copy's hash. The
file then belongs to the user. If you correct a bundled prompt later, the copy
is only replaced on the next app launch, and only when `meta.json` still records
that the on-disk file matches the old shipped text. To verify a fix locally, run
the app once (or call `PackStore.ensure` with the new seed) and inspect both the
file and `meta.json`. A fix that only changes `assets/` has NOT reached an
installed app until that sync happens.

**Native file:** `explain.md` — instructions AND worked examples in the native
language. The other four prompts stay in English. Its shape is a list of
meaningful **chunks** from the TARGET parts of the last assistant line, each on
one line as `CHUNK - meaning; role in the sentence`. No summary, no skeleton, no
whole-sentence translation (the translate tool owns that), and no mention of
native-language words. A native-only reply yields the sentinel `(none)`, which
the app turns into "no bubble".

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
bundles immediate children only and drops `dictionaries/en-de.zip`. No unit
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

The pack test is not optional: copy the `ru_jp_pack_test.dart` pattern and assert
the **absence** of the third language in every row of `topics.jsonl`,
`scenarios.jsonl`, `user-voice.json`, `checks.json` and in every `GOOD:`/`BAD:`/
`Friend:`/`User:` example line of the prompts. Also assert the pair-specific
`levels.json` names the correct native fallback language. The `ru-jp` bug existed
for exactly as long as the tests only checked "contains some Cyrillic" on the
first row and never read the level file.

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

A pair resolves a tapped word through one of **two backends**. The choice is a
flag on the `LanguagePack` (`LookupBackend`), never guessed from a tap: a pair
like en-de has Latin headwords on both sides, so script detection cannot decide.

| Backend | Pack flag | Needs a dictionary? | Offline? |
|---|---|---|---|
| Local Yomitan dictionary (default) | `LookupBackend.dictionary` | yes | always |
| Translation API fallback | `LookupBackend.google` | no | cached words work; new words need network |
| Local/active LLM lookup | `LookupBackend.llm` (user setting) | no | always works with the active AI model; slower |

The API fallback is Google Translate via the unofficial `translate_a/single`
endpoint — no key, no glossary round trip, no MyMemory. See "Translation API
fallback" below for the cache, the card states and the curated seed.

Both backends implement the same `WordResolver` interface, so the popup, the
tap geometry and "add to deck" are shared. Adding a backend never changes how
an older pair looks up words.

### Local Yomitan dictionary (default)

A zip with `index.json` at the root and `term_bank_N.json` rows in 8 positional
columns. Shipped at `assets/packs/<pair>/dictionaries/*.zip`, or dropped by the
learner at `references/<pair>/dictionaries/*.zip` (which wins). The headwords
decide what can be looked up: a native-language word absent from the target
lexicon simply gives no result. Check a dictionary with:

```sh
dart run tool/dict_pair_probe.dart path/to/dictionary.zip
```

Declare the **leaf** folder in `pubspec.yaml`, not the pack folder (see step 4),
and ship the zip rather than the database: SQLite is roughly 16× the source and
is built on the learner's machine on first launch.

### Translation API fallback

Pairs that ship no dictionary — and every custom pair — use Google Translate
instead of leaving lookup inert. No bundled asset and no SQLite are involved.

**Japanese targets are the exception to "no SQLite".** Japanese has no spaces,
so the API backend cannot use the character-run rule that works for German: a
tap would send a whole clause to Google. `ru-jp` therefore passes the shared
Jitendex lexicon (the one already bundled for `eng-jp`) to
`GoogleLookupResolver` as a **boundary oracle**. `LookupEngine` maps the tap to
the full headword; only the popup span comes from the dictionary — the API is
asked to translate the real pair direction, with no glossary round trip.
No second database is built, and `eng-jp` is untouched because it uses the
local dictionary backend.

Standalone testing (before integrating) measured two things separately:
- boundaries: the Yomitan engine resolved conjugated forms correctly
  (食べなかった → 食べる, 見に行きません → 見に行く, 歩いて → 歩く), and mapped
  particles and kana-reading words correctly. A deinflection artifact can pick
  はて from はとても, so a rare wrong span is a known limitation.
- provider: MyMemory was abandoned because it is only good at English. Its
  `ja|ru` on isolated words was poor (とても → "и выполнять", 駅 → "Умая",
  particles → gibberish), which forced a dictionary-gloss → `en|ru` workaround.
  Google on the same words gave "очень", "станция", "не ел" directly in `ja|ru`.
  The gloss route was removed entirely: no provider-specific translation trick
  survives, and the same code works for any pair.

Native-language taps on such a pair make **no** API call: the lexicon finds no
Japanese headword, so the resolver stays silent.

```dart
static const LanguagePack enDe = LanguagePack(
  // ...
  assetsDir: 'assets/packs/en-de',
  lookupBackend: LookupBackend.google,
);
```

- The request is
  `https://translate.googleapis.com/translate_a/single?client=gtx&sl=<target>&tl=<native>&dt=t&dt=bd&q=<word>`,
  e.g. `sl=de&tl=en` for an English speaker learning German. The direction comes
  from `LanguagePack.translationLangPair`. `kGoogleLanguageCodes` maps all 31
  app codes to Google's codes (identical ISO 639-1 today); one line handles any
  future exception. `dt=t` supplies the translation, `dt=bd` optional extra
  senses for the card. `google_translation.dart` parses the mixed-type array and
  decodes HTML entities; `HttpGoogleFetcher` reuses one keep-alive client.
- **The card appears on the same tap, before the answer.** For this backend only,
  `WordResolver.showsLoadingCard` makes the host open the card with a spinner.
  It then becomes one of three states: the word + a part-of-speech caption and
  up to five distinct senses from `dt=t` and `dt=bd`; a small "No definition for
  <target language>" message; or a friendly offline/error message. Google only
  supplies `bd` for Latin-script pairs, so Japanese cards show the primary
  translation (plus any curated seed below) and no caption. Only a real
  definition offers "Add to deck".
- A response that only echoes the query ("strawberry" for `de|en`) counts as no
  definition, and is cached as a target-scoped miss. Duplicates and markup are
  filtered before anything reaches the card.
- Every result, **including a miss**, is cached in
  `<data-dir>/translation_cache.json`, keyed by pair + lowercased word. A repeat
  tap is answered from memory (instant, offline); a cached miss opens no card at
  all. A miss stays cached for 30 days; the file is capped at 3,000 words.
  Network failures are deliberately **not** cached, so a later tap retries.
- One `HttpClient` is kept alive for the session (keep-alive connections, 60 s
  idle timeout) so repeated lookups avoid a fresh DNS/TLS handshake. The server
  round-trip itself is still a few hundred milliseconds; the instant spinner
  removes the perceived delay.
- This path needs network for the first lookup of a word. Dictionary-backed
  pairs (`eng-jp`, `ru-en`, any pair with a bundled or user dictionary) never
  enter this code path and remain fully offline.

### Context-aware LLM lookup (user choice on API pairs)

Pairs with no dictionary offer a second lookup backend, selected in
**AI Settings → Word lookup** and in the quick menu switch:

- **Online API** (`wordLookupSource: 'google'`, the default) — the Google
  endpoint described above.
- **LLM lookup** (`'llm'`) — a hidden tool asks the active AI model to translate
  the tapped word **using the message it came from**. It is slower but often
  more accurate, especially where context decides the sense.

The implementation deliberately reuses everything else: the same tap geometry,
the same instant spinner card, the same `TermEntry` with POS + senses, the same
"Add to deck" behaviour, and the same Yomitan boundary oracle for Japanese.

Key files:

| File | Role |
|---|---|
| `core/brain/prompts/word_lookup_prompt.dart` | **Universal** prompt with `{native}`, `{target}`, `{sentence}`, `{word}`. Not in a pack folder — it works for every pair, including custom ones. |
| `core/brain/lookup_reply.dart` | Hidden call (`stream: false`, low temperature, tool-harness cancellation), labelled plain-text parser, and the app-side gate for native taps. |
| `features/lookup/llm_lookup.dart` | `LlmLookupResolver`: same `WordResolver` contract, separate cache file, context-scoped keys. |
| `features/lookup/word_resolver.dart` | `WordTapFinder`, shared by both API backends so headword boundaries cannot drift. |
| `features/chat/llm_settings_page.dart` | The Word lookup section. |

Important invariants, all covered by tests:

- The cache file is `llm_translation_cache.json`, **never** the Google one, so
  the two backends cannot overwrite each other's answers.
- Cache keys include a hash of the sentence. A word can mean different things
  in different messages, so an answer from one sentence must not be reused in
  another. Curated `translation_seed.json` answers use the plain-word key and
  therefore work in every sentence.
- A cancelled lookup is never cached as a miss.
- Native-language taps are silent: different-script pairs are gated in the app
  (`shouldLookupWord`), same-script pairs are handled by the prompt's
  `(none)` rule. `(none)` is also stripped from parsed senses as a guard.
- Dictionary-backed pairs never enter this code path.

Evaluate prompt changes with:

```sh
dart run tool/llm_lookup_probe.dart
```

It compares prompt variants and prints real replies for many pairs, words and
sentences. Known limitation: on rare look-alike Latin words the model may add
a wrong `ALSO` sense borrowed from English; the primary translation has been
correct in every probe. Prefer omitting `ALSO` when unsure.

### Curated grammar seeds (API pairs only)

An API cannot explain a particle or an article: the answer is a grammar note,
not a translation. Every shipped API pair therefore carries
`assets/packs/<id>/translation_seed.json`:

```json
{"words": {"は": {"pos": "particle", "translations": ["тема; частица темы"]}}}
```

On activation these answers are merged into `translation_cache.json` for that
pair, **only for keys not already present** — a learner's own answer or a
previous API result always wins. This is not a dictionary: only function words
that a provider cannot explain belong here (Japanese particles, German
articles), and everything else still goes to the API. Dictionary-backed pairs
do not need a seed file. When adding an API pair, write one: see
`assets/packs/ru-jp/translation_seed.json` and
`assets/packs/en-de/translation_seed.json` as examples, and add a test that the
essential words are present.

### Online whole-reply translation

The overflow menu has an **Online translations** switch, **off by default**
(slower hardware keeps the original LLM tool) and stored as `onlineTranslations`
in config.json. It listens to `OnlineTranslationsController.enabled`, a static
notifier like the theme controller, so it flips instantly inside the open menu. When on, the Translate button
sends the whole assistant reply to Google in one call (`sl=target`, `tl=native`)
and shows only `dt=t` — no dictionary senses, notes or examples reach the user.
It is a visual-only flip, exactly like the LLM tool, so turning it on changes no
session context and no TTS. The app-side target-language gate runs first, so a
reply fully in the native language makes no call, and an echoed reply shows no
card. Turning the switch off restores the original LLM translate tool unchanged.

Verify with:

```sh
flutter test test/lookup/google_lookup_test.dart
```

---

## Shipping an English-native API pair: the repeatable checklist

The four shipped pairs were added one at a time and each one taught a lesson the
next pair had to rediscover. This checklist is the accumulated result. Use it
for **every** new `en-<lang>` pair, in this order, and do not start pair N+1
until pair N passes all of it.

### B0. Before writing any content

1. Confirm the target code is in `LanguagePair.supportedLanguages`,
   `languageNames` and `scriptFamily` (all three). All codes in the five
   supported English-native pairs already are.
2. **Add correction hints for a Latin-script target** to
   `core/brain/correction_gate.dart` → `kTargetLanguageHints`. Without them a
   native-only English message passes the proofreader just because it contains
   Latin letters — the en-de bug. Use words that never occur in English.
   `core/lang/language_hints.dart` already has TTS cue tables for every Latin
   language; those are separate and already complete.
3. Decide the language roles *before* writing, from the table at the top of
   this guide. For an English-native pair: **user-facing = English, lesson =
   target, instructions = English**. The round trip is easiest to get wrong in
   `suggest.md` (chips are the target language the learner practises) and
   `translation_seed.json` (keys are target, glosses and POS tags are English).

### B1. The 13 files — write them, do not blind-replace a sibling pack

Copying `en-de` and running a find/replace is the mistake that broke `ru-jp`.
Write each file with the language roles above and these pair-specific decisions:

- `master.md` — name the target throughout; rewrite the language-quality
  section with **real false friends and grammar traps for this language**, not
  German ones. The examples must be in English and the target only.
- `suggest.md` — every `Friend:`, `BAD:`, `GOOD:` line and every chip must be in
  the target language; the fillers must be target fillers. No English "yeah /
  nah / idk" as *output* examples.
- `correct.md` — English instruction; explanations are English; WRONG/RIGHT
  examples are target sentences with an error and its fix. State explicitly
  that an English-only message is never a mistake and is never translated.
- `translate.md` — "Translate each **<Target>** portion … into **English**",
  target → native, always. The WRONG/RIGHT examples must name the target's
  distinctive characters only if the target has any (German umlauts do; shared
  Latin letters do not — a strict "any Latin letter" validator throws away
  correct output for Spanish/French/Italian/Portuguese).
- `explain.md` — two worked examples, `CHUNK - meaning; role` lines, no
  summary/skeleton, target chunks only, native-only sentinel `(none)`.
- `levels.json` — **independent**, never a copy of `assets/levels.json` or of
  another pair's file. A1–C1 wording naming the target.
- `tool-prompts.json`, `roleplay.json.initiator` — English instructions that
  name the target; scenario values stay English.
- `roleplay.json.intro` / `approve_replies`, `topics.jsonl.question`,
  `scenarios.jsonl` (all four fields), `user-voice.json.free` — English.
- `topics.jsonl.target`, `user-voice.json.roleplay` — target language.
- `checks.json` — `approval_words` and `suggestion_phrases` in **both** English
  and the target; verify no substring collision between the two lists.
- `translation_seed.json` — function words an API cannot explain (articles,
  prepositions, particles, high-frequency irregulars). Keys are target,
  `translations` and `pos` are English. The seed is read from the bundle at
  activation and merged only for missing keys — see `google_lookup.dart`.

### B2. Registration and wiring

Add the `LanguagePack` const (all prompt fields empty, `assetsDir`,
`levelsAsset`, target-language `warmupProbe`, `lookupBackend: google`) and append
it to `LanguagePack.all`. Add one `- assets/packs/<id>/` line to `pubspec.yaml`.
**No dictionary folder** for these pairs. Then update the four test files that
pin the exact `all` list (`language_pack_test.dart`, `ru_en_pack_test.dart`,
`ru_jp_pack_test.dart`, and the new pack's own test) — the guide used to omit
this and each pair broke those tests until someone noticed.

### B3. Tests — one harness, every tool, every edge case

`test/lang/api_pair_checks.dart` is the shared harness. A new pair's test file
defines one `ApiPairSpec` and calls `checkApiPair(spec)`. It checks, for the
pair and only the pair:

- registration, codes, warmup probe, Google backend, no dictionary, all files
  seeded non-empty;
- every language role from the table, **including the absence of a third
  language** in every row and every example line;
- every tool prompt's shape (direction, chunk format, sentinel, hard rules);
- approval/suggestion routing, no substring collisions, one approve chip;
- the correction gate with English-only, target-only and mixed sentences;
- seed keys and English glosses.

Add language-specific tests on top (false-friend examples, the expected first
topic, distinctive function words). A test that only asserts "contains some
target text on the first row" is explicitly not enough — that is the test that
let `ru-jp` ship English prompts.

### B4. Real-model QA — mandatory, not optional

`dart run tool/pair_prompt_probe.dart <id>` drives the **installed local model**
through the same call shapes the app uses, for master / suggest / correct /
translate / explain and for the edge cases in B3. It writes a report file and
fails when a reply contains a third language or when a tool's shape is wrong.
Read the output — do not just count matches. A prompt that passes unit tests
but makes the model answer in the wrong language is still a broken pair.

### Lessons from `en-es` (read before writing pair 2)

- **Cue matching must be whole-word.** A substring test treats the "es" in
  "movies" as Spanish and fails a correct English topic question. The harness
  and the probe now match cues on Unicode word boundaries.
- **The probe's cue lists must be at least as broad as the harness's.** A
  correct reply such as "Ayer fui al cine..." was reported as FAIL because
  the probe only knew `el/la/que/es/no`. When adding a pair, copy the full cue
  list from its test spec into `tool/pair_prompt_probe.dart`.
- **A ban list must not quote the banned phrase.** Writing `no "Key points:"`
  in `explain.md` makes a test that asserts the phrase is absent fail on the
  ban itself. State the ban without reproducing the string.
- **The initiator names the target in full lowercase** ("roleplay in spanish"),
  not by its two-letter code. Mirror `en-de` exactly.
- **The "small words slip in" quirk needs a level guard.** With only that
  section, a level-3 Korean reply came back with a full English gloss sentence
  tagged on the end. Every English-native `master.md` now states that the
  English gloss is a low-level tool and that the quirk words are target words
  *inside target speech*, not English sentences.
- **An English explanation may quote a target word.** A probe that declares
  "explanations are English" must strip quoted spans first; otherwise an
  English sentence such as "the word 'aujourd'hui' needs an accent" is reported
  as a language leak when it is exactly right.
- **Correction hints need to cover the pair's own example sentences**, not just
  the obvious function words. The harness feeds the first topic target through
  `hasTargetLanguageText`; if none of your hints appear in it, the gate test
  fails even though the prompt is fine. Keep the hints free of ordinary English
  words, or an English-only message will reach the proofreader.

### Picker tests that break when a language becomes built in

Several tests use a language as a stand-in for "not shipped, so it is a custom
pair" — `test/lang/pair_registry_test.dart`, `test/lang/custom_pack_test.dart`
and `test/lang/pair_reconcile_test.dart` all used French until `en-fr` shipped.
When a new pair makes one of those languages built in, those tests fail: the
picker now refuses to create a duplicate custom pair. Move them to a language
that will **never** ship in this batch — **Dutch (`nl`)** is the current
convention. Also update the comment in `pair_registry_test.dart` that lists the
built-in targets for English (Japanese, German, Spanish, French, and the rest as
they land). Check this with a full `flutter test`, not just the new pack's test.

### Lessons from `en-it` and `en-pt`

- **A cue list always needs one more word.** In Italian, "più o meno a metà"
  contained no cue until `più` was added; in Portuguese, "Quanto custa?" needed
  `quanto` and `custa`. When a harness test says a GOOD chip or topic target is
  not in the target language, read the line before changing the line — it is
  usually the cue list that is wrong.
- **A regional qualifier breaks exact phrase assertions.** `en-pt` says
  "Brazilian Portuguese", so `contains('learning Portuguese')` fails even
  though the prompt is right. The harness now asserts the pieces ("learning"
  and "Portuguese") separately.
- **A ban list must not contain the banned string.** `en-pt` originally wrote
  "never use `telemóvel`, `autocarro`, `facto`" — a test asserting those
  European forms are absent then failed on the ban itself. The same mistake
  already bit `en-es` with `Key points:`. Describe the ban without reproducing
  the words.

### The five English-native pairs are now shipped

`en-es`, `en-fr`, `en-ko`, `en-it`, `en-pt` join `en-de` as API-backed packs. The
repeatable routine for any further pair is B0 → B5 above, with the shared
`test/lang/api_pair_checks.dart` harness and `tool/pair_prompt_probe.dart`. Each
pair was committed separately after: pack tests, real-model probe, full
`flutter test`, analyzer, and a Windows release build with engines re-staged.

### B5. Finish the pair before starting the next one

Full `flutter test`, analyzer, Windows release build with engines re-staged,
then a commit (`[skip ci]`, no tags). Only then begin the next language. Record
any new lesson in this guide *before* moving on, so the next pair benefits.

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
- **The proofreader corrected a roleplay initiator / native-language text.**
  This appeared with `en-de`, the first pair where BOTH languages use the Latin
  script. The initiator is an English instruction sent to the model as the
  user turn while the learner only sees their own "yes, let's do it" line. The
  script gate (`hasAnyTarget` → "contains a Latin letter") let that instruction
  through to a *German* proofreader, which then "corrected" English into German.
  Fixes, all required:
  1. Never proofread hidden text. `_sendText` gets the initiator as `text` and
     the learner's line as `displayText`; `shouldCorrectUserTurn` in
     `core/brain/correction_gate.dart` skips correction whenever they differ (or
     `hidden` is true), and the caller passes the **display** text, never the
     raw sent text.
  2. For a same-script pair, a Latin letter is not a language test.
     `hasTargetLanguageText` uses per-target function-word hints (and umlauts
     for German) so an all-native message is skipped with no LLM call. Add a
     hint list to `kTargetLanguageHints` when you add another same-script pair.
  3. Harden `correct.md`: native-only messages are never mistakes, never
     translated, and instructions / stage directions are never corrected. Add
     explicit WRONG/RIGHT examples for the new pair.
  Evaluate with the real model, not by reading the prompt: feed a German sentence
  with a real error, an English-only sentence, a mixed sentence, and the raw
  initiator. Expected: corrected; skipped; checked with the English part
  untouched; skipped. `tool/correct_perf.dart` shows how to start the local
  server for such manual probes.

### Dictionary experiments that did not survive

An earlier iteration bundled a word2word-derived text lexicon for `en-de`. It
was removed: word2word's precomputed lexicons have **no confidence scores**, and
they fail systematically on high-frequency function words (`du → Did, Are, Do`
instead of `you`; `ich → thought, am, never` instead of `I`). No filter or
reranking can recover a translation that is not in the data. The reusable part
of that work is the **two-backend lookup architecture** (`WordResolver`): local
Yomitan dictionaries stay the default, and pairs without one use the cached
translation API described above. Its cache also records *negative* results —
per pair, plus a target-language-scoped "not in this language" set — so a word
that is not German stays silent while the native side changes, but the same
word becomes lookable again when the target changes.

### The "explain" tool: prompt recipe and how to tune it

`explain.md` drives a contextless hidden call over the **current assistant
message only** (`lib/src/core/brain/explain_reply.dart`). It is not a second
translate button: it never translates whole sentences and never explains
native-language words. Its result is shown in a bubble that is either fully
visible or completely gone (`explain_bubble.dart`), held in page-level state
keyed by message id so it cannot enter session context or TTS. Tapping Explain
again only flips that cached visibility — it never regenerates the call.

The breakdown is **bricks, not a finished translation**: the learner assembles
the meaning. The winning prompt shape (validated against the real local model,
not by reading it) is:

1. **Two worked examples in the prompt.** A single example lets the model drift
   into a different line format on longer replies. Use one simple sentence and
   one that mixes the two languages, so "ignore the native part" is demonstrated
   by the output — not by a note saying so. That note is an instruction leak and
   must never reach the user interface.
2. **Meaningful chunks, not word-by-word glosses.** Group words that belong
   together (`einen flachen Reifen`, `この映画は`, `sehen ... aus`). A single word
   that stands alone gets its own line. A glossary of isolated translated words
   is explicitly NOT a breakdown.
3. **An exact line shape:** `CHUNK - meaning; role in the sentence`. Examples
   plus "in this exact shape" stop the model putting the word on one line and
   its meaning on the next. Role notes flag grammar that changes understanding:
   separable verbs, verb-second/inversion, case, particles, contractions,
   register, contextual meaning.
4. **Output NOTHING else.** No summary, no "Skeleton" reconstruction, no
   commentary. Earlier iterations added a structure summary and users rightly
   called it noise — the chunk lines already carry the structure.
5. **Two hard bans:** never translate the whole message; never write about the
   native part. The full-sentence translation is a separate tool.
6. **A native-only sentinel:** "If the message has NO <target> at all, reply
   with exactly `(none)`". The app-side gate normally skips the call for such
   messages; the sentinel is the belt-and-braces guard. Mixed messages produce
   target chunks only.
7. **A length rule** (under 600 characters), a code-side cap
   (`kMaxExplanationChars = 700`), and a scrollable, height-bounded bubble so a
   runaway result cannot push the reply off screen.

Evaluate prompts by READING the output, not by counting words. For each
candidate prompt, run at least: a short everyday sentence, a single word, a
long sentence with real grammar, a pure-target reply, a mixed native/target
reply, and a fully native reply. Reject a prompt that: gives word-by-word
glosses instead of chunks, emits a summary line, leaks instructions such as
"Skip English words", outputs any full-sentence translation, or translates a
fully native message. `tool/correct_perf.dart` shows how to start the local
llama-server for such manual probes; use the same two-turn call shape the tool
itself uses (filled system prompt + one user turn, `stream: false`).

### TTS splitting and same-script pairs

`TtsSegmenter.segments()` is universal and needs no per-pair wiring:

1. **Script layer.** A mixed reply is cut exactly where the writing system
   changes (Latin → Cyrillic → kana/Han → Hangul …). This is what makes ru-en
   and ru-jp sound right. It applies to every pair automatically.
2. **Sentence layer, only for two Latin languages.** Script cannot separate
   English from French, so for a pair whose two codes are both `latin`, every
   sentence terminator seam (`.!?…。！？`, newline, with abbreviation/decimal
   guards) becomes a hard boundary: one sentence = one synthesis pass. Models
   put the two languages in separate sentences, so this is enough, and it needs
   no word lists or language detection for any language. A monolingual Latin
   reply is split too — more short TTS calls are an acceptable price for never
   carrying an accent across languages.

A mono-script reply in a **non-Latin** script (Russian, Japanese, Korean,
Arabic, Greek, Devanagari) is one language by construction in this app, so its
terminator seams are merged back and it stays a single synthesis. Never add
pair-specific splitting for those scripts.

A terminator followed immediately by a letter of a DIFFERENT script is a
sentence boundary with no space (`…игры?Spielst du…`), not a token like an
email address; the splitter cuts after the terminator in that case. Full-width
CJK terminators never need the rule — they are written without a following
space already.

Verify changes with `dart run tool/tts_split_matrix_probe.dart`: it feeds 35
mixed and mono replies across ru-de, en-ru, ru-en, en-jp, ru-jp, en-ko, en-ar,
en-el, en-hi and the Latin/Latin pairs to the isolated splitter and asserts the
exact parts, with no TTS or model involvement.
`tool/tts_split_latin_probe.dart` is the smaller Latin-only probe.
`test/speech/tts_segmenter_test.dart` pins the contract.

### TTS language labels

Splitting alone is not enough: Supertonic 3 must also be TOLD which language
each part is. Every segment is now labelled by `TtsLanguageLabeler` using the
bundled `lid.176.ftz` fastText model. It scores the text once and compares only
the two codes of the active pair — a third language scoring higher across the
full 176-label set can never win. The chosen code is sent to the worker and
passed as `OfflineTtsGenerationConfig.extra['lang']`.

This is automatic for every built-in and custom pair: no per-language wiring,
no pack field, no settings switch. If the model is unloaded or gives no clear
score, the labeler falls back to script detection (and then to the pair's
target language). `kTtsExplicitLanguage` in `speech_service.dart` is a single
kill switch for A/B comparison.

Verify with `dart run tool/tts_language_label_probe.dart`: it runs splitter +
labeler over a matrix of mixed replies and prints expectation vs reality for
both the parts and their language codes. `tool/tts_lang_probe.dart` renders the
same sentence with different `lang` values for listening checks. Model licence:
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

## Things that need no work

Do not touch these when adding a pair:

- the mistake bank — pair-scoped already;
- voice previews — the voices are language-neutral style vectors;
- the UI chrome — English whatever the pair, a product decision;
- STT and the SRS scheduler — already pair-agnostic. TTS is pair-aware only
  through the shared language-cue table (see above), not through per-pair code;
- the Yomitan lookup engine — it derives everything from the dictionary. Pairs
  without a dictionary use the translation backend instead (see above).

## Reference

| Where | What |
|---|---|
| `assets/packs/ru-en/`, `assets/packs/en-de/` | worked examples, all 12 files |
| `assets/packs/en-de/README.md`-style file-by-file notes | language classification |
| `lib/src/core/lang/language_pack.dart` | `LanguagePack`, `files`, `all` |
| `lib/src/core/lang/pack_activation.dart` | the single activation function |
| `lib/src/core/lang/pack_content.dart` | how the 12 files become usable content |
| `lib/src/core/stt/language_pair.dart` | code names, scripts, picker list |
| `test/lang/pack_language_roles_test.dart` | the language rule as tests |
| `test/lang/roleplay_approval_test.dart` | approval-routing traps |
| `assets/packs/ru-jp/` | combined reference: Russian user text + Japanese target rules |
| `tool/user_pair_check.dart` | discover, activate, resolve real dictionary taps |
| `tool/dict_pair_probe.dart` | import a dictionary and probe it headlessly |
| `tool/pack_switch_sim.dart` | end-to-end switch on a temp directory |

Commit before starting.
