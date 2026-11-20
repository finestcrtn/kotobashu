# en-es — English speaker learning Spanish

One of the shipped English-native pairs. Lookup uses the **Google API backend**
(`LookupBackend.google`); there is no local dictionary and no `dictionaries/`
folder. Curated function words ship in `translation_seed.json`.

## Who reads what

| File / field | Language | Why |
|---|---|---|
| `master.md`, `suggest.md`, `translate.md`, `correct.md` | **English instruction** | The model understands English best. The Spanish examples inside them are data. |
| `levels.json`, `tool-prompts.json`, `roleplay.json:initiator` | **English instruction** | Hidden from the user; the level block is injected after the master rules. |
| `explain.md` | **English instruction and English output** | Native is English. Only the quoted chunks are Spanish. |
| `roleplay.json:intro`, `approve_replies` | **English** | Shown to the learner and spoken by TTS. |
| `topics.jsonl:question`, all `scenarios.jsonl` fields | **English** | The learner reads them; scenario values are also quoted into the English intro. |
| `user-voice.json:free`, `checks.json` phrase lists | **English + Spanish** | Approval/suggestion matching is bilingual by design. |
| `topics.jsonl:target`, `user-voice.json:roleplay` | **Spanish** | The phrase being taught and the chips the learner taps to practise it. |
| `translation_seed.json` keys | **Spanish** | Glosses and POS tags are English. |

No third language may appear in any user-facing string, example, chip or reply.
This is enforced by `test/lang/en_es_pack_test.dart` and the shared
`test/lang/api_pair_checks.dart` harness.

## Do not copy another pair's level file

`levels.json` is pair-specific. The root `assets/levels.json` describes a
Japanese target; using it here would make the model speak the wrong language.
This pair's level block names Spanish as the target and English as the fallback.

## Real-model QA

```sh
dart run tool/pair_prompt_probe.dart en-es
```

This drives the installed local model through every tool and checks the output
for language leakage and tool-shape regressions. Run it whenever a prompt here
changes.
