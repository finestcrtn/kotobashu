# Adding a language pair yourself — no code, no rebuild

This is the guide for adding a language pair **as a user**, with a file manager
and a text editor. You never edit the app's source and never build a new
executable. The app reads its language pairs from folders on your disk, so a
folder you create is a real pair, indistinguishable at runtime from one that
shipped with the app.

For the contributor version — adding a pair to the source so everyone gets it
— see [ADDING_A_LANGUAGE_PAIR.md](ADDING_A_LANGUAGE_PAIR.md).

## The short version

1. Find your app data folder and open `references/`.
2. Make a folder named `<your language>-<language to learn>`, e.g. `ru-de`.
3. Copy the files from an existing pair folder and translate them.
4. Optionally add a Yomitan v3 dictionary zip in `dictionaries/`.
5. Select the new pair in the app again.

Nothing is registered anywhere. The folder name **is** the pair.

## 1. Which languages can you use?

The app offers 31 languages: Arabic, Bulgarian, Czech, Danish, German, Greek,
English, Spanish, Estonian, Finnish, French, Hindi, Croatian, Hungarian,
Indonesian, Italian, Japanese, Korean, Lithuanian, Latvian, Dutch, Polish,
Portuguese, Romanian, Russian, Slovak, Slovenian, Swedish, Turkish, Ukrainian,
Vietnamese. This is the set its speech, recognition and chat models all handle
together. Chinese is deliberately not available.

Use the two-letter codes shown in the app's language picker: `en`, `de`, `ru`,
`ja`, and so on. A folder name is always **native first, target second**:

| You speak | You are learning | Folder name | Shown in the app as |
|---|---|---|---|
| Russian | German | `ru-de` | Russian → German |
| Spanish | English | `es-en` | Spanish → English |
| English | Polish | `en-pl` | English → Polish |

Do not invent codes. A folder whose name is not two known, different codes is
ignored completely.

## 2. Where the folder goes

The app keeps everything it reads and writes under its application-data folder.
`references/` sits directly inside it:

| System | Folder |
|---|---|
| Windows | `%APPDATA%\com.kotoba\kotoba\references\` |
| macOS | `~/Library/Application Support/com.kotoba/kotoba/references/` |
| Linux | `~/.local/share/com.kotoba.kotoba/references/` |

On Windows, paste `%APPDATA%\com.kotoba\kotoba\references` into the address bar
of File Explorer. You will see the built-in pairs as folders (`eng-jp`, `ru-en`,
`en-de`, …). Those folders are your templates.

> You can also open **Settings → Language pair → Create custom pair**. That
> creates the folder for you and writes a TODO hint into every file, plus a
> short `README.md` in the folder. It does not activate the pair; you still have
> to fill the files and select it.

You do not need to restart the app after creating a folder. Open the language
pair picker again — it rescans the folder on every open. A pair you create
while the app is running appears the next time you open the picker.

## 3. The files a pair owns

A complete pair folder has these files. Eleven are required; `levels.json` is
the only optional one.

| File | What it controls |
|---|---|
| `master.md` | The system prompt: who the character is, the reply format, the level rules. The most important file. |
| `suggest.md` | The suggested-reply chips only. |
| `translate.md` | The Translate button. May contain `{msg}`. |
| `explain.md` | The Explain tool: one target-language word per line, explained in your language. May contain `{msg}`. |
| `correct.md` | The correction tool. May contain `{msg}`. |
| `roleplay.json` | `intro` (what you read) and `initiator` (the first line the model receives). `approve_replies` holds the phrases you tap to accept. |
| `tool-prompts.json` | `approval` and `create_setting`, two hidden model calls you never see. |
| `user-voice.json` | `roleplay` and `free`: sample lines you might say. |
| `checks.json` | `approval_words`, `suggestion_phrases`, `romaji`, `hallucinations` — text matching for approvals and speech-recognition clean-up. |
| `topics.jsonl` | One JSON topic per line for the random-topic button. |
| `scenarios.jsonl` | One JSON roleplay setup per line. |
| `levels.json` | Optional level ladder, injected where `{level}` appears in `master.md`. |

A file that is missing, empty, or still contains the line

```
TODO: this file has not been written yet.
```

is treated as **unwritten**. The app then uses the built-in English → Japanese
text for that part and logs the fallback. The pair is still selectable, but the
picker warns you and lists the unwritten files. Replace the whole file — adding
text below the TODO marker does not count.

`meta.json` is bookkeeping the app writes itself. Leave it alone; you do not
need to create it.

## 4. The easiest way to write the files

Copy a complete pair folder that is already in `references/`, then translate
each file carefully. Use two templates if your pair mixes languages that no
single built-in pair has:

- from `ru-en` take the **Russian** side (native-language instructions,
  approval words, questions);
- from `en-de` take the **German** side (target-language sample lines, topic
  targets, chips);
- from either take the JSON structure and the placeholder names.

Worked example — `ru-de`, Russian speaker learning German:

| File | Write it in | Why |
|---|---|---|
| `master.md`, `suggest.md`, `translate.md`, `correct.md` | Russian | Instructions for the model, in your language. |
| `explain.md` | Russian | You read the explanation; German words appear only as quoted words. |
| `levels.json`, `tool-prompts.json` | Russian | Instructions and level wording. |
| `roleplay.json` → `initiator` | German | It is the first turn the model receives. |
| `roleplay.json` → `intro`, `approve_replies` | Russian | You read or type these. |
| `topics.jsonl` → `question` | Russian | You read it. |
| `topics.jsonl` → `target` | German | The phrase being taught. |
| `scenarios.jsonl` | Russian | Quoted in the intro. |
| `user-voice.json` → `free` | German | Lines you might say in free chat. |
| `user-voice.json` → `roleplay` | German | Phrases you practise in a scene. |
| `checks.json` | Russian and German | Phrases matched against your typing and the model's output. |

Keep every placeholder in the file (`{msg}`, `{setting}`, `{llm_role}`,
`{user_role}`, `{level}`, `{message}`). They are filled in by the app. Keep
`.json` files valid JSON and `.jsonl` files one JSON object per line. A broken
file silently falls back to the built-in pair, so check the text after saving.

Do **not** leave Japanese instructions in a German pack, even as an example.
That is the single most common mistake: the pack looks finished, every check
passes, and the model quietly follows the wrong language rules.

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

Keys are target-language words; translations and `pos` are written in your
language. Entries are merged into the device cache only when the word is not
already cached, so your own past answers are never overwritten. A malformed
file is ignored with a log line; lookup still works.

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
  tags, rules, score, glossary, sequence, term tags. This is the Yomitan v3
  format; dictionaries exported for other apps will not import.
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
- Ask the model for a short reply: it should be in the target language.
- Tap a target-language word: a card should open. With a dictionary it is
  instant and offline; without one it is a cached translation.
- Start a roleplay: the intro should be in your language and the first model
  line in the target language.

For contributors with the Dart SDK, a deeper non-destructive check is
available:

```sh
dart run tool/user_pair_check.dart <references-dir> <pack-id>
```

It runs the real discovery, the real prompt/content loading, and the real
lookup construction or dictionary import against your folder, and reports
which file each answer came from. It does not modify the pair.

## 7. Things not to do

- Do not invent language codes or mix up the order: `ru-de` and `de-ru` are
  two different pairs.
- Do not leave the TODO marker in a file you consider finished.
- Do not leave the built-in pair's language in a file — Japanese rules in a
  German pack are the classic silent failure.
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
| The pair does not appear in the picker | Folder name is not `<native>-<target>` with two known codes; or you are looking in the wrong `references/` folder | Rename the folder; check the exact path above |
| The pair appears but warns “Still TODO” | A required file is empty or still has the TODO marker | Replace the whole file with real content |
| Replies are in the wrong language | The prompt files still contain another pair's text | Translate `master.md` and the tool prompts into your language |
| Tapping a word does nothing | No dictionary and the online request failed, or the dictionary direction is backwards | Use the cached seed, retry online, or supply a correctly directed Yomitan zip |
| A dictionary zip is present but ignored | `index.json` is not at the archive root, or the file is not a `.zip` | Repack it in Yomitan v3 layout at the root |
| A replaced dictionary seems unchanged | Database cached under the old filename | Rename the zip or delete the cached `.db` |
| Roleplay never starts | `checks.json` lacks your language's approval words | Add the words you actually type to `approval_words` |

## 9. Why this works

There is no per-language code path. The app discovers every folder under
`references/` whose name parses as two known language codes, reads its prompts
and content from that folder with a per-file fallback, and finds a dictionary
by convention in `dictionaries/`. A file-only pair therefore has the same
runtime path as a shipped pair. The only thing a user cannot do is introduce a
language the app has never heard of; that requires a new build and is covered
in [ADDING_A_LANGUAGE_PAIR.md](ADDING_A_LANGUAGE_PAIR.md).
