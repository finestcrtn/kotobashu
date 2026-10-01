# ru-en — Russian speaker learning English

Every file here says something to one of two audiences. **Which audience
decides its language, and there is no third option.**

## Instructions — always English

The model understands English better than any other language, so we talk to it
in English and *name* the other languages inside the instruction. A prompt in
Russian is not "more personal" to the model; it is a worse instruction.

| File | Read by the model as |
|---|---|
| `master.md` | the system prompt |
| `suggest.md` | a hidden call that writes the user's next line |
| `translate.md` | a hidden call that renders the message into Russian |
| `correct.md` | a hidden call that returns the corrected message plus Russian explanations |
| `levels.json` | the level block injected into the system prompt |
| `tool-prompts.json` | the approval classifier and the scenario extractor |
| `roleplay.json` → `initiator` | the first real turn of the roleplay session |

These name the other languages rather than being written in them:
*"reply in russian"*, *"translate to russian"*, *"if the user says «да» …"*.

## Shown to the user — Russian

| File / key | Who sees it |
|---|---|
| `roleplay.json` → `intro` | the line under the Roleplay button. **Never reaches a model** — it is a template rendered straight onto the screen |
| `roleplay.json` → `approve_replies` | the chips the user taps to accept the scenario — lines the user would *say* |
| `topics.jsonl` → `question` | the random-topic question |
| `topics.jsonl` → `target` | the English being practised |
| `scenarios.jsonl` (all four fields) | quoted verbatim in the intro, so Russian |
| `user-voice.json` → `free` | free-mode chips, the user chatting as itself |
| `user-voice.json` → `roleplay` | what the user *practises*, so the target language (English) |
| `checks.json` → `approval_words`, `suggestion_phrases` | matched against what the user types, so they are Russian — and bilingual, because a learner code-switches |

## Multilingual on purpose

`checks.json` → `hallucinations` holds strings from several languages,
including Japanese. These match TTS artefacts, which occur in whatever language
the model slips into, so pinning them to one script would defeat them.

## The one place the two halves meet

Scenario values are interpolated into **both** the intro (user-facing, Russian)
and the initiator (instruction, English). So the initiator is allowed Russian
*data* and no Russian *instruction* — `test/lang/pack_language_roles_test.dart`
strips the placeholders and asserts the remainder is English.

Note that this is also why the initiator is written in English and not Russian:
English has no case inflection, so `"Reply ONLY as the {llm_role}"` works with
every value in `scenarios.jsonl`. In Russian the same sentence needs the
instrumental — `за сотрудника консульства` — which a template cannot produce
from a value it did not write.

## Changing these files

They are yours to edit. Two things will keep them working:

- **Keep instructions in English.** If you translate `master.md` into Russian,
  the replies get measurably worse, not better.
- **Keep `intro` and `approve_replies` in Russian.** If they are English, a
  Russian learner reads the app's own words to start a Russian-language lesson.

`test/lang/pack_language_roles_test.dart` checks both, and checks that
`eng-jp` still satisfies the same rules.