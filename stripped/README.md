# stripped/ — code archived from Kotoba (2026-09-23)

The app was simplified to **1 mode (free) + 1 editable master prompt**: no modes,
no scene/roleplay logic, no injection blocks (user-info/level/CEFR), no tools,
no mistake bank, no session compaction, no mode detection, no Qwen STT.

This folder keeps every stripped piece for later restoration.

| Path | What it is | Status in `app/lib` |
|---|---|---|
| `chat_page.old.dart` | The previous full-featured `chat_page.dart` (modes, scenes, tools, memory, compaction). | Rewritten in place; this is a snapshot copy. |
| `ui/` | `mode_bar.dart`, `mode_chooser.dart`, `scene_summary_card.dart` widgets. | Still on disk in `app/lib` because `flutter test` imports them; **unused by the app**. |
| `brain/` | Mode/scene scaffolding from `core/brain/`: `mode.dart`, `prompts/modes.dart`, `prompts/curriculum.dart`, `context/` (brain_context, cefr, greeting, reference_library), `memory/` (mistake_bank, memory_update), `tools/`, `compaction/`. | Still on disk in `app/lib` because `flutter test` imports many of them; **unused by the app**. |
| `legacy/` | Broken orphan trees `core/brainmode.dart`, `core/brainprompts/`, `core/brainmemory/`, `core/braincontext/`, `core/braincompaction/`, `core/braintools/` — nothing imported them anymore. | **Moved out of `app/lib`** (deleted there). To restore, copy back. |
| `Kotoba STT Migration guide.txt` | Migration notes text file. | Copy kept; original still at project root. |

Qwen STT (`stt_worker.dart`, `qwen_recognizer.dart`, `model_manager.dart`,
`vad_segmenter.dart`) was **deleted** entirely — not archived (whisper replaces it).