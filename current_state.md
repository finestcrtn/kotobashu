# Kotoba — Language Learning App

> ## 🟢 BASELINE — 2026-09-24
> This document now describes a **stable, minimal, working core** that a new
> developer can compile, run, and extend with no prior context. Features
> removed during the "strip" are archived in `stripped/` (see
> [Removed features — restoration reference](#9-removed-features--restoration-reference))
> so they can be re-added later as *reference material*, not from scratch.
> Read this file top-to-bottom once; it is the map.

---

## 1. What it is

A Flutter **Linux desktop** app where you **speak or type** to an AI
conversation partner. Press the big button and talk (or tap the 📝 key and
type); the AI answers like a partner — spoken aloud (streaming local TTS) and
shown as audio-synced subtitles, with one follow-up suggestion chip.

The app is now **two manual modes on one editable master prompt**:

- ✅ **Free mode** (default): exactly the single free-form conversational core
  described below.
- ✅ **Roleplay mode**: manual only — activated ONLY by the Roleplay button
  (never auto-detected from user input). See §5b. Learn mode remains hidden.
- ❌ No scene detection, no auto mode detection.
- ❌ no session compaction, no CEFR/level, no user-info/state/persistent-rules injection.
- ❌ No "Set API key" (an old OpenCode Zen integration — model/API keys live in
  **LLM provider settings** instead, always reachable from the chat menu).
- ✅ STT = **whisper.cpp only** (all Qwen3-ASR code deleted).
- ✅ Type-to-talk (📝) sits **beside the single big speak button**.
- ✅ The entire "personality/behavior" is one prompt: `references/master.md`,
  read verbatim on **every turn** (edit it → restart-free behavior change).

---

## 2. Quick start (no prior context)

### Environment (this machine)
- Project root: `/home/finestcrtn/Documents/speak proj` — **note the space**,
  always quote paths.
- Flutter is **not on PATH**: `export PATH="$HOME/opt/flutter/bin:$PATH"`.
- All build/test commands run inside `app/`.
- **There is no git repo** — no version history. `stripped/` + this file are
  the only history.
- Per-user data lives **outside the repo** at
  `~/.local/share/com.kotoba.kotoba/` (references/, config, sessions) and
  `~/.local/share/kotoba-models/` (local GGUF).

### Run it
```bash
cd "app/"
flutter pub get
flutter build linux --release
./build/linux/x64/release/bundle/kotoba        # the GUI app
```
First boot spawns the **local** provider (llama-server + the downloaded GGUF,
see below). Online providers are added in **LLM provider settings** (chat
menu → ⚙️).

### Fastest dev loop (no GUI needed)
```bash
cd "app/"
dart run tool/chat_cli.dart --script roleplay  # regression script: the exact
                                               # multi-turn roleplay that used
                                               # to loop on "let's start" — the
                                               # guard is verified here
dart run tool/chat_cli.dart --script casual    # heads-up: boots llama-server,
                                               # reads master.md, runs the REAL
                                               # brain pipeline, prints RAW +
                                               # exact TTS input + suggestion +
                                               # verdict per turn, summary stats
dart run tool/chat_cli.dart --script practice
dart run tool/chat_cli.dart --msg "what's up" --n 3
```
Iterate on the personality by editing the master prompt (see §8), re-run
`chat_cli`, then rebuild the GUI once satisfied. This is the intended workflow.

### Local model + llama-server (dev paths baked into code)
- GGUF: `~/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf`
  (const `_devModelPath` in `chat_page.dart`, mirrored in `tool/chat_cli.dart`).
- Server: `~/.local/share/kotoba-llama/llama.cpp/build/bin/llama-server`
  (Vulkan; `const _defaultServerBinary` in `core/llm/local_llm_service.dart`).
  Args: `--jinja` (required by Gemma-4 template), `--reasoning off`,
  `--flash-attn` NOT supported by this model (removed).
- The GGUF is auto-downloaded on first run via `core/llm/llm_model_manager.dart`.
- **Benchmark results** (same prompt, `--reasoning off --reasoning-budget 0`):
  fastest setting `ngl=99 t=12 temp=0.1` = **1.88s** (baseline was 1.43s on LFM2.5-1.2B).
  All settings produce clean Japanese with no romaji after adding `--jinja`.

---

## 3. Repository map

```
speak proj/                 # project root (space in name!)
├── AGENTS.MD               # coding rules for agents (read me!)
├── current_state.md        # ← this file (baseline doc)
├── app/                    # the Flutter app
│   ├── lib/src/            # all source (see Architecture)
│   ├── tool/               # dev harnesses (chat_cli, brain_eval, stt_eval…)
│   ├── test/               # see Test suite
│   └── build/…/kotoba      # built binary
├── stripped/               # ARCHIVE of everything removed (restoration refs)
│   ├── README.md           # inventory table
│   ├── chat_page.old.dart  # the pre-strip full-featured chat page
│   ├── brain/  ui/  legacy/  “Kotoba STT Migration guide.txt”
└── proj/                   # (unrelated scratch dir — ignore)
```

---

## 4. Baseline feature set — what works today

| Area | Status |
|---|---|
| Input | Big speak button (voice) **+** 📝 type-to-talk text field beside it (send ✈️). Exactly **one** speak button in the app. |
| Modes | **Free** (default, active) + **Roleplay** button in the mode bar. Roleplay activates ONLY by clicking the button — never auto-detected. Learn mode hidden. Mode is UI-state only (not persisted across restart). |
| Roleplay | Button → random scenario (`references/scenarios.jsonl`, 50 seed topics, live-editable) → pre-prepared intro (NO LLM, spoken like a partner reply) → user approves or suggests own topic → hidden 0-context tool calls decide/stage (see §5b) → roleplay initiator is the REAL first session message through the master prompt. |
| STT | whisper.cpp via subprocess + Silero VAD split; script-check cascade (target/native from `user.md` — **never** injected into the model). |
| Brain | One swappable LLM: **local** (llama-server + GGUF) or **online** (user-defined providers: name/baseUrl/apiKey/apiFormat/model list). Auto-rotates providers on rate limit (429). |
| System prompt | `references/master.md` verbatim, **re-read every turn**. |
| Wire format | **Pure text** (Phase 9): LLM-A replies with 1–3 short natural spoken sentences, no JSON. The chip comes from a separate hidden flipped-context call (`suggest_reply.dart`), never from the reply. |
| Output | Speech → subtitle karaoke (audio-synced) + streaming TTS. Suggestion → one tap-able chip. |
| Sessions | New / switch / delete / flush; history overlay + tape-replay. |
| Dictionary (Phase 11) | Tap ANY character of a Japanese word in the LLM-A bubble → popup above the word: word + furigana + up to 8 numbered definitions + tags. Jitendex (general dictionary, 435,448 terms) via `sqlite3`, imported on first run. Jitendex/EDRDG attribution in ⠇ → About & Sources. |
| Corrections (Phase 13) | Every user message is checked in the background by hidden LLM-D → git-style diff (wrong parts struck red, corrections green) and **one explanation per mistake** (bulleted). Full-English skipped app-side. Real mistakes saved to `mistakes_log.jsonl` and listed in the Mistakes page (appbar ⠇ → Mistakes) with count + delete/clear-all. LLM-D prompt QC'd against the real model. UserTurnCard refactored: no more always-tick bug. |
| Provider settings | Always reachable from the chat menu, even mid-conversation. |
| Logs | `DebugLog` → stdout + `/tmp/kotoba-debug/console.log` (`tail -f`). |

---

## 5. How it works (data flow)

```
USER (voice → whisper STT / typed text)
  → chat_page orchestrator
  → Brain.send(text)             [core/brain/brain.dart]
      system = master.md content (verbatim)
      non-streaming chat completion  [llm_client.dart]
      parseStructuredReply(raw)      [output/json_reply.dart]
      sanitizeSpeech(reply)          [text/wire_clean.dart]
  → UI: subtitle text + TTS (sherpa-onnx) + suggested_reply chip
```

- **Master prompt:** `references/master.md` read on every `send()`, used
  verbatim. No language/user/mode injection on top of it (deliberate — see
  Guardrails).
- **Wire format:** model must emit `{"reply": "<text to say>",
  "suggested_reply": "<one follow-up>"}` and *nothing else*. The app never
  shows/speaks anything outside the parsed `reply` value.
- **STT cascade:** whisper auto-detect → script check (reject wrong scripts) →
  forced target → forced native → empty (user retries). Uses the language pair
  from `user.md` only.
- **Provider rotation:** on 429/rate-limit, synchronously rotate to the next
  configured provider.

---

## 5b. Roleplay mode flow (manual, button-only)

```
MODE BAR → [Roleplay] click  (the ONLY way to activate; Free is default)
  → RoleplayModeController.startRoleplay()
      → random RpScenario from references/scenarios.jsonl (50 seed topics,
        live-editable; malformed lines skipped)
      → buildIntro(): pre-prepared text, NO LLM — proposes setting + roles,
        invites approval or an own topic
  → UI: intro = assistant turn, spoken by TTS, chip "Yes, let's start!"
  → user replies (spoken/typed/chip)

  → controller.handleReply(userText):
      1. HIDDEN TOOL #1 — approval classifier (core/brain/roleplay/):
         approvalToolPrompt (variant B, 0 context, no master prompt,
         0.2 temp, non-streaming) + parseApprovalVerdict (yes/no/ok/sure)
      2. Decision:
         YES  + no suggestion-signal  → APPROVE: start with the picker
         else (no/signal/null/parse-fail) → SUGGEST path
      3. HIDDEN TOOL #2 (suggest path only) — scenario extractor:
         createSettingToolPrompt (variant B) → parseScenarioJson →
         {setting, llm_role, user_role, setting_description}; missing
         description synthesized; extract failure → fall back to the picker
   → buildInitiator(scenario): "let's roleplay in japanese… setting: X.
     you are A, I am B. <description>. (L winner: JSON fields written in
     order suggested_reply BEFORE reply — grounds the user line in the
     customer's last message; see §5c)
  → UI: initiator shown as the USER's message → _sendText(initiator) →
      Brain.send(initiator) with the REAL master prompt (first session message).
      Everything before this (intro + both tool calls) NEVER enters the
      session context.
```

- The two tool prompts were measured headlessly (`tool/roleplay_eval.dart`,
  real local model, labeled sets): approval variant **B** (64–67% alone) +
  **deterministic suggestion-signal guard** (`classifySuggestionSignal`, only
  overrides a *yes* verdict when the reply carries an explicit suggestion
  marker: "let's do a…", "how about…", "instead", bare "hotel"…)
  → **34/34 on the labeled set**; setting variant **B** 33/36 keys (91%, the 2
  misses are role-inference edge cases that still give a playable scene).
- Tool retry-on-same-data is NOT implemented yet — it is the very last step,
  gated behind the chosen prompts (see PLAN.md Phase 6).
- E2E verified headless: `dart run tool/chat_cli.dart --rp` (approve path:
  "yes, go" → cafe barista skit starts; suggest path: "let's do an airport…" →
  guard catches the model's over-yes → exact JSON extracted → airport skit
  starts; context flows across turns, clean wire + suggestion every turn).
- RP logs: `RP-START`, `RP-TOOL-APPROVE`, `RP-TOOL-SETTING`, `RP-DECISION`.

---

## 5c. Suggestion chips — flipped-context LLM-B tool (Phase 9, ALL modes)

Every turn ends with one suggestion chip — what YOU (the learner) would say
next. Phase 9 replaced the JSON `suggested_reply` + `guardSuggestion()` world
(`suggestion_guard.dart` deleted 2026-09-24): LLM-A now replies in pure text
and the chip comes from a SECOND hidden call with FLIPPED context roles
(`core/brain/suggest_reply.dart::suggestNextReply` — every `user`↔`assistant`
role swapped, so LLM-B completes the dialogue from the real user's seat).

- Fires unawaited after `brain.send` for ALL modes (free + roleplay), epoch-guarded.
- `cleanSuggestion()` rejects empty / <2-rune / reply-mirroring output.
- Fallback: roleplay → Japanese `userVoicePool`, free → `genericFallbackPool`, epoch-rotated (`_fallbackSuggestion()` in chat_page).
- QC harness (`tool/roleplay_qc.dart`) reworked for pure text: no JSON scores; speech judged on wire-cleanliness/JP-ratio/dual-role/stage-dir; chips judged from flip-tool output. `chat_cli` (`--rp` + main loop) calls the flip tool per turn.
- `suggest_reply_test.dart`: 6/6 PASS (flip builder + cleaner incl. mirror-guard).
- Active roleplay initiator: variant **M** (pure framing, no JSON); L kept for QC history.

---

## 5d. Translate tool — hidden LLM-C, visual-only (Phase 10)

The "I can't read the Japanese parts" button. A SEPARATE hidden LLM call
(`core/brain/translate_reply.dart::translateToEnglish`) receives ONLY the LLM-A
bubble's raw message and renders it fully in English — Japanese portions
translated in place, English portions bit-identical, no commentary. The
result is PURELY VISUAL: the bubble's displayed text swaps, TTS/context/history
are never touched (`ChatMessage` is never mutated).

- **Skip gate (app-side, no LLM call):** `hasAnyJapanese()` — kana or kanji
  present (`ScriptCheck.profileOf`). No Japanese → the translate button isn't
  shown at all and `translateToEnglish` short-circuits to `null`.
- **Prompt:** QC v3 winner P10-keepEN-hard — keeps the proven "translate in
  place, English untouched, full message" core and adds master-prompt-style
  HARD RULES (ZERO Japanese characters in the output, NEVER romaji/furigana,
  NEVER brackets/parentheses, English parts unchanged, complete message only)
  with WRONG/RIGHT examples. Selected by repeat-sampling QC on the real model:
  6 prompts × 23 probes × 3 repeats = 414 samples; winner 69/69 clean while
  the old P6-keepEN leaked romaji (`Daijoubu desu.`) on teaching-style replies
  3/3 times. Baked byte-identical into `translatePrompt` +
  `references/translate.md`, read live on every message (edit-live, same
  pattern as master.md/suggest.md).
- **Dirty-output guard (`translate_reply.dart::_isDirty`):** defense-in-depth
  — rejects any LLM-C output still containing kana/kanji, "(reading)"
  parentheses annotations, or known romaji tokens (validated against a
  clean/dirty corpus, no false positives on clean English); a dirty result
  yields `null` and the app keeps the original text. Covered by tests.
- **Call shape (byte-exact QC):** system = prompt with `{msg}` filled by the
  bubble message, user = the raw message, `stream: false`.
- **Toggle (both visible surfaces):**
  - **Main page** (`chat_page.dart::_MainTranslateChip`): a labeled chip under
    the reply card — the card the user actually reads while chatting. First
    tap runs LLM-C (spinner) and the card re-renders with the all-English
    text; tap again → back to the original. The flip is **derived, not
    mutated**: displayed sentences are computed at build time from translate
    state, so a successful call always visibly swaps the text. Chip only
    renders when the last assistant reply contains Japanese (or a cached
    translation exists for it).
  - **History overlay** (`chat_history.dart::_TranslateButton`): per-bubble
    chip next to the replay button; swaps that bubble's display text.
  - Visual only: `_translatedById` caches, and each surface swaps only its
    display text — `ChatMessage` is never mutated, TTS/context/history/replay
    untouched.
- **Kill conditions:** same seams as the LLM-B flip — STT start, typed new user
  message, reset (`_resetToIdle`), new session (`_resetSession`) — via
  `_killTranslate()` (epoch bump + state clear), so an in-flight translate
  result is discarded.
- **Tests:** `test/brain/translate_reply_test.dart` 13/13 PASS — mixed/full-JP/
  full-EN/numbers probes for the skip gate, skip-is-no-call assertion, byte-exact
  QC call shape, quote/echo cleanup, failure + temperature restore.

---

## 5e. Phase-10 UI polish — reply text readability + translate flip (Phase 10)

The LLM-A text the user reads is NOT the history bubbles — it is the reply
card on the main page. That card was rebuilt:

- **Main page** (`reply_subtitle.dart`): was a one-sentence-at-a-time movie-
  subtitle pager; rebuilt as a **full-text bubble** — all sentences joined into
  one wrapped block so 2+ lines of text fill the card. `fontSize: 22` (1.5× the
  rejected 15 pt), centered, `minHeight: 110`, grows with content.
- **History overlay** (`chat_history.dart::_MessageBubble`): `fontSize: 14,
  height: 1.4`, wraps (no ellipsis/maxLines); suggested-reply chips grow
  vertically and never ellipsize.
- **Translate flip is derived, not mutated**: the card's displayed sentences
  are computed at build time from translate state
  (`mainCardSentences = [_translatedById[id]!]` when showing) — so a
  successful hidden LLM-C call always visibly swaps the text; no internal
  sentence-list mutation to get out of sync with the UI.

---

## 5f. Yomitan-style tap-a-word dictionary lookup (Phase 11)

Tap ANY single character of a Japanese word in the LLM-A bubble → a popup
appears ABOVE the word with the word, its furigana (reading), and up to 8
numbered English definitions + tag chips. Yomitan's core mechanism ported:
tap → maximal Japanese run containing the tap → prefix-shrink loop
(longest-first, candidate MUST cover the tapped character) → exact-key lookup
on expression+reading with visited-set dedup. So tapping 東, 京, タ, ワ, OR ー
in 東京タワー all resolve 東京タワー.

**Flow** (`chat_page.dart`):
- First run after launch, `_ensureDictionary` opens the installed DB, or runs
  the importer in an `Isolate` (real import: **Jitendex v3, 435,448 terms,
  8 tags, 0 skipped** → `~/.local/share/com.kotoba.kotoba/dictionaries/`).
  The main isolate opens its own `sqlite3` connection; lookups stay inert until
  `_dictionaryReady`. (JMnedict was tried first and fully removed — proper nouns
  only, almost every real tap missed.)
- `ReplySubtitles` is now interactive: **`SelectionArea` OUTER** (drag → native
  text selection) + **`GestureDetector.onTapUp` INNER** (clean tap → lookup).
  Hit-testing uses the REAL rendered `RenderParagraph` (`getPositionForOffset`),
  reached by walking down from the keyed Text (SelectionArea wraps it in a
  `RenderMouseRegion`) — the pixel→char mapping can never drift from the
  displayed glyphs, including at line-wrap boundaries. A containment pass fixes
  caret-boundary snapping so the LAST glyph of a word (ー in 東京タワー) still
  resolves the word; へ after it is a genuine miss (onMissedTap).
- The popup (`WordLookupPopup`) sits in a `Stack(Clip.none)` over the card,
  anchored on the word's global rect from `getBoxesForSelection`, above the
  word, horizontal-clamped; dismissed on missed tap, close ✕, translate toggle,
  and every kill seam (kill-translate, new message, reset, session switch).
  Taps landing on the OPEN popup no longer re-trigger lookup underneath it
  (that race made ✕ look dead — fixed via tap-position guard in `_handleLookup`
  + `_popupKey`).
- **Attribution (11f):** Jitendex is CC BY-SA 4.0 → **About & Sources** page
  (`about_page.dart`, app-bar ⠇ menu) credits Stephen Kraus/Jitendex + EDRDG
  JMdict + Tatoeba, links license/documents, and shows the installed
  dictionary's real stats.
- Scope notes: general words resolve (大丈夫 ✓, 食べる ✓, 寿司 ✓); proper nouns
  like 東京タワー are NOT in Jitendex (expected); deinflection (食べます→食べる)
  deferred; glossary stored as a JSON blob. Two-pass engine: longest run-prefix
  spanning the tap first (whole-word priority), then longest prefix starting AT
  the tap (particles/copulas: へ→へ, で→です). Ranking: surface match > score
  desc > headword length > glossary count. `sqlite3` (dart:ffi) not
  sqflite/IndexedDB.

**Quality:** 44 focused tests green (16 engine/text + 4 interactive-bubble
widget tests that tap each character at its exact rendered pixel, + reply
subtitle/translate). Real-data probe: tap 京 in 東京タワーに行きたい。 →
東京タワー / とうきょうタワー · Tokyo Tower. `dart analyze lib/` clean, release
rebuilt. See PLAN.md Phase 11 + `test/lookup/`.

---

## 5g. Corrections tool — hidden LLM-D + Mistakes page (Phase 13)

Every message the user sends is checked for Japanese mistakes by a **hidden
0-context call** (same family as LLM-B chips / LLM-C translate: `stream:false`,
temp 0.2 saved+restored, never enters session context, never touches TTS). The
check never blocks the AI reply — but it is **sequential, not parallel**: it
fires only after `brain.send` completes (`_sendText`: `await _brain.send()`
first, `unawaited(_checkCorrection())` after), so the tick/diff lands at
≈ LLM-A latency + LLM-D latency. Concurrent only with TTS playback. True
parallelism is blocked by two things: the shared-client temperature race
(`correctUserMessage` mutates `client.temperature`; `chatCompletion` has no
per-call override) and llama-server running a single slot (`-np 1`, so a
concurrent request would just queue server-side).

**Contract** (exactly one JSON object from the model):
```json
{"has_mistakes": true, "corrected_message": "…", "explanations": ["…", "…"]}
```
`explanations` carries **ONE entry per mistake** — a 3-error message must
produce 3 explanations, never one merged summary.

**App-side rules** (enforced in `correct_reply.dart`, not trusted from the model):
- empty / no kana-or-kanji input → **no LLM call at all** (reuses the translate
  tool's `hasAnyJapanese` gate).
- unparseable JSON → `null` → the bubble stays **plain** (no tick, no save).
  A tick without a real check is a lie, so a missing result never decorates.
- `has_mistakes: true` with zero explanations → `null` (an unbacked correction
  is worse than none).
- `_splitExplanationBlob` treats a **newline as a hard boundary** and strips
  `1.` / `-` / `•` markers, so a model that ignores the array and puts a
  numbered list in one string still yields N explanations. A bare
  `explanation` string and a legacy singular key are both accepted.

**Rendering** — git-style diff from `diff_words.dart` (char-level LCS over
runes, so kana and Latin script both diff correctly):
- wrong parts → struck through red, corrections → green on a tint;
- explanations → one **bullet per mistake** in the bubble under the message;
- `has_mistakes: false` → the "you're good" check pulse;
- degenerate diff (no del+ins spans) → degrades to plain, saves nothing.

**Mistakes page** (`mistakes_page.dart`) — appbar ⠇ → Mistakes. Every banked
mistake as a card: git-style diff, bulleted explanations, `×N` repeat badge,
per-entry delete (with confirm) and clear-all. Dedup: same original → bump
count. JSONL at `references/mistakes_log.jsonl`.

**Wiring** (`chat_page.dart`): `_correctEpoch` is bumped on every new turn and
the result is matched **by message id**, so a slow correction can never land on
the wrong bubble. Attach-by-id (not index) fixed a lost-correlation bug when the
user sends a second message before the first check returns. Sequencing is
deliberate-but-slow: LLM-D starts after the reply is done (see above), never
alongside it — older comments/docs claiming "parallel with `brain.send`" were
wrong and have been corrected wherever they stood. Measured on the local
gemma-4 Q4 (`tool/correct_perf.dart`): LLM-A ≈ 1.8 s / 15 tokens, LLM-D ≈
7–15 s / 44–75 tokens at the same ~6–8 tok/s — per-token speed is identical,
LLM-D just generates ~5× more tokens (full JSON + explanations vs 1–3 short
sentences) and starts second, so perceived latency ≈ sum of both. Prefill
(~4 s uncached for ~1500-token prompts) is amortized across turns by the
server's KV cache, since every correction shares the long system prefix.

**Quality:** prompt QC harness `tool/correct_qc.dart` drives the real
llama-server path and scores with the real `parseCorrectionJson` (dogfooding).
Its multi-mistake probes (`err_two` = 2 mistakes, `err_three` = 3 mistakes)
require that many **distinct** explanations — those probes are what caught the
original prompt explaining only the first mistake. Current winner
**C8-nobrackets, 15/16** (vs 14/16 C10-selfcheck and old C7-fixedtoo; C9-quoted
rejected at 10/16), byte-identity
with `correctPrompt` asserted by the harness itself. See §13/§14.

---

## 6. Guardrails — invariants to not break

These are the hard rules learned through live debugging; a new dev should treat
them as the contract.

1. **The master prompt contains NO language mentions** (user decision). It has
   no target/native/CEFR line. On language-ambiguous input (e.g. a bare `hi`)
   the model may guess a language — accepted behavior until the prompt is
   extended.
2. **`user.md` is NEVER injected into the model.** It is data for the STT
   cascade only (`core/brain/memory/user_profile_file.dart` exposes the pair).
3. **Every reply is ONE JSON object.** The parser stacks: decode → regex pull of
   `"reply": "…"` (closing quote optional — tolerates mid-string cut-offs) →
   legacy speech-before-JSON → raw text. It must never leak `{`, `"`, `\` or
   the word `reply` into TTS/UI text. Suggestions: singular `suggested_reply`
   (tolerates `suggestedreply`, `Suggested reply`, split objects, stray `}}`);
   if the model omits it, a guaranteed natural follow-up is injected so the
   chip is never missing.
4. **Exactly one big speak button.** The empty state must not stack a second
   bare button over the bottom bar.
5. **No "Set API key" anywhere** in menus/settings — that was the removed
   OpenCode Zen integration. Keys belong to per-provider settings.
6. **Model label in logs must match reality**: online → active provider's
   `activeModel`; local → the GGUF basename actually loaded (e.g.
   `gemma-4-E4B-it-QUASAR-Q4_0`).
7. **The raw LLM reply is always visible in logs** (`LLM-RAW` shows content;
   `BRAIN-PARSE` shows `speech=<len>c suggested=[…]`). If you change logging,
   keep the raw payload + the parsed suggestion readable.
8. **The md files are the runtime source of truth, hash-tracked to the dart
   consts.** `_initReferences` rewrites all four (`master/suggest/translate/
   correct.md`) from `prompts.dart` whenever any const changed (FNV-1a
   `shippedPromptsHash()` vs `promptHash` in config.json); between builds the
   hash matches so live md edits are kept and used. Never reintroduce
   seed-once (`if (!exists)`) for these files.
9. **STT is whisper only.** Do not re-introduce Qwen ASR without restoring the
   archive references + eval harness (see §9).
10. **Never let a repeated reply reach the user.** A repetition guard in
    `Brain.send()` compares each new reply against the last few speech texts
    (plus the master prompt's format example). When the small model copies its
    own earlier line verbatim — the roleplay loop that kept answering
    "let's start" with "Let's pick a fun roleplay…" — the brain re-generates
    with an anti-repeat nudge + hotter temperature (max 2 retries, logged
    `BRAIN-REP`, surfaced as `AssistantTurn.repeatedThenCorrected`). This is
    app-level robust, not prompt-level; keep it when re-adding features.

---

## 7. Architecture

### Component map
```
app/lib/src/
├── core/
│   ├── brain/          # LLM facade (brain.dart), llm_client.dart (provider HTTP
│   │                   # + retry + LLM-RAW logs), prompts/prompts.dart (seed),
│   │                   # output/json_reply.dart (wire parser), context/brain_context.dart
│   │                   # + mode/tools/memory/compaction sources (LEGACY/unused, see §9)
│   │                   # + roleplay/ (scenario.dart, tool_prompts.dart,
│   │                   #   roleplay_tools.dart, roleplay_mode.dart,
│   │                   #   roleplay_initiators.dart, suggestion_guard.dart)
│   │                   #   — the manual roleplay flow, ACTIVE (see §5b/§5c)
│   ├── llm/            # llm_provider.dart (model), provider_store.dart (persist + rotate),
│   │                   # local_llm_service.dart (spawn llama-server),
│   │                   # llm_model_manager.dart (GGUF download/verify)
│   ├── stt/            # stt_service.dart (facade+cascade), whisper_engine.dart,
│   │                   # script_check.dart, hallucination.dart, language_pair.dart
│   ├── speech/         # TTS: speech_service.dart, speech_worker.dart, play_gap.dart
│   ├── text/           # wire format safety (wire_clean.dart)
│   ├── debug/          # DebugLog (stdout + /tmp/kotoba-debug/console.log)
│   └── storage/        # AppStorage (config.json, sessions, history)
└── features/
    └── chat/           # chat_page.dart (orchestrator), provider_settings.dart,
                        # user_turn_card.dart, suggested_replies.dart, message.dart
```

### Key modules (what to touch when)
- **`chat_page.dart`** — orchestrator: provider boot/warmup/rotation, STT→brain→TTS,
  sessions, history overlay + replay, chips, karaoke, type-to-talk, provider menu.
- **`brain.dart`** — `send()`: builds messages (system = master.md), logs
  `LLM-SYS` (full prompt) / `BRAIN-REPLY` / `BRAIN-PARSE`, parses + sanitizes.
- **`output/json_reply.dart`** — the defensive parser (see Guardrails #3).
- **`provider_store.dart`** — ⚠️ seeds 3 OpenRouter providers with real
  `sk-or-v1-…` keys on first run (see Flags — do not ship as-is).
- **`local_llm_service.dart`** — spawns llama-server; sweeps orphan servers.
- **`speech_service.dart`** — TTS in a background isolate, `speakStreamed`.

### Editable references (no rebuild needed)
```
~/.local/share/com.kotoba.kotoba/references/
├── master.md     # THE master prompt (JSON-only wire format, see §5).
│                 # Read every turn — edit → immediate effect.
└── user.md       # ONLY target/native language pair (STT cascade). Not injected.
```

---

## 8. Working with the master prompt

The entire "personality" is `references/master.md`. Current version (baseline,
~630c) is the result of headless A/B/C/D iterations — the winning shape:

```
You are Kotoba… Reply with ONLY ONE JSON object and nothing else…
Every reply MUST contain BOTH keys, always, never omit either:
{"reply": "<…>", "suggested_reply": "<…>"}
The example below shows the FORMAT only — your "reply" must answer the user's
latest message and must never copy the example: {…}
```

- Put the **JSON shape + example** close to the end (small models anchor on the
  last lines — the "FORMAT only, never copy" line prevents greeting-copied replies).
- Strengthen/weaken rules, then measure with `dart run tool/chat_cli.dart
  --script casual` (watch the `suggestion from` stat — percentage of chips the
  model actually produced vs. the guaranteed fallback).

---

## 9. Removed features — restoration reference

Everything stripped on **2026-09-23** is archived in `stripped/` (full
inventory: `stripped/README.md`). It exists so features can be **re-added later
from reference — never from scratch, but never by copy-paste either**: the
current wire format and brain/prompt architecture differ from what those files
were built for, so re-integration requires adapting, not dropping files back in.

### What was removed, and where the reference lives

| Removed feature | Why removed | Reference files (inactive) | Still in `app/lib`? |
|---|---|---|---|
| **Modes / scenes / roleplay / Learn** (`mode.dart`, `prompts/modes.dart`, `prompts/curriculum.dart`) | Narrowed to 1 free mode | `stripped/brain/` (mode.dart, prompts/), `stripped/ui/mode_bar.dart`, `mode_chooser.dart`, `scene_summary_card.dart` | ⚠️ Still on disk in `app/lib` (`core/brain/…`) — **unused at runtime**, only importable by legacy test files |
| **Injection blocks** (user-info/level/CEFR/greeting/reference_library) | Prompt is deliberately lean; no language/level injection | `stripped/brain/context/` (brain_context, cefr, greeting, reference_library) | ⚠️ Still in `app/lib` (`core/brain/context/`) — unused |
| **Memory** (mistake_bank, memory_update, learning progress) | Simplified to one prompt | `stripped/brain/memory/` | ⚠️ Still in `app/lib` (`core/brain/memory/`) — unused |
| **Tools** (brain_tool, read_reference, update_mistake_bank, update_learning_progress) | No tool loop in the baseline | `stripped/brain/tools/` | ⚠️ Still in `app/lib` (`core/brain/tools/`) — unused |
| **Session compaction** (compactor, scene_reviewer) | Removed with scenes/memory | `stripped/brain/compaction/` | ⚠️ Still in `app/lib` (`core/brain/compaction/`) — unused |
| **Legacy orphan trees** (`core/brainmode.dart`, `brainprompts/`, `brainmemory/`, `braincontext/`, `braincompaction/`, `braintools/`) | Nothing imported them | `stripped/legacy/` (mirrors of the deleted trees) | ❌ **Deleted** from `app/lib` (restore = copy back, then adapt) |
| **Full-featured chat page** (modes/scenes/tools/memory orchestration) | Rewritten in place | `stripped/chat_page.old.dart` (snapshot) | ❌ Replaced by current `chat_page.dart` |
| **Qwen3-ASR STT stack** (`stt_worker.dart`, `qwen_recognizer.dart`, `model_manager.dart`, `vad_segmenter.dart`) | Replaced by whisper; not archived (whisper wins) | `stripped/Kotoba STT Migration guide.txt` (+ original at project root) documents the Qwen migration plan & eval | ❌ **Deleted** (unrecoverable — only the guide remains) |
| **"Set API key" dialog / OpenCode Zen keys** (`opencode_api_key`, `zen_api_key`) | Dead integration | none archived (was self-contained) | ❌ Deleted |

### How to restore a feature (principles)

1. **Use the archive as a reference**, not as files to dump back: trace what the
   feature needs from the *current* architecture (master.md-driven system
   prompt, JSON-only wire, single-mode chat_page, whisper-only STT).
2. **Re-plumb the interface**: e.g. re-adding modes means the current
   `Brain.send()`/`master.md` flow and `core/brain/context/brain_context.dart`
   (now trivially returning the raw prompt) are the insertion points — old
   `chat_page.old.dart` shows the end-to-end wiring to mimic.
3. **Keep the Guardrails** (§6): never let injected text replace `reply` as the
   speech source; keep the model label accurate; keep the parser defensive.
4. **Recreate tests against the current APIs** — the old tests (see §11) are
   the green path to follow, but they reference removed getters and must be
   rewritten, not revived.
5. **Measure with `chat_cli`** before rebuilding the GUI.

---

## 10. Architecture notes — STT, LLM, Brain, UI (detailed)

### STT — whisper only (`app/lib/src/core/stt/`)
- **`stt_service.dart`** — facade: `prewarm()` → `transcribe()` → `release()`.
  Cascade: auto-detect → hallucination check → script check → forced target →
  forced native → empty.
- **`whisper_engine.dart`** — subprocess whisper-cli + Silero VAD split,
  per-segment auto-detect, `decodeForced()`.
- **`script_check.dart`** — rejects scripts outside target/native pair (pure Dart).
- **`hallucination.dart`** — blocklist + repetition + romaji detection.
- **`language_pair.dart`** — target/native pair + script family mapping.

### LLM providers (`app/lib/src/core/llm/`)
- **`llm_provider.dart`** — provider model (name, baseUrl, apiKey, apiFormat,
  models, activeModel); ApiFormat chatCompletions / anthropic / responses.
- **`provider_store.dart`** — persists providers to config.json; `rotateSync()`.
- **`llm_model_manager.dart`** — first-run GGUF download/verify.
- **`local_llm_service.dart`** — spawns llama-server (GPU→CPU fallback).

### Brain (`app/lib/src/core/brain/`)
- **`brain.dart`**, **`llm_client.dart`**, **`prompts/prompts.dart`**,
  **`output/json_reply.dart`** — see §5/§6. `llm_client` retries transient
  failures (max 2), logs `LLM-RAW` with the full payload.
- **`context/brain_context.dart`** — `build()` returns the master prompt
  (or override); intentionally no user-info/level/CEFR/state blocks.
- **`memory/user_profile_file.dart`** — reads `target=`/`native=` from user.md
  for the STT cascade only.

### Chat UI (`app/lib/src/features/chat/`)
- **`chat_page.dart`** — see §7. Type-to-talk is enabled only when idle; sending
  text, recording, resetting, or switching sessions closes the input.
- **`provider_settings.dart`** — add/edit/remove providers; always in the menu.
- **`suggested_replies.dart`** — pop-up chip bar; caps at `kMaxSuggestedReplies`.

---

## 11. Test suite

`flutter test` from `app/`. The full suite includes 34 **pre-existing failing**
files that exercise removed functionality (they compile-fail against the
stripped lib; the lib sources stay importable on purpose, see §9). The live
focused areas are the source of truth:

| Area | Status |
|---|---|
| `test/stt/` (cascade, real_flow, safety, speech_extraction) | ✅ pass |
| `test/speech/` (speech_smoke, streaming_quality) | ✅ pass |
| Widget tests (mode_bar, mode_chooser, scene_summary_card, play_gap, reveal_planner, sentence_split, …) | ✅ pass |
| Wire format (wire_clean, suggested_replies, reply_subtitle, animated_text_repro) | ✅ pass |
| `test/brain/json_only_reply_test.dart` (JSON-only wire, 13 cases incl. real failure + mid-string cut) | ✅ pass |
| `test/brain/repeat_guard_test.dart` (repetition guard: loop regression, example-copy, give-up, no false positives — 6 cases) | ✅ pass |
| `test/brain/roleplay_mode_test.dart` (roleplay: 50-scenario seed+loader, intro/initiator templates (L), verdict+JSON parsers, suggestion-signal guard 34/34, controller approve/suggest/fallback/order/cancel, hidden-call 0-context assertion — 16 cases) | ✅ pass |
| Roleplay E2E headless | ✅ `dart run tool/chat_cli.dart --rp` (approve + suggest both start real skits; see §5b) |
| `test/brain/*` legacy-feature tests | ❌ pre-existing, broken by the strip |
| `test/user_turn_card_test.dart` | ❌ pre-existing (ChatMessage params stripped) |

> Full-suite totals regenerated 2026-09-24: **219 pass · ~3 skipped · 34 fail**
> (203 prior + 16 new roleplay cases + 13 new correction/srs tests; the 34 fails
> are the pre-existing above; all focused areas in the table are green).

---

## 12. Build status

- `flutter analyze` — **235 issues, 0 errors in `lib/`**. Errors are
  pre-existing in `bin/dumpprompt.dart` (calls removed named args) and broken
  `test/` files; everything else in `lib/` is lints/deprecations.
- `flutter build linux --release` → `app/build/linux/x64/release/bundle/kotoba`
  (rebuilt 2026-09-26 with Phase 13 corrections tool + mistakes page; GUI restart needed to pick it up).
- STT eval (whisper only): `dart run tool/stt_eval.dart --engine whisper`.

---

## 13. Current plan

- ✅ **Roleplay mode (manual)** — DONE (see §5b): button-only activation, random
  `scenarios.jsonl` pick, pre-prepared intro, hidden tool calls (approval B +
  guard 34/34, setting B 91%), initiator through the master prompt. Prompt
  measurement: `dart run tool/roleplay_eval.dart`. E2E: `dart run
  tool/chat_cli.dart --rp`.
- ✅ **Roleplay quality (suggestions + initiator)** — DONE (see §5c): QC
  harness `dart run tool/roleplay_qc.dart` (rounds 1–10, transcripts read by
  hand); `guardSuggestion` (always-v3 user-seat) wired in chat_page roleplay
  path; initiator winner L; ctx 8192 tested → no change needed.
- ⏳ **Roleplay retry** — the very last step (PLAN.md Phase 6): retry a failed
  tool call with the same data, bounded, only now that the prompts are chosen.
- ✅ **Phase 14 — Context compaction + fixed 8k window** (DONE, PLAN.md Phase 14):
  the history is budgeted instead of sent whole — the 4k…32k settings slider is
  gone, the local window is hard-coded at 8k, and the older half of the history
  is dropped automatically when the request approaches the limit. No LLM
  involved. A **temporary** bottom-right context meter (`kShowContextMeter`)
  shows the live percentage so compaction can be observed; flip the flag to
  `false` to remove it before release. See the §14 changelog entry.
- ✅ **Session resume / context restore** (bug fix, see §14 changelog): a saved
  session is now genuinely re-opened — the most recent transcript is loaded on
  launch and handed to the brain, switching chats re-seeds the context, and
  opening a session no longer overwrites it. Before this, transcripts were
  persisted and displayed but never sent to the model.
- ✅ **Phase 11 — Yomitan-style Japanese word lookup** (DONE, see §5f +
  PLAN.md): tap ANY single character of a Japanese word in the LLM-A bubble →
  popup above the word with word + furigana + translations. Yomitan core ported:
  prefix-shrink word-boundary resolution (+ forward-from-tap fallback for
  particles/copulas), Jitendex import (435,448 terms; JMnedict tried first and
  fully removed — proper nouns only) into SQLite (`sqlite3`/dart:ffi), furigana
  derivation, popup overlay (✕ race fixed via tap-position guard), Jitendex
  attribution page. Bubble made selectable + interactive (SelectionArea +
  GestureDetector, RenderParagraph hit-testing). Deinflection documented
  follow-up.
- ✅ **Phase 13 — User-message corrections tool + mistakes page** (DONE, see §5g
  + PLAN.md): hidden LLM-D tool checks ONLY the user's latest message for
  mistakes → JSON `{has_mistakes, corrected_message, explanations[]}`. App-side
  gate skips full-English input (reuse translate's `hasAnyJapanese` gate). App
  diffs original vs corrected (git-style char-level LCS over runes) → wrong
  parts struck red, corrections injected green, **one bulleted explanation per
  mistake** below. `has_mistakes false` → existing "good" check pulse (no LLM
  call). When errors were corrected, the app saves original+corrected +
  explanations to `mistakes_log.jsonl` (dedup by original → bump count). New
  Mistakes page (`Icons.spellcheck_rounded` appbar button + ⋯ menu entry) shows
  original→corrected git-style + every explanation + count, delete/clear-all.
  UserTurnCard refactored: states derive from correction result
  (corrected/good/plain — **no more always-tick bug**), diff renders red-strike
  + green-inject + explanation bubble. `_sendText` wiring: `_correctEpoch` +
  `_checkCorrection` fired strictly after `brain.send` completes (sequential,
  concurrent only with TTS — NOT parallel despite what older notes claimed),
  epoch-guarded, attach-by-message-id, full-EN skip, malformed JSON→plain
  bubble, dedup via LCS (same degrade rule as the card). Prompt QC harness
  (`tool/correct_qc.dart`); baked `correctPrompt` + `references/correct.md`.
  **Round 2 (explain ALL mistakes)** — user report: only the first mistake was
  ever explained. Root cause confirmed by QC, not guessed: the `explanation`
  (singular) contract could only carry one string, and the prompt had no rule
  requiring per-mistake enumeration, so every example taught 1-of-N. Measured
  on the real model: on a 2-mistake message the old prompt returned **1**
  explanation; on a 3-mistake message, **1**. Fixed on four layers — (1)
  contract is now `explanations[]`; (2) three new HARD RULES ("Explain EVERY
  mistake, never just the first"; "one short sentence naming the specific wrong
  part", banning merged/"etc." summaries; "if you name a mistake you MUST have
  fixed it — the count of listed mistakes equals the count of changes") plus
  TWO- and THREE-mistake WRONG/RIGHT examples that show each failure mode;
  (3) parser hardening — newline is a hard boundary (a plain line was
  previously *appended* to the previous explanation — the very "merge two
  mistakes" failure the prompt forbids), `1.`/`-`/`•` markers stripped and
  split on even mid-line, legacy singular key + bare string accepted, non-string
  array entries stringified instead of silently dropped; (4) UI renders a bullet
  per explanation in both the bubble and the Mistakes page. QC: new candidate
  **C7-fixedtoo wins 13/14** vs C6-allmistakes 12/14 and C5-keepmix 12/14
  (both losers under-explain on `err_two`/`err_three`; C7 gets 2/2 and 3/3
  with every mistake actually fixed). Reproduced on the shipped prompt. The one
  miss is a pre-existing adjective-negation nuance (`高くじゃないです` →
  `高いじゃないです`, still wrong) — unrelated to the per-mistake contract.
  Harness now scores `minExplanations` (≥ N **distinct** entries, duplicates
  rejected), accepts interchangeable answer wordings (`映画館` vs `映画`) so a
  valid rewrite isn't scored as a regression, and **asserts the winner is
  byte-identical to `correctPrompt`** before scoring, so the number can never
  describe a prompt the app doesn't send. Also fixed on the way:
  `mistakes_page.dart` had a stray `;`, an `Expanded`+`Spacer` layout clash, a
  1px `RenderFlex` overflow, and called `store.delete(e.id!)` when `delete()`
  keys on `original` — per-entry delete could not have worked.
- **Hang:** fix or archive the 34 legacy test files so `flutter test` is fully
  green.
- **C4** — Onboarding: first-launch language picker (target + native) writing
  `user.md` for the STT cascade.
- Cleanup later: `provider_settings.dart` deprecated RadioGroup API.

---

## 14. Change log

- **2026-10-01 (Phase 21 Stage 8 — the second shipped pair, Russian native learning English):** `ru-en` now ships alongside `eng-jp`, which is **untouched** (byte counts and romaji rule re-pinned in a test). This is the pair that proves the design, because it inverts everything the first pack assumed: **(1) the native script is Cyrillic and the target is Latin**, so the "never write the target in the native script" rule inverts — an English word in Cyrillic is the mistake, exactly as romaji is for a Japanese learner. **(2) CEFR not JLPT** — A1–C1 throughout; the ja pack mixes scales (suggest.md quotes B1/B2 while levels.json says N3/N4), this one has one. **(3) The proofreader explains in RUSSIAN**, because an English explanation is useless to someone who came to learn English. **(4) The approval words are Russian** — "да", "давай", "ок", "согласен"; the shipped list has none of them, so every approval would be read as a bare topic pick and **no roleplay would ever start**. **(5) The roleplay chips are English and the free-mode chips Russian** — the chips are what the USER says, and the user is learning English, the exact inverse of eng-jp. 11 files (master 5300, suggest 3228, translate 921, correct 6276, CEFR levels, 45 topics, 70 scenarios, plus the four JSONs). The 50 shipped scenarios are **reused, not rewritten** — they are settings and roles with no Japanese in them, so they were already right; 20 more were added for situations a Russian speaker actually hits (visa appointment, tax office, a first job interview in English). **`RpTopic.japanese` is now `target`**, with the old JSON key still accepted, so eng-jp's file loads untouched and is never rewritten.
  - **Content ships as bundled files, not Dart consts** — duplicating 16 KB into a const as well would guarantee drift against the folder copy the user edits. `eng-jp` stays in Dart, where dozens of tests pin its exact lengths. `LanguagePack.assetsDir` is the discriminator. (Also learned: `assets/packs/` in pubspec does **not** include the directory — `assets/packs/ru-en/` is required, and the build silently omits it otherwise.)
  - **Two bugs in the seeding path, both found by RUNNING it rather than reading it**, and both producing a pack that looked installed. An asset-backed pack derives "discovered" from empty prompt fields, so it was classified as a *user* pack: its folder was never seeded and every prompt fell back to English — `isDiscovered` now checks `assetsDir` first. And `seedFor` returned the empty field for `checks.json`/`roleplay.json` (which are *built* from several fields), producing 933 bytes of valid-looking JSON full of nothing, which `ensure` then wrote over the real content, because it only consults the bundle when `seedFor` returns null. The short-circuit is on the pack now, not per field.
  - **40 new tests, written as the opposite of the eng-jp ones.** Instead of "the text is unchanged" they ask "is this text about a different pair at all" — a pack that is merely a copy passes every test the first pack passes while teaching the wrong language, which is invisible from inside the app.
  - **Verified by booting the release binary against a copy of the real install**: eng-jp unchanged with Japanese levels and zero fallbacks; ru-en seeds all 11 files, injects the C1 level, zero fallbacks; second boot is a clean no-op; every pre-existing file byte-identical. **906 pass, up 40. Failure set diffed against baseline: 35 now vs 36 before, zero new.** Dictionary/SRS deliberately still out of scope.
- **2026-09-30 (Phase 21, part 2 — the roleplay and tool texts come from the pack folder, and a live regression fixed):** the user pointed out that stages 1–7 routed the four prompts through files and left the roleplay machinery as **Dart constants** — the intro the user reads, the approval classifier, the scenario extractor, the initiator sent to the model, the voice pools, the STT lists, the scene reviewer. They had asked for this before and it was not done. Correct diagnosis: a pack whose `master.md` says "reply in Russian" while its approval classifier still asks whether the user wants the Japanese café barista.
  - **FIVE NEW FILES**, seeded from the same constants so the content is unchanged: `roleplay.json` (the intro, the 14 initiator templates, which one is active), `tool-prompts.json` (both hidden calls, role-named, lettered variants kept for A/B), `user-voice.json`, `checks.json`, `scene-review.md`. The **active initiator key is derived** from the const rather than written into the file, so a hand-edited `"active"` cannot disagree with the measured one. A new `PackContent` loader reads all five once at boot and on a pair switch; its accessors are **synchronous** because the files are already read, and the alternative is an async getter in the middle of a build.
  - **TWO REAL BUGS found while building it, both by tests.** `toolPromptsJson` called `.values.first` on an empty map, which **crashed boot for every custom pair** — the new packs are exactly the ones with no content yet. And the fallback was "this pack's own shipped text", which is **empty for a discovered pack** because its fields are empty by construction: a half-written custom pack would have shown a roleplay intro of `""` and sent an **empty prompt to the approval classifier**, making it meaningless so every reply took the suggest path. The floor is now the shipped pack, always.
  - **I measured the tool prompts' placeholders wrong, twice.** A parser ran past `approvalToolPrompt = approvalPromptVariantB` to the next string literal in the file. The real answer, verified with a throwaway program: the **active prompts have no placeholders at all** (497 and 635 chars), so `replaceAll('{message}', …)` was a no-op before this stage and after it — the user text is a separate `user` turn in `_runTool`'s message list. Only variants C/D/E and the initiator use placeholders. Substitution is a pack-author convenience, and the list is deliberately **not** derived from the shipped text so a pack may use any of the four.
  - **A LIVE REGRESSION from stage 3, now fixed.** `chat_page`'s per-turn re-read still pointed at `File('$_referencesDir/master.md')` — the top-level path that stopped existing when the files moved into the pack folder. It threw every turn, `catch (_) {}` swallowed it, and the prompt silently kept its boot value, so **edit-live was dead**: edit `eng-jp/master.md` while the app is open and the next reply ignores it. Nothing looked wrong because the boot value is correct. Routed through the resolver now.
  - **The Stage 5 gate is corrected, because it is why that survived.** It searched for a filename *in quotes* and so never matched `'$_referencesDir/master.md'`, an interpolated path. The new gate matches by **identifier**, and separately rejects any hand-built references path — the shape of the bug it missed.
  - **The four vestigial dirs are deleted at boot, guarded on being empty.** `curriculum/`, `modes/`, `scenarios/`, `skills/` are from an abandoned earlier layout with zero code references; `scenarios/` next to `scenarios.jsonl` looked like a broken pack folder. The guard is the substance: they were recorded as **empty** during planning and hold **13 files of real content**, so a deletion that trusted the plan would have destroyed it.
  - **Verified end to end** against a copy of the real install with four files hand-edited before boot: all four report `keptUserEdit` and none is re-seeded; the loader returns the edited intro (rendered with placeholders filled), the edited approval prompt, and the edited chip; the files that were **not** edited return the shipped text. Also verified the seeded `roleplay.json`/`tool-prompts.json`/`user-voice.json` are byte-identical to the consts, all 14 initiators included, and the intro renders to the exact sentence the user saw before. **852 pass, up 37. Failure set verified identical to baseline by running both trees and diffing: 36 before, 36 after, zero new.**
- **2026-09-30 (Phase 21 — per-language-pair packs, stages 1–7 done, stopped before stage 8):** the app now takes its prompts, level rules, topics and scenarios from a **folder per language pair** (`references/<pack>/`) instead of Dart constants, and a pair can be picked in the ⋯ menu. **Nothing about the shipped English→Japanese experience changed**, verified rather than asserted. Suite: **815 pass, up 148, same 36 pre-existing legacy failures**; release rebuilt; the real install migrated with every file byte-identical.
  - **Stage 1** — a `before-multilang` tag and a `backup-working-engjp` branch, both pointing at the working app, so restore is one command.
  - **Stage 2 — `LanguagePack`.** Every Tier 1 item for one pair gathered into one class. It is a **container, not a rewrite**: it references the existing consts, and the gate pins exact lengths (5273 / 3252 / 995 / 5928 = 15 448) plus anchors a rewrite would break — *including* the two rules Phase 20c removed, so a future tidy-up cannot silently cap every level at beginner again. Three things had to be made reachable without moving text; `roleplay_tools`' two consts were local to a method and are now hoisted, byte-identical, and the three Japanese entries in them are exactly what makes that list eng-jp-specific.
  - **Stage 3 — the folder, and per-file hashing.** `references/<pack>/`, migration before seeding (an ordering hazard, asserted). **The substantive fix: the hash is now per FILE.** The old scheme kept one hash of all four prompts in `config.json` and rewrote all four from the consts whenever any changed — silently discarding every hand edit. That was intended then and is harmful now, because a pack is a folder the user is meant to adapt. New rule: a file matching the shipped text follows the build, a file that differs is the user's and is never touched again, a missing file is restored. The old global hash was **removed** rather than left alongside, because two mechanisms answering "is this still the shipped prompt" is a trap. **A real bug, found by simulating the migration against a copy of the live folder**: the first sync adopted every migrated file as a user edit. The live files were byte-identical to the consts, so every prompt would have become *permanently* user-owned and no future prompt improvement could ever reach anyone who upgraded. Fixed, with the consequence asserted.
  - **Stage 4 — the pair is real storage.** `targetLang`/`nativeLang` in `config.json`, read **before** speech init, and applied by it rather than replaced by it. The old code installed a hardcoded `ja`/`en` from an **unawaited** future, racing the profile read; it only ever looked right because `_sendText` re-applies the pair every turn and masked it. Closed by removing the window, not by relying on the self-heal, and pinned by a **source-level guard** because no widget test can observe which pair a background isolate installed. An **unknown code falls back**, since a code `ScriptCheck` does not know makes *every* utterance fail and return an empty transcript with no error anywhere. The stale `- Level: 1` line is gone from `user.md` (a second level source clamped 0..3 against the setting's 1..5, so editing it did nothing and said nothing) — with the check that an **existing profile keeps its line**. Reset now clears the pair from config too, and sessions record which pack produced them (recorded, never used to filter, because hiding chats reads as data loss).
  - **Stage 5 — one choke point.** `PackResolver` is the only thing that opens a pack file, and prompts are addressed by **role** not filename. This stage exists for **completeness**, which no runtime test can check: a second call site reading a pack file directly still works, produces the right audio, and passes every behavioural test — the only symptom is that a user who edited one prompt file sees no effect for that one. The gate initially failed on 10 files, and that was worth having: a blunt grep cannot tell a const from a same-named **parameter**, so the rule is structural — a file may mention a const only if it is on a list, and every entry is pinned to the exact line that justifies it. Six are genuine fallbacks, which must stay: a missing pack file falling back to the shipped text beats sending an **empty** prompt to the model.
  - **Stage 6 — the rules follow the pair, not "Japanese".** `hasAnyJapanese` (8 call sites) is now `hasAnyTarget(text, target)`. The failure prevented here is not a crash but a second language that **half works**: a translate chip on every bubble whose call cannot succeed, and a proofreader run over every English message. Two related sites also had to change or they would have kept the hardcoding — `_isDirty` (a result check that looked for kana/kanji, so every correct Russian translation was "dirty") and the chip **label**, which said "Translate to English" to everyone, so a Russian learner got a button that sent Japanese through an English-only prompt. Both LLM functions take `targetLang` as **required**: a default is the exact trap this stage is about. The STT lists moved to `PackChecks` as optional parameters, verified **byte-identical to `before-multilang` by diffing against git** (9 and 43 entries) rather than by counting. The **mistake bank** gains a `pair` field, and the dedup key becomes `(pair, original)` — keyed on `original` alone, two pairs' corrections of the same string merge into one card with both explanations. Untagged records show for **every** pair: a user's history vanishing on switch is far worse than a Japanese card appearing while studying Russian.
  - **Stage 6b — the picker, and the configured pack becomes the real one.** A pack missing any of the four prompts shows the missing filenames **on the row** and cannot be selected, because a half-written pack gives the model no system prompt and the result is not an error but a companion with no personality and no format. Boot now reads the pack from config, which is the line that makes the pair real; before this the config pair was used only for STT's script check, so a user configured for Russian was still given the Japanese prompts. A **discovered pack has no seed text and no fallback text**, deliberately: seeding it from an empty string would overwrite a user's prompts with blanks, and a Japanese fallback would make a German session with a Japanese personality. The empty prompt is the loud failure; the picker is what stops the user reaching it. A widget test caught a gap: the missing filenames were in a `Tooltip`, which is not "shown" — on a touch device the one thing needed to finish setup was the one thing you could not see.
  - **Stage 7 — community packs.** "Add a custom pair…" creates every file **present and marked TODO** plus `meta.json` `ready: false`, and does **not** copy the `eng-jp` prompts: that produces a pack which is installed, complete by every check, and behaves as Japanese. The plan's trade is taken as specified — an unfinished pack falls back to the shipped pack per file, so it still works while you fill it in — and the quiet part is paid for elsewhere: every fallback **logs**, the row names the unfinished files, and switching to one asks first. The asymmetry is deliberate: a **shipped** pack has no fallback, so a missing file there stays empty rather than borrowing Japanese. Editing `eng-jp` is still possible and still local — a test breaks `ru-en` and confirms `eng-jp` is untouched, which is the reason this phase uses folders at all.
  - **The bug that only running the app found.** After all 815 tests were green, the release binary was booted against a **copy of the real install** and the log said: `configured pair ja-en` → `created folder …/references/ja-en` → `no seed for master.md` → `FELL BACK to eng-jp` for all four. Every line is individually reasonable; together they are the app running the **wrong pack**. A pack is `eng-jp` (the way a person says the pair); a `LanguagePair.id` is `target-native`, which is what config stores. The app fed one to the other. **It passed every test because no test starts from a real `config.json` meeting a real `references/` folder** — the fixture matched the code. Fixed three ways: `resolve` consults `shippedFor(target, native)` before building a discovered pack; `config.json` gains `packId` as a key separate from the pair; and the boot system prompt is now built **once**, after the level and levels are read, because it used to be built before both and so logged `NOT INJECTED` on every single launch. Re-verified against a fresh copy: shipped pack loads, all six files byte-identical afterwards, `user.md` untouched, 5 levels from the pack folder, **zero fallbacks**.
  - **A record corrected.** The four subdirectories were recorded here as empty and vestigial. **They are not** — 13 files, ~9 KB, real content from an earlier feature attempt, still with zero code references. The deletion is guarded on `isEmpty` and left them alone; they were removed later, once the emptiness guard had tests.
  - **Not verified**: a Russian conversation has not been *had*. The routing, the picker, the skeleton, the fallbacks and the boot are proven against real directories and a real binary; a model's actual replies in a second language are not.

- **2026-09-23 (strip):** app reduced to 1 mode + 1 editable master prompt;
  removed features archived in `stripped/` (see §9).
- **2026-09-24 (baseline):** `current_state.md` rewritten as a self-contained
  onboarding baseline (quick start, repository map, guardrails, removed-features
  restoration reference).
- **2026-09-24 (fix):** **repetition guard** added to `Brain.send()`. Root cause
  of the roleplay loop: context was always sent, but the 1.2B model anchored on
  its own previous assistant line (stored as raw JSON in history) and copied it
  verbatim. The guard detects the repeat and re-generates with an anti-repeat
  nudge + temperature raise (`BRAIN-REP` log, `repeatedThenCorrected` flag,
  `test/brain/repeat_guard_test.dart`, `--script roleplay` in `chat_cli`).
- **2026-09-24 (feature):** **manual Roleplay mode** added next to Free (§5b).
  Button-only activation; random `scenarios.jsonl` pick (50 seed topics) →
  pre-prepared intro (no LLM) → hidden 0-context tool calls for the
  approve/suggest decision (approval variant B, measured 64–67% alone →
  34/34 with the deterministic suggestion-signal guard) and scenario
  extraction (variant B, 91% keys) → roleplay initiator user-message as the
  REAL first session message (never the intro/tools). `core/brain/roleplay/*`,
  `tool/roleplay_eval.dart`, `--rp` in `chat_cli`, `test/brain/roleplay_mode_test.dart`
  (16 cases), `scenarios.jsonl` seeded in references/ (live-editable).
  Retry-on-same-data deliberately deferred (PLAN.md Phase 6).

- **2026-09-24 (quality):** **Roleplay suggestions always from the user's seat** (§5c). Multi-round QC harness (`tool/roleplay_qc.dart`, transcripts read by hand) showed the 1.2B anchors suggestion chips on its own serving line ~70% and no marker rule separates the voices → `guardSuggestion` (ALWAYS v3 user-seat regeneration + verified pool fallback), hidden call, roleplay-only. Initiator winner **L** (field-order anchor: write `suggested_reply` before `reply`). ctx 8192 measured = no change. E2E `--rp` approve+suggest clean=2/2.
- **2026-09-24 (Phase 9):** **Pure-text replies + flipped-context LLM-B chips.** LLM-A replies 1–3 short spoken sentences (no JSON, no parser); chips from hidden `suggestNextReply()` (flipped roles), ALL modes, epoch-guarded, pool fallback. `suggestion_guard.dart` deleted; initiator active = **M**; QC harness + `chat_cli` reworked to call the flip tool; `suggest_reply_test.dart` 6/6 PASS. Production files `dart analyze`-clean; ~170 pre-existing test errors from stale JSON-era APIs remain as scoped follow-up.
- **2026-09-25 (model swap):** **Baseline replaced: LFM2.5-1.2B → gemma-4-E4B-it-QUASAR-Q4_0.** All 7 hardcoded model paths updated (`llm_model_manager.dart`, `chat_page.dart`, `chat_cli.dart`, `roleplay_eval.dart`, `roleplay_qc.dart`, `test_harness.dart`). Server args changed: `--flash-attn on` → `--jinja` (QUASAR Gemma-4 requires Jinja template; flash-attn crashes on this model). Benchmarked 12 combos: fastest `ngl=99 t=12 temp=0.1` = **1.88s** (1.3× slower than old baseline 1.43s). Old baseline was unbeatable; this is the best speed/quality trade among tested models (Qwen3.5-9B corrupt, Phi-4-mini 11.7s). Clean Japanese output, no romaji at any setting. Release rebuilt.
- **2026-09-25 (translate tool hardened):** user-reported bubble text that kept Japanese parts AND gained romaji (`Daijoubu desu.`) was a TOOL problem (display swaps derived text). QC v3 on the real model: 6 prompts × 23 stress probes × 3 repeats = 414 samples — old P6-keepEN leaked romaji deterministically on teaching-style replies; winner **P10-keepEN-hard** (HARD RULES: zero kana/kanji, no romaji/furigana, no brackets, English untouched, full message only, WRONG/RIGHT examples) = 69/69 clean. Baked byte-identical into `translatePrompt` + live `references/translate.md` (re-read every message). Defense-in-depth `_isDirty` guard rejects dirty LLM-C output app-side (no false positives on clean corpus). 24/24 focused tests, analyze clean, release rebuilt.
- **2026-09-25 (fix):** **bubble text lost inter-sentence spaces** (`I guess.Are you` in the LLM-A bubble while the log had `I guess. Are you`). Root cause: `SentenceSplitter.split` trimmed both ends of every sentence and the bubble joins with `''`, so the space after a terminator vanished. Fixed: splitter now folds the whitespace gap into the closing sentence — new contract `split(...).join('')` is byte-exact. Splitter `_cutIfLong` keeps the cut separator too. Regression tests incl. the exact user case; 33/33 focused tests; release rebuilt.
- **2026-09-25 (plan):** **Phase 11 written (PLAN.md)** — Yomitan-style Japanese word lookup (tap word → popup: word + furigana + translation). Yomitan repo explored in depth (word-boundary mechanism = prefix-shrink loop over forward-expanded sources; exact expression/reading index lookups with visited-set dedup; 10-step ranking; furigana with whole-term fallback; dictionary format = 8-field term rows + JSON-blob glossary). JMnedict canonical source identified (`recommended-dictionaries.json`: yomidevs/jmdict-yomitan release `JMnedict.zip`) — **download pending** (machine network down; URL verified live via web-fetch).
- **2026-09-25 (Phase 11):** **Yomitan-style tap-a-word dictionary lookup SHIPPED** (§5f). Bubble is now selectable + interactive: `ReplySubtitles` wraps the card in `SelectionArea` (drags = selection) + inner `GestureDetector` (clean taps = lookup), hit-testing through the REAL rendered `RenderParagraph` (walked down past the SelectionArea's `RenderMouseRegion`; a geometric containment pass so the last glyph of a word resolves the word, and following particles are genuine misses). JMnedict (667,996 terms, 267 tags) imported to the runtime data dir via `Isolate` first-run (tool `tool/import_dictionary.dart` + `chat_page._ensureDictionary`); store = `sqlite3`/dart:ffi (expression+reading indexes, exact-key + visited-set dedup, glossary as JSON blob). `lookup_engine.dart` = Yomitan prefix-shrink, candidate must cover the tapped char, ranking surface > score > headword length > glossary count. `WordLookupPopup` in a `Stack(Clip.none)` anchored above the word (global rect from `getBoxesForSelection`), dismissed on missed tap / ✕ / translate toggle / all kill seams. **Attribution:** About & Sources page (`about_page.dart`) with the CC BY-SA 4.0 EDRDG credit + installed-dictionary stats, reachable from the app-bar ⠇ menu. 44 focused tests green incl. `test/lookup/reply_subtitle_lookup_test.dart` (taps every character of 東京タワー at its exact pixel → full word + anchor overlap; へ → miss); real-DB probe 京→東京タワー ✓; `dart analyze lib/` clean; release rebuilt.
- **2026-09-25 (Phase 11 fix):** **JMnedict was the wrong dictionary — fully replaced by Jitendex.** User report was right: JMnedict holds proper nouns only, so in real replies almost every tap missed (only 君/私-style single-kanji nouns popped). Same 8-field v3 schema → importer/store needed zero changes; real import **435,448 terms, 8 tags, 0 skipped** → `dictionaries/jitendex.db` (+ staged `jitendex-yomitan.zip`); old `JMnedict.zip` + `jmnedict.db` deleted, `_ensureDictionary` repointed. Engine gained a **forward-from-tap fallback pass** (Yomitan's literal scan direction): longest run-prefix spanning the tap first (whole-word priority: 丈→大丈夫), then longest prefix starting AT the tap (へ→へ particle, で→です copula). Verified on the real DB: 大/丈/夫→大丈夫, で→です, す→す, 食べる ✓, 寿司 ✓, 先生 ✓, 行く ✓. **Popup ✕ fixed:** taps on the open popup also hit the card's opaque GestureDetector underneath and re-showed the popup, racing the close — `_handleLookup` now takes the tap position and ignores taps inside the open popup (`_popupKey`); ✕ dismisses via `onClose: _dismissLookup` directly. About page re-credited to Jitendex (CC BY-SA 4.0, Stephen Kraus; EDRDG JMdict + Tatoeba). 46 focused tests green (2 new forward-pass engine tests); analyze clean; release rebuilt.
- **2026-09-25 (Phase 11 fix 2):** **popup definitions were a mangled blob** (Jitendex `structured-content` was flattened by naive concatenation: `adjectiveoldaged…Noteofthings…`). Shipped a real Jitendex sense parser (`parseJitendexGroups` in `dictionary_data.dart`): POS label → numbered senses with `, `-separated glosses → note → first example sentence (ruby `rt`/`rp` stripped, Japanese joined with zero spaces) → variant spellings; forms tables + JMdict/Tatoeba attribution skipped. Popup renders `_SensesBody` (max 6 senses, 1 example) with the old flat list as fallback for plain glossaries. Verified against the real 古い entry: `adjective / 1. old, aged, ancient, antiquated, antique, timeworn / Note: of things, not people / 例 ケンが使っている机はもう古い。/ The desk that Ken uses is old. / Also: 旧い, 故い`. 52 focused tests green (3 new parser tests + 3 new popup widget tests incl. no-blob assertions); analyze clean; release rebuilt.

- **2026-09-26 (Phase 13):** **User-message corrections tool + mistakes page (LLM-D, git-style diff).** Hidden LLM-D tool checks the user's latest message for mistakes → JSON `{has_mistakes, corrected_message, explanation}`. App-side gate skips full-English input (reuse translate's `hasAnyJapanese` gate). App diffs original vs corrected (git-style, char-level LCS over runes) → wrong parts struck red, corrections injected green, explanation below. `has_mistakes: false` → existing "good" check pulse (no LLM call). Corrected messages auto-saved to `references/mistakes_log.jsonl` (dedup by original → bump count); new Mistakes page (`Icons.spellcheck_rounded` appbar button + ⋯ menu entry) shows original→corrected git-style + explanation + count, delete/clear-all. UserTurnCard refactored: states now derive from correction result (corrected/good/plain — **no more always-tick bug**), diff renders red-strike + green-inject + explanation bubble. `_sendText` wiring: `_correctEpoch` + `_checkCorrection` unawaited parallel with `brain.send`, epoch-guarded, full-EN skip, malformed JSON→plain bubble, dedup via LCS (same degrade rule as the card). Prompt QC harness (`tool/correct_qc.dart`) with 12 labeled probes (errors/no-errors/mixed EN+JP/gate); QC winner C5-keepmix (12/12 twice); baked `correctPrompt` + `references/correct.md` seeded. 13 new unit/widget tests (parser, diff engine, store, page, card — including the "always-tick" regression). 46 focused tests green (16 core + 13 new + 9 srs + 8 lookup + reply/translate), analyze clean, release rebuilt.
- **2026-09-26 (Phase 13 fix — explain ALL mistakes):** **only the first mistake in a message was ever explained.** Root cause confirmed by QC, not guessed: the tool's contract was `explanation` (a single string), so N mistakes had exactly one slot, and the prompt contained no rule requiring per-mistake enumeration — every WRONG/RIGHT example taught 1-of-N, actively training the model to report one. Measured on the real model (gemma-4-E4B-it-QUASAR-Q4_0, temp 0.2) with two new multi-mistake probes: on a 2-mistake message the old prompt returned **1** explanation and silently left one error unfixed; on a 3-mistake message, **1** explanation. Fixed on four layers: **(1) contract** — `explanation` → `explanations[]`, one entry per mistake, in `CorrectionResult`/`UserCorrection`/`MistakeEntry` and the JSONL. **(2) prompt** — three new HARD RULES ("Explain EVERY mistake, never just the first"; "one short English sentence naming the specific wrong part", banning merged / "several mistakes" / "etc." summaries; "if you name a mistake you MUST have fixed it — the number of things you list must equal the number of things you change") plus TWO- and THREE-mistake WRONG/RIGHT examples that show each failure mode. **(3) parser hardened** so a compliant-looking answer can't be lost: a newline is a hard boundary (a plain line was previously *appended* to the previous explanation — the very "merge two mistakes into one" failure the prompt forbids), `1.`/`-`/`•` markers are stripped and split on even mid-line, a bare string and the legacy singular key are both accepted, and non-string array entries are stringified rather than silently dropped. **(4) UI** — one **bullet per explanation** in both the chat bubble (`_AnimatedExplanation`) and the Mistakes page (`_ExplanationList`), so a 3-error message reads as 3 separate explanations instead of one run-on blob. **QC result on the real model** (gemma-4-E4B-it-QUASAR-Q4_0, temp 0.2): new candidate **C7-fixedtoo 13/14** vs C6-allmistakes 12/14 and the old C5-keepmix 12/14 — both losers return only **1** explanation for the 2- and 3-mistake probes; C7 returns **2/2 and 3/3 with every named mistake actually fixed**, and the win reproduces on the shipped prompt. The single miss is a pre-existing adjective-negation nuance (`これは高くないです` → `これは高いじゃないです`, still wrong Japanese) — unrelated to the per-mistake contract, left as a known limitation. Harness now scores `minExplanations` (≥ N **distinct** entries, duplicates rejected), accepts interchangeable answer wordings (`映画館` vs `映画`, so a valid rewrite isn't scored as a regression — the first `err_two`/`err_three` probes were over-strict and hid the real result), and **asserts the winner is byte-identical to `correctPrompt`** before scoring, so a reported number can never describe a prompt the app never sends. **Incidental bugs fixed in the same pass:** `mistakes_page.dart` had a stray `;` (did not compile), an `Expanded`+`Spacer` layout clash in the same `Column`, a 1px `RenderFlex` overflow from a `Column` in `ListTile.trailing` (count badge moved into the subtitle), a duplicate `totalCards` local, and — worst — called `store.delete(e.id!)` when `delete()` keys on `original`, so **per-entry delete could not have worked**; the dead `AllCardsPage` study experiment and the unused `totalCount`/count-chip locals were dropped. Suite: 314 pass, 36 pre-existing legacy failures (unchanged, all API drift in `test/brain/*`: `tools:`, `maxSteps`, `userMistake`, `turnType`), `dart analyze lib/` clean, release rebuilt.

- **2026-09-26 (Phase 13 fix — clean grounded explanations, prompt-only):** user report, three parts: (1) explanations full of brackets/romaji doubles (`行く(iku)`), (2) the tool "correcting" punctuation (`.` → `。`), (3) an explanation blaming the wrong part (`The verb for going is 行く…` for input `私は毎日学校を行きます。今日は寒いだった`, where 行きます was already right and the real errors were を→に and 寒いだった→寒かった). No app code touched — prompt + QC harness only. New candidate **C8-nobrackets wins 15/16** vs C10-selfcheck 14/16 vs old C7-fixedtoo 14/16 (gemma-4-E4B-it-QUASAR-Q4_0, temp 0.2, reproduced on the shipped prompt, byte-identity asserted by the harness). What changed in the prompt: four new HARD RULES (no brackets in explanations; kana/kanji only, never romaji/furigana/doubled scripts; punctuation and symbols are NEVER mistakes, keep byte-identical; explain ONLY what you actually changed), WRONG/RIGHT examples for each (the old prompt's own `not tabemasu` examples were teaching romaji — rewritten romaji-free), and the TWO-MISTAKES example is now the user's exact sentence with the exact right answer. C9 (strict `'wrong' → 'right'` quote format) rejected at 10/16: the format didn't stop brackets (model wrote `(好き)` anyway) and broke a 3-mistake fix. C10's extra punctuation self-check changed nothing — rejected, C8 kept. Harness upgrades: `err_habit_adj` probe (the user sentence, requires both fixes named), `punct_latin` probe (correct sentence with Latin period must pass through byte-identical), automated `brackets-`/`romaji-`/`double-script-in-explanation`, `punct-changed` (whitespace-excluded — a space glued to a converted romaji word legitimately disappears, flagging it punished correct fixes), and `unmentioned-fix` grounding per probe. Side-by-side on the user sentence, same run — C7: `The verb 行く should be in the polite form 行きます` (blames the already-correct part, never mentions に) + invents `です`; C8: `学校を should be 学校に: motion toward school takes に, not を.` + `寒いだった should be 寒かった: i-adjective past ends in かった, だった is for nouns.` **Known limitation, honestly kept:** the model still normalizes a Latin `.` to `。` when it rewrites a mistaken sentence (all prompt variants do it — a model prior no wording overcame; `punct_latin` proves it leaves punctuation alone when there is nothing to fix). Baked into `correctPrompt`; existing installs must delete `<app-support>/references/correct.md` once to re-seed (all prompt files are seed-once — rebuilds never overwrite them, same for master.md).
- **2026-09-26 (prompt sync — md files now follow dart builds):** user question turned out to be right to ask: the four shipped prompts (`master/suggest/translate/correct`) were **seed-once** (`if (!exists)` in `_initReferences`), so rebuilding never replaced the md files — the on-disk `correct.md` (2530 bytes, C7-era `tabemasu` examples) had survived the C5→C6→C7→C8 bakings untouched, and any prompt improvement was invisible on existing installs. Proven by experiment: `IF YOU SEE THIS, PROMPT WAS REWRITTEN` baked as line 1 of all four dart consts + release build → launched → line present in **none** of the four md files (markers reverted afterwards). Fix: **hash-tracked sync** — FNV-1a over the four consts (`shippedPromptsHash()`/`hashPrompts()` in `prompts.dart`, BigInt core because int overflow goes negative and breaks the hex format — caught by the new test), stored as `promptHash` in config.json (merge-safe, alongside provider/ctx_tokens). Any prompt edit changes the hash → all four md files rewritten from dart on next launch; between builds the hash matches so user live-edits are kept and used. `user.md` never touched. New unit tests (`test/brain/shipped_prompts_hash_test.dart`: stability, 16-hex format, any-single-edit flips the revision, order matters). 35 focused tests green, analyze clean. Note for existing installs: the next launch rewrites all four md files once (any hand edits made against older generations are replaced by the current perfect versions — by design).
- **2026-09-26 (correction latency — NOT parallel with LLM-A):** user asked whether the correction call really runs parallel with the reply call. Answer verified in code: **no.** `_sendText` awaits `brain.send()` (line ~795) and only then fires `unawaited(_checkCorrection())` (~847) — sequential, concurrent solely with TTS. The tick/diff lands at ≈ LLM-A + LLM-D latency, which is why it feels slow; the "parallel with `brain.send`" comments/docs were wrong and are now corrected (code comment, §5g, §13, guardrails). Two blockers stand before true parallelism: (1) shared-client temperature race — `correctUserMessage` save→0.2→restores `client.temperature` while `chatCompletion` reads it per request with no per-call override, so overlapping calls could sample each other's temperature; (2) llama-server runs `-np 1`, so a concurrent request would just queue server-side locally (parallelism would only pay off for online providers). No behavior changed — docs/comment record corrected so the next latency pass starts from the truth.
- **2026-09-26 (correction latency — measured, nothing changed):** user asked why the correction feels slow, whether the 0.2 temperature costs anything, and what the blockers are. New measurement harness `tool/correct_perf.dart` (raw HTTP, stopwatch + server `usage` token counts, `max_tokens: 1` probes isolating prefill). Findings: (1) **temperature is free** — a JSON float, nil sampling cost; tok/s identical at 0.2/0.4/1.0 (one outlier explained by KV-cache state, not temp), and all 24 temp-variant samples parsed with correct verdicts, so the same temp would *work* — but 0.2 stays for determinism (strict-JSON tail risk over thousands of runs) at zero cost. (2) **Why D feels slower than A**: same decode speed (~6–8 tok/s), but D emits ~44–75 tokens vs A's ~15 (JSON + explanations vs short reply), and D starts only after A finishes — perceived ≈ T_A + T_D. Prefill (~4 s uncached) is cache-amortized in production via the shared system prefix. (3) **Blockers to true parallelism**: shared-client temperature race (`chatCompletion` has no per-call override) + `-np 1` (concurrent local requests just queue); and honestly, on one bandwidth-bound GPU overlapping two decodes barely reduces total time — the real win would be online providers only. (4) **Safe option on the table**: `max_tokens: 256` cap for the tool call — proven behavior-neutral (real verdicts use 26–75 tokens, both cap reps valid with correct verdicts), bounds only pathological rambles; awaiting user go-ahead. Not recommended: shorter prompt (prefill is cached; trimming risks the 15/16 QC score) or streaming early-tick (stream path believed broken, bigger change).
- **2026-09-26 (max_tokens cap matrix — capping does NOT speed things up):** new `--caps=` mode in `tool/correct_qc.dart` (shared `_scoreVerdict`, so caps are judged by the exact bar that picked C8; truncation detected as unparseable output not ending in `}`). Caps 64/96/128/256/512 × short(1-exp)/medium(2-exp)/long(3-exp)/clean probes × 2 reps on the winning prompt: **96+ identical across the board** (~10 s / ~10.6 s / ~6 s / ~3.6 s — flat, no speedup from lower caps), **64 truncates multi-mistake verdicts** (broken JSON, 0/2 on both 2-exp and 3-exp probes; single-exp and clean survive). As predicted: generation stops at EOS regardless, so a cap the model never reaches changes nothing — it cannot make tokens come out faster. Also settled the LLM-A parameters question from code: chat runs at constructor defaults (temp **0.4**, topP 0.9, topK 40, minP 0.05, repeatPenalty 1.1, maxTokens **512**) — the only 0.1 in the codebase is the translate tool's; and fixed the `llm_client.dart` doc that wrongly claimed max_tokens defaults to 1024. Open decision: apply `max_tokens: 256` to the tool call as pure tail insurance (proven neutral, bounds only never-observed rambles) — changes nothing in the common case.
- **2026-09-26 (master prompt adopted from the user's edited md):** user hand-edited `references/master.md` on disk (better than the baked const) and asked for it to become the shipped version. Copied the file **verbatim** into `masterPrompt` — verified through the compiler (`masterPrompt == master.md` is `true`, not just byte-compare of the file), preserved exactly: the trailing newline, 6 lines with trailing whitespace, non-ASCII; confirmed no `$` and no `'''` so the Dart const needs no escaping. Changes vs the old const: line 1 gained "and level is N4 elementary to intermediate…", plus 3 new rules — "NEVER use complicated intermediate Japanese vocabulary", "MUST speak more Japanese but fall back to English when the friend is confused. Steer back to Japanese later.", "If friend said something in Japanese you MUST reply in Japanese too." Verified the other three consts were untouched, and that `promptHash` moves `cc29d2c07674ec80 → 1cd937ad503cf0c1`, so the hash-sync WILL re-seed on next launch — and since `suggest/translate/correct.md` on disk were already byte-identical to their consts (the sync had already run on this machine), **nothing is lost by that rewrite**: master.md is rewritten to the same text the user just wrote, and the app is now pinned to this generation on every future rebuild. 35 focused tests green; the 2 `repeat_guard_test` failures are pre-existing JSON-era drift (they expect a parsed `reply` field, the app has emitted pure-text replies since Phase 9) and were in the recorded baseline; release rebuilt.
- **2026-09-26 (adopted user's edited correct.md — kana rule):** user hand-edited `references/correct.md` to cut false positives, adding *"Kana used instead of kanji is NOT a mistake."* to line 1, and asked for it to become the shipped version. Copied verbatim into `correctPrompt` (5881 → 5928 chars, trailing blank line preserved, no `$`/`'''` so no escaping) and **regenerated the harness's `C8-nobrackets` literal mechanically from the new const** — the harness asserts byte-identity with the const, so a stale copy would have made every later QC run abort on DRIFT. Re-measured instead of assuming: **14/16, same two failures as before the edit, no regression** — `err_adj` (pre-existing adjective-negation nuance, and the one flaky probe: it flipped 15/16 → 14/16 across runs of the *identical* prompt) and `err_habit_adj` `punct-changed` (`.` → `。` normalization, unchanged). The kana-sensitive false-positive probes all stay clean: ありがとう。 and うん、いいね。 both return `has_mistakes: false` with the message byte-identical, so the new rule does not disturb the existing suite. 35 focused tests green, release rebuilt. Lesson applied from the master.md pass: adopt-then-measure, and sync the QC harness copy in the same change.
- **2026-09-27 (hidden-tool kill harness — LLM-B/C/D cancellable):** user report: the three hidden tools (suggest chips / translate / corrections) make things "messy and slow" when a new message arrives mid-call. **Measured the cause first** (`tool/abort_probe.dart`): the server runs one generation slot (`-np 1`), so an *abandoned* tool call is pure latency tax — the next request waited **53,403 ms / 9,870 ms** behind one, but only **1,436 ms / 1,546 ms** when the same call was aborted at 1.5 s. So aborting a request really does free the slot; the epoch guards alone only hid the stale *result*, never stopped the *work*. **Bugs found in the seam audit (all real, not hypothetical):** session switch cleared `_cannedReplies` WITHOUT bumping the suggestion guard, so an in-flight LLM-B from the OLD conversation could drop a chip over the NEW one; session switch never retired translate; **"reset everything" never killed translate at all**; reset/new-session never retired LLM-D; and every tool mutated the shared `client.temperature` (save→set→restore) while the main reply could be running, so LLM-A could sample at the tool's temperature. **Fix:** `CancelToken` on `LlmClient` (`cancel()` → `HttpClientRequest.abort()`, throws `LlmCancelledException`, never retried — an abort otherwise looks like a transient socket error) + new `ToolHarness` (one generation counter + live-token registry; `cancelAll()` invalidates results AND aborts requests). The three ad-hoc epochs (`_suggestEpoch`/`_translateEpoch`/`_correctEpoch`) were replaced by the single harness generation, and tools now pass temperature **per call** instead of mutating shared state. `cancelAll()` now fires at every boundary: new message, STT start, chip tap, reset-everything (translate added), new session, **session switch (both added)**, and `dispose`. 10 new tests (`test/brain/tool_harness_test.dart`): generation/staleness, abort-all-tokens, idempotence, a real stalling socket proving abort throws and is not retried, and per-call temperature leaving `client.temperature` untouched. Adding named params to `chatCompletion` broke 8 test doubles that override it (Dart requires overrides to accept all named params) — all 8 updated; suite back to **exactly the 36 pre-existing legacy failures** (0 new, 0 load errors from this change), 68 focused tests green, release rebuilt.
- **2026-09-27 (UI: left nav drawer, chats sidebar, replay affordance):** user reported the secondary buttons sat in the wrong place and could not be reasoned about. Changes: **(1)** the app bar's row of unlabelled icons (Cards / Mistakes / Conversations) and the top-left history button are GONE, replaced by one hamburger opening a **left drawer** (`Drawer`, 25% of screen width clamped 190–320 px) with those three destinations **labelled**; Cards / Mistakes / Chats each close the drawer and act. **(2)** Chats no longer opens a `showModalBottomSheet` — it swaps the drawer's own page (with a back chevron, keeping the same sidebar) to a list of saved chats plus **"New chat"** and **"Reset everything"**; the whole bottom sheet (`_openSessions`/`_buildSessionsSheet`) was deleted. Wording unified on "chat": `New conversation`→`New chat`, `Main conversation`→`Main chat`, `Current session`→`Current chat`, `Conversations`→`Chats`, history view header `Conversation`→`Messages`, and the reset dialog now says "deletes all saved chats". **(3)** "New chat" is now ALSO a one-tap button on the main page, mirrored on the **right** of the big talk button (the type/keyboard button stays on the left) — starting a fresh chat needs no menu. **(4)** history has a single entry point: the app-bar button is removed and the centred hint is renamed **"Tap to see messages"** and enlarged ~30% (13→17 pt, icon 15→19). **(5)** the TTS replay control moved out of the hint row to sit immediately **left of the LLM-A bubble**, vertically centred on it, and its icon changed from the confusing circular arrow to **`volume_up_rounded`** (stop while playing) — it now unmistakably means "replay that speech". New `test/chat_nav_drawer_test.dart` (5 tests) asserts the real `ChatPage`: hamburger present, the three icons absent from the app bar, no history button, drawer labels, sidebar width == 25% and no `BottomSheet`, Chats page contents, and the back chevron. Note: the bottom controls, the messages hint and the replay button only exist after the brain boots with a non-empty session (a fresh page shows the model-loading screen and booting a real LLM is not a unit-test's job), so those three changes are covered by build + review rather than tests; the tests avoid `pumpAndSettle` because the loading spinner never settles. Suite: **336 pass, exactly the same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **2026-09-27 (UI follow-up: always-visible rail + disabled New chat):** two fixes on top of the drawer pass. **(1)** The drawer alone was not enough — the destinations are now ALSO in an **always-visible vertical rail** pinned to the left edge (52 px strip, `ValueKey('left-rail')`): hamburger on top, a hairline divider, then Cards / Mistakes / Chats at the icon size they had before. Tapping a rail icon acts **directly** (Cards/Mistakes push their page immediately; Chats opens the drawer already on the chats page via `_drawerShowsChats`), so common jumps need no menu, while the hamburger still opens the labelled expanded form. The app bar is now title + overflow menu only, and the page body sits in a `Row` of rail + `Expanded` stack (the messages overlay still slides over the content, not the rail). **(2)** "New chat" is **disabled and greyed when the chat is already empty** (`_messages.isEmpty` → `onPressed: null` + `cs.outline` at 0.35 alpha, tooltip "Already in a new chat"), because it previously looked broken — tapping it in a fresh chat did nothing visible. The same rule now applies to the drawer's "New chat" row (`ListTile.enabled: false`) so the two can never disagree. Tests updated to the new structure (6 in `test/chat_nav_drawer_test.dart`): the three icons are now *expected present* without opening anything, the rail is asserted narrow via its key, and a new test taps Chats on the rail and expects the chats page directly. Suite: **337 pass, the same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **2026-09-27 (UI fix — replay glued to the bubble, hint centred):** the previous pass put the replay button and the "Tap to see messages" hint in the wrong places. Root cause of the stranded button: the card was wrapped in `Center()` inside an `Expanded`, so once `ReplySubtitles`' 0.72-width cap kicked in the card centred itself *inside* the expanded box and left a gap — the button was pushed to the far left of the screen instead of touching the card. Fixed by grouping them: `Row(mainAxisAlignment: center, crossAxisAlignment: center)` with the button, an 8 px gap, and the card in a `Flexible` (so it shrinks rather than overflowing on narrow windows) — the pair is now centred as a unit with the speaker immediately left of the bubble on its vertical centre line. Second bug: the hint row had been changed to `mainAxisSize: min` while its parent Column stretches children to full width, so "Tap to see messages" hugged the left edge; restored `mainAxisAlignment: MainAxisAlignment.center` (the comment at the call site records why, so it is not "simplified" away again). Suite: **337 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt. (These two widgets only render once the brain has booted with a non-empty session, so as with the earlier bottom-bar changes they are covered by build + review rather than widget tests.)
- **2026-09-27 (UI fix — replay button finally glued to the bubble):** the previous fix did not work, and the reason belongs in the record because it is a `ReplySubtitles` layout property, not a mistake in the `Row`. `ReplySubtitles` wraps its card in an **internal `Center`** (`ConstrainedBox(minHeight) > Center > ConstrainedBox(maxWidth) > Padding > Container(width: infinity)`). A `Center`/`Align` given a **loose** max width expands to that max and then centres the capped card *inside itself* — so under `Expanded` **or** `Flexible` the card floats centred while the speaker stays pinned to the row's left edge, leaving a wide gap. Measured: with a 600 box and a 300 cap the card sat **150 px** from the box's left edge. Fix: `LayoutBuilder` + an explicit **tight** `SizedBox` width for the card (`min(0.72·W, free)`, `free` excluding the button so the pair cannot overflow). A tight width leaves the internal `Centre` nothing to distribute, so the card fills its box and the button sits against it. Also note `ReplySubtitles` carries a **20 px horizontal gutter inside its box**, so the visible bubble is ~40 px narrower than the box and its visible left edge sits 20 px in — that gutter is deliberately used as the visual separation between the round button and the bubble (the explicit `gap` is 0 for that reason). New `test/reply_subtitle_width_test.dart` (3) pins the property: a tight width fills the box, a loose width + cap leaves >100 px of slack (the regression, reproduced), and a left sibling ends flush with a tight-width card box with exactly one gutter of visual gap. Suite: **340 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **2026-09-27 (UI — bubble now shrinks to the reply):** follow-up: with the button glued, short replies still drew a full-width bubble ("はい。" in a 576 px box). Cause: `ReplySubtitles`' card is `Container(width: infinity)` inside that internal `Center`, so it fills whatever width it is handed — a fixed box made every reply the same size regardless of content. Fix: `IntrinsicWidth` + `ConstrainedBox(maxWidth: min(0.72·W, free))` — the bubble now measures its own text and only uses the 0.72 cap as a ceiling, so short replies get a small bubble, long ones still wrap at a comfortable measure, and the **tight** width (which the button-gluing fix depends on) is preserved because `IntrinsicWidth` hands the child exactly its intrinsic width. `maxWidth` is passed to the widget as `double.infinity` so the wrapping `ConstrainedBox` is the single cap, and the replay button is excluded from the available width so the pair can never overflow. Three new tests in `test/reply_subtitle_width_test.dart` (now 6): a short reply stays well under the cap and above a sliver floor, a long one is capped at exactly 0.72·W and wraps to >1 line, and bubble width grows monotonically with text length. Suite: **343 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **2026-09-27 (UI polish: bubble shadow, rail badges, top toasts):** three presentation-only changes, no behaviour touched. **(1) Shadow**: the LLM-A card had a single 6% `BoxShadow` that was invisible on the near-white page — now two layers (a tight contact shadow at 16% for the lifted edge + a wide soft ambient one at 10% with `spreadRadius: -2`). **(2) Rail badges** (`count_badge.dart`): `BadgedIcon` overlays a red `CountBadge` on the icon's top-right corner — Cards shows words still to learn (`new + learning + due` from `SrsStore.counts()`, recomputed when the store opens, when a word is added, and when the Deck page closes), Mistakes shows banked mistakes not yet seen (seeded from `MistakeStore.entries.length` and **cleared to 0 when the Mistakes page is opened**). Both render nothing at 0, so a clean deck leaves the icon untouched. The badge hugs its number and is clamped to 30 px, abbreviating to `99+` beyond two digits. Note the widget pitfall recorded in the code: a `Container` with a non-null `alignment` expands to its `maxWidth`, which would have made every badge identical — the digit is centred with line height instead. **(3) Toasts**: the 11 `showSnackBar` calls in chat_page are now `showAppToast` (`app_toast.dart`) — **ScaffoldMessenger has no "position at top" option**, so a SnackBar literally cannot be moved off the bottom where it covered the talk button; the replacement is an `Overlay` toast that anchors to the top, spans `min(420, 50% of width)` with a 240 px floor (so a narrow window still shows the text and a wide one doesn't get a banner), uses a translucent primary tint with a soft border and shadow instead of the black slab, wraps to 4 lines at 12.5 px, and keeps one-at-a-time replacement. New `test/chat_visuals_test.dart` (12) covers badge sizing/clamping/zero-hiding and the toast geometry (top-anchored, width caps on 320/800/1600 screens, wrapping, replacement, auto-dismiss) — it also documents that a toast test must pump past the auto-dismiss timer or the binding fails on a pending Timer. Suite: **355 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **2026-09-27 (UI polish round 2 — badges smaller/centred, toasts lighter):** follow-up fixes. **(1) Old-style notifications: none left.** The "Done 🎉" toast the user spotted comes from `features/srs/study_page.dart`, not `chat_page` — the first pass only converted the 11 call sites there. All three stragglers converted (`study_page` ×2, `provider_settings` ×1) and `grep showSnackBar` across the whole app now returns **nothing**: every notification goes through `showAppToast`. **(2) Toast restyle**: it read as a solid blue banner, was unreadably small, and the 1.35 line height left phantom blank lines above/below the glyphs (the "2 lines under the text"). Now a light chip matching the pale-blue pills used elsewhere (`primary` @10% fill, @28% border, 10% shadow), text 12.5 → **19** at `height: 1.2` (tight, no phantom lines), icon 17 → 22, `crossAxisAlignment: center`, and dark `onSurface` text instead of white-on-blue. **(3) Badges ~35% smaller**: 16 → **11** px tall, 30 → **20** px max width, 5 → 3 px padding, 10 → 7.5 px type, and the corner offset pushed further out (`top: -3, right: -7`) so it sits *on* the corner rather than beside it. **(4) Badges now also appear in the side menu** — `_drawerNavItem` takes the same counts and renders the identical `BadgedIcon` as the rail, so the two cannot drift. **(5) Digit centring fixed properly**: the earlier `height:`-on-Text trick left the number a couple of px low. The child is now `Align(alignment: center, widthFactor: 1, heightFactor: 1)` — it hugs the digit (a `Center` there would expand to `maxWidth` and make every badge the same width) while the min/max constraints still centre it on both axes. New tests in `test/chat_visuals_test.dart` (now 14) assert the digit is centred within ~1.5 px on **both** axes and that the badge is under 75% of its old 16 px height. Suite: **357 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **2026-09-27 (UI polish round 3 — toast opacity, app font, badges +15%):** the "two lines under the notification text" was **not** line height — two earlier diagnoses were wrong, so this time it was measured instead of guessed. A geometry dump of the rendered toast showed the text 23 px inside a 49 px box (perfectly balanced padding, no phantom space), which ruled the toast out and pointed at what sits *behind* it: the fill was `primary @ 0.10 alpha`, i.e. essentially transparent, and this toast is anchored at the very top of the window — so the **app-bar title and the rail divider showed straight through it**, reading as two stray lines. Fixed with an **opaque** pale-blue fill, `Color.alphaBlend(primary @ 0.12, Colors.white)`, which keeps the requested light-blue look but cannot bleed. The font is now derived from the app's own `textTheme.bodyMedium` (`copyWith` size/weight only) so family and letter spacing match the rest of the UI instead of a hand-rolled style, at 17 px (down from 19, still ~36% above the original 12.5) with `height: 1.25`. Badges back up **15%**: 11 → 12.5 px tall, 20 → 23 px max width, 3.5 px padding, 8.5 px type. New test asserts the toast's fill is fully opaque (painted against a bright marker behind it), and the stale size assertion was corrected to the new 12.5 px. Suite: **358 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt. **Lesson recorded: for a visual bug, dump the render geometry and look at what is behind the widget before theorising about its own layout.**
- **2026-09-28 (Phase 14 — context compaction + fixed 8k window):** the app sent the **entire** history every turn (`Brain.send()` = system prompt + all `ChatSession.messages`); nothing counted tokens, so a long conversation grew until llama-server rejected the request. The 4k…32k settings slider was a band-aid — it moved the window but never handled overflow, and 4k was half the model's native window. **Window**: now hard-coded `kLocalContextTokens = 8192` (native window → no RoPE scaling, ~32 KB of KV cache vs ~2 GB of weights), with `kOnlineContextTokens = 32768` for cloud providers so a big-window model is not forced to forget context. **Slider deleted outright**: `_openCtxDialog`, the `ctx` menu item/case, the `ctx_tokens` config read+write, `_ctxDefault/_ctxMin/_ctxMax/_ctxTokens`, and `_restartLocal` (dead once the slider went). **Compaction** (`context_budget.dart`, new): pure truncation — no LLM, no summarisation, no prompt, no UI, no await. Before the request is built, if `fixedTokens + history` ≥ `limit × 0.8`, keep the **latest half** (`ceil(n/2)`) and drop the older half, so a conversation at ~100% comes back to ~50%. The 20% headroom absorbs the reply being generated plus tokenizer drift, so compaction is never immediately followed by an over-limit request. A safety loop keeps dropping the oldest if the half alone still does not fit, but **never the newest message** (losing the turn the user just sent is worse than one long request). The system prompt is not in `messages` at all — only counted as `fixedTokens` (prompt + `maxTokens`) — so it can never be cut. Leading `assistant` turns left by the cut are dropped so the history still opens with a user turn; that is why an observed cut is `15→7`, not `15→8`. Logged as `BRAIN-CTX`. **Gates**: 24 new tests — 20 against a *tiny synthetic window* (tens–hundreds of tokens, so the trigger is reachable with no model: fits→untouched, over→exactly the latest half, odd→`ceil(n/2)`, result is always a suffix, fixed overhead counts, oversized newest message kept, safety loop, role alternation, idempotence, system prompt never cut) and 4 on the **real send path** with a scripted client. `tool/compaction_probe.dart` verified it end-to-end on the real model: at `--ctx=3072` compaction fires (e.g. `compacted 15->7 msgs (2569->2236 tokens)`) and the model keeps replying with no request errors; at the shipped `--ctx=8192` a 12-turn long conversation fits with **zero** compactions. **Known limit recorded**: if the system prompt + reserved output alone exceed the window (measured ~1.2 k real tokens for the shipped `master.md` plus the 512 reserve) compaction cannot help — verified at `--ctx=1024`, where turn 1 already fails with `request (1297 tokens) exceeds ... (1024)`. The 8k default keeps a wide margin. Suite: **382 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **2026-09-29 (master prompt: the user's edited `references/master.md` is now the shipped const):** the master prompt had been hand-edited live in `references/master.md` only. That survives rebuilds (the sync is hash-tracked, and an unchanged const means an unchanged hash, so the app leaves the file alone) but a **fresh install** would have shipped the old Dart const. `masterPrompt` now carries the edited text, so the build and a clean install both carry it. Done by reading the file and rewriting the const body **programmatically** rather than retyping it — a hand-copied 5.5 kB prompt is exactly where a silent character-level typo would hide — and then verified: a throwaway tool compared the const against the live file and reported `IDENTICAL: true` (5510 chars both). The file ends in a newline and the const reproduces that, so the launch-time `writeAsString` is a genuine no-op. The rewritten text is a substantial revision, not a tweak: new opening ("a real bilingual person chatting with a friend who is learning Japanese… You teach reactively, NOT from a syllabus"), and new rules — everything taught must be tied to what the friend just said, never introduce a random word or basic greeting, only pull them back to something simpler when they are actually confused, drive the conversation into Japanese with follow-ups in Japanese only, and a HARD RULE that a Japanese message is answered in Japanese only. Two older lines are gone: the "Steer back to Japanese later" clause and the "suggest new phrases, words, approaches" style line. **Hash consequence, checked rather than assumed**: `shippedPromptsHash()` changed from `ff79973ff9f5cde3` to `576bcbfc355b17bc`, and the sync rewrites **all four** `references/*.md` on the next launch, not just the one that changed. So the four files were compared against their consts first: master.md, suggest.md, translate.md and correct.md all already match, which means the rewrite changes nothing and no hand-edited prompt is lost. Suite: **497 pass, same 36 pre-existing legacy failures** (including the JSON-era `repeat guard catches a copy of the master prompt FORMAT example`, which passes its own example string and never touched `masterPrompt`), analyze clean, release rebuilt.
- **2026-09-29 (Phase 16 — random topic: the third card, and the app asking the first question):** a new way to start a chat, sitting beside Free and Roleplay. Pick the card and the app chooses one question out of `references/topics.jsonl`, shows it in a normal assistant bubble, and stays quiet until the user answers — then LLM-A replies to their answer. **Deliberately the simplest of the three modes**: unlike roleplay there is nothing to negotiate, so **no hidden tool calls at all**; the similarity is that a value is taken from a prepared file and turned into a message. **Pool** (`core/brain/topic/topic.dart`, new): the same on-disk pattern as the roleplay scenarios — one JSON object per line, seeded on first run, user-editable live, malformed lines skipped, re-read on every topic chat so an edit takes effect without a restart. 45 seed openers, each `{"topic","question","japanese"}`; `RpTopic.message` is `question + japanese` in one bubble (`"What movies do you like? どんな映画が好きですか"`), and a line with no Japanese still reads cleanly instead of leaving a trailing space. All 45 seed lines verified to parse. **The one line that makes it work**: `Brain.recordAppAssistantTurn(text)` puts the question into the brain's history as an **assistant** turn, so the model believes IT asked. Without that the user's answer would be a cold prompt and the model would start over instead of replying. The call is made **synchronously, before** the TTS `await`, so the opener is already in context even if the user answers while it is still being spoken. It also seeds the repeat guard's memory, so a model that echoes the question back is correctly treated as repeating itself. After the opener everything is an ordinary turn — same `_sendText`, same pipeline, same corrections tool. **One correctness problem this surfaced**: `contextFromTurns` drops a leading run of assistant turns, because that is exactly how a compaction cut leaves a dangling reply and small models answer orphans badly. That rule would have thrown the opener away on every reload, leaving the model with `"I like horror movies"` and no question it ever asked. So the restore path now keeps a leading assistant turn **only when the app authored it as an opener** — marked with the existing-but-previously-unused `StoredTurn.mode` field, value `kAppOpenerTurn`. The compaction path is deliberately left alone: a cut genuinely can produce an orphan, and that rule stays. A plain `New chat` → Random topic is a **new** session first, then the opener, same as roleplay. **Gates**: 20 new tests in `test/brain/random_topic_test.dart` (pool seeds itself; all 45 lines parse and both languages are present; the message format; a user-edited file beats the seed; malformed lines skipped; a missing `question` makes a line unusable; a missing `topic` label falls back to the question; a missing `japanese` is allowed; seeded picks are reproducible; an unwritable directory yields an empty pool instead of crashing; the opener survives a reload while an *untagged* dangling reply is still dropped and a tagged one mid-conversation is untouched; the opener reaches the request as `['system','assistant','user']`; two further turns are ordinary; a reset drops it; the repeat guard is seeded — a model that echoes the question triggers a regeneration, asserted through the request count; and the transcript round trip, including a session where the user has not answered yet). The chooser and start-menu tests were extended from two cards to three. Suite: **497 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt. **Not verified**: the opener's rendered bubble and its Japanese TTS — the send path is I/O-bound and cannot be driven from a widget test, so this is the one part of the feature that has only been covered at the data level.
- **2026-09-29 (ROOT CAUSE of the whole "the app reads the tags as words" saga — the release binary was 13 MINUTES OLDER THAN THE FIX):** the user was right that something removes the tag's angle brackets before the TTS sees them, and that something had been identified and fixed at 21:56 — but **the fix was never built.** The `flutter build linux --release` run belonged to the *previous* commit (21:43:38); after making the fix I ran the test suite and an `ls` on the binary, and read the timestamp as confirmation without comparing it to the commit time. It was 13 minutes **older** than the commit that fixed it. So every "the app still reads them as words" report after 21:56 was the user testing a binary that did not contain the fix, and I attributed it to stale process state, then to the model's behaviour, then to position, and built three rounds of audio experiments chasing a bug that was never in the running code. **Two process failures stacked here.** The mechanical one: ship a build and never verify it is newer than the fix. The judgemental one: I compared a timestamp to nothing. An `ls` that produces a time is not evidence that the time is right; the check is `ls` against `git log`, and it takes one command. **The tag pipeline itself is now exonerated end to end** — the model's config is inert (`lang`/`max_len` produce byte-identical audio), and every position/speed/tag combination renders a real non-verbal sound in the harness. Rebuilt at 23:59 and the binary is now newer than the fix. **If the app still reads the tags aloud after a restart on this build, the log will show it immediately:** `TTS-ENQ` is the last line before the worker call and prints the exact text handed to the TTS, so a stripped `<` is visible in one grep.
- **2026-09-29 (MEASURED — the app's generation config is exonerated; speed is the only knob that changes the audio, and it is NOT the cause):** with the broken comparison files fixed, the decisive matrix was run: the app's own logged sentence, with a tag placed mid-utterance, across every configuration where the app and the probe disagree — **with a known-good positive control inside each configuration**, which earlier rounds lacked and which is what let "this config is broken" and "this sentence doesn't work" be confused for three rounds. `tool/tag_middle.dart`, 16 renders, all joins verified against the sum of their parts. **Result, by md5 of the output audio rather than by duration:** the probe config (which passes `lang: en` + `max_len: 1000`) and the app config (which passes neither, so sherpa's defaults apply) produce **byte-identical audio in all four cases**. So `lang` and `max_len` are inert and the app's generation config is exonerated. **Speed is the only knob that changes the output at all** — every 0.9 file differs from its 1.0 twin — but both speeds are present in the config that works, so speed is not the cause either. That leaves **position as the only remaining variable**, and the numbers on the app's sentence support it: a tag at the **end** of that line adds **+0.86 to +0.95s** while the same tag **mid-utterance** adds only **+0.33 to +0.50s**, against +1.02 for the known-good control. Duration cannot finally say performed vs spoken, so the pairs were handed over for the ear. **Two false-positive traps hit and corrected in this round, both from trusting a command instead of its output:** a `cd` inside a compound command silently left `md5sum` in the wrong directory, and both sides hashed to an empty string, so four DIFFERENT files reported as "IDENTICAL"; the rerun with absolute paths gave the real answer. A `printf` with a `%f` also printed "invalid number" on a comma decimal locale and was reporting rounded 9,00s for 9.18s.
- **2026-09-29 (INVESTIGATION — the "still reads the word" report was from a STALE BUILD, and duration is not evidence):** the user reported tags still being read aloud and asked for the log. The log settled it before any hypothesis was formed. **The 22:21 log could not have been produced by the current code.** Observed order was `TTS-TAG → TTS-IN → TTS-REPLAY → TTS-START → TTS-ENQ`, but `TTS-TAG` is logged *inside* `_textForWorker`, which `enqueueText` calls **after** `speakStreamed` has already logged `TTS-IN` (speech_service.dart:482 vs :180). The current code can only emit `TTS-IN → TTS-REPLAY → TTS-START → TTS-TAG → TTS-ENQ`. Seeing `TTS-TAG` first is proof the running process predates the double-pass fix committed at 21:56, so the fix was never exercised. **Lesson applied: compare the log's line ORDER against the code's line order before theorising about the model.** **Two of my own measurements were wrong in this round, both caught by printing the text rather than the numbers:** the first repro run duplicated the second sentence, adding ~3s of speech that made every delta look like a strong effect; the second compared a short line against the long control's duration, producing a −4s "effect". **And I have to withdraw the duration heuristic as evidence.** The user is right: a tag the model *reads out loud* adds as much time as a tag it *performs*, so +1.29s is at least as consistent with the failure mode as with the success. The tool now prints duration grouped by base text, explicitly labelled as not evidence, kept only so a variant producing no audio at all is visible. `tool/tag_repro.dart` isolates the one real difference between the app and the probe that had been missed: **every probe that produced a working tag used `speed: 1.0`, while the app passes `_activeSpeed`, whose default is 0.9 from the settings slider** (`kDefaultSpeechSpeed`). Ruled out first, by measurement: generation config is irrelevant — adding the probe's `lang: en` + `max_len: 4000` to the app's text produced a **byte-identical 8.38s**, so that hypothesis is dead. Also ruled out: the worker's `_splitSentences` is **dead code**, nothing sends `synthesizeSentences`; the live path `_runTtsStream` calls `generateWithConfig` on the whole text with no splitting, identical to the probe. Six variants rendered and handed over for the ear to judge (A app speed 0.9 mid+end, B speed 1.0 mid+end, C/D end-only, E/F the known-good short line at each speed).
- **2026-09-29 (BUG FIX — the text was cleaned and tagged TWICE, which is why tags "sometimes worked, sometimes read the word"):** the user heard some tags performed and some read aloud as words, and asked what the TTS actually received. The log answered it immediately, 18ms apart on the same reply `BRAIN-REPLY #1`:
  - `TTS-TAG .652 «…something lighter then. <breath> <breath> What kind of books are they?»` — **correct**
  - `TTS-TAG .671 «…something lighter then. **breath breath** What kind…»` — **what was actually played**
  `LLM-RAW` and `BRAIN-REPLY` are clean; `grep` over every `LLM-RAW` line in the log finds **zero** tags, so the LLM never wrote one. **Cause: the bug I introduced in the previous commit.** `_textForWorker` was installed at *both* worker-bound call sites — `speakStreamed` and `enqueueText` — and `speakStreamed` calls `enqueueText`, so every reply went through the transformation **twice**. The second pass ran `cleanSpeechText` over text that already contained `<breath> <breath>`, stripped the angle brackets, and handed the model the literal words "breath breath", which it read aloud. **It looked intermittent for a real reason: it only corrupted the audio when the FIRST roll succeeded.** If the first roll failed, the second pass had no tags to destroy and the audio was clean — hence 50% good, 50% spoken words, which matched the observed rate exactly and made it look like a model quirk rather than a wiring bug. **Fix: exactly one transformation point.** `speakStreamed` now only checks `cleanSpeechText(text).isEmpty` and passes the *cleaned* text to `enqueueText`, which does the single clean-and-inject. Verified by replaying the exact log reply through the real helpers: single pass → `たまにね。 <laugh> <laugh> Sometimes…` (tags intact), double pass → `たまにね。 laugh laugh Sometimes…` (the reported nonsense). **Gates: the transformation is not idempotent, so the existing tests could not see this** — they call the helpers directly and never go through the service, which is why 41 green tests shipped a broken feature. Added a test asserting a second pass is lossy, and a deliberate source-level guard counting `_textForWorker(` occurrences and requiring exactly two (one declaration, one call) — clunky, but it is the only check that fails when a second call site creeps back in. That test also caught a flaw in my own assertion: `(laugh)` matches *inside* `<laugh>` because `<` and `>` are non-word characters, so the obvious regex proved nothing; it now uses a lookbehind and self-checks that it does not fire on properly tagged text. 616 pass, same 36 pre-existing legacy failures, release rebuilt.
- **2026-09-29 (Phase 19b — tags WIRED INTO THE APP after the user tested and heard nothing, which was correct: nothing was connected):** the user asked whether `!` and `?` work and why the app was silent. **`!` and `?` already worked** — `Really? Yes! Fine.` splits into 3 and tags each. **The silence was a missing call site, and it was mine**: `reply_tags.dart` was written, tested (41 green) and committed while `speech_service` still called `cleanSpeechText` directly, so no tag could ever reach the worker. I had said so at the end of the previous message and still shipped it unwired, which is the worst of both: the feature was "done" and test-green while being completely absent. **Fixed by routing both worker-bound paths through a new `_textForWorker`** (`speakStreamed` and `enqueueText`, 2 call sites), which cleans and *then* injects, with `TTS-TAG` logged whenever a tag is added. **The ordering reason is not the obvious one, and I got it wrong in the comment first:** I wrote that `cleanSpeechText` deletes tags. Measured: it does not — `cleanSpeechText('Nice weather. <breath> <breath>')` returns `'Nice weather. breath breath'`, because it strips the angle brackets and leaves the word. So injecting first would turn a tag into the two **spoken words** "breath breath" — a different and worse failure than the one I documented, and the same symptom as the original "tag read aloud" experiments. A latent bug is now recorded in a test: a stray `<sigh>` from the LLM becomes spoken "sigh" rather than an error, which is worth fixing separately. **Rates are exposed on the service** as `tagChance` (0.5, setter clamps 0–1) and `tagRepeatChance` (0.25), so dialling tags down needs no code edit — `tagChance = 0` disables them. **Gates: `test/speech/speech_service_tags_test.dart` (10) exists specifically because a green test on `reply_tags.dart` could not have caught this** — the unit tests were all passing the entire time the feature was unreachable. It asserts the defaults are the ones the service actually uses, the clamp, that a real one-sentence reply lands between 40% and 60% over 1000 rolls, and that over 200 seeds a tag is *never* preceded by a letter. 614 pass, same 36 pre-existing legacy failures, release rebuilt.
- **2026-09-29 (Phase 19 — Supertonic expression tags, tested by ear, then implemented app-side with no prompt or parser changes):** the tags were investigated end to end before anything was changed, and the result is narrower than the documentation claims. **There is no switch to turn them on** — verified rather than assumed: `tts.json` mentions no tag, and Supertone's own maintainer (juheon2, HF discussion 6) states the tagged data is mostly ko/en/ja, label consistency is weak, and "the model may sometimes ignore the tag … This is a known limitation". The README advertises "10 expression tags" but names only `<laugh>`, `<breath>`, `<sigh>`; GitHub issue #155 is someone asking where the other seven are. The repo was **archived 4 Sep 2026**, so it will not be fixed upstream. **Measured, by listening** (`tool/tag_probe.dart`, sid 0, English): the only form that works is **the same tag twice, at the END of a sentence** — one tag is silent or spoken as a word, three performs one and reads the rest out (the "N-1" pattern the community report found independently). **Working: `<breath>`, `<laugh>`, `<cough>` (end only). Dead: `<sigh>`, `<groan>`, `<sad>`, `<sneeze>`, `<throatclear>`, `<yawn>`. `<surprise>` was marginal and did not survive a re-test.** Two of my own conclusions were wrong and are corrected here: the first sweep used 11 tags once each mid-sentence, which is the configuration the vendor documents as *worst*, so its "nothing works" result was true and uninformative; and I dismissed duration differences as noise before finding the effect is **+0.35s per tag occurrence, linear in repeat count** — a flat line means ignored, a rising line means the tag reaches the model. **But duration is a gate, not a verdict**: `<throatclear>` produced the largest delta of anything measured (+1.73s) and still made no throat clear. **Design: the LLM never emits tags.** They would land in the bubble, the transcript, the session file and the context sent back on the next turn, so the corrections tool, the translator and suggest-reply would all have to learn to ignore markup, every one of them slower. Instead `lib/src/core/speech/reply_tags.dart` injects them on the last hop only, into a copy of the text bound for the worker — the bubble, the session and the context window are untouched. The splitter handles `. ! ? 。 ！ ？ …` and newlines, and refuses the false positives that would put a tag mid-word: decimals, version numbers, initials, `Dr.`/`etc.`, file names, and the closing quote of a quotation. **Four real bugs were found and fixed while testing, three of which would have shipped:** (1) `c.toUpperCase() != c.toLowerCase()` asks whether a character is **cased**, not whether it is **upper**, so every lower-case letter passed and `config.yaml first` split in two with a tag inside a filename; (2) the span's `end` consumed the trailing whitespace, which produced `fine.  <tag> <tag>Next` — a double space and the tag welded to the next sentence, destroying the one thing that makes a tag work; (3) a bare `\w` test is **ASCII-only** in Dart, so `今日はいい天気ですね。` was judged to contain no speakable characters and every Japanese sentence was silently dropped; (4) insertion runs **back to front**, because inserting front to back shifts every later offset and the second tag lands mid-word. **Gates: 41 tests** (`test/speech/reply_tags_test.dart`) over hand-computed expected values — 23 splitter cases including the count for every awkward text, and the probability behaviour the user asked to be able to dial down, checked statistically (observed 0.5 lands within 0.05 of 0.5, and lowering `chance` lowers the rate monotonically). `tool/tag_demo.dart` prints the same proofs as a table with the insertion offsets shown, so correctness is visible rather than a green tick: **all 23 cases match their expected sentence count.** 604 pass, same 36 pre-existing legacy failures. **Not yet wired into the app** — the call site is a one-liner in `speech_service` and is deliberately left until the user has heard it.
- **2026-09-29 (voice picker: display order only — Shizuka, Yuzu, Hiro up front):** asked to show **Shizuka, then Yuzu, then Hiro, with the rest as they were**, and explicitly *not* to change any id. Done by adding a separate `kVoiceDisplayOrder` (a list of bank ids) and `voicesForDisplay(count)`, which the page iterates. **`kVoices` itself was deliberately left in bank order** — its index IS the `sid`, and a test already pins that — because sorting the catalog in place would have renumbered the voices and silently pointed every saved `voiceId` at a *different character*. That is the trap this change walks past rather than into. Four new tests: the display order is a **permutation** (every id present exactly once, so a dropped or duplicated id is a failing test rather than a voice that vanishes from the picker), **no voice changes id** when moved (each name still resolves to its original `sid` in the new position), the full expected order by name with the three favourites then bank order, and a widget test asserting the rows' actual **vertical positions** follow it rather than merely existing. The `voiceCount` filter was also re-checked, because it is easy to assume it filters by display position: it filters by **id**, so a 3-voice bank yields Shizuka, Nao, Momo — the first test guess at that was wrong and the test now states the real rule. 563 pass, same 36 pre-existing legacy failures, release rebuilt.
- **2026-09-29 (BUG FIX — previews still silent after the first fix; the clips were the wrong FORMAT):** the previous entry's fix was correct as far as it went and still produced silence; the reported symptom became *"it just says 'preview unavailable for…' in every voice"*. **The cause was in the log the first time and I should have read it before theorising again.** `TTS-PREVIEW: sid=0 FAILED: PlatformException(LinuxAudioError, … Your GStreamer installation is missing a plug-in. (Domain: gst-core-error-quark, Code: 12))`. Checked directly: `gst-inspect-1.0 wavparse` → **MISSING** (it ships in `gst-plugins-good`), while `oggdemux` and `vorbisdec` are both **present**. So the machine simply cannot decode WAV, and the ten clips were shipped as WAV. The TTS replies work because the app already converts every one to Ogg Vorbis with ffmpeg — I had the evidence in the codebase and still chose WAV. **Fix**: the previews are encoded to Ogg Vorbis (`tool/voice_probe.dart --ogg`, which runs ffmpeg exactly as `speech_service` does at runtime), the assets are `*.ogg`, and the bundle shrank from **1.9 MB to 216 KB**. `assetFor` and the temp-file name follow. `_materialise` now also checks the magic and throws if the stream is not `OggS` — that catches the earlier `ByteData`-view bug at the exact point it would matter, instead of handing GStreamer a file with no header. No new system dependency: Ogg is already the format the app plays for every reply. **Gates**: the preview test now runs `gst-discoverer-1.0` on all ten clips and asserts each decodes as Vorbis — **the missing-plug-in failure is a missing decoder, and no Dart-side test could ever have caught it**, so the check is against the real GStreamer on this machine. The header assertions moved from `RIFF`/`WAVE` to `OggS` + a Vorbis identification header, the byte-extraction test now round-trips a real `nao.ogg` through a padded shared buffer, and the WAV-era test bodies are gone. Suite: **558 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt, all ten clips verified decodable in the bundle.
- **2026-09-29 (BUG FIX — the voice preview buttons played nothing):** reported as "previews don't work, nothing is playing". Two independent causes, **both silent** — no sound, no icon change, nothing on screen, and the exception (where there was one) disappearing as an unhandled async error. **(1) `play(BytesSource(...))` cannot work on Linux.** audioplayers converts a byte source to a temp file itself, but names it by a hash with **no extension**, and `audioplayers_linux`'s `setSourceUrl` ignores the `mimeType` argument entirely (read from the plugin's C++: the only setter is `setSourceUrl`, taking a URL string and prefixing `file://`). GStreamer is handed an unidentifiable stream and plays nothing, with no error. The clip is now written to a **`.wav`** file we control and played with `DeviceFileSource` — the same thing the TTS path already does successfully with its OGG segments. **(2) The bytes handed over were wrong.** `rootBundle.load` returns a **view** into a larger buffer, and the code took `buffer.asUint8List()` with no offset and no length — i.e. the *entire underlying buffer*. In a release build that buffer is shared between assets, so the WAV header is no longer at byte 0. Verified with a real decoder, not by reasoning: the old extraction written to disk starts `\x00\x00\x00\x00` and `ffprobe` reports *"Invalid data found when processing input"*; the new one is `pcm_s16le 44100 Hz mono 2.22 s`. This is invisible in a dev build (where the buffer happens to be exactly the asset) and fatal in release, which is why it survived a full round of tests — the tests read the files from the source tree, where the buffer is never shared. The extraction is now `bytesOf(ByteData)`, respecting `offsetInBytes`/`lengthInBytes`. **(3) A failed tap is no longer silent**: `toggle` catches, records `lastError` and logs `TTS-PREVIEW`, and the page raises a toast naming the voice, so a future failure looks like a failure rather than an inert button. The player also cleans up its temp files on dispose. **Gates**: `test/speech/voice_previews_test.dart` (10), of which the important ones are byte-level: a `ByteData` view starting 400 bytes into a 1000-byte buffer must yield exactly the view and not the buffer, and a **real** `nao.wav` re-wrapped in a padded shared buffer must come back byte-for-byte identical with a valid `RIFF` at offset 0 — which is the exact shape the release build produces and the one the old code broke. Plus an empty view yields no bytes, all ten clips present and named, none byte-identical, no strays, all real audio of sane length, and the icon/tooltip helpers. Suite: **557 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **2026-09-29 (voice settings: speed to the top, 0.5–1.0 capped, and hear a voice before picking it):** three follow-ups to Phase 18. **(1) The speed control moved above the voice list** — it is the control most likely to be nudged and the list is long, so putting it first avoids a scroll every time. **(2) The speed range is now 0.5–1.0 with a default of 0.9**, because 1.0 was measured by ear to already be "super fast" — 1.0 is the model's own natural rate and the top of its comfortable range, so the slider stops there rather than pushing into territory where syllables start getting swallowed. `divisions` dropped 28 → 10, i.e. a tenth per stop, so every value someone would actually want is reachable by dragging and a tap lands on a usable one. The reset button now labels the real default (`Reset to 0.90`) instead of a hard-coded `1.00`, and the previous `1.00`-centric expectations were corrected rather than left to rot. A stored speed from the old wide range is pulled down to the new cap by `clampSpeechSpeed`, which was the point of clamping. **(3) Ten preview clips, pre-rendered at the new default speed.** `tool/voice_probe.dart` gained `--speed` and rendered `あなたのことが大好き` through every voice at **0.9** — 1.9 MB total, 10 distinct durations, none silent. They are named after the voices (`nao.wav`, `momo.wav`, …) rather than numbered, so the assets folder is self-describing and a re-recorded clip shows up in a diff. Pre-rendered rather than synthesised live, deliberately: this is a *voice* audition, and live generation would cost seconds per tap and could sound different from the speed the user has selected. `VoicePreviewPlayer` (`features/chat/voice_preview.dart`) plays them through `audioplayers` as one-at-a-time clips — tapping the row that is sounding **stops** it, so it is a real toggle and two voices can never talk over each other. **The play button auditions WITHOUT selecting** — picking a voice by ear means hearing the ones you did not pick. `onBeforePreview` is wired to `SpeechService.stopPlayback` so a preview can never be mixed with a live reply. The page disposes the player on the way out, and a null `playerFactory` hides the buttons entirely, which is how the tests avoid the audio plugin. **Gates**: 15 new tests — 10 in `test/chat/voice_settings_test.dart` (1.0 is the ceiling and 0.9 the default, a speed from the old range is pulled to the cap, the slider sits *above* the list by geometry rather than merely existing, it spans 0.5–1.0 with 10 divisions, dragging reports a legal value *and the slider holds it*, reset returns the default, play buttons are absent without a player, every voice has one with a player, tapping auditions that voice and turns its icon into a stop while the rest stay play, and auditioning does not move the selection) and 5 in `test/speech/voice_previews_test.dart` (all ten clips present, each named after its voice, no two share a clip, **no stray clips** left in the folder, each is a real RIFF/WAVE of 1–6 s, and **no two clips are byte-identical** — a size check alone would pass ten copies of one file). Two `voice_settings_push_test` cases were also corrected for the new default. Suite: **554 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt with the clips verified present in the bundle.
- **2026-09-29 (BUG FIX — the voice settings page rendered but did nothing):** reported as "the page is there but I can't change anything: the slider doesn't slide, selecting a voice doesn't select. Clicks work — I get click feedback like animations, but nothing is selected." **A wiring bug, not a widget bug, and the page's own unit tests could not see it.** `VoiceSettingsPage` was a `StatelessWidget` handed `voiceId`/`speed` and calling back on change. It is pushed as a **route**, so its widget is built **once, at push time** — and a route's page is *not* rebuilt when the route underneath calls `setState`. The page therefore kept rendering the values it was constructed with, forever. The callbacks *did* fire, so the voice and `config.json` really were changing; only the display reverted. That is exactly the reported symptom: ink animations, then a snap back to the old radio and the old slider position. **Fix**: the page is now `StatefulWidget` and owns the selection while it is open (`_voiceId` / `_speed` in State, initialised from the widget in `initState`); taps do `setState` *and* notify the parent, which still persists to config. The parent now supplies only a starting value plus a persist callback, and no longer needs its own `setState` to drive the page. The reason is recorded at length in the class doc because it is the kind of mistake that looks correct in review — a stateless settings page is the natural thing to write, and it is wrong *specifically* when pushed as a route. **Gate**: `test/chat/voice_settings_push_test.dart` (4) pushes the page from a host that mimics `ChatPage`'s wiring exactly — parent callbacks that only call the *parent's* `setState` — and asserts the UI follows: the checked radio moves to the tapped row instead of staying on the first, a dragged slider **stays** at its new value instead of returning to 1.0, reset holds exactly 1.00 on the page, and the change is still reported to the host. All four failed before the fix and pass after, which is what makes this a proven diagnosis rather than a plausible one. The 19 existing page tests were kept and re-run — they covered the widget in isolation and were all green while the feature was broken, which is the gap this file closes. Suite: **539 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **2026-09-29 (Phase 18 — voice settings: 10 named voices and a speed slider):** the five custom voices were listened to and rejected ("sound awful"), so they are gone **as if they had never existed**: `voice_bank.bin` deleted, `tool/voice_bank_tool.dart` deleted, the merged-bank branch in `speech_worker._buildTts` reverted to the stock `voice.bin`, and the extra asset dropped from `SpeechService._ttsAssets`. The *knowledge* survives where it is still useful: `voice_bank.dart` documents the on-disk format (measured, not guessed) and `tool/voice_probe.dart` still renders one sample per voice for any future naming or tuning work. **The names are the user's**, given by ear from the rendered samples: Nao, Momo, Shizuka, Hina, Yuzu (female) then Tora, Rei, Haru, Hikaru, Hiro (male), each with a gender, a tagline and a description. That mapping lives in `core/speech/voice_catalog.dart` and is the **only** record of which bank index is which character — the bank on disk is anonymous, so ids must never be reordered. **Settings page** (`features/chat/voice_settings_page.dart`), reached from a new **Voice** row in the ⋯ menu (labelled `Voice: Nao` so the current pick is visible without opening it): a scrollable list of cards showing name, `gender · tagline`, the description, and a radio on the selected one; tapping selects it and it applies immediately (no restart, nothing persisted about the conversation changes). **Speed** is the second control, **0.6–2.0** with a **Reset to 1.00** button — dragging back onto an exact value is fiddly, so the natural rate has to be one tap away; the button disables itself when already at 1.00. The slider has 28 divisions so a tap lands on a usable value. Both apply live through `SpeechService.setVoice` / `setSpeed`, which is why **no call site changed**: `speak`, `speakStreamed` and the streaming path all read the service-level value. `speed` was hard-coded to `1.0` in **three** places in the worker and is now carried on the worker message, with `_speedOf()` reading it defensively (a missing or non-positive value falls back to 1.0 — the model rejects `speed <= 0` outright). The rate is applied by the model to its own predicted duration, so it changes tempo without touching pitch. **Persistence**: `voiceId` and `ttsSpeed` in `config.json`; both are stashed at boot and applied after speech init, because the bank does not exist until the assets are extracted, so the voice count needed to clamp the id is unknown earlier. Out-of-range handling is deliberate in both directions: `clampVoiceId` prevents a stale id from looking like a dead switch (sherpa-onnx silently falls back to voice 0 and only logs), and `clampSpeechSpeed` keeps a hand-edited or NaN value away from the model. The page also hides voices the loaded bank cannot produce, for the same reason. **Gates**: 24 new tests — 19 in `test/chat/voice_settings_test.dart` (catalog has exactly 10 with ids 0–9 in bank order, every entry fully named and described, names unique, `voiceById` resolves all and rejects the rest, the catalog count equals the real bank count, speed clamping incl. NaN; the page lists every voice with name+tagline+description, scrolls, marks exactly one selected, reports the tapped id, hides voices beyond the bank, shows 1.00, the reset is disabled at the default and returns exactly 1.00 when tapped, dragging reports a new speed, an out-of-range speed does not crash it) and 5 in `test/speech/voice_setting_wiring_test.dart` (slider endpoints are model-acceptable, speed survives a JSON round trip as a number — a String there would throw on the next launch, a hand-edited absurd value is clamped on load, every catalog id is a valid index into the real shipped bank, ids round-trip as ints). Suite: **535 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt. Verified end to end by re-running the probe against the reverted bank: 10 voices, 10 distinct durations, none silent. **Not verified**: the TTS has not been heard through the app UI — the settings page is covered by widget tests and the sid/speed path by the probe, but a real reply in a chosen voice has not been played.
- **2026-09-29 (Phase 17 — the TTS voice bank decoded: 10 bundled voices were already in the app, only one was ever used):** the TTS is **Supertonic 3** (ONNX int8, ~99M params) through **sherpa-onnx 1.13.6** in a worker isolate — 141 MB of bundled assets, 31 languages, fully offline. The ask was "add voices + a speed slider + names/descriptions in settings". Findings, all measured rather than assumed: **(1) `sid` was already plumbed end to end** (`SpeechService.speak(speakerId:)` → worker → `OfflineTtsGenerationConfig.sid`) but `chat_page` always passed `0`, so the app used exactly one voice. **(2) The bundled `voice.bin` is not one voice — it is a BANK of 10**, and the geometry was decoded from the file and then confirmed against the loader's own source: a 48-byte header of **6 × int64** `[num_speakers, ttl_n=50, ttl_dim=256, num_speakers, dp_n=8, dp_dim=16]`, then **all** voices' TTL data contiguous (`N×50×256` float32), then **all** voices' DP data contiguous (`N×8×16` float32). `48 + (10·12800 + 10·128)·4 = 517,168` = the file size exactly. **(3) The layout is planar, not interleaved** — my first converter assumed per-voice interleaved records and the loader rejected it with `size mismatch (got 775728, expected exactly 773168)`; the cause was that I patched only `dims[0]` to 15 and left `dims[3]` at 10, which the loader requires to be equal (and `InitVoiceStyle` hard-exits otherwise). Read the C++ (`ParseVoiceStyleFromBinary`) rather than iterating on 30-minute model loads. **(4) The user's 5 JSON voices are the same data as one bank record** (`style_ttl` [1,50,256] + `style_dp` [1,8,16] = 12,928 floats = 51,712 bytes) and are **not** duplicates of the bundled ten, so they are genuinely additive. `tool/voice_bank_tool.dart` folds them in: reads the base dims, copies both planar regions, appends the new TTLs and the new DPs, bumps **both** `num_speakers` fields, and self-checks the header the way the loader will. It never modifies the bundled `voice.bin` — the merged `voice_bank.bin` (775,728 bytes, 15 voices) is a separate file, so the run is reproducible and reverting is deleting one file. **(5) All 15 voices synthesise, `sid` genuinely selects (15 distinct durations), and the header patch is provably safe** — voice 0 re-synthesised from the pristine 10-voice bank is **bit-identical** to voice 0 from the merged bank (max sample diff `0.00e+0`). **(6) The 5 custom voices are TRUNCATED as supplied, and the cause is isolated to their DP vector, not their voice.** A 3.4 s line came out 1.8 s, still at 19–20% of peak amplitude in the final 300 ms (the bundled voices all end in clean silence). The model's duration predictor takes `style_dp` as input and it is the *only* per-voice input to that predictor, so a bad DP makes it budget too few seconds. Proven with 2-voice probe banks against a bundled control: custom TTL + custom DP = **1.81 s truncated**; custom TTL + **bundled DP = 3.39 s, matching the control exactly**; bundled TTL + custom DP = 1.81 s, still truncated; transposed or per-component-standardised DP = 1.64 / 1.82 s, no help. So the TTL (the voice itself) is fine and only the DP is unusable. `--borrow-dp` is therefore an **opt-in** flag that gives appended voices a bundled DP block, trading their own speaking rhythm for a usable voice — a judgement only the owner can make by ear, so it is not applied silently. Both sample sets were rendered for that judgement. **(7) `SpeechService` gained `voiceId` / `voiceCount` / `setVoice()`**, so every `speak`/`speakStreamed` follows the setting without touching each call site; the count is read from the bank header during `init` (after extraction) and the stored id is applied and clamped then — `_initPersistence` only stashes it, because the bank does not exist yet at that point. **Out-of-range `sid` is a trap worth recording**: sherpa-onnx logs a warning and silently falls back to voice 0, so a stale id after the bank shrinks would look like a dead switch; `clampVoiceId` prevents that. The WAV encoder moved out of `speech_worker.dart` into `speech/wav.dart` so the probe and the app emit byte-identical containers (a comparison between two runs is only meaningful if the containers match). `tool/voice_probe.dart` renders one WAV per voice, numbered, and reports duration, RMS, distinct-duration count, silent voices, and the header check. **Gates**: 14 new tests in `test/speech/voice_bank_test.dart` (count from the header, not the file size; missing/truncated/size-contradicting/`dims[0]≠dims[3]`/unknown-shape/non-positive-dim all fall back to one voice rather than throwing or lying; clamping valid, high, negative, zero-count and single-voice cases; the shipped 15-voice asset is well-formed). Suite: **511 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt. **Still open**: the settings page itself (picker + names + descriptions + speed slider) is deliberately not built yet — the names are the user's to give, and the descriptions must describe what the samples actually sound like. **Incidental finding, not acted on**: sherpa-onnx's Supertonic `lang` extra defaults to `"en"`, so the app has been tagging Japanese-heavy replies as English, and `max_len` therefore defaults to 300 rather than 120 for ko/ja. Worth measuring separately before touching it.
- **2026-09-28 (roleplay: shorter intro + the user bubble now shows what the user actually said):** two display-only changes, no behaviour change. **(1) The intro** shown when Roleplay is picked was `"cool, let's role-play as if we are in a cafe — I will be the barista, you will be the customer. tell me if you like it, or give me your own topic."` — the `cool,` opener went, the second sentence no longer starts lower-case, and it is shorter: `"Let's role-play in a cafe. I'm the barista, you're the customer. Does that work, or would you rather choose a different setting?"`. The **scenario is what decides the roleplay, not the wording** — `setting`, `llm_role` and `user_role` are all still in the sentence, and the "approve it or pick another setting" invitation is intact, so the resolved roleplay is identical. The live model never sees this text (it is not recorded in the brain's history), but it *is* persisted as an assistant turn in the transcript, so a later reload replays the new wording; that is why the pre-existing exact-string test was updated rather than left stale. **(2) The user bubble.** Approving a scenario ("yes") or proposing your own caused the app to insert the generated roleplay **initiator** as the user message, so you typed one thing and saw a long instruction you never wrote in your own bubble. Now the model still receives exactly the same initiator, while the bubble shows what you actually said. The model side is deliberately left untouched: `brain.send` gets the initiator, the TTS/correction tool see the initiator, and the roleplay resolves exactly as before. **One field was not enough**, so `StoredTurn` gained `contextText` (`context_text` in JSON) — the user-side twin of the assistant turn's existing `raw`: `text` is what the bubble shows, `contextText` is what the model was given, set only when they differ. `contextFromTurns` prefers `contextText` for user turns. This matters for correctness, not just looks: a single field would have meant either the bubble lies (as before) or a **reloaded** roleplay gives the model a session whose entire user contribution was `"yes"` with no roleplay instruction at all. Ordinary turns store one field only, so existing transcripts stay byte-identical. The rule lives in one testable function, `userTurnText(sent:, display:)`; `_sendText` takes a `displayText` parameter and only the roleplay caller passes it. **Gates**: 12 new tests in `test/brain/turn_display_text_test.dart` (4 on `userTurnText`: identical → one field, initiator → both halves, user proposal → both halves, trimmed before comparing; 8 on the round trip: context prefers `contextText` while the bubble keeps `text`, ordinary turns unchanged, save/load round trip, `context_text` absent when the halves agree, legacy transcripts without it still load, a user proposal keeps both, `contextText` never hijacks an *assistant* turn, and a merged trailing user turn keeps the model side). The pre-existing `roleplay_mode_test.dart` case "intro and initiator templates are exact" was **split** in two so the intro string is now actually asserted; the initiator half still fails on its own (pre-existing template drift, unrelated). Suite: **477 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **2026-09-28 (Phase 15 — the mode bar is gone; a chat starts from a card menu):** reported as "roleplay is not really a mode, just a set of setup actions, but the top bar shows Free/Roleplay like it is one". The confusion was real and had three separate causes: tapping **Free did nothing at all** (`_onModeSelected` returned early on `m == _mode`, and Free was the default so it was a dead button); the bar highlighted **Roleplay only during the setup phase**, then reverted to Free for the rest of the roleplay; and **roleplay could be started inside an existing conversation** — `_onModeSelected` ran the setup in whatever session was open, so the intro and the resolved scenario landed in the middle of a chat. Worse, a session has no persistent mode at all, so reopening a roleplay showed Free. **Roleplay itself is untouched** — same `startRoleplay()` → hidden approval/extract tool calls → initiator sent as the first real user message, exactly as before. Only the entry point and the presentation changed. **(1) The mode bar is deleted** (`mode_bar.dart` and `test/mode_bar_test.dart` removed, both call sites in `_buildMainContent` dropped) — there is no mode indicator anywhere, and no way to switch a chat between modes, because there is nothing to switch. **(2) `New chat` (main page *and* Chats drawer) now opens `_promptNewChat`**: close the drawer, then a centred `showGeneralDialog` overlay of `ModeChooser` cards. Dismiss it and the current chat is untouched; pick one and `_startNewChat` runs. **(3) Order matters**: `_startNewChat` calls `_resetSession()` FIRST and only then starts the roleplay setup, so the session is always fresh — that is the specific fix for roleplay-in-the-middle-of-a-chat. The roleplay mode flag is set after the reset for the same reason (`_resetSession` clears it). **(4) With no saved chats at all** (first launch, or after "Reset everything", which now sets `_needsStartChoice = true`) the same `ModeChooser` is the entire main page — same widget, same options, same callback, two placements. **`_needsStartChoice` is explicit state, not derived**: a brand-new chat has no transcript file until its first message, so testing "no session files" would bounce the user back to the menu after they had already started talking. **(5) Both "New chat" entries are now always enabled.** They used to be greyed out in an empty chat ("there is nothing to leave"), which was fair when the button reset instantly — but with a menu in front of it, an empty chat would have been a dead end with no route to starting a roleplay at all. **(6) Extensible by construction**: the cards come from a public `const List<StartOption> kStartOptions`, so the planned random-topic mode is one list entry, with a test that adds a third option and a fourth card appearing. `ChatMode.learn` stays in the enum but has no card yet. The old chooser's copy promised "or just say it and let it decide" — that was always false (`detectMode` returns `null`) and is now gone. **Bug found and fixed on the way: a pre-existing crash.** The roleplay controller was `late final` but constructed at the very END of the boot chain (`_initReferences`), while `_switchToSession`, `_resetSession` and `_flushUser` all call `_roleplay.cancel()` — so opening the Chats drawer and tapping a chat *during* boot threw `LateInitializationError: Field '_roleplay' has not been initialized`. It is now built in `initState` (the tools take the client, and the scenario pool is read lazily through a closure, so nothing is unavailable). **Gates**: 18 new tests — 10 in `test/mode_chooser_test.dart` (the option list is exactly free+roleplay, each option has icon/title/description, a new mode is one list entry, an extra option renders an extra card, tapping reports the mode, nothing looks pre-selected, the overlay shows the cards, returns the chosen mode, and returns null on dismissal) and 8 in `test/chat/start_menu_flow_test.dart` (no mode-bar string or icon on the loading screen / in the drawer / with a session open, `New chat` opens the menu, the drawer is closed first so the menu is not behind the list, dismissing leaves the session alone, `New chat` is not disabled in an empty chat, no-chats-at-all state, both entry points show the same cards, and the switch-during-boot crash regression). Suite: **464 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt. **Note**: two assertions could not be made from a widget test — the main page is the model-*loading* screen in a unit test, so the bottom controls and the start-chooser page body never render there. Those are covered by the `ModeChooser` unit tests plus the `_needsStartChoice` wiring, not by clicking the real app.
- **2026-09-28 (UI — chats are named `chat #N` and can be renamed):** the Chats list showed raw session ids (`s1790540932843`), which is noise. It now shows `chat #1`, `chat #2`, … by list position, and every row carries a **pencil** on the trailing side (next to the existing bin) that renames it. **Display only** — the id remains the identity of the session for switching, deleting and "which chat does a launch reopen". The name lives in a new optional `name` field of the transcript JSON (`SessionStore.name`, plus `AppStorage.loadSessionNames()` to read them all). The rule that took the most care: **`setName` must not bump the transcript's `updatedAt`** — re-dating a session would silently change which chat the app reopens next launch, so a rename could steal "current" from the chat the user was in. `save()` therefore takes `touchUpdatedAt` (default true, so `append` is unchanged; false for renames) and always writes the `name` field so a later append cannot wipe a rename. `setName` also `load()`s first if the store was never loaded — otherwise saving from a fresh store would rewrite the conversation as an empty turn list (the exact footgun that lost the 4-message session in the entry below). Clearing the name to empty reverts the row to `chat #N`. One design decision worth recording: the rename is edited **in place in the row** (the pencil becomes a tick, Enter or the tick saves) rather than in a `showDialog`. A route-based dialog was implemented first and measured: **dismissing a dialog over an open Scaffold drawer closes that drawer**, so renaming ejected the user out of the very list they were renaming in (confirmed against the pre-existing "Reset everything" dialog for comparison — that one closes the drawer itself by design, so the effect is specific to a dialog opened over a still-open drawer). In-place editing also matches the "New chat" row, which has always edited in place. While a row is being edited its `onTap` is disabled so switching chats cannot throw the edit away. `ChatPage` gained `_sessionNames`, `_editingChatId`, and a single rename controller/focus node (one row at a time), disposed in the existing `dispose()`. **Gates**: 19 new tests — 9 in `test/chat/chat_names_test.dart` (store level: the name survives a reload, keeps every turn, **does not re-date the session**, a rename of a never-loaded store does not wipe the turns, empty clears, trims, survives later appends, no cross-session leak, legacy transcripts with no `name` load as unnamed; plus `loadSessionNames` returning only renamed sessions) and 10 in `test/chat/chat_list_names_ui_test.dart` (widget: `chat #1`/`chat #2` shown, **no raw id appears anywhere in the list**, one pencil + one bin per row, the pencil is geometrically to the right of the name, tapping it swaps the name for a pre-filled field, the pencil becomes a tick, only one row edits at a time and the editor carries that row's name, an edited row cannot be tapped away). Suite: **448 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **2026-09-28 (BUG FIX — sessions were saved and shown but never SENT; launch also destroyed the transcript):** reported as "open the app, see a blank session; open a session from the list and the messages appear but the context is 0, so the LLM doesn't know them". Confirmed, and the root cause was **three separate defects**, all pre-dating compaction. **(1) Nothing was ever loaded on launch.** `_sessionId` was hard-coded to `'main'` in `initState` and `_initPersistence` never called `_sessionStore.load()` at all — it iterated `_sessionStore.turns`, which was always empty. So a launch always opened a brand-new blank chat, whatever was on disk. **(2) Data loss, worse than the reported symptom.** Because the store was never loaded, the first `append` after a launch called `save()` over a `turns` list holding one message — **overwriting the whole transcript**. Proof from the debug log and the files: `main` had 6 turns / ~350 tokens at 03:22, the app booted at 03:28, appended one turn, and `main.json` is now 100 bytes with 1 turn. The user's earlier 4-message conversation was destroyed by merely opening the app. **(3) The brain was never seeded — the reported bug.** `Brain.restoreContext` existed but *nothing in the app ever called it*: `_switchToSession` did `_brain.reset()` and pushed the transcript into the UI list only. The model therefore got `[system]` alone for every turn of every reopened or switched session. (`.context.json` was never written either, and `Compactor` is an empty stub — the "compacted context served to the AI" file in the layout doc was fiction.) **Fix**: `contextFromTurns(turns)` (new, in `session_store.dart`) rebuilds the API messages from a transcript — assistant turns replay **`raw`** (what `Brain.send` actually records, via `recordReply(rawReply)`) falling back to `text` for old transcripts and roleplay intros, empty turns dropped, consecutive same-role turns **merged**, leading assistant turns dropped so the history opens with a user turn. `Brain.restoreContext` now also seeds the repeat guard's `_recentSpeeches` (so a model cannot copy a reply it gave before a restart) and logs `BRAIN-RESTORE`. `AppStorage.latestSessionId()` picks the newest transcript by `updatedAt` (mtime fallback, ignores `.context.json` and `_scratch`). New `session_open.dart` exposes `openLatestSession` / `openSessionInto` as the **single** open-and-seed path, called from all three seams (launch, session switch, reset-everything) so none can drift. `ChatSession.addUserMessage` now **merges** into a trailing user turn: without it, restoring a transcript that ended mid-reply (real — one of the user's own sessions does) would put two user turns in a row into the request. **Verified on the real data dir** (read-only): `latest = s1790540932843`, `turns=3 context=3 roles=uau`, re-open stays at 3. The dead `.context.json` comment in `AppStorage` was corrected — the context is derived in memory and never persisted, so compaction is not permanent data loss. **Two harness findings worth keeping**: (a) `ChatPage` now takes `storageRoot` and `@visibleForTesting bootLlm`, so the nav test is hermetic and no test spawns a real `llama-server`; (b) **a widget's own real I/O never completes inside `testWidgets`** — proven with a minimal probe (a `StatefulWidget` reading a file in `initState` hangs silently until the harness is killed, and a bare `await Directory.systemTemp.createTemp` in a testWidgets body does the same). That is why the open-and-seed logic was extracted into free functions: the app calls them from a widget, the tests call them in a real async zone, and there is still only one implementation. An earlier attempt to test this through the widget (asserting the meter's message count after boot) was abandoned for that reason, not for being inconvenient. **Gates**: 36 new tests — 18 in `test/chat/session_open_test.dart` (real temp dir, real store, real request payload: launch opens the *most recent* not the alphabetically first, a reopened session's turns are verifiably inside the request the client receives, opening does not rewrite the file, three consecutive launches do not accumulate, a mid-reply transcript keeps the unanswered question, switching swaps the context completely and leaks nothing between sessions, a new session does not inherit the old one), 9 in `test/brain/session_restore_test.dart` (the `contextFromTurns` rules, `SessionStore.contextMessages` empty-before-`load`, `Brain.restoreContext` contents/meter/compaction interaction), 9 in `test/storage/app_storage_test.dart` (`latestSessionId`). Suite: **429 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **2026-09-28 (temporary context meter — watch compaction happen):** asked for a permanent-until-removed readout in the **bottom-right corner** showing how full the open session's context is, so the 8k + auto-compaction behaviour can actually be *watched* rather than inferred. The number had to be the real one, not an estimate of an estimate, so the accounting was exposed instead of recomputed: `context_budget.dart` gains `ContextUsage` (`limit`, `threshold`, `fixedTokens`, `historyTokens`, `messageCount` → `totalTokens`, `budget`, `windowRatio`, `budgetRatio`, `willCompact`, `headroom`) and the pure `measureUsage(history, fixedTokens, limit, threshold, tokenOf)`, which is the **same per-message estimator `compactHistory` uses** — so the meter and the rule that acts on it cannot disagree. `Brain.contextUsage` wires it to `_session.messages` + `_fixedTokens` + `contextLimit` + `compactionThreshold`. The widget is its own file (`features/chat/context_meter.dart`) behind a single kill-switch `const bool kShowContextMeter = true`; the one call site in `chat_page` is already guarded by it, so **removal for release is flipping that flag to `false`** and then deleting the file + import. Reads (top to bottom): `CONTEXT 47%` = share of the whole 8192 window; `3920 / 8192 tok` absolute; `14 msgs · 1500 fixed` message count with the non-droppable system-prompt+reserve broken out (otherwise the growth looks flat); `compacts at 6553 (60%)` the trigger and how close we are to it; and a red `⚠ WILL COMPACT NEXT TURN` when the *next* request crosses the line. Colour ramps green → amber at 75% of budget → red at ≥100% of budget. Wrapped in `IgnorePointer` so it never swallows a tap on the controls beneath. **Note for later**: the meter tracks what would be *sent*, not the on-disk transcript — compaction never deletes history from the session file, only from the request. **This is also what exposed the session-restore bug above**: the meter read `0 msgs` while the transcript list showed a full conversation. **Gates**: 11 new tests in `test/chat/context_meter_test.dart` (3 arithmetic incl. the `>=` budget boundary that flips `willCompact`, 2 on `Brain.contextUsage` including that the meter's read agrees with a real compaction firing, 5 widget states incl. the touch-transparency check and a guard test asserting the kill-switch is currently ON). One test-harness trap re-hit and worth keeping: the fixed cost is `systemPrompt + maxTokens`, so with the shipped `maxTokens = 512` a tiny synthetic window can never fit and compaction *cannot* help — the test client sets `maxTokens = 64` so the trigger is reachable. Suite: **393 pass, same 36 pre-existing legacy failures**, analyze clean, release rebuilt.
- **Hardcoded API keys (AGENTS.md violation):** `provider_store.dart` seeds 3
  OpenRouter providers with real `sk-or-v1-…` keys on first run. Committed
  source — do not ship; move to environment/config input. Needs a user decision.
- **`bin/dumpprompt.dart`** is broken (removed named args) — a dev tool, not in
  the runtime path.
- **Spanish-reply incident** (history): the old prompt had no language info and
  a bare `hi` made a free model reply in Spanish. Root cause accepted; the fix
  is *removing* language mentions, not injecting user.md.
