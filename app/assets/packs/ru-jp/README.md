# ru-jp — Russian native, Japanese target

This pack is the mirror of the two references combined: Russian-facing user text
from `ru-en`, and Japanese target text plus JLPT levels from `eng-jp`. It ships
NO Yomitan dictionary; taps use the translation API (langpair `ja|ru`).

The governing rule: **text that INSTRUCTS the model is always in English; text
the user reads, taps or hears follows the pair.**

| File | Language | Why |
|---|---|---|
| `master.md` | English | model instruction; names Russian native / Japanese target |
| `suggest.md` | English instruction | reply chips for the user |
| `translate.md` | English instruction | Japanese portion -> Russian, target first |
| `explain.md` | **Russian** | the learner reads it; Japanese words only as quoted chunks |
| `correct.md` | English instruction, Russian explanations | proofreader |
| `levels.json` | English | JLPT-style level blocks injected into `{level}` |
| `tool-prompts.json` | English; values in **Russian** | extraction writes values the user reads |
| `roleplay.json` → `initiator` | English | model-facing instruction, no case to inflect |
| `roleplay.json` → `intro`, `approve_replies` | **Russian** | user reads / taps |
| `topics.jsonl` → `question` | **Russian** | user reads |
| `topics.jsonl` → `target` | **Japanese** | phrase being taught |
| `scenarios.jsonl` (all fields) | **Russian** | quoted verbatim into the Russian intro |
| `user-voice.json` → `free` | **Russian** | sample lines the user says |
| `user-voice.json` → `roleplay` | **Japanese** | phrases the user practises |
| `checks.json` → `approval_words`, `suggestion_phrases` | **Russian** | matched against typed/model output |
| `checks.json` → `romaji` | Japanese romanisation | STT sees romaji from Japanese speech |
| `checks.json` → `hallucinations` | multilingual | copied unchanged from the shipped packs |

`initiator` stays English even though the user is Russian: it is model-facing
and names the target language ("let's roleplay in japanese"), so keeping it in
one language avoids case- and spelling-dependent prompt drift. The user never
sees it — only the Russian `intro` and approve chips.
