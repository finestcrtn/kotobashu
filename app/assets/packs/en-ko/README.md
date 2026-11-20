# en-ko — English speaker learning Korean

One of the shipped English-native pairs. Lookup uses the **Google API backend**
(`LookupBackend.google`); there is no local dictionary and no `dictionaries/`
folder. Curated function words ship in `translation_seed.json`.

Korean uses Hangul, a script no other shipped pair uses. The app's script gate
therefore detects target text by Hangul characters, and TTS separates it from
English automatically — no per-pair language cue table is needed.

## Who reads what

| File / field | Language | Why |
|---|---|---|
| `master.md`, `suggest.md`, `translate.md`, `correct.md` | **English instruction** | The model understands English best. Korean examples inside them are data. |
| `levels.json`, `tool-prompts.json`, `roleplay.json:initiator` | **English instruction** | Hidden from the user; the level block is injected after the master rules. |
| `explain.md` | **English instruction and English output** | Only the quoted chunks are Korean. |
| `roleplay.json:intro`, `approve_replies` | **English** | Shown to the learner and spoken by TTS. |
| `topics.jsonl:question`, all `scenarios.jsonl` fields | **English** | The learner reads them; scenario values are quoted into the English intro. |
| `user-voice.json:free`, `checks.json` phrase lists | **English + Korean** | Approval/suggestion matching is bilingual by design. |
| `topics.jsonl:target`, `user-voice.json:roleplay` | **Korean** | The phrase being taught and the chips the learner taps to practise it. |
| `translation_seed.json` keys | **Korean** | Glosses and POS tags are English. |

No third language or romanisation may appear in any user-facing string, example,
chip or reply. Enforced by `test/lang/en_ko_pack_test.dart` and the shared
`test/lang/api_pair_checks.dart` harness.

## Real-model QA

```sh
dart run tool/pair_prompt_probe.dart en-ko
```
