# Adding a language pair yourself — no code, no rebuild

This is the guide for adding a language pair **as a user**, with a file manager
and a text editor. You never edit the app's source and never build a new
executable. The app reads its language pairs from folders on your disk, so a
folder you create is a real pair, indistinguishable at runtime from one that
shipped with the app.

For the contributor version — adding a pair to the source so everyone gets it
— see [ADDING_A_LANGUAGE_PAIR.md](ADDING_A_LANGUAGE_PAIR.md). That guide has the
full prompt-design rationale; this one gives you the parts a user needs.

## The short version

1. Press **Create custom pair** in Settings → Language pair. The app makes the
   folder with the correct name and a TODO hint in every file.
2. Copy the twelve files from built-in pair folders and adapt them — do not
   write short prompts from scratch.
3. Follow the language rule below for every line you change.
4. Optionally add a Yomitan v3 dictionary zip in `dictionaries/`.
5. Select the new pair again.

Nothing is registered anywhere. The folder name **is** the pair.

## The one rule that prevents most mistakes

> **Text that INSTRUCTS the model is always in English, whatever the pair.
> Text the USER reads, taps, or receives as behaviour follows the pair.**

The model understands English best. Other languages are *named inside* English
instructions — "reply in German", "translate to German", "if the user says
«да» …". A prompt written in German is not more personal to the model; it is a
worse instruction. This applies even when neither of your languages is English.

Every line in a pack has exactly one audience:

| Audience | Who reads it | Language |
|---|---|---|
| The model | the LLM, mid-conversation | **English, always** |
| The user | the learner, looking at the screen or typing | **native** (the language you speak) |
| The lesson | text the app puts in front of the learner as the thing being taught | **target** (the language you are learning) |

The test is never "is this the target language?" — it is **"who is reading
this line?"** A Russian learner cannot approve a roleplay from a line written
in German, and cannot read a scene description in German. English is allowed
only as instruction prose (and in the "never say things like …" negative
example lists). **No third language may appear in anything the user sees or
the model speaks.**

## 1. Which languages can you use?

The app offers 31 languages: Arabic, Bulgarian, Czech, Danish, German, Greek,
English, Spanish, Estonian, Finnish, French, Hindi, Croatian, Hungarian,
Indonesian, Italian, Japanese, Korean, Lithuanian, Latvian, Dutch, Polish,
Portuguese, Romanian, Russian, Slovak, Slovenian, Swedish, Turkish, Ukrainian,
Vietnamese. This is the set its speech, recognition and chat models all handle
together. Chinese is deliberately not available.

Use the two-letter codes shown in the app's language picker. The app creates
the folder for you, so you do not have to name it. If you do drop a folder in
by hand, its name must be **native first, target second**:

| You speak | You are learning | Folder name | Shown in the app as |
|---|---|---|---|
| Russian | German | `ru-de` | Russian → German |
| Spanish | English | `es-en` | Spanish → English |
| English | Polish | `en-pl` | English → Polish |

A folder whose name is not two known, different codes is ignored completely.

## 2. Where the folder goes

The app keeps everything it reads and writes under its application-data folder.
`references/` sits directly inside it:

| System | Folder |
|---|---|
| Windows | `%APPDATA%\com.kotoba\kotoba\references\` |
| macOS | `~/Library/Application Support/com.kotoba/kotoba/references/` |
| Linux (ordinary install) | `~/.local/share/com.kotoba.kotoba/references/` |
| Linux (Flatpak) | `~/.var/app/<app-id>/data/com.kotoba.kotoba/references/` |
| Linux (Snap) | `$SNAP_USER_DATA/com.kotoba.kotoba/references/` |

On Windows, paste `%APPDATA%\com.kotoba\kotoba\references` into the address bar
of File Explorer. You will see the built-in pairs as folders (`eng-jp`, `ru-en`,
`en-de`, …). Those folders are your templates.

> Pressing **Create custom pair** creates the folder and writes a TODO hint into
> every file, plus a short `README.md` in the folder. It does not activate the
> pair; you still have to fill the files and select it. The button changes to
> **Open existing custom pair** immediately after creation.

You do not need to restart the app after creating a folder. Open the language
pair picker again — it rescans the folder on every open.

## 3. The files a pair owns

Eleven files are required; `levels.json` is the only optional one. The language
column follows the rule above.

| File | Read by | Language to write |
|---|---|---|
| `master.md` | model (system prompt) | **English** instructions; examples in native/target |
| `suggest.md` | model (reply chips) | **English** instructions; all example output in **target** |
| `translate.md` | model (translate button) | **English**; direction target → native |
| `explain.md` | model (explain button) | **English** instructions; the breakdown is written in **native** |
| `correct.md` | model (proofreader) | **English** instructions; explanations in **native** |
| `levels.json` | model (level ladder) | **English** rules naming both languages |
| `tool-prompts.json` | model (two hidden calls) | **English** instructions |
| `roleplay.json` → `initiator` | model (first turn) | **English** instruction naming the target |
| `roleplay.json` → `intro`, `approve_replies` | user only | **native** |
| `topics.jsonl` → `question` | user | **native** |
| `topics.jsonl` → `target` | the learner | **target** |
| `scenarios.jsonl` (all fields) | quoted in the intro | **native** |
| `user-voice.json` → `free` | user chats | **native** |
| `user-voice.json` → `roleplay` | the learner | **target** |
| `checks.json` → phrases | matched against typed text | **native** + **target** |

`meta.json` is bookkeeping the app writes itself. Leave it alone; you do not
need to create it.

A file that is missing, empty, or still contains the line

```
TODO: this file has not been written yet.
```

is treated as **unwritten**. The app then uses the built-in English → Japanese
text for that part and logs the fallback. The pair is still selectable, but the
picker warns you and lists the unwritten files. Replace the whole file — adding
text below the TODO marker does not count.

## 4. How to write good files — copy the built-ins

This is the most important practical step. The built-in pairs contain carefully
tuned prompts that have been tested with the real local model. **Do not write a
two-line prompt from scratch and do not blind find-and-replace one pair.**
Copy the matching file and adapt it line by line.

Use two templates when no single built-in pair has your combination:

- from a pair whose **native** language is yours, take everything the **user**
  reads: `roleplay.json` → `intro` and `approve_replies`, `topics.jsonl` →
  `question`, `scenarios.jsonl`, `user-voice.json` → `free`, `checks.json`
  approval words and suggestions, and the native-language text inside
  `explain.md` and `correct.md`;
- from a pair whose **target** language is yours, take everything the learner
  **practises**: `master.md` language-quality rules and examples, `suggest.md`
  examples, `translate.md` direction and examples, `correct.md` WRONG/RIGHT
  examples, `topics.jsonl` → `target`, `user-voice.json` → `roleplay`, and the
  target-language cue lists in `tool-prompts.json` and `checks.json`;
- keep **all instruction prose in English** — that is the same in every pair.

Worked example — `ru-de`, Russian speaker learning German: copy the files from
`references/ru-en/` into your new folder, then replace every target-language
piece with the corresponding German text from `references/en-de/`. Keep the
Russian user-facing text. Keep the English instructions. The result is a pack
whose prompt structure is identical to a built-in pair, with Russian + German
content instead of Russian + English.

### The structure to preserve

`master.md` is the system prompt. Keep all of its sections:

1. Opening identity line naming the native and target languages.
2. The `{level}` slot.
3. **CRITICAL RULES** — never claim to be an AI, no assistant clichés, no
   over-praise, no brackets or parentheses (TTS reads them aloud), never
   transliterate one language into the other's script, speak mostly the target
   and fall back to the native only when the learner is lost.
4. A **language-quality** section with real false friends and grammar traps for
   your target language. This is what stops textbook sentences. Replace the
   entire section with target-specific mistakes — do not leave the built-in
   pair's examples in place.
5. **STYLE** — 1–3 short sentences, casual, opinions, target first and native
   gloss after it.
6. **QUESTIONS — CRITICAL** and BAD/GOOD examples in the native and target
   languages only.
7. The **small words slip in** quirk with a target-language list.
8. `{personality}` and "Stay in character no matter what."

`suggest.md` has its own long structure: who the model is in a roleplay (never
the character the user is playing), CRITICAL RULES, "answer the question that
was asked", QUESTIONS, FORBIDDEN PATTERNS and BAD/GOOD examples. All example
output must be in the target language.

`translate.md` always says "Translate each **<target>** portion … into
**<native>**", with five HARD RULES (translate every target character, keep the
native text byte-identical, no transliteration, no brackets, output only the
message) and WRONG/RIGHT examples. The direction target → native is fixed.

`explain.md` uses two worked examples and one line per meaningful chunk:

```
CHUNK - meaning; role in the sentence
```

No summary, no whole-sentence translation, no text about the native-language
part, and the exact sentinel `(none)` when the message has no target language.

`correct.md` returns exactly one JSON object with `has_mistakes`,
`corrected_message` and `explanations`. One short native-language explanation
per mistake; native-only messages are never mistakes and are never translated;
punctuation is never a mistake. Keep the WRONG/RIGHT examples, replacing them
with errors typical for your target language.

### Common mistakes to avoid

- Writing `master.md`, `levels.json`, `tool-prompts.json` or `initiator` in the
  native language. Instructions stay in English; the languages are named
  inside them.
- Leaving the built-in pair's language in an example. A Russian question asking
  "Why are you learning English?" is wrong in a Russian → German pack even
  though it is a valid Russian sentence.
- Copying a level ladder unchanged. The `{level}` block is injected *after*
  the master prompt's rules, so an English-native ladder silently overrides a
  Russian-native pack and makes the model answer in the wrong language. Write
  a pair-specific ladder saying "speak mostly in Russian, fall back to Russian
  when confused" and name German as the target.
- Replacing a language everywhere with a blind search. Check every row and
  every BAD/GOOD/Friend/User example, not just the first line.
- Leaving English output examples such as "yeah / nah / idk" in `suggest.md`;
  the fillers must be target-language fillers.
- Using substrings in `checks.json` where `approval_words` and
  `suggestion_phrases` overlap. "Ja" is both an approval and part of a German
  suggestion phrase — keep the lists distinct enough that approval detection
  is unambiguous.
- Several approve chips that all mean "yes". Ship one.
- Transliterating a language. The model must never write German in Cyrillic or
  Russian in Latin letters.

Contributors have a `test/lang/pack_language_roles_test.dart` gate that checks
these roles automatically; users can at least read every file once and check
the table above.

## 5. Word lookup: dictionaries and online translation

Tapping a word has two possible backends.

### Without a dictionary — online or LLM lookup

This is the default for a new custom pair, and it is exactly how most built-in
pairs (`en-de`, `en-es`, `en-fr`, `en-it`, `en-pt`, `en-ko`, `ru-jp`) work. No
extra file is needed. Choose the source in **AI Settings → Word lookup**:

- **Online API** — fast, cached, needs internet for a new word;
- **LLM lookup** — slower, uses the active AI model and the sentence the word
  came from; works offline with a local model.

The choice applies to every pair that has no local dictionary. Dictionary
pairs always use their dictionary.

You may optionally add `translation_seed.json` to supply curated answers for
function words the API handles badly. The format is the same as in the built-in
API pairs:

```json
{
  "words": {
    "der": {"pos": "article", "translations": ["the; masculine"]},
    "und": {"pos": "conjunction", "translations": ["and"]}
  }
}
```

Keys are target-language words; translations and `pos` are in English. Entries
are merged into the device cache only when the word is not already cached, so
your own past answers are never overwritten. A malformed file is ignored with
a log line; lookup still works.

### With a dictionary — Yomitan v3 zip, fully offline

Drop a dictionary archive into a `dictionaries/` subfolder **inside your pair
folder**:

```
references/ru-de/dictionaries/de-ru.zip
```

Requirements:

- A standard **Yomitan v3** dictionary zip. `index.json` must be at the
  **root** of the archive, with `term_bank_N.json` files beside it. An archive
  that wraps everything in a top-level folder is rejected. `tag_bank_N.json`
  and `transforms.json` are optional.
- Each term row has exactly eight fields: expression, reading, definition
  tags, rules, score, glossary, sequence, term tags. Dictionaries exported for
  other apps will not import.
- **Direction matters and is not checked.** Headwords must be in the language
  you are learning, definitions in the language you speak. A German → Russian
  archive answers taps on German text with Russian meanings. The reverse
  archive simply finds nothing. Check `index.json` (`sourceLanguage` /
  `targetLanguage`, when present) and sample a headword before trusting it.

As soon as a `.zip` is present, the app switches this pair to local dictionary
lookup; the Online API / LLM choice is ignored. Remove the zip to go back to
online lookup. Japanese pairs may additionally use the shipped Japanese
lexicon to find word boundaries, but the definitions still come from your
dictionary.

Replacing a dictionary: the app caches the imported database under the zip's
filename. A new zip with the **same name** silently reuses the old database.
Give the replacement a different filename, or delete
`<data-dir>/dictionaries/<pair-id>/<old-name>.db` (and its `-wal` / `-shm`
files) before restarting.

## 6. Activate and check the pair

Open **Settings → Language pair**. Your pair appears under **Custom language
pairs** with its folder id; the picker shows `Still TODO: …` until every
required file is written. Select it. If you created the folder from inside the
app, select it again after writing the files — creating a folder does not
activate it.

A chat keeps the pair it was created with. Switching the pair starts a new
chat with that pair; an empty chat is simply retagged.

Quick checks:

- The pair row in the picker shows its id, not a list of missing files.
- Ask for a short reply: it should be in the target language.
- Tap a target-language word: a card should open. With a dictionary it is
  instant and offline; without one it is a cached translation.
- Start a roleplay: the intro should be in your language and the first model
  line in the target language.
- Run the correction and explain tools on a mixed message: explanations must
  be in your language, and the target-language part must not be translated.

For contributors with the Dart SDK, a deeper non-destructive check is
available:

```sh
dart run tool/user_pair_check.dart <references-dir> <pack-id>
```

It runs the real discovery, prompt/content loading, and lookup construction or
dictionary import against your folder, and reports which file each answer came
from. It does not modify the pair.

## 7. Things not to do

- Do not write the model's instructions in a language other than English —
  even when neither of your pair's languages is English.
- Do not leave the built-in pair's language in any example.
- Do not use a level ladder from another pair; write one naming your own pair.
- Do not invent language codes or mix up the order: `ru-de` and `de-ru` are two
  different pairs.
- Do not leave the TODO marker in a file you consider finished.
- Do not edit the app's executable, its bundled assets, or any Dart code.
  Nothing about a custom pair requires a rebuild.
- Do not place the dictionary zip in a nested subfolder, and do not use a
  different archive format.
- Do not reuse a dictionary filename when replacing the archive, unless you
  also delete its cached `.db`.
- Do not rename or delete `meta.json` while the app is running.
- Do not expect a brand-new language code to work: the 31 supported languages
  are fixed by the models. Adding a new code means shipping a new app.

## 8. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| The pair does not appear in the picker | Folder name is not `<native>-<target>` with two known codes; or you are looking in the wrong `references/` folder | Rename the folder; check the exact paths above |
| The pair appears but warns "Still TODO" | A required file is empty or still has the TODO marker | Replace the whole file with real content |
| Replies are in the wrong language | The prompt files still contain another pair's text, or the level ladder is from another pair | Adapt `master.md`, the level rules and the tool prompts; keep instructions in English |
| The model answers in the wrong script | A transliteration rule is missing, or examples write one language in the other's script | Copy the script rule from a built-in pair with the same native/target scripts |
| Tapping a word does nothing | No dictionary and the online request failed, or the dictionary direction is backwards | Use the cached seed, retry online, or supply a correctly directed Yomitan zip |
| A dictionary zip is present but ignored | `index.json` is not at the archive root, or the file is not a `.zip` | Repack it in Yomitan v3 layout at the root |
| A replaced dictionary seems unchanged | Database cached under the old filename | Rename the zip or delete the cached `.db` |
| Roleplay never starts | `checks.json` lacks your language's approval words | Add the words you actually type to `approval_words` |
| Button still says "Create custom pair" after creation | The picker was opened with an older build | Update to this build; the label now refreshes immediately |

## 9. Why this works

There is no per-language code path. The app discovers every folder under
`references/` whose name parses as two known language codes, reads its prompts
and content from that folder with a per-file fallback, and finds a dictionary
by convention in `dictionaries/`. A file-only pair therefore has the same
runtime path as a shipped pair. The only thing a user cannot do is introduce a
language the app has never heard of; that requires a new build and is covered
in [ADDING_A_LANGUAGE_PAIR.md](ADDING_A_LANGUAGE_PAIR.md).
