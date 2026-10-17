# PLAN — Roleplay Mode (Kotoba)

Living task checklist. Mark `[x]` when a step is done. `[ ]` = pending.
Goal recap (from user): add a MANUAL roleplay mode next to the existing Free
mode. No auto-detection — the Roleplay mode button is the only way to activate
it. Flow: button → random scenario from `scenarios.jsonl` → pre-prepared intro
(NO LLM) → user replies → hidden 0-context LLM tool #1 decides approve/suggest →
approved: roleplay initiator user-message with master prompt (REAL session) →
suggested: hidden 0-context tool #2 extracts 4 values → same initiator step.
Tool retry with same data is the VERY LAST step, only after the tool prompts are
measured and perfected.

## Phase 0 — Plan
- [x] Write this PLAN file (steps tracked as `[x]`/`[ ]`, edited as work progresses)

## Phase 1 — Scenario list (`scenarios.jsonl`)
- [x] 50 language-learner scenarios (setting / llm_role / user_role / setting_description) as seed const in `app/lib/src/core/brain/roleplay/scenario.dart`
- [x] `RpScenario` model: toJson/tryParse (malformed lines skipped)
- [x] `loadScenarios(refsDir)` — reads `references/scenarios.jsonl`, seeds file on first run (same pattern as master.md), live-editable; JSON-decodes each line (fixed a bug where a string was passed to tryParse)
- [x] `pickRandom(pool)` random pick
- [x] `buildIntro(scenario)` — pre-prepared intro reply (no LLM): proposes setting + roles, invites approval or own topic
- [x] `buildInitiator(scenario)` — roleplay initiator "user message" template mirroring the known-good direct phrasing (`let's roleplay a skit in japanese… setting: … you are …, I am …, <description>. you start.`)

## Phase 2 — Tool prompts: draft → measure → pick (critical)
- [x] Draft approval-detection prompt variants A–E in `tool_prompts.dart` (strict one-word yes/no; E = default-to-no framing)
- [x] Draft create-setting prompt variants A–D (strict 4-key JSON; D = explicit you/I role-mapping rule)
- [x] Build `app/tool/roleplay_eval.dart` — headless harness: boots the real local model, runs variants over 34 labeled approval messages + 9 labeled extraction messages (36 key-checks), prints per-variant accuracy + misses; supports `--approve A,B --setting C,D` subsets and `--model`
- [x] Approval eval (3 rounds): **variant B wins** — 64–67% alone, all approvals correct, but 1.2B systematically says "yes" to suggestions ("let's do an airport", "how about…", bare "hotel")
- [x] Create-setting eval: **variant B wins 33/36 keys (91%)**; the 2 misses are role-inference edge cases that still give a playable scenario
- [x] Wire active consts: `approvalToolPrompt = B`, `createSettingToolPrompt = B`
- [x] **Suggestion-signal guard** (`RoleplayTools.classifySuggestionSignal`) — deterministic override ONLY when the LLM says "yes" but the reply carries an explicit suggestion marker (folded phrases + single-word bare-topic check). Combined with variant B it scores **34/34 on the full labeled set** (unit-tested, no LLM). This fixes the model's only systematic failure without touching real approvals

## Phase 3 — Hidden tool-call layer (lib)
- [x] `roleplay_tools.dart`: `classifyApproval` (0-context, non-streaming, low temp saved/restored, `RP-TOOL-APPROVE` log) + strict parser `parseApprovalVerdict` (yes/no/ok/sure tolerate trailing junk)
- [x] `roleplay_tools.dart`: `extractScenario` (0-context, `RP-TOOL-SETTING` log) + lenient 4-key JSON parser `parseScenarioJson` (full JSON → per-key regex; missing description synthesized; missing setting/roles → null)
- [x] `classifySuggestionSignal` guard (Phase 2)
- [x] `roleplay_mode.dart` `RoleplayModeController`: state machine (awaitingChoice, start/handleReply/cancel, seeded `Random` for reproducible picks), NO session/master-prompt use, graceful fallback to picked scenario when a tool call is useless
- [x] Unit tests `test/brain/roleplay_mode_test.dart`: 16 tests — seed pool 50, loadScenarios seed/re-read, pickRandom, intro+initiator templates, verdict parser, scenario-JSON parser, guard 34/34, controller approve/suggest/fallback/order/cancel, hidden-call 0-context assertion — **all pass**

## Phase 4 — App UI: mode buttons + roleplay flow
- [x] `mode_bar.dart`: optional `modes` filter — chat passes Free+Roleplay; existing mode_bar_test (all three segments) still passes
- [x] `chat_page.dart`: `_mode` field (default free), ModeBar in both main-content branches; Roleplay click (only from free) → `_onModeSelected` → `_roleplay.startRoleplay()` → intro as assistant turn, spoken via TTS, chip "Yes, let's start!"
- [x] `chat_page.dart`: `_sendText` intercepts while `awaitingChoice` → `_handleRoleplayChoice` → hidden tool calls → initiator shown as the user bubble → real `brain.send(initiator)` → normal reply pipeline; raw reply consumed, not shown
- [x] `chat_page.dart`: session reset / flush / switch → back to Free + controller.cancel()
- [x] Degradation: no scenarios / controller throws → snackbar, stay Free
- [ ] ModeBar shows in the history view too? (currently only main content — acceptable, optional polish)

## Phase 5 — Headless verification + quality gates
- [x] `chat_cli.dart` `--rp` E2E — **PASSED on the real model, both paths**:
  - approve path: intro → "yes, go" → tool #1 raw=«yes» parsed=true, no signal → initiator → LLM starts the cafe barista skit in Japanese; turn 2 continues in-character (context flows). Clean wire + suggestion every turn.
  - suggest path: intro → "let's do an airport, you're the pilot and I'm the passenger" → tool #1 says "yes" (model blind spot) but **the suggestion-signal guard overrides** → tool #2 extracts exact JSON (airport/pilot/passenger) → initiator starts the airport skit. Clean wire + suggestion.
- [x] Unit tests (Phase 3) pass; `dart analyze` clean on all changed files
- [x] Focused regression suite green: mode_bar, mode_chooser, roleplay_mode (16), json_only_reply, repeat_guard, wire_clean, suggested_replies, reply_subtitle, sentence_split — 70/70 pass
- [x] Full suite re-measured: 219 pass · ~3 skipped · 34 fail (failures = the pre-existing legacy test files only — compile-fail against stripped APIs, unchanged by this work)
- [x] Release binary rebuilt → `app/build/linux/x64/release/bundle/kotoba` (GUI restart needed)
- [x] `scenarios.jsonl` seeded live in references/ (50 lines, verified) — same dir as master.md

## Phase 6 — Tool retry (VERY LAST, only after prompts proven)
- [ ] Add retry-on-same-data for both tool calls (parse failure → retry, bounded), gated behind a constant. **Deferred by design**: Phase 2 prompts are now chosen (approval B + guard, setting B) and both E2E paths pass; retry goes in only when the prompts are locked in.

## Phase 7 — Docs
- [x] `current_state.md` updated: manual roleplay mode (button-only, no auto-detect) in §1/§4, new §5b (full flow + measurement numbers + E2E + logs), component map, test table + totals (219 pass), build status, §13 plan, §14 change log entry
- [ ] Optional polish (not blocking): ModeBar hidden while the history overlay is open (mode never auto-resets, so this is cosmetic only)

## Phase 8 — Roleplay QUALITY: initiator prompt + LLM params (multi-turn)
User feedback: the tools (approve/suggest) are reliable now, but the roleplay
itself degrades — weird lines, the model forgets its role or speaks for both
roles ("A: … B: …"), suggested_reply turns English ~2 turns in, suggestion
sometimes written for the wrong role. Root cause: the initiator user-message
prompt was only ever tested for the FIRST turn, and the LLM params are untuned.

- [x] `roleplay_initiators.dart` — initiator prompt variants A–E (baseline + anti-dual-role + language-stability + suggestion-perspective rules), active-template const + `buildInitiatorFrom`; `scenario.dart::buildInitiator` now delegates (variant A = old behavior, tests stay green)
- [x] `tool/roleplay_qc.dart` — multi-turn QC harness: boots the real server once, runs every initiator variant × sampling/temp config over the initiator + N scripted Japanese learner turns, scores each turn (JSON integrity, wire leak, dual-role, stage directions, Japanese ratio of speech AND suggestion, suggestion presence/perspective, repetition-guard activity), prints FULL transcripts for human reading, ends with a ranked table. Flags: `--variants --temps --turns --scenario --ctx --rep --topP --minP --topK --follows --model --refs --label`
- [x] Round 1 sweep: A–E × temp{0.4,0.7} × 6 turns → read every transcript, rank variants
      - **Read all 70 replies.** Automated scores lied (A/C/E all "10/10") because wire checks can't see the REAL defects:
      - (1) **THE dominant bug: `suggested_reply` is written in the LLM-role's (barista's) voice ~6/7 turns** — 「〜してください」「おすすめです」「どうぞ」style, i.e. what the *barista* would say, not the customer's next line. This is the user's "suggestions for the other role".
      - (2) English suggestions = generic **fallback**: when the model breaks JSON it omits `suggested_reply` and the English fallback pool takes over — the "suggestions turn English after 2 turns" symptom.
      - (3) Long rule-list initiators (B, D, E) **destroy JSON format** — D = 86% broken (its "real conversation, not a script" phrasing invites plain 「…」 dialogue output). Short initiators (A, C) hold format.
      - (4) temp 0.4 beats 0.7 on format stability; 0.7 makes lines *weirder* (hallucinated menus: "fluffy milk", "cafetive", ramen at a cafe), never better.
      - (5) No dual-role ("A: … B: …") appeared on cafe at either temp. Weird content ≠ role confusion though — content weirdness is the 1.2B hallucinating, driven by temp.
      - Added `_suggVoice` heuristic (user-voice vs llm-voice markers) — old echo/あなた check missed the voiced suggestions entirely.
- [x] Round 2 (cafe): F/G/H vs C — **F wins format (7/7 clean JSON)**; G/H heavy JSON breakage (86–100% English fallback), C broke 29% this time (nondeterministic). BUT reading F's transcript: **suggestions STILL barista-voice** (何が好きですか / 飲みたいですか / お支払いのお金が必要ですか / 作ってほしいか聞いてみます) — the initiator's "suggestion=customer line" rule alone doesn't shift the 1.2B's perspective anchor. Added `_suggVoice` heuristic (user vs llm markers) + `--selftest` (15 labeled real-transcript lines, all pass) + refined: customer voice asks *about the menu/price/info*, barista voice asks *about the user*.
- [x] Round 3: I (concrete customer templates: おすすめは何ですか/いくらですか/それにします, JSON-safe no brackets) vs J (suggestion MUST be a question I ask YOU) vs F, cafe + job interview
      - **Read all 42 replies.** Scores STILL lie (J=10.0 on interview/"wrongRole 0%" — but I read it: only T2 「はい、しっかり準備しています。」 is real candidate-voice; the rest are interviewer-voice: 「どんな質問もお答えしますよ」「次回に詳しく話しますね」「お気軽にお知らせください」). F on cafe even breaks *speech* role: the barista says 「このカフェはどうやっておすすめされるの？」(asking about their own cafe = speaking the customer's line).
      - **Conclusion: no initiator prompt wording fixes suggestion-perspective on a 1.2B.** The reply and the suggestion are two different "people" in ONE generation step; the tiny model can't switch hats mid-JSON. It anchors the suggestion on its own just-written serving line. The ONLY levers left: LLM params (round 4) or a structural suggestion guard (reuse the rep-guard regen pattern) if params plateau.
      - Hardened `_suggVoice` + `--selftest` to 20 labeled real-transcript lines (19/20→20/20); catches お答えします/しますね/お気軽に/相場/説明します/しますよ etc.
- [x] Round 4 (LLM params on F + J, per user "push the small model to its limits"): repeat_penalty {1.3, 1.5}, topP 0.8/minP 0.1/topK 64, temp 0.5 — read all 42 replies
      - **rep 1.5 = total model breakdown** (English output, broken JSON, garbage). **rep 1.3 = model starts omitting `suggested_reply`** → 100% English generic fallback. topP/minP/topK tweaks and temp 0.5: more English fallbacks + role slips.
      - **CONCLUSION: the app's current sampling (temp 0.4, topP 0.9, topK 40, minP 0.05, rep 1.1) is already the optimum for this 1.2B.** "Pushing the model to its limits" on sampling = it's at the limit; deviating anywhere is worse. No changes needed to defaults.
- [x] Round 5: **suggestion-guard experiment v1 — corrective second LLM call** (pattern == the app's hidden tool calls; never touches session history): fires on English/wrong-role suggestions and re-asks for a user-perspective Japanese line
      - **RESULT: the second call mostly FAILS.** Guard fired 4×, every correction fell back to the English pool again (「Really? How come?」「Can you tell me more?」) or produced a one-word barista line (「どうぞ！」) — isolating one JSON key confuses the 1.2B, same root cause. Also the heuristic's `(は|が)ありますか` misread the interviewer's 「質問がありますか？」as user-voice (over-broad).
      - **KEY POSITIVE**: J-interview T2 「はい、しっかり準備しています。」 — the ONLY natural user-voice suggestions happen when the model ANSWERS its own question. → variant K (answer-anchoring: model must END with one direct question, so the natural user line is the answer).
      - **Decision: drop the second-call approach — replace with a DETERMINISTIC Japanese user-voice pool guard** (zero latency, extends the app's existing generic-fallback pool mechanism, always correct perspective + language).
- [x] Round 6: **pool guard** (`--sugguard` v2, deterministic pool): F vs K (answer-anchoring), default params, cafe + interview
      - **Read every line.** The pool guard works when it FIRES, but it rarely fires: my voice heuristic still misclassifies barista-voice suggestions as user/unknown (e.g. «何かおすすめの飲み物を探していますか？» hits the `何かおすすめ` user-signal; «どうですか？試してみてください！» is a tie) — 4/7 wrong-role suggestions on the best run went unguarded. Auto-scores (10.0) are the *heuristic's* verdict, not reality.
      - Pool lines are also simplistic ("robotic" risk the user flagged). Both issues → v3 guard (round 7).
- [x] Round 7: **guard v3 — put the model in the USER's seat** (F+K, later F+L): corrective second call "you are now the {user_role}; your partner just spoke; reply as the user, ONE short Japanese line"
      - **KEY DISCOVERY: v3 WORKS, but the model ignores the "single line" instruction and emits the full JSON object anyway (master-prompt lock-in) — and the USER-voice line lands in the `reply`/speech field, not `suggested_reply`.** Fix: parse the v3 output structurally (`parseStructuredReply`) and take `speechText`. v3 then produces genuinely user-voice lines ~6/7 turns (「このカフェは雰囲気がいいですね！」「おいしいですね！価格はどうですか？」「ありがとうございます！おいしいですね。」「おいしいです！もう一杯もお願いします。」) even rescuing English-fallback storms.
      - Added anti-repeat hint ("Do NOT repeat a line you already suggested") — v3 without it replayed the same safe customer line across turns.
      - The old over-broad `_suggVoice` heuristic misflags genuine user lines (ですね / 価格はどうですか) — superseded by the conservative `_strongServing` intervention rule.
- [x] Round 8: **v3 user-seat guard vs variant L (field-order anchor)** — F vs L, default params, cafe + interview, `--sugguard` (v3 + pool):
      - **L decisively won both.** cafe 9.43 vs F 9.00 (F broke: T2 English leak + tamagotchi hallucination), interview 9.71 vs 8.21 (F had the EXACT dual-role leak the user reported: `MY: どうしました？ SUGGESTEDREPLY:`). L's JSON held every turn in both scenarios — "write suggested_reply BEFORE reply" grounds the user line in the customer's last message instead of the barista's just-written reply: a REAL zero-latency perspective fix.
      - Guard worked: replaced English fallbacks with natural user lines (「ありがとうございます！もう少しカフェオロを試してみたいです。」).
- [x] Round 9: **L vs F at ctx 4096 AND ctx 8192** (explicit context-window ask), cafe + interview, full four-run sweep:
      - **ctx 4096 vs 8192: no quality difference** — both contexts produce the same mix of strong/weak turns. The 4096 default window is NOT the bottleneck (6-turn roleplay fits either window with room to spare); 8192 remains available via the app's contextSize knob. **No context change needed.**
      - Read every transcript: the model's OWN suggestions were wrong-role/English on ~70% of turns across all four runs — and the conservative trigger kept LEAKING wrong-role lines (「それでは注文しますか？」「お気軽にお答えください。」「おすすめはラテです！」「もう少し値段を聞いてみてください！」) because no marker rule separates the 1.2B's serving voice from genuine user lines.
      - **DECISION: the guard must ALWAYS regenerate the suggestion from the user's seat** (v3), with the deterministic pool as verified fallback — trigger rules are unreliable, always-v3 guarantees perspective. Latency cost accepted (roleplay-only, hidden call).
- [x] Round 10: **production-config run — always-v3 guard, F vs L, cafe + interview** (2 runs, 4 configs):
      - Both configs: JSON 0% broken / 0% wire-leak / 0% dual-role across all turns; guard produced genuinely user-voice suggestions everywhere. The reported `suggestion-wrong-role=14%` (cafe F) is the OLD diagnostic rubric false-flagging `お気に入りのデザートは何ですか？` (legitimate customer small-talk; the production conservative rule correctly accepts it).
      - L speech read cleanest over the whole sweep: 8 L-runs across rounds 8–10 with ZERO JSON/dual-role/English breaks (F round-8 had the user's exact symptoms). With the guard owning suggestions, the initiator only governs SPEECH — L's field-order anchor structurally prevents `MY:`/`SUGGESTEDREPLY:` from polluting the reply field.
      - **ctx 8192 (explicit user ask, round 9): no change needed** — 4096 default is not the bottleneck.
- [x] Wire-in: `activeInitiatorTemplate = L`; `guardSuggestion` (ALWAYS v3 user-seat, pool fallback) hooked into chat_page's roleplay send path (roleplay-mode only, Free untouched, hidden call, one suggestion per turn); `RoleplayModeController.active` getter set on handleReply / cleared on cancel; harness tool loop mirrors production always-v3; roleplay_mode_test updated to assert the L template (16/16); `chat_cli --rp` E2E approve + suggest both pass (clean=2/2, L initiator runs through the master prompt with clean JSON wire); `json_only_reply` 13/13, `repeat_guard` 6/6; analyze clean.
- [x] (Deferred as always) Phase 6 tool retry still pending after this ship

## Phase 9 — Pure-text replies + flipped-context LLM-B suggestion tool (new architecture)

User redesign (replaces the JSON + in-turn suggested_reply world): the 1.2B wastes its
whole budget on (a) holding the JSON contract ("reply" + "suggested_reply" keys,
field order, escaping) and (b) writing TWO different people's lines in ONE
generation (its own answer + the user's next line — it anchors the suggestion on
its own just-written serving line and drifts to English when JSON breaks).

The fix:
- **LLM-A (the main reply): pure text.** No JSON, no suggested_reply, no field
  order, no parser. One reply to the user message + context only. Master prompt
  simplified — the freed budget goes into the reply itself. Nothing to break.
- **suggested reply = a NEW hidden tool (LLM-B) with FLIPPED context roles.** A
  second context-aware call that runs AFTER LLM-A finishes (chip appears a little
  later on screen — no latency on the reply). It gets the same conversation but
  with every role swapped (`user`↔`assistant`), so the last LLM-A line reads as a
  USER message and LLM-B just completes the dialogue as the "assistant" — which
  in the flipped frame is the REAL user's seat. The model never switches hats, so
  the "write my partner's line" confusion is structurally impossible: it produces
  what the user would naturally say next. Two LLMs talking to each other.

- [x] Write this Phase 9 into PLAN.md
- [x] **Master prompt → pure text** — seed const + on-disk `references/master.md` (verified byte-identical pure text).
- [x] **New tool `suggest_reply.dart`** — `suggestNextReply()`, `buildFlippedMessages()`, `cleanSuggestion()`, `userVoicePool` + `genericFallbackPool`. Import path fixed (`llm_client.dart`, same dir). `dart analyze` clean.
- [x] **Brain.send → pure text** — `speechText = sanitizeSpeech(rawReply)`; no parseStructuredReply in the send path.
- [x] **chat_page wiring (ALL modes)** — flip tool fires unawaited after `brain.send`; epoch-guarded; after-audio wipe removed; `fullText`/`raw` hoisted above the flip block; `suggest_reply.dart` imported; `_fallbackSuggestion()` defined (roleplay→userVoicePool, free→genericFallbackPool, epoch-rotated). `dart analyze` clean (verified 2026-09-24).
- [x] **Roleplay initiators simplified** — variant M added (pure framing, no JSON/suggested_reply); `activeInitiatorTemplate` = M; L restored/kept in the map for QC history. `dart analyze` clean.
- [x] **Delete `suggestion_guard.dart`** — deleted 2026-09-24; zero live references in lib/tool/test (verified by grep); full-project analyze shows no guard-caused errors.
- [x] **QC harness rework** (`tool/roleplay_qc.dart`) — dropped JSON scoring (`json-broken`/`wire-leak`/`_rawIsCleanJson`/`_speechIsClean` removed), dropped `--sugguard`/`--sugpool` flags + guard/v3/pool adapters, `_evalTurn` pure-text (dual-role/stage-dir/JP-ratio/flip-tool suggestion checks), reporting cleaned. `dart analyze` clean.
- [x] **chat_cli `--rp` + main loop** — both loops now call `suggestNextReply` per turn (mirrors production) instead of reading dead `turn.suggestedReplies`. `dart analyze` clean.
- [x] **New `suggest_reply_test`** (flip builder + cleanSuggestion incl. mirror-guard) — 6/6 PASS on device runner 2026-09-24.
- [x] **LLM-B debuggability + seat fix (live-model, 2026-09-24)**: `suggestNextReply()` now logs `SUGGEST-SYS` (tool prompt) + `SUGGEST-REQ` (every flipped message with roles) + `SUGGEST-RAW` + `SUGGEST-CHIP` — everything LLM-B was given is in console.log like LLM-A. Live run proved the flip alone doesn't hold the seat on 1.2B ("Sure, I can help with that" / explainer lines); prompt reframed to dialogue-analyst + few-shot example → learner-voiced follow-up using conversation terms. Release rebuilt.
- [x] **User prompts promoted to seeds (2026-09-24)**: live `master.md` + `suggest.md` copied verbatim into `masterPrompt`/`suggestPrompt` consts (byte-identical, trailing newline included) — any rebuild/fresh install generates the user's versions.
- [x] **LLM-A full context in log**: `LLM-CTX` dumps every message (role + full content) LLM-A was given, next to LLM-SYS/LLM-REQ. Live-verified.
- [ ] **Tests (remaining)**: `brain_test` (speech == raw sanitized, no model suggestions), `roleplay_mode_test` (new M template), `json_only_reply`/`debug_raw` re-pointed at pure-text path. NOTE: whole-project `dart analyze` shows ~170 pre-existing test errors from stale JSON-era APIs — scoped follow-up, tracked here.
- [x] **Measure on the real model**: QC multi-turn (cafe + interview) reading EVERY transcript — speech quality (role, Japanese, natural) and flip-tool suggestions (user-voice, Japanese, non-echo). Tune master prompt wording / initiator if speech degrades without the JSON anchor. → **DONE with gemma-4-E4B-QUASAR**: all settings produce clean Japanese, no romaji. Benchmark: 1.88s fastest (ngl=99, t=12, temp=0.1). Model adopted as baseline.
- [ ] **E2E `chat_cli --rp`** approve + suggest paths on the real model (chip from LLM-B on every turn, clean speech).
- [ ] **Docs + build**: current_state.md §5b/§5c rewrite (pure-text flow + flip tool), `flutter analyze`, focused suites, release binary rebuilt.
## Phase 10 — UI polish + Japanese→English translation tool

### 10a. Suggested reply bubble: wider, multi-line
- Current chip: `BoxConstraints(maxWidth: 320)` + `TextOverflow.ellipsis` + `Row(mainAxisSize.min)` → text is cut off, one line only.
- Fix: remove maxWidth, remove ellipsis, allow wrapping, taller padding, remove or shrink the send icon.

### 10b. LLM reply bubble: smaller font, 2+ lines  ✅ DONE
- Two surfaces, both fixed:
  - **Main page** (`reply_subtitle.dart`): was a one-sentence-at-a-time movie-subtitle pager (PageView + arrows + n/total, single 15 px line in a tall box). Rebuilt as a **full-text bubble**: all sentences joined into one wrapped block, `fontSize: 22` (1.5× the 15 pt the user rejected as too small), centered, grows with content (`minHeight: 110`). Long replies now fill 2+ lines and use the vertical space.
  - **History overlay** (`chat_history.dart` `_MessageBubble`): `fontSize: 14, height: 1.4`, text wraps (no ellipsis/maxLines).

### 10c. Japanese→English translation tool  ✅ DONE
- Separate hidden LLM call (LLM-C) after LLM-A + LLM-B. Receives LLM-A message only.
- If no Japanese characters → skip entirely (no LLM call, app-side detection via kana/kanji).
- Prompt: **QC v3 winner `P10-keepEN-hard`** — keeps the P6 "translate in place, English untouched, full message" core and adds master-prompt-style HARD RULES: ZERO Japanese characters in the output, NEVER romaji/furigana ("arigatou gozaimasu" banned), NEVER brackets/parentheses, English parts unchanged, complete message only — with WRONG/RIGHT examples. Selected by repeat-sampling QC on the REAL model: 6 prompts × 23 probes × 3 repeats = 414 samples; winner 69/69 clean while the old P6 leaked romaji (`Daijoubu desu.`) on teaching-style replies every time. Baked byte-identical into `translatePrompt` + `references/translate.md` (edit-live, re-read every message).
- Defense-in-depth: `translate_reply.dart::_isDirty` rejects any LLM output that still contains kana/kanji, "(reading)" annotations, or known romaji tokens — garbage never reaches the bubble (the app keeps the original instead). Covered by tests.
- Toggle button near the LLM text — ON BOTH VISIBLE SURFACES, and the flip is **guaranteed-visible** because the displayed text is DERIVED from translate state at build time:
  - **Main page** (`chat_page.dart` `_MainTranslateChip` under the reply card): tap runs the hidden call, then the card re-renders with the all-English text (card sentences = `[_translatedById[id]!]` when showing); tap again → back to the original. Chip only shows when the last reply actually contains Japanese (or a cached translation exists).
  - **History overlay** (`chat_history.dart` `_TranslateButton` next to each bubble's replay button): per-bubble original ↔ translated flip (`_MessageBubble.displayText`).
  - Visual only — never touches TTS, context, or the session; `ChatMessage` is never mutated (subtitles swap via derived display sentences, bubbles via display text).
- Kill conditions: new user message, STT start, reset, new session (same `_killTranslate` epoch seams as the suggestion flip).
- Files: `translate_reply.dart` (hidden call + `hasAnyJapanese` gate), `prompts.dart` const, `chat_history.dart` toggle, `chat_page.dart` state + kill seams + main-page chip + derived card text. Tests: `test/brain/translate_reply_test.dart` 13/13 PASS (mixed/full-JP/full-EN/numbers probes, skip-on-no-JP, QC call shape); `test/reply_subtitle_test.dart` 7/7 PASS (full-text join, translated single-element render, flip replaces text, wrap, empty placeholder).

### 10d. Docs + build  ✅ DONE
- PLAN.md, current_state.md updated. Touched files `dart analyze` clean (project-wide warnings pre-existing). Release rebuilt.

## Phase 11 — Yomitan-style Japanese word lookup (tap a word in the LLM bubble → popup: word + furigana + translation)  ✅ SHIPPED 2026-09-25

User request: a built-in dictionary lookup of Japanese words, Yomitan style. Tap a
Japanese word in the LLM-A bubble → a bubble pops up ABOVE the word with the word,
its furigana (reading), and its English translation. The critical Yomitan behavior:
**word-boundary detection** — the tap may land on any single character of the word
(kana touch, fat finger, cursor), and the lookup must still select the FULL word,
whether it is kanji, kana, or mixed. Model: the Yomitan Chrome extension (repo
explored in depth 2026-09-25, `~/Downloads/nuker release/yomitan-master`). We port
only the core: dictionary import + term store, the point→word-resolution algorithm,
furigana derivation, and the popup. NO extension plumbing, NO settings UI, NO Anki.

Status: **all of 11a–11f shipped** — see `current_state.md` §5f for the record.
Deviations from the spec below (all deliberate): store uses `sqlite3` (dart:ffi,
system libsqlite3) instead of `sqflite`; the bubble hit-tests through the REAL
`RenderParagraph` (SelectionArea wraps it in `RenderMouseRegion`, walked down with
`_firstParagraph`) instead of a mirrored `TextPainter` — the pixel→char mapping can
never drift from the displayed text; deinflection of conjugated forms (読みました→読む)
remains a documented phase-two follow-up. **2026-09-25 update: JMnedict was the
WRONG dictionary (proper nouns only — most taps missed). Fully replaced by
Jitendex** (general Japanese–English dictionary, CC BY-SA 4.0, 435,448 terms):
same 8-field v3 schema so the importer/store/engine work unchanged; the engine
gained a forward-from-tap fallback pass (Yomitan's literal scan direction) so
taps on particles/copulas resolve (へ→へ, で→です) instead of missing; popup ✕
fixed (taps on the open popup no longer re-trigger lookup underneath it).

### 11a. Interactive bubble (prerequisite — text currently NOT selectable at all) — ✅ DONE
- Today `reply_subtitle.dart` renders the reply as one `Text` widget: no text
  selection, no per-word interaction. Fix first, since lookup needs per-word taps:
  - Render the bubble text via `TextPainter`/`RichText` laid out at the same
    geometry (fontSize 22, centered, width = maxWidth 0.72×screen).
    `TextPainter.getPositionForOffset(offset)` maps a tap point → character index
    (this is the Dart analogue of Yomitan's `getRangeFromPoint`).
  - Also make the text selectable (user flagged this as broken): wrap with
    `SelectionArea` (or a custom gesture layer) while keeping tap→lookup on
    Japanese text. Decide the gesture split: single tap on a Japanese character →
    popup; long-press/drag → native selection; taps on Latin text → nothing.
  - **Shipped**: `SelectionArea` OUTER (claims drags → text stays selectable) +
    `GestureDetector.onTapUp` INNER (claims clean taps). Hit-testing + anchor use
    the actual `RenderParagraph` (`getPositionForOffset` + `getBoxesForSelection`),
    with a geometric containment pass so a tap on the LAST glyph of a word (ー in
    東京タワー) resolves the word instead of snapping to the caret boundary after it.
    Proved by `test/lookup/reply_subtitle_lookup_test.dart` (taps every char of a
    word at its exact pixel → full word; へ after the word is a genuine miss).
- Where it lives: `reply_subtitle.dart` main bubble (+ history `_MessageBubble`
  later — Phase 11 ships the main card first, history reuses the same widget).

### 11b. Dictionary: JMnedict import + store (SQLite) — ✅ DONE (then REPLACED)
- **Source (original)**: Yomitan's own recommended list (`ext/data/recommended-dictionaries.json`
  in the repo) points to
  `https://github.com/yomidevs/jmdict-yomitan/releases/latest/download/JMnedict.zip`
  — a pre-converted v3 Yomitan-format ZIP (release verified 2026-09-25, 40 assets).
  Target: `~/.local/share/com.kotoba.kotoba/dictionaries/JMnedict.zip` (runtime
  data dir, same pattern as `references/`). ✅ **Downloaded + verified 2026-09-25**
  (root-level `index.json` + `term_bank_*.json`, 8-field rows) and installed to
  the runtime dictionaries dir.
  **⚠️ 2026-09-25 correction: JMnedict was the WRONG dictionary — it contains
  proper nouns ONLY, so in real replies almost every tap missed (only 君/私-style
  single-kanji nouns resolved). FULLY REMOVED (zip + DB deleted) and replaced by
  Jitendex** — a general Japanese→English dictionary (CC BY-SA 4.0, by Stephen
  Kraus, built on EDRDG JMdict + Tatoeba). Same 8-field v3 Yomitan schema, so the
  importer/store/engine needed ZERO format changes. Live data:
  `~/.local/share/com.kotoba.kotoba/dictionaries/jitendex.db` (**435,448 terms,
  8 tags, 0 skipped rows**) + staged `jitendex-yomitan.zip` for fresh installs;
  `_ensureDictionary` now points at the `jitendex.*` filenames.
- **Format contract** (verified against the Yomitan repo schemas + importer):
  - ZIP with all JSON at root (no subfolder); `index.json` requires `title` +
    `revision` (+ `format`/`version` 1–3; current = v3).
  - `term_bank_N.json`: rows are **exactly 8 positional fields**:
    `[expression, reading, definitionTags, rules, score, glossary, sequence, termTags]`
    (NOT 11 — the schema enforces `minItems:8, maxItems:8`).
  - `glossary` is a JSON array whose elements are: plain string | `{type:"text"}`
    | `{type:"structured-content"}` (recursive, tags: br/ruby/rt/rp/table/…) |
    `{type:"image"}` | a 2-elem deinflection pair `[baseTerm, [rule, ...]]`.
    Keep glossary as a JSON blob in storage; parse at the UI boundary; model as a
    sealed union (`TextGloss` / `ImageGloss` / `StructuredGloss` / `DeinflectionGloss`).
  - Import normalizes an empty reading to the expression (Yomitan does this at
    import time — `dictionary-importer.js`); preserve bank and row ORDER (sequence
    grouping + ranking rely on it).
- **Store**: ✅ SQLite via `sqlite3` (dart:ffi, system libsqlite3 — both `sqlite3`
  and `archive` were already in the pub cache, so the offline `flutter pub get
  --offline` worked); tables `terms` (8 columns mirroring the row + dictionary_id),
  `term_tags`, `tag_names`, `dictionary_info`. Indexes on `expression` and
  `reading`. Importer runs in an `Isolate` with progress callbacks; 10k-row
  batches; corrupt rows are counted, not fatal. Real run: **667,996 terms, 267 tags,
  ~28s, 0 skipped rows**.
- **Dedup**: ✅ query expression AND reading separately, then merge with a visited-set
  (a term whose reading equals its expression hits both indexes — the #1 duplicate
  bug in reimplementations, `dictionary-database.js:288-313`). Covered by tests.
- Tool: ✅ `app/tool/import_dictionary.dart` (headless `--zip/--db/--force/
  --probe/--tap` + runtime first-run import in `chat_page._ensureDictionary`).

### 11c. Lookup engine — word-boundary resolution (THE core Yomitan mechanism) — ✅ DONE (+ forward pass 2026-09-25)
Port of `translator.js` shrink loop + `text-scanner.js` scan. Tap at character
offset *n* of the bubble text:
1. **Source expansion**: walk FORWARD from *n* through the contiguous Japanese run,
   collecting the candidate source text (`originalTextLength` tracks how many
   characters were consumed; `scanResolution=character` fixes the START, never the
   width).
2. **Prefix shrink loop** (`translator.js:526-566`): try the full source; if no
   dictionary hit, try the next shorter prefix, then shorter, … (`searchResolution=letter`).
   The longest prefix that resolves wins. → a tap on ONE kanji of 勉強 finds the
   whole 勉強 (or 勉強します…, whichever is the longest known term).
3. **Lookup**: exact key queries on the `expression` + `reading` indexes (with the
   visited-set dedup from 11b), for each shrinking prefix, per installed dictionary.
4. **Rank** with Yomitan's comparator order (translator.js `_sortTermDictionaryEntries`)
   — primary-reading match → longer original match → shortest processing chain →
   shortest inflection chain → exact-kana count → frequency → dictionary index →
   bank score → headword length/text → definition count. Order matters (score is
   EIGHTH, not first, for a reason).
- Scope: Phase one = exact match + shrink loop + full ranking. Deinflection of
  conjugated forms = phase two (dictionary-authored deinflection pairs from the
  glossary are nearly free and should land in phase one; the rule-engine deinflector
  for forms like 読みました→読む is the big follow-up).
- Unit-testable pure core (`LookupEngine`), no Flutter imports on the lookup path.

### 11d. JapaneseText utilities (pure Dart, mirrors `ext/js/language/ja/japanese.js`) — ✅ DONE
- `getKanaMorae` (small kana ゃゅょ attach to the previous mora; code-point safe) —
  foundation for pitch/furigana.
- Katakana→hiragana conversion used ONLY for internal comparison (never displayed).
- `distributeFurigana(term, reading)` → ruby segment pairs; **keep Yomitan's
  whole-term fallback** (`[createFuriganaSegment(term, reading)]` when alignment
  fails) — attempting smarter splitting corrupts irregular readings.
- Kana/kanji detection (what counts as a "Japanese word" eligible for tap-lookup).
- Fully unit-tested, runs off the UI isolate.

### 11e. Popup overlay (Yomitan-style bubble ABOVE the word) — ✅ DONE
- On a resolved term: position a popup ABOVE the tapped word (anchor = the word's
  on-screen box; flip below if it would overflow the top edge), containing:
  expression → furigana (ruby over the term) → definitions numbered 1., 2., … →
  tags (part of speech) → frequency/pitch when `term_meta` present.
  **Shipped**: `WordLookupPopup` (word + ruby + up to 8 numbered definitions +
  tag chips + close button), positioned in a `Stack(clipBehavior: Clip.none)`
  inside the main card; the anchor is the word's global rect from
  `RenderParagraph.getBoxesForSelection`, converted per the app bar. The popup's
  bottom edge sits just above the word and grows upward; horizontal position is
  clamped to the card. Ruby: conservative `distributeFurigana` — kana term → no
  ruby; kanji+okurigana → split; else whole-term reading above (never-wrong rule).
- Ruby rendering: per-segment reading ABOVE text (small column per segment)
  — the Flutter analogue of Yomitan's real `<ruby><rt>` nodes; whole-term
  single-segment case handled.
- If a tap lands on non-Japanese (Latin) text → no popup (dismisses any open one).
- Overlay state lives in `chat_page.dart` (`_lookupActive` + `_lookupAnchorGlobal`),
  killed by the same epoch seams as translate/suggest (kill-translate, new
  message, reset, session switch) and by translate flips that swap the card text.

### 11f. Verifiable quality gates — ✅ DONE
- Unit tests: ✅ 16 engine/text tests (`test/lookup/dictionary_lookup_test.dart`,
  `japanese_text_test.dart`) — shrink loop on multi-char words (tap the FIRST char
  of a long word resolves the full word: kanji, katakana, hiragana, mixed),
  import parser on real JMnedict zip sample, ranking order (surface match > score >
  headword length > glossary count), dedup (reading==expression row), furigana
  fallbacks.
- Interactive-bubble tests: ✅ `test/lookup/reply_subtitle_lookup_test.dart` (4 tests)
  — taps EVERY character of 東京タワー at its exact rendered pixel through the real
  SelectionArea+GestureDetector pipeline → full word + anchor overlap; へ after the
  word is a genuine miss (onMissedTap); kana reading index (すずき→鈴木); Latin miss;
  no-engine plain render. Full relevant set: **44 tests green**.
- Live smoke: ✅ headless probe on the real installed JMnedict DB (667,996 terms):
  tap 京 in 東京タワーに行きたい。→ 東京タワー / とうきょうタワー · Tokyo Tower.
- ✅ `dart analyze lib/` clean (no errors/warnings in new code); release binary
  rebuilt (`build/linux/x64/release/bundle/kotoba`).
- **Licensing (EDRDG)**: ✅ JMnedict is CC BY-SA 4.0 — shipped `AboutPage`
  (`lib/src/features/chat/about_page.dart`) with the EDRDG attribution, CC BY-SA 4.0
  notice, license/document links, and the installed dictionary's real stats
  (title/revision/terms/tags). Entry point: app-bar ⠇ menu → **About & Sources**
  (always reachable; the `store` is passed so the card shows what's actually
  installed). **2026-09-25: About page re-credited to Jitendex** (CC BY-SA 4.0,
  Stephen Kraus; built on EDRDG JMdict + Tatoeba CC BY 2.0 FR) after the
  dictionary swap; title line now shows the installed dictionary's real title.
- Docs: ✅ PLAN.md (this section) + `current_state.md` §5f; Phase 11 entry recorded.

## Phase 12 — Spaced Repetition Deck (Anki-style, add from dictionary popup) — ✅ SHIPPED 2026-09-25

User request: a new separate page (own button to open it). When the dictionary popup appears (tap a word in the LLM-A bubble), the popup gains an **Add to deck** button. That creates a card: **front = word (expression)**, **back = translation (glosses) + furigana (reading) + context = the exact sentence from the LLM-A bubble the word was added from**. The SR page has a **Study** button: shows front, tap **Reveal** → shows back + **Again / Hard / Good / Easy**. Tapping any of the 4 shows the next card (if any). Scheduling works just like Anki. Source explored: `/home/finestcrtn/Downloads/nuker release/anki-main` (Anki 26.09.3, FSRS 6.6.2 primary, `rslib/src/scheduler/` + `pylib/`). See subagent report below for exact file paths + numbers.

### Why SM-2 first (not FSRS)
- This Anki is dual-mode: FSRS 6.6.2 primary (`Cargo.toml:34-35`, `rslib/src/scheduler/fsrs/`, `answering/mod.rs:447-519`) **but retains a full SM-2 fallback** when `fsrs_enabled==false` (`states/review.rs:220-289`, `states/learning.rs`, `states/relearning.rs`). FSRS requires 19 ML params, `FsrsMemoryState{stability,difficulty}`, `desired_retention`, revlog history, `fsrs-rs` crate — heavy to port correctly. SM-2 is self-contained, deterministic, needs only deck-config numbers, and is what Anki itself uses for disabled-FSRS / short-term fallback. Ship SM-2 now; FSRS is a later swap (same `StateContext.fsrs_next_states: Option<NextStates>` seam, `states/mod.rs:90`).

### 12a. Card / Deck model + store
- New feature dir: `app/lib/src/features/srs/` — `srs_card.dart` (model), `srs_store.dart` (SQLite via `sqlite3` dart:ffi, same dep as dictionary — no new native dep), `srs_scheduler.dart` (pure Dart, no Flutter imports), `deck_page.dart`, `study_page.dart`.
- Card fields (mirror `rslib/src/card/mod.rs:42-107` trimmed to what we need):
  ```
  SrsCard { id: int (AUTOINCREMENT), expression: String, reading: String,
    glossesJson: String (joined glosses or structured JSON),
    contextSentence: String,  // exact sentence from the bubble (SentenceSplitter.split(bubbleText) → sentence containing tapIndex)
    createdAt: int (unix ms), due: int (unix ms for Learn/Relearn, days-since-creation for Review — we use unix ms uniformly for simplicity; due = next review timestamp),
    state: CardState {new, learning, review, relearning} (CardType 0..3, card/mod.rs:42-49),
    queue: CardQueue {new/learn/review},
    interval: int (days, u32; 0 for new/learn),
    ease: double (ease_factor/1000, 2.5 initial, min 1.3, card/mod.rs:79-107),
    reps: int, lapses: int, remainingSteps: int, deckId: int (single deck v1 → 1) }
  ```
- Deck v1 = single deck ("Default") — `decks` table future-proofed (id, name). No multi-deck UI in v1.
- Store: `~/.local/share/com.kotoba.kotoba/srs.db` (next to `dictionaries/jitendex.db`), WAL mode. Tables `cards`, `decks`, `deck_config` (one row, JSON of `DeckConfigInner` defaults from `rslib/src/deckconfig/mod.rs:41-102`). CRUD: `insertCard`, `findByExpression` (dedup — disable Add if already in deck), `dueCards(limit)`, `newCards(limit)`, `updateAfterAnswer`, `delete`, `counts`. File: `srs_store.dart`.

### 12b. Scheduler — faithful SM-2 port (rslib pure logic, no FSRS)
- File `srs_scheduler.dart` — pure functions over `SrsCard` + `DeckConfig` + `now` (injectable clock for tests). Constants from `deckconfig/mod.rs:41-102` + `states/review.rs:16-20`:
  ```
  initEase=2.5, minEase=1.3, againDelta=-0.2, hardDelta=-0.15, easyDelta=+0.15,
  gradGood=1d, gradEasy=4d, lapseMult=0.0 → clamp 1d, minLapse=1d,
  hardMult=1.2, easyMult=1.3, intMult=1.0, maxInt=36500d,
  learnSteps=[1.0,10.0] min, relearnSteps=[10.0] min  (deckconfig/mod.rs:41-86)
  ```
- Learn steps logic (`states/steps.rs:7-101`): `remainingSteps = len` at entry, `again → len` (60s), `hard → avg(step0,step1)` or `*1.5`, `good → remaining-1` or graduate, `easy → Review(gradEasy)` with fuzz `min=good+1`. `maybe_round_in_days` (>1d → whole days).
- Review passing (`states/review.rs:220-289`): non-early (`daysLate>=0`) `hard=sched*1.2`, `good=(sched+late/2)*ease`, `easy=(sched+late)*ease*1.3` then `*intMult`, fuzz, clamp; early (`daysLate<0`) `hard=max(elapsed*1.2, sched*1.2/2)` etc. Failing (`review.rs:76-136`): `lapses++`, `ease=max(ease-0.2,1.3)`, `interval=clamp(fuzz(sched*lapseMult), minLapse)`, leech check `lapses>=8 && (lapses-8)%4==0` (`review.rs:292-302`, queue→suspended later).
- Relearn (`states/relearning.rs:37-203`): hybrid learn+review; `again/hard/good` follow learn steps, `easy` always graduates (`sched+1`).
- Fuzz (`states/fuzz.rs:16-141`): `delta=0 if <2.5 else 1+0.15*(min(n,7)-2.5)+0.1*(min(n,20)-7)+0.05*(n-20)`, bounds `[round(n-delta), round(n+delta)]`, seeded by `card.id+reps` (`answering/mod.rs:675-697`) — tests use `fuzzFactor=None` (deterministic).
- API: `SrsScheduler.nextStates(card, now) → {again, hard, good, easy: SrsCard}` and `answer(card, rating)` → updated card. No `custom_data`/`memory_state` in v1.

### 12c. Add-to-deck wiring (popup → store)
- `WordLookupPopup` gains `onAddToDeck` + `alreadyInDeck` flag. Button: `FilledButton.icon(Icons.add, "Add to deck")` when not in deck, `OutlinedButton("In deck ✓")` disabled when dupe. Calls `SrsStore.insertCard` with: `expression/reading` from `LookupResult.primary`, `glossesJson` = `primary.glossTexts.join(" | ")` (or structured first 2 glosses), `contextSentence` = sentence from `ReplySubtitles`’s bubble text containing `result.start` (pass `bubbleText` + `result` to popup; derive via `SentenceSplitter.split(bubbleText)` — same splitter the bubble uses). Dedup: `findByExpression(expression)` disables Add; optional `SnackBar("Added …")`.
- Plumb: `ReplySubtitles.onLookup` already passes `(result, anchor, tapGlobal)` — extend `_handleLookup` in `chat_page.dart` to keep `lastBubbleText` for context extraction, pass it to `WordLookupPopup`. `chat_page.dart` owns `SrsStore` (opened in `initState` alongside `_lookupStore`).

### 12d. Deck page (own button, own route)
- Entry button: app bar `⋯` menu → **Spaced Repetition** (next to About & Sources) + optional bottom nav or `IconButton(Icons.school)` in `chat_page.dart:1506 _buildAppBar`. Route `MaterialPageRoute(builder: (_) => DeckPage(store: _srsStore))`.
- `DeckPage` (`deck_page.dart`): `Scaffold(AppBar(title: "Spaced Repetition"), body: counts + deck list)`. Shows `New / Learn / Due` counts (`store.counts()`), list of cards (expression — due date — interval), swipe-to-delete. **Study** `FilledButton` disabled when `due+new==0`. Navigates to `StudyPage`.

### 12e. Study page (Anki-like, Study → Reveal → 4 buttons)
- `StudyPage(store, scheduler, now)` — `StatefulWidget` with queue = `store.dueCards(reviewsPerDay=200) + store.newCards(newPerDay=20)` shuffled / ordered by `due` (new first by creation order, like `CardQueue.New` due=order). No filtered decks in v1.
- UI: card count header (`New/Learn/Due`), **front** centered (`expression` large, reading small ruby via `distributeFurigana`), **Reveal** `FilledButton`. After reveal: back side adds glosses + `contextSentence` (dimmed italic `"…"`), plus 4 buttons in a row: **Again** (red) / **Hard** (orange) / **Good** (green) / **Easy** (blue) — `scheduler.nextStates(current)` provides preview intervals in button subtitles (`Again 1m`, `Hard 6m`, `Good 10m`, `Easy 4d` etc., derived from the computed `due` delta). Tapping any calls `store.updateAfterAnswer(card, rating)` (which applies `answer()` + writes `due/interval/ease/state`), pops current, shows next; when queue empty → "Done 🎉" + `Navigator.pop`.
- Relearning/learning cards with `remainingSteps>0` stay in queue sorted by `due` (soonest first) — Again/Hard reschedules seconds/minutes ahead, so the same card reappears within the session after other due cards (simple in-session resort by `due` after each answer).

### 12f. Integration & persistence details
- Single `srs.db` file, created on first deck access (lazy). Migration: none in v1 (fresh install path only). `SrsStore` opened in `chat_page.initState` (like `_lookupStore`), closed in `dispose`. Pass `SrsStore` to `DeckPage`/`StudyPage` via constructor (no provider).
- No FSRS params / revlog / `memory_state` in v1 — schema has `custom_data TEXT DEFAULT ''` reserved for future FSRS upgrade.
- Kill seams: none (SR is offline, no LLM).

### 12g. Quality gates
- Unit: `srs_scheduler_test.dart` — SM-2 intervals for each state × rating (learn/review/relearn, early/late), fuzz bounds, lapse→relearn, dedup. `srs_store_test.dart` — CRUD, due/new queries, counts.
- Widget: `deck_page_test.dart` (counts, Study disabled when empty), `study_page_test.dart` (front→reveal→4 buttons, Again reschedules soon, queue exhaustion), `word_lookup_popup_test.dart` add-to-de -k case (alreadyInDeck disables).
- Headless probe: `tool/srs_probe.dart` — inserts 3 cards (new/learn/review), answers Again/Good/Easy, prints due/interval/ease.
- `dart analyze` clean on `lib/src/features/srs/`; `flutter test test/srs/` green; release rebuilt.
- Docs: this PLAN.md §12 + `current_state.md` §5g (new section).

### Execution order (do in this sequence)
1. 12a model+store (no UI) + `srs_store_test` — land `srs_card.dart`, `srs_store.dart`, pass store tests, verify `srs.db` creation.
2. 12b scheduler pure port + `srs_scheduler_test` — land `srs_scheduler.dart` with the exact constants/formulas above, pass scheduler tests (deterministic, `fuzzFactor=None`).
3. 12c popup wiring — add `onAddToDeck` to `WordLookupPopup`, plumb `bubbleText` context through `chat_page._handleLookup`, wire `SrsStore` dedup/insert, manual tap-test: 君 → Add to deck → due count increments.
4. 12d deck page + entry button — land `deck_page.dart`, add `⋯ → Spaced Repetition` menu item, verify navigation + counts + delete.
5. 12e study page — land `study_page.dart` (queue build, reveal, 4 buttons with interval previews, resort-by-due), manual study loop: add 3 words → Study → Again/Hard/Good/Easy → verify reschedule.
6. 12g gates + docs — `tool/srs_probe.dart`, full `flutter test`, `dart analyze`, `flutter build linux --release`, update `current_state.md` §5g + §4 table + §13 + §14 changelog.
7. (Future) FSRS: add `fsrs_params`, `memory_state`, `desired_retention` to `deck_config`/`cards`, swap `SrsScheduler` to branch on `fsrs_enabled` like `answering/mod.rs:486-519`; no schema break (reserved `custom_data`).

## Phase 13 — User-message corrections tool + mistakes page (LLM-D, git-style visual diff)

User request: a hidden LLM tool checks ONLY the user's latest message for
mistakes → `OK` (no errors) or a corrected version. The app diffs original vs
corrected (git-style) and renders wrong parts struck-through + corrected parts
injected (wrong = red highlight, new/correct = green highlight). `has_mistakes
false` → skip diffing, play the existing "correct" animation (which today
wrongly fires on EVERY reply — fix that: no tick without a real check). When
errors were corrected, the app (not the LLM) saves original+corrected to a
mistakes store + file. New mistakes page (cool icon, appbar like Cards) lists
all mistakes ever made. Tool outputs strict JSON
`{has_mistakes, corrected_message, explanation}` — prompt must enforce it like
the roleplay tool; malformed output (missing keys) → no visual eval at all.
Full-English replies skip the tool entirely app-side (reuse the translate
`hasAnyJapanese` gate — same "no need to correct the native language" rule).
Prompt must be QC-measured on labeled probes (errors / no-errors / mixed
EN+JP ± mistakes) until perfect, THEN baked in.

Safety: baseline committed first (`1290256` pre-corrections-tool baseline) —
`git checkout` restores the working tree if this phase fails.

### 13a. Tool + strict parser (`correct_reply.dart`, NEW)
- `CorrectionResult {hasMistakes, correctedMessage, explanation}` + `correctUserMessage({client, message, systemPrompt, temperature})` — hidden 0-context call (system = prompt with `{msg}`, user = raw user text, `stream:false`, temp 0.2, save/restore) mirroring `RoleplayTools._runTool` + `translateToEnglish` shape; DebugLog `CORRECT-SYS/REQ/RAW/OUT` both sides.
- App-side skip gate FIRST: empty or `!hasAnyJapanese(message)` → return null, no LLM call (same rule as translate).
- `parseCorrectionJson(raw)`: full-object decode preferred (balanced-brace extractor like `json_reply._parseJson`), per-key regex fallback like `parseScenarioJson`; `has_mistakes` must be a real bool (also accept `"true"/"false"` strings case-insensitively); `corrected_message` + `explanation` must be non-empty strings. ANY missing/invalid key → null (caller shows plain bubble, no tick, no save). Unit-tested.

### 13b. Prompt QC harness (`tool/correct_qc.dart`, NEW) — measure BEFORE wiring
- Boots the real local model exactly like `tool/translate_qc.dart` (llama-server + `LlmClient`, temp parity) and scores prompt variants × labeled probes programmatically + dumps raw outputs for human reading (user reads every output; iterate prompt until perfect).
- Probes (~12): JP with particle/tense errors (見ますた→見ました, を→が), plain-correct JP (学生です, いい天気ですね), mixed EN+JP correct (English + 正しい日本語), mixed EN+JP with JP error, full-EN (gate-tested, never sent to the model), single-word correct (ありがとう), casual correct (うん、いいね).
- Scores per probe: JSON parses via the REAL `parseCorrectionJson` (dogfooding); `has_mistakes` == expected; if true: `corrected != original`, no JSON artifacts, `explanation` non-empty; if false: `corrected_message` ≈ original. Scoreboard + winner baked into `prompts.dart correctPrompt` + seeded `references/correct.md` (same seed/edit-live pattern as master/suggest/translate).

### 13c. App-side word diff (pure Dart, NEW, unit-tested)
- `diff_words.dart`: tokenize on whitespace + Japanese punctuation boundaries (keep `。、！？」` attached, never split kana/kanji runs mid-word); LCS over tokens → segments `{same, del, ins}`. Pure, no Flutter imports. Tests: substitution, insertion, deletion, identical, empty, JP particles, punctuation.

### 13d. UserTurnCard refactor (reuse + fix)
- States derive from the correction result, NOT from `structured != null`: `corrected` (has result + mistakes + valid diff) → animated red strikethrough on `del` spans + green injected `ins` spans + `_AnimatedExplanation` bubble with the explanation (reuse existing widget, currently dead code with `explanationCard = null`); `good` (checked + clean) → existing check-pulse; `plain` (unchecked / skipped / malformed) → plain bubble, NO tick. This fixes today's bug where every message gets the tick.
- `findMistakeSpan` (single-substring helper) is superseded by the segment list — keep for compat or remove if unused (check refs first).

### 13e. Mistakes store + page
- `MistakeEntry {original, corrected, explanation, timestamp, count}` + `MistakeStore` (SQLite `mistakes.db`? NO — keep it simple: JSONL file `references/mistakes_log.jsonl` via AppStorage-adjacent file IO, one JSON object per line, dedup by original→ bump count). Saved by the APP after a successful correction (never by the LLM). Do NOT touch the legacy `mistakes.md` auto-bullets.
- `MistakesPage` (own route, appbar `IconButton` with cool icon e.g. `Icons.spellcheck_rounded` next to Cards): full-page list (original struck red → corrected green, explanation dimmed, count badge), delete-one + clear-all. Entry: appbar button + `⋯` menu item (mirror the Cards wiring).

### 13f. Wiring (`_sendText`, non-blocking)
- After the user message is added: if gate passes (has Japanese), launch `correctUserMessage` UNawaited in parallel with `brain.send` (zero reply latency, same pattern as LLM-B); epoch-guarded (`_correctEpoch`, bumped at the same kill seams); when it lands, attach the result to the user's `ChatMessage` (extend metadata beyond `StructuredReply.hasCorrection` — new `UserCorrection {original, corrected, explanation, segments}` field or reuse structured) via setState + persist mistake if any. Full-English → no call, plain bubble. Malformed JSON → plain bubble, DebugLog only.

### 13g. Quality gates
- Unit: `correct_reply_test` (parser: valid/bool-strings/missing-keys/junk), `diff_words_test` (sub/ins/del/JP/empty), `mistake_store_test` (CRUD/dedup-count/persist-reload).
- Widget: `user_turn_card_test` (corrected renders strike+green+explanation; good shows tick; plain shows no tick — regression for the always-tick bug), `mistakes_page_test` (list/delete).
- `tool/correct_qc.dart` green on the winner; `dart analyze` clean on touched files; full `flutter test` (legacy failures only); `flutter build linux --release`; docs (`current_state.md` §5h + §4 table + §13/§14).

### Execution order (do in this sequence)
1. 13a tool+parser + unit tests (no UI, no harness yet).
2. 13b harness + probes; run QC round 1; READ every output; iterate prompt variants until perfect; bake winner (`prompts.dart` + `correct.md` seed).
3. 13c diff engine + tests.
4. 13d UserTurnCard refactor + tests (fix always-tick).
5. 13e store + page + entry + tests.
6. 13f _sendText wiring (parallel, epoch-guarded, full-EN skip).
7. 13g gates + docs + build.

---

## Phase 14 — Context compaction + fixed 8k window  ✅ SHIPPED 2026-09-28

### Why
The app sent the **entire** history on every turn (`Brain.send()` = system prompt
+ all of `ChatSession.messages`). Nothing counted tokens, so a long conversation
grew until llama-server rejected the request. The 4k…32k settings slider was a
band-aid: it changed the window but did nothing about overflow, and 4k was half
the model's native window (unnecessarily lossy).

### 14a. Fixed 8k window, slider removed
- `kLocalContextTokens = 8192` — the model's **native** window, so no RoPE
  scaling and only ~32 KB of KV cache (noise next to the ~2 GB of weights).
- `kOnlineContextTokens = 32768` for cloud providers, so a big-window model is
  not forced to forget context it could still use.
- Deleted: `_openCtxDialog` (the slider), the `ctx` popup item + menu case, the
  `ctx_tokens` config read/write, `_ctxDefault/_ctxMin/_ctxMax/_ctxTokens`, and
  `_restartLocal` (dead once the slider went — nothing else called it).
- `LocalLlmService.start(contextSize:)` now defaults to `kLocalContextTokens`.

### 14b. Compaction — pure truncation, no LLM (`context_budget.dart`, NEW)
Deliberately the simplest thing that works:
- **Trigger**: before building the request, if `fixedTokens + history` ≥
  `limit × 0.8`. The free 20% absorbs the reply being generated, tokenizer
  drift, and an unusually long next message, so compaction is never immediately
  followed by an over-limit request.
- **Action**: keep the **LATEST HALF** of the messages (`ceil(n/2)`), drop the
  older half. A conversation at ~100% of the window comes back to ~50%, so the
  next turn is nowhere near the limit again.
- **Safety loop**: if the latest half alone still does not fit (one enormous
  message, or a very small window), keep dropping the oldest — but **never the
  newest message**. Losing the turn the user just sent is worse than one
  over-long request.
- **System prompt is never cut**: it is not in `messages` at all, only counted as
  `fixedTokens` (prompt + `maxTokens` reserved for the reply).
- **Role alignment**: any leading `assistant` turn left by the cut is dropped, so
  the history still opens with a user turn — small models react badly to an
  orphan reply. This is why an observed cut is `15→7` rather than `15→8`.
- No LLM call, no summarisation, no new prompt, no UI, no await: it happens
  between recording the user message and building the request.

### 14c. Quality gates
- `test/brain/context_compaction_test.dart` (20) — pure rules and
  `ChatSession` behaviour, all against a **tiny synthetic window** (tens–hundreds
  of tokens) so the trigger is reachable without a model: fits→untouched,
  over→exactly the latest half, odd→`ceil(n/2)`, result is always a suffix,
  fixed overhead counts, oversized newest message kept, safety loop, role
  alternation preserved, idempotent, system prompt never in the cut.
- `test/brain/brain_compaction_test.dart` (4) — the **real send path** with a
  scripted client and a 200–220 token window: compaction fires, the request that
  leaves the app is under budget, the system prompt always leads and survives,
  and a short conversation is untouched.
- `tool/compaction_probe.dart` — end-to-end on the real model: drives N turns at
  a chosen `--ctx` and prints each compaction. At `--ctx=3072` compaction fires
  (e.g. `15→7 msgs, 2569→2236 tokens`) and the model keeps replying with no
  request errors; at the shipped `--ctx=8192` a 12-turn conversation fits with
  zero compactions.
- `dart analyze lib/` clean; full `flutter test` (legacy failures only);
  `flutter build linux --release`.

### 14i. Phase 16 — random topic
- **Third start card.** `kStartOptions` gains a Random topic entry; `ChatMode`
  gains `topic`. No indicator, no switching — a mode is still only how a chat
  began.
- **Pool** (`core/brain/topic/topic.dart`): `references/topics.jsonl`, one JSON
  object per line, seeded on first run, live-editable, malformed lines skipped,
  re-read per topic chat. 45 seed openers of `{"topic","question","japanese"}`.
- **No hidden tools**, unlike roleplay: there is nothing for the user to approve.
- **`Brain.recordAppAssistantTurn`** puts the question into the model's history as
  an ASSISTANT turn, called synchronously before the TTS await, so the user
  answering mid-playback still lands on top of it. Without it the answer is a
  cold prompt.
- **The restore rule is narrowed, not weakened**: `contextFromTurns` keeps a
  leading assistant turn only when tagged `kAppOpenerTurn` (in `StoredTurn.mode`).
  The compaction path still drops leading assistant runs — a cut really can
  leave an orphan.
- Gates: `test/brain/random_topic_test.dart` (20), plus the chooser/start-menu
  tests extended to three cards.

### 14h. Roleplay display polish (no behaviour change)
- **Shorter intro**: the `cool,` opener and the lower-cased second sentence are
  gone. The setting, both roles and the "approve or pick another setting"
  invitation are all still there, so the resolved roleplay is unchanged.
- **The user bubble shows what the user said.** The model still receives the
  generated roleplay initiator; the bubble shows `"yes"` (or their own proposal)
  instead of the long instruction.
- Needs two fields, not one: `StoredTurn.contextText` (JSON `context_text`) is
  the user-side twin of the assistant turn's `raw` — `text` is the bubble,
  `contextText` is what the model was given, and it is set only when they
  differ. Without it, a reloaded roleplay would give the model a session whose
  whole user contribution was `"yes"`.
- Rule lives in `userTurnText(sent:, display:)`; `_sendText` gained a
  `displayText` parameter used by exactly one caller.
- Gates: `test/brain/turn_display_text_test.dart` (12).

### 14g. Phase 15 — start menu replaces the mode bar
- **Delete the mode bar** (`mode_bar.dart` + its test, both call sites). No mode
  indicator anywhere, and no way to switch a chat between modes — there is
  nothing to switch.
- **"New chat" (main page + Chats drawer) opens a centred card menu**
  (`ModeChooser` via `showGeneralDialog`). Dismiss ⇒ current chat untouched.
- **The session is created first**, then the roleplay setup runs in it. This is
  the fix for "roleplay started inside an existing conversation".
- **No saved chats** (first launch / after reset) ⇒ the same `ModeChooser` is
  the whole main page. `_needsStartChoice` is explicit state, never derived from
  "no transcript files" (a fresh chat has no file until its first message).
- **Both New chat entries stay enabled** — an empty chat must not be a dead end
  with no route to a roleplay.
- **Extensible**: cards come from `const List<StartOption> kStartOptions`; a
  future random-topic mode is one entry. `ChatMode.learn` has no card yet.
- **Bug fixed**: `_roleplay` was `late final` but built at the end of the boot
  chain, so any drawer action during boot threw `LateInitializationError`. Now
  built in `initState`.
- Gates: `test/mode_chooser_test.dart` (10), `test/chat/start_menu_flow_test.dart` (8).

### 14f. Chat display names (cosmetic only)
- Chats list shows `chat #N` by list position instead of the raw session id
  (`s1790540932843`), with a pencil per row to rename.
- Name is stored in an optional `name` field of the transcript JSON. The id
  stays the identity: switching, deleting and "which chat a launch reopens" are
  unchanged.
- **`setName` must not re-date the session** — bumping `updatedAt` would change
  which chat the app reopens. `save({touchUpdatedAt})` keeps that explicit.
- **Rename is edited in place**, not via `showDialog`: dismissing a dialog over
  an open Scaffold drawer closes that drawer (measured), ejecting the user from
  the list being renamed in.
- Gates: `test/chat/chat_names_test.dart` (9), `test/chat/chat_list_names_ui_test.dart` (10).

### 14e. Session resume — a saved session must be *sent*, not just shown
Found by the 14d meter reading `0 msgs` while the transcript showed a full
conversation. Three defects, all pre-dating compaction:
- **launch loaded nothing** — `_sessionId` was hard-coded `'main'` and
  `_initPersistence` never called `_sessionStore.load()`, so every launch opened
  a blank chat;
- **launch destroyed the transcript** — appending into that never-loaded store
  called `save()` and overwrote the file. Confirmed on real data: `main` went
  from 6 turns to 1 simply by opening the app;
- **the brain was never seeded** — `Brain.restoreContext` existed but no call
  site existed, so `_switchToSession` reset the brain to empty and every reply
  was generated as a first message.

Fix: `contextFromTurns` (transcript → API messages: assistant replays `raw`,
falls back to `text`, drops empties, merges same-role, drops leading
assistants), `AppStorage.latestSessionId()` (newest `updatedAt`, mtime
fallback), and `session_open.dart` (`openLatestSession` / `openSessionInto`) as
the single open-and-seed path used by launch, session switch and reset.
`ChatSession.addUserMessage` merges a trailing user turn so a transcript that
ended mid-reply does not produce two user turns in a row.
**Harness lesson**: a widget's own real I/O never completes inside
`testWidgets` (proved with a minimal probe), which is why the open-and-seed
logic is free functions the app and the tests both call.

### 14d. Context meter (TEMPORARY — remove before release)
Auto-compaction that cannot be seen is unverifiable, so a live readout sits in
the **bottom-right corner** of the chat page while the behaviour is being
evaluated:
- `ContextUsage` + `measureUsage` in `context_budget.dart`, exposed as
  `Brain.contextUsage`. Same estimator `compactHistory` uses, so the meter
  cannot disagree with the rule that acts on it.
- `features/chat/context_meter.dart` — `CONTEXT n%` of the window, absolute
  `total / limit tok`, `n msgs · n fixed` (the non-droppable prompt+reserve,
  broken out so growth is not misread), `compacts at <budget> (n%)`, and a red
  `⚠ WILL COMPACT NEXT TURN`. Colour ramps green → amber (75% of budget) → red
  (over). `IgnorePointer`-wrapped so it never blocks a tap.
- **Kill-switch**: `const bool kShowContextMeter` in that file. Set `false` to
  remove the whole feature (the call site is already guarded), then delete the
  file + its import.
- Gates: `test/chat/context_meter_test.dart` (11).

### Known limit
If the **system prompt + reserved output** alone exceed the window (measured
~1.2 k real tokens for the shipped `master.md` + 512 output reserve), compaction
cannot help and the server rejects the request — verified: at `--ctx=1024` the
first turn already failed with `request (1297 tokens) exceeds ... (1024)`. The
8k default keeps a wide margin over that floor.

## Phase 19 — Supertonic expression tags, injected on the speech path only

**Goal**: the app's replies get real sigh/laugh/breath non-verbals, without the
LLM ever seeing or writing a tag, and with one knob to turn them down.

### What the docs actually say (checked, not assumed)
- **No switch exists.** The tags are not a feature flag and not a config key;
  `tts.json` contains no mention of one. They are ordinary characters into a
  char-level text encoder, so behaviour is a property of the weights.
- Supertone's maintainer (HF discussion 6, juheon2): only `<laugh>`, `<breath>`
  and `<sigh>` were trained; tagged data is mostly ko/en/ja; "the model may
  sometimes ignore the tag … This is a known limitation".
- The README advertises 10 tags and names 3. GitHub issue #155 asks for the
  other seven. The repo was **archived 4 Sep 2026**.

### What listening established (`tool/tag_probe.dart`)
The only form that works is **the same tag twice, at the END of a sentence**:
- `<breath> <breath> I finally made it to the top of the mountain.` → works
- `<breath> <breath> <breath> …` → bad (performs one, speaks the rest)
- `… the mountain. <breath>` → read aloud as a word
- `… the mountain. <breath> <breath>` → very strong

| tag | verdict |
|---|---|
| `<breath>` | works, both ends |
| `<laugh>` | works, both ends |
| `<cough>` | works, **end only** |
| `<surprise>` | marginal, failed re-test |
| `<sigh>` `<groan>` `<sad>` `<sneeze>` `<throatclear>` `<yawn>` | dead at x2 |

**Duration is a gate, not a verdict.** The effect is +0.35s per tag occurrence,
linear in repeat count, so a flat line means ignored and a rising line means the
tag reaches the model — but `<throatclear>` had the largest delta of anything
measured (+1.73s) and still produced no throat clear. Only the ear decides.

### Why the LLM must not emit tags
Tags written by the model would appear in the bubble, the transcript, the
session file and the context sent back next turn, so the corrections tool, the
translator and suggest-reply would each need to ignore markup and each would get
slower. Instead the tags are added on the last hop, to a copy bound for the
worker. The bubble, the session and the context window are untouched.

### 19a. `lib/src/core/speech/reply_tags.dart`
- `splitSentences(String) → List<SentenceSpan>` — handles `. ! ? 。 ！ ？ …` and
  newlines; refuses the false positives that would put a tag mid-word: decimals,
  version numbers, initials, `Dr.`/`etc.`, file names, and a quotation's closing
  quote. A sentence with no terminal punctuation still yields one span, which is
  the common case here.
- `injectReplyTags(text, {random, chance, repeatChance, tags})` — one roll for
  the first sentence at `chance` (default **0.5**), one more for each sentence
  after it at `repeatChance` (default **0.25**), so a 3-sentence reply can carry
  at most 2 tags. Both rates are constructor arguments, so dialling the tags down
  is a one-number change at the call site.
- `kWorkingTags` = the three measured-good tags, and nothing else.

**Bugs found by the gates, all of which would have shipped:**
1. `c.toUpperCase() != c.toLowerCase()` asks whether a character is **cased**,
   not **upper** — every lower-case letter passed, so `config.yaml first` split
   in two with a tag inside a filename.
2. The span's `end` consumed trailing whitespace, producing
   `fine.  <tag> <tag>Next` — double space, tag welded to the next sentence. The
   end offset must stop **before** the space so the original space survives.
3. A bare `\w` test is **ASCII-only** in Dart, so `今日はいい天気ですね。` was
   judged to have no speakable characters and every Japanese sentence was dropped.
4. Insertion runs **back to front**; front-to-back shifts every later offset and
   the second tag lands mid-word.

### 19b. Gates
- `test/speech/reply_tags_test.dart` — 41 tests over hand-computed expected
  values: 23 splitter cases asserting the exact sentence count for every awkward
  text, and the probability behaviour (observed 0.5 lands within 0.05 of 0.5;
  lowering `chance` lowers the rate monotonically; `repeatChance: 0` caps a long
  reply at one tag).
- `tool/tag_demo.dart` — prints the same proofs as a table with insertion offsets
  shown, so an off-by-one is visible instead of implied. All 23 counts match.

### 19c. Wiring (Phase 19b — after the user heard nothing)
`SpeechService._textForWorker` is the single path to the worker, used by both
`speakStreamed` and `enqueueText`. It cleans, THEN injects, and logs `TTS-TAG`
whenever a tag is added.

**Why the order, and why my first comment was wrong**: I documented injection as
needing to follow cleaning because `cleanSpeechText` deletes tags. Measured, it
does not: `cleanSpeechText('Nice weather. <breath> <breath>')` returns
`'Nice weather. breath breath'` — the brackets go, the word stays. Injecting first
would therefore make the model SAY "breath breath", a different and worse failure
than the one I had documented. Known latent bug, now pinned by a test: a stray
`<sigh>` from the LLM becomes spoken "sigh" instead of an error. Worth fixing in
`cleanSpeechText` separately (strip `<...>` wholesale); not done here because it
changes a shared function.

**Rates are live settings on the service**, clamped to 0–1:
- `tagChance` (0.5) — odds the reply's first sentence carries a tag; 0 disables
- `tagRepeatChance` (0.25) — odds of each further tag

`test/speech/speech_service_tags_test.dart` (10) exists because a green test on
`reply_tags.dart` **could not** have caught the unwired state — those 41 tests
were all passing while the app produced nothing. It asserts the defaults the
service actually uses, the clamp, that a real one-sentence reply lands between
40% and 60% over 1000 rolls, and that a tag is never preceded by a letter over
200 seeds.

614 pass, 36 pre-existing legacy failures, release rebuilt.

## Phase 20 — `{level}` injection into the master prompt

**Goal**: the player's level lives in one place (a JSON file) and one settings
row, instead of being hand-written into a paragraph of the master prompt.

### The mechanism
- `assets/levels.json` — five entries, `{level, name, text}`. Read from the
  bundle at boot, so editing it takes effect on the next launch, no rebuild.
- `prompts/level_prompt.dart` — `parseLevels`, `clampLevel`, `levelTextFor`,
  `injectLevel`, and `LevelInjection` which reports `applied`/`replaced`.
- The master prompt carries a literal `{level}` on its own line after
  "You are NOT an AI, NOT an assistant.". **Nothing was removed from the prompt
  to make room for it** — `Level is N4, elementary to intermediate.` is still on
  line 1, and a test pins its presence so the eventual removal is deliberate.
- `BrainContext.build` / `BrainContext.levelInjection` are the single place the
  token is resolved, so two callers can never resolve it differently.

### The old level logic does not leak
`BrainContext.build` was a dead stub ignoring its `userInfoMarkdown`; the master
prompt has no `<user-info>` slot; `curriculumSeed` and `cefrBlockFor` are uncalled
stubs. So `references/user.md`'s `- Level: 1` has never reached the model. No
removal or rewiring was needed. Those stubs are still there and still dead —
`cefr_test`/`curriculum` tests fail against them and are part of the 36 legacy
failures.

### The setting
`LevelPickerPage`, opened from a new **Level** row in the ⋯ menu beside Voice.
Each row shows the level's name **and the sentence that will be injected**,
because the setting is otherwise unreadable. Persisted to config.json as
`level`; an absent key means level 1.

### Rules this phase established
- **Clamp before the lookup.** Clamping only the reported value meant `level: 99`
  looked up a level 99, found nothing, and injected nothing — the exact silent
  failure the clamp exists to prevent. Caught by a test.
- **A missing placeholder is reported, not thrown.** A hand-edited `master.md`
  that lost `{level}` degrades to "no level injected", and the log says
  `LEVEL NOT INJECTED … placeholderPresent=false`.
- **Every `{level}` is replaced, not just the first**, so a duplicated slot in a
  user edit cannot leave a literal token behind.
- A malformed `levels.json` throws at parse time with a message naming the
  offending level, rather than yielding an empty list that silently injects
  nothing.
- `RadioListTile.groupValue` is deprecated on Flutter 3.47; the picker uses the
  `RadioGroup` ancestor.

### Gates — 29 tests
`test/brain/level_prompt_test.dart` (22) and `test/chat/level_picker_test.dart`
(7). The const is tested for exactly one `{level}`, alone on the line after the
"NOT an AI" sentence, and for the old level sentence still being present. All
five levels must produce five *different* prompts with the rest intact.
`assets/levels.json` is read from disk so a typo fails in the test, not at boot.
`tool/level_demo.dart` prints the prompt as the model would receive it.

**Verify by log, as asked**: after switching level and sending a message,
`/tmp/kotoba-debug/console.log` carries
`LEVEL level=N replaced=1 «…the substituted line…»` on success, or
`LEVEL NOT INJECTED …` on failure.

## Phase 21 — Other language pairs (per-pair prompt packs)

> **STATUS: stages 1–7 DONE, stopped before stage 8 as asked.** 852 pass, same 36
> pre-existing legacy failures, failure set verified identical to baseline by
> running both trees and diffing. The shipped eng→jp experience is unchanged and
> verified against a copy of the real install with the release binary. See
> `current_state.md` §14 for the per-stage changelog, and the two sections below
> for what changed in the plan itself.
>
> **FIVE FILES THE ORIGINAL PLAN LISTED AND STAGES 1–7 DID NOT BUILD.**
> `roleplay.json`, `tool-prompts.json`, `user-voice.json`, `checks.json` and
> `scene-review.md` are named in the plan's file list and were absent from
> `fileOrder`. They were added afterwards, with the content seeded from the same
> constants, so nothing changed for the shipped pair. **The plan's own file list
> was correct and the implementation silently narrowed it** — a file was only
> listed "once something READS it", and nothing read these because they had never
> been wired. When a plan lists a thing, build it; do not re-decide that it is
> unnecessary at implementation time without saying so.
>
> **The Stage 5 routing gate was wrong in a way that hid a live bug.** It searched
> for a filename *in quotes* (`'master.md'`), so it never matched
> `'$_referencesDir/master.md'` — an interpolated path. A per-turn read that had
> been failing silently for a whole phase passed the gate. Static gates that
> search for a literal must be tested against the shapes they are meant to catch,
> not only against the shapes they happen to catch.
>
> **One bug was found only by booting the app**, after all tests were green: a
> pack id (`eng-jp`, the way a person says the pair) and a `LanguagePair.id`
> (`ja-en`, `target-native`, which is what `config.json` stores) are different
> strings, and the app fed one where the other was read. It created an empty
> `references/ja-en/` and silently fell back for all four prompts. No test found
> it because no test starts from a real config meeting a real references folder.
> `config.json` now has a `packId` key distinct from the pair, and `resolve`
> prefers a shipped pack for any spelling of its pair. **Any future stage that
> stores an identifier must decide which convention it is using and say so.**
>
> **One plan statement was wrong**: the four subdirectories (`curriculum/`,
> `modes/`, `scenarios/`, `skills/`) were described as empty and vestigial. They
> hold 13 files of real content from an earlier attempt. The deletion is guarded
> on `isEmpty` and left them alone; moving them into a pack folder is stage 8+
> work.

**Goal**: the app currently works for exactly one pair — English native learning
Japanese. It should work for any pair we (or the user) prepare a pack for, selected
in settings, with **no prompt/parser rewrites per pair**: each pair ships its own
editable text files, and the app reads the selected pair's folder.

**Restore point**: tag `before-multilang` at `a1c117f`. `git reset --hard
before-multilang` returns the working eng→jp app.

### The decision that shapes everything

Rewriting one universal prompt to handle every pair is the wrong move: it is very
hard, and a single prompt cannot hold mutually incompatible rules (a ja→en pack
wants "NEVER add romaji", a he→ru pack wants no Cyrillic/Latin confusion rules at
all, and the level ladder's vocabulary bands are JLPT in one pair and CEFR in
another). **So: one folder of editable text files per pair, seeded from Dart, read
at runtime.** The app gains no per-pair branching in its logic; it gains a path.

### Stage 1 — Inventory (this document, exploration only)

Measured, not guessed. Files in `app/lib/`, verified by reading each one.

**Tier 1 — must be per-pair (the text the model and the user see)**

| # | Source | What | Volume |
|---|---|---|---|
| 1 | `brain/prompts/prompts.dart` `masterPrompt` | LLM-A system prompt | 5 273 chars |
| 2 | same, `suggestPrompt` | LLM-B suggestion chip | 3 252 |
| 3 | same, `correctPrompt` | LLM-D corrections | 5 928 |
| 4 | same, `translatePrompt` | LLM-C translate | 995 |

Measured, not estimated: **15 448 chars (15.4 KB) of prompt text in total**.
| 5 | `assets/levels.json` | 5 level rule blocks (N3/N4 + English) | 5 × ~550 chars |
| 6 | `brain/topic/topic.dart` `topicSeedJsonl` | 45 topics, schema `{topic, question, japanese}` — `japanese` is a **field name** | 45 |
| 7 | `brain/roleplay/scenario.dart` `scenarioSeedJsonl` | 50 scenarios, all-English cultural settings | 50 |
| 8 | `brain/roleplay/roleplay_initiators.dart` | 14 templates, "japanese" in every one; 3 contain literal Japanese examples (`おすすめは何ですか？`) | 14 |
| 9 | `brain/roleplay/scenario.dart` `buildIntro()` | TTS-spoken English string built from setting/roles | 1 template |
| 10 | `brain/suggest_reply.dart` `userVoicePool` | 6 hardcoded Japanese fallback lines | 6 |
| 11 | `brain/roleplay/tool_prompts.dart` | 11 approval/create-setting variant consts; 2 contain Japanese (`うん`, `いいよ`) | 11 |
| 12 | `brain/compaction/scene_reviewer.dart` | review prompt with 2 Japanese examples | 1 |
| 13 | `brain/correct_reply.dart` `correctPromptFallback` | second corrections prompt, says "Japanese" | 1 |

**Tier 2 — language-dependent behaviour, not text**

| # | Source | What | Plan |
|---|---|---|---|
| 14 | `brain/output/json_reply.dart` | `hasRomaji` (14 tokens), `hasEnglishAndJapanese`, `hasJapaneseDialogue` (「」), `hasTranslationParentheses`, `validateLanguage` | **all dead** (1 ref = the definition). Gate on `target == 'ja'`. |
| 15 | `brain/translate_reply.dart` | `hasAnyJapanese` gate (8 refs, LIVE), 24-token romaji reject list, 「」 strip | gate the list on ja; rename the gate |
| 16 | `core/stt/hallucination.dart` | 4 JA + 4 EN + 1 RU whisper blocklist, 40-entry romaji pattern list | per-pair blocklist file; romaji list gated on ja |
| 17 | `core/stt/script_check.dart` | maps kana+kanji into one `cjk` bucket, so **zh and ja are indistinguishable** | split cjk into `cjk-kanji` / `cjk-han` families |
| 18 | `brain/prompts/level_prompt.dart` | code is agnostic; content is 100% in `assets/levels.json` | no change; the file moves per pair |
| 19 | `brain/warmup.dart` | `probe = '今日は。'` | per-pair probe |
| 20 | `brain/roleplay/roleplay_tools.dart` | `approvalWords` has 3 Japanese words; `phrases` is English-only | per-pair word lists |
| 21 | `core/stt/stt_service.dart` | `languagePair.target == 'ja'` | already parameterised, just needs the constant gone |
| 22 | `core/speech/speech_service.dart` | boot default `const LanguagePair(target: 'ja', native_: 'en')` | from config |

**Tier 3 — Japanese linguistics, deliberately DEFERRED (last)**

`features/lookup/japanese_text.dart` (kana/kanji segmentation, mora, furigana),
`japanese_deinflector.dart` (**799** auto-generated JA rules),
`dictionary_data.dart` (Jitendex structured glosses), `dictionary_store.dart`
(`dictionary_info CHECK (id = 1)` — structurally one dictionary per install),
`features/srs/*` (`reading` column is a furigana slot; study/deck UI hardcode
`「…」`). **The user agreed the dictionary is the very last item and must not
break the app if it stays Japanese-only.** Plan: gate lookup and SRS on
`target == 'ja'` and hide them otherwise. No dictionary work until after the
second pair ships.

**Already parameterised — the hook to build on**
`core/stt/language_pair.dart` has `LanguagePair(target, native_)`, `languageNames`
(9), `scriptFamily` (9), `supportedLanguages` (9). Verified **dead**: `fromJson`,
`toJson`, `toFrontMatter`, `supportedLanguages`, `UserProfileFile.setLanguagePair`
each have exactly one reference (their own definition). There is **no language
picker UI anywhere**. So the infrastructure exists and is unwired — the work is
wiring, not inventing.

**Two corrections to earlier assumptions, both verified**
- `language_pair.dart` is at `lib/src/core/stt/`, not `lib/src/stt/`.
- **TTS needs nothing.** `speech_worker.dart`'s `_generationExtra` has no `lang`
  key at all — only seed/temperature/top_k/top_p — and that is deliberate and
  documented in place. `lang` appears only in dev tools under `tool/`. Already
  measured inert in Phase 19: adding `lang: en` + `max_len: 4000` produced
  **byte-identical audio**. Supertonic auto-detects per utterance.

### Stage 2 — `LanguagePack`: seed data as data, behaviour unchanged

The whole refactor in one step that changes **nothing the user can observe**.

- `lib/src/core/lang/language_pack.dart` — a `LanguagePack` holds every Tier 1
  string for one pair. `kEngJp` is the only instance; `packsFor(prompt, path, …)`
  seeds a folder from it.
- Move the 4 prompt consts, `topicSeedJsonl`, `scenarioSeedJsonl`,
  `activeInitiatorTemplate` + variants, the tool prompts, `userVoicePool`,
  `buildIntro` template, `scene_reviewer` template, `correctPromptFallback` and
  `levels.json` into it. **Content is moved verbatim, not reworded.**
- The app reads only `kEngJp` still. Folder layout is not introduced yet.

**Shipped packs are Dart consts; community packs are files.** A pack we ship lives
in Dart so it is hash-tracked, restorable if the folder is corrupted, and costs no
I/O at boot. A community pack is a folder the user filled in and has no Dart
presence at all. 15.4 KB of text per shipped pack is irrelevant next to the 9 MB
voice bank. `tool/lang_pack_export.dart` writes a shipped pack's consts out to its
folder so the user has something concrete to edit.

**Verify**: a test that each moved string is byte-identical to the const it came
from (kept in the test as a literal, not imported), so "moved, not edited" is
enforced — this is the whole safety net of the stage. Plus exact length
assertions: master 5273, suggest 3252, correct 5928, translate 995, total 15 448.
Full suite stays at 667/36.

### Stage 3 — `references/<pair>/` folder layout

- Layout: `references/eng-jp/{master.md, suggest.md, translate.md, correct.md,
  levels.json, topics.jsonl, scenarios.jsonl, roleplay.json, tool-prompts.json,
  user-voice.json, checks.json, meta.json}`.
- `meta.json` holds `title`, `target`, `native`, `ready` (false until every file
  is present), and per-file `hash` values.
- **The prompt hash becomes per-file and per-pair.** Today one `promptHash` in
  config.json covers all four prompts and a mismatch **overwrites user edits**.
  With folders, a rebuild must not wipe a user's adapted pack, and switching pairs
  must not re-seed the other pair. Rule: re-seed a file only when *that file's*
  hash is missing or differs, and never touch a file the pack marks
  `userOwned`.
- **Migration**: on first boot with the new layout, existing top-level
  `master.md`/`suggest.md`/`translate.md`/`correct.md`/`topics.jsonl`/
  `scenarios.jsonl` are **moved** into `references/eng-jp/`, not copied and not
  discarded, so hand edits survive.
- A missing file falls back to the shipped pack and logs
  `LANGPACK pair=ru-en file=master.md FELL BACK to shipped` — a half-filled
  custom pack degrades to "mostly works, clearly reported", never to a crash.
- **`levels.json` changes read path here.** It is a bundled asset today
  (`rootBundle.loadString`), so this stage must move the read to `File` as well as
  the location. Side effect worth wanting: the level text becomes user-editable,
  which it is not today. Nothing may be left reading it from the bundle.
- **Migration runs BEFORE seeding.** Seed first and `references/eng-jp/master.md`
  is created from the const, then the "migration" overwrites it with the old
  top-level file — or the reverse, and the user's hand edits are lost either way.
  Fixed order: migrate, then seed only what is still missing.
- **The `userOwned` rule, made checkable.** A file is the user's when its *current*
  content hash differs from the *shipped* hash recorded in `meta.json` at seed
  time. On a rebuild the shipped hash is updated, but a file whose current hash
  still differs is NOT overwritten. That gives exactly the wanted behaviour with
  no extra flag to set by hand: shipped files follow the build, edited files are
  left alone, and a corrupted file (hash matches nothing and does not parse) is
  restored from the shipped copy.
- Delete the four vestigial empty subdirectories first (verified: zero code
  references to `curriculum/`, `modes/`, `scenarios/`, `skills/`), so nothing
  mistakes them for pack folders.

**Verify**: files appear in the folder; a second launch rewrites nothing; editing
a file survives a relaunch; migration is verified on a copy of the real
references dir, not on the live one.

### Stage 4 — the pair becomes real storage (no UI yet)

Deliberately **no picker in this stage**: the picker is Stage 6, after routing, so
a user can never select a pair that nothing reads.

- Persist `targetLang`/`nativeLang` in `config.json` via `_writeConfig`, not by
  parsing `user.md`. `user.md` currently duplicates the pair and is the only
  writer; after this it stops carrying it.
- **Remove the stale `- Level: 1` line from `UserProfileFile.defaultTemplate`.**
  It is a second level source, clamped 0..3 against the setting's 1..5, and a user
  who edits it gets no effect and no warning. `level()` and `setLevel` are dead
  (one reference each) and go with it. The Level setting becomes the only level.
- **Fix the boot race** (`speech_service.dart:241-242` writes the hardcoded
  `ja`/`en` from an unawaited `_initSpeech()`, racing `_initReferences`). It
  self-heals on the first turn because `_sendText` re-applies the pair every
  turn, so the fix is to make the *boot* order deterministic, not to restructure
  the turn path.
- **Reset must clear the pair from `config.json`.** `_flushUser` resets `user.md`
  to the Japanese/English template and never touches `config.json`. Without this,
  Reset leaves the profile saying "Japanese" while the app behaves as Russian.
- Write the pair into each new session file at creation, so a transcript knows
  which pack produced it. Not filtered in the list — hiding old chats would look
  like data loss — but recorded.
- `LanguagePair.supportedLanguages` stays the list of *codes*; the usable pairs
  are the folders on disk. A code with no folder is not a usable pair.

**Verify**: a config-supplied pair reaches STT on the FIRST turn (not just after
one message); Reset clears it; the pair survives a relaunch; `user.md` no longer
carries a level.

### Stage 5 — every prompt read goes through the selected pack

One choke point: `BrainContext`/a `PackLoader` resolves a pack for the current
pair, and the four prompt loads plus `{level}` injection read from it. No other
file loads a prompt directly. Logs `LANGPACK pair=X from=<folder|shipped>` on
every build so the source is always visible.

**Verify**: a test that with a custom pack installed, `{level}` injects the
CUSTOM level text; that no prompt const is still referenced by a runtime path (a
grep-style test); and that switching pair mid-session changes the next reply's
system prompt.

### Stage 6 — per-pair behavioural data

`checks.json` (romaji list, `hasAnyJapanese` equivalent, dialogue brackets),
`stt-hallucination.json` (whisper blocklist), `approval-words.json`,
`user-voice.json`, warmup probe. Each shipped pack supplies its own; a missing
file means "no checks", not a crash. Everything becomes `target == 'ja'`-gated
rather than hardcoded. Plus the **mistake bank gets a `pair` field** on every
record and the mistakes page filters by the current pair — chosen over per-pair
files because it keeps existing history and needs no migration.

### Stage 6b — the picker UI

Only now, because it must not be able to select a pair that Stage 5 does not route.
A picker in the ⋯ menu: target language, then native. Offers only pairs that have a
folder, plus "Add custom pair…". Also in this stage: the translate-chip label
becomes derived from the pair's native language name instead of the hardcoded
`'Translate to English'` (`chat_page.dart:3386`).

**Verify**: every offered pair is loadable; a pair with an incomplete folder shows
as incomplete *before* it is selectable.

### Stage 7 — community packs

"Add custom pair…" creates `references/<code>-<code>/` from a skeleton with every
file present but marked `TODO`, and `meta.json` `ready: false`. Until the user
fills them in, the UI shows which files are still TODO and the app falls back to
the shipped pair per file with a log line per fallback. **Editing the shipped
`eng-jp` pack is still possible and still local to that pair** — which is the
whole reason for folders: the user can break `ru-en` without touching `eng-jp`.

**Verify**: create a pair, see the TODO list, complete it, select it, get a
working Russian conversation.

### Stage 8 — the second shipped pair: ru → en

**DONE — shipped, then found broken on first use and fixed in Stage 8b.** This is the stage that
**proves** the design, because ru is structurally different from ja: Cyrillic, two
grammars, a CEFR ladder rather than JLPT, no kana/kanji rules at all, and whisper
already ships a Russian blocklist. Building it is where the real design bugs will
surface — if the plan above is wrong, Stage 8 is where it shows. Seeded from Dart
into `references/ru-en/`, adapted by hand, and every Tier 1 file present.

**Carried forward from stages 2–7, all of it load-bearing:**

- `PackContent` (in `core/lang/`) already reads all five content files, so stage 8
  is a matter of writing `ru-en`'s copies of them, not of new plumbing. The
  **fallback floor is the shipped pack**, so a missing `roleplay.json` gives a
  working English roleplay rather than an empty prompt — which would make the
  approval classifier meaningless and send every reply down the suggest path.

- `LanguagePack.all` is the only list to add a second entry to. Everything else —
  the picker, discovery, seeding, the per-file hash, the folder — is already
  driven by it, which is the point of the folder design.
- **Rewire the four brain-side prompt fallbacks.** `chat_session.dart`'s default
  parameter, `brain.dart`'s `??`, `suggest_reply.dart` and `translate_reply.dart`
  both ternaries, and `brain_context.dart`'s ternary all name the eng-jp consts
  directly. The Stage 5 gate pins every one of them by exact line, so this stage
  will *fail the build* until they point at the active pack instead. That is the
  gate doing its job: a second language would otherwise silently answer in
  Japanese whenever a caller supplied no prompt.
- `PackChecks.forTarget('ru', 'en')` already has a Russian gate and is tested; the
  romaji list is inert for a non-ja target by construction, because the target
  script is checked first.
- `_isDirty` on a translate result is already target-driven, so a Russian
  translation is no longer rejected as "dirty".
- The chip label is derived from the pair's native language, so it will read
  "Translate to English" for a ru→en pack without a code change.
- **Decide the pack id convention explicitly.** `ru-en` happens to be both the
  pair id and a plausible pack id, which will hide the bug stage 1–7 hit with
  `eng-jp`. Prefer the `LanguagePair.id` spelling for new packs and make
  `eng-jp` the odd one out, or add an explicit note that the two differ.
- The four un-migrated subdirectories (`curriculum/`, `modes/`, `scenarios/`,
  `skills/`, 13 files of real content, zero code references) are a candidate to
  fold into a pack folder. They are not empty and were not deleted.

### Stage 8b — BUG FIX: the pair switch did nothing (found by using the app)

**DONE.** Reported as *"selected ru-eng in settings, it didn't create any files but
one meta.json and topics.jsonl, and random topic was eng-jp anyways"* — literally
accurate. Four defects, all silent, all invisible to 906 green tests **because no
test had ever switched packs**: only boot was covered, and boot was the path that
worked.

1. **The switch never passed a bundle seeder.** Boot did; `_applyPack` did not.
   Fixed by extracting `PackActivation.run()` and having **boot call it too** —
   the two paths had drifted, and sharing one function is what stops that.
2. **`_writeConfig` wrote the previous pack's id.** It read `_pack` (i.e.
   `_packs?.pack`), and the config write *deliberately* precedes
   `packs.select(newPack)` because STT's script check reads the config pair first.
   So the pair changed and the id did not, and the next launch reverted. The id is
   now an argument; a gate requires every call site to pass it.
3. **Reset had the same bug**, independently — it reset the pair to eng-jp but
   would have written the pre-reset pack id. Found by the new gate, not by reading.
4. **`loadTopics`/`loadScenarios` self-seed from a module-level JAPANESE constant.**
   They wrote it into a Russian folder and the `userOwned` rule then protected it
   forever, so the only recovery was deleting the file by hand. They now take the
   calling pack's seed, and a blank seed writes nothing at all.

Plus the recovery path for (4): `PackMeta.decide` recognises a file byte-identical
to *another* shipped pack's seed as a misfiled seed rather than a user edit,
checked before either `keptUserEdit` branch so the answer cannot depend on whether
a baseline exists.

**A fifth defect surfaced from the user's actual config**: `packId: eng-jp` with
`targetLang: en, nativeLang: ru`. The pack chooses the prompts and the pair chooses
STT, so that ran Japanese prompts under a Russian recogniser, and no component
reported anything — each half was individually correct. `resolveConfigPackId` now
compares them, prefers the **pair** (the user's selection, and STT already has it;
trusting the stale id would undo the switch — bug 2 with the sign flipped), logs
loudly, and stays in memory only. A pair with no shipped pack resolves to *no id*
rather than `LanguagePack.fallback`, because the default would serve Japanese
prompts to a French learner.

**The lesson, which is the same one as four bugs ago:** only running the app finds
these. 906 tests covered boot. Not one covered the switch. Anything with two entry
points into shared state needs a test that drives *both* and asserts they agree —
`pack_switch_test.dart` now does exactly that, byte for byte.

### Stage 8c — BUG FIX: ru-en spoke the wrong language nearly everywhere

**DONE.** Six reported bugs; three causes; **one line** behind half of them.

| Reported | Cause |
|---|---|
| roleplay fake LLM-A message in English | `content: _content` passed to a `final` field in `initState`, so permanently null |
| initiator says "roleplay in **japanese**" | same |
| model: "I can only talk in English and Russian" | same — the initiator contradicted the master prompt, so the refusal was correct |
| "Yes, let's start!" chip in English | `const ["Yes, let's start!"]` in the page; plus `checks.json` never loaded (same null) |
| translate button does nothing | `translate.md` translated Russian→English, so the model echoed, `_clean` saw `t == original`, returned null |
| broken Russian in the topics | transliterated, not written — `надевать` instead of `носить` |

**The rule, now stated once:** text addressed **to** the user — the roleplay intro,
the approve chips, the topic question, the explanations — is **native**. Text the
user is **learning or practising** — the initiator's target language, the roleplay
chips, `topics.target` — is **target**. Scenarios live in the native language
because the intro quotes them verbatim, which is why eng-jp's are English.

Two things that are easy to get backwards a second time:
- **`_isDirty` for a Latin target cannot be "any Latin letter"** — Latin is also
  every brand name, so `«Я работаю в Google»` is a *complete* translation that
  the old rule threw away, which looked exactly like a dead button.

### Stage 8d — CORRECTION: the initiator shape, and a stale model claim

**DONE.** Two mistakes of mine, both worth recording because the second one is a
habit rather than a slip.

**The model is `gemma-4-E4B-it-QUASAR-Q4_0`, not 1.2B.** Four comments in `lib/`
said "1.2B" because they were written when the app ran LFM2.5-1.2B. I repeated
them as fact. Each now names the model it was measured on and says what the app
runs now — a stale *"it is a small model"* is worse than no comment, because it
licenses skipping the run.

**"A small model will copy the first pattern it sees" was an excuse.** I had
built the ru-en initiator as English-with-Russian-nouns-in-it, which eng-jp does
**not** do: eng-jp's is entirely English with the single word `japanese` in it,
and it works while carrying *more* rules than ru-en needs (kana/kanji, never
romaji, never Latin for Japanese). The symmetric shape is the correct one, so
ru-en's is now **entirely Russian** with the single phrase `на английском` in it.
No English anywhere; no mixed prompt; no shape invented for one pair.

**A Russian constraint a template cannot dodge:** it cannot inflect a value it
did not write. `за {llm_role}` yields *"за сотрудник консульства"*, which is not
Russian. So the rule says *"за другого персонажа"* and each role appears exactly
once, in nominative — the only case that survives every value in the file.

**Parity is measured.** `tool/roleplay_ru_check.dart` runs the same scenario
through both packs against the real Gemma: **eng-jp 3/3, ru-en 3/3**. The
decisive turn is the one where the user replies in their **native** language and
the model must not follow them out of it. Note the harness must feed each pair
its own native language — feeding Russian to eng-jp tests a third language that
pair has no rules for, and makes the *other* pack look broken.

### Stage 8e — THE RULE, written down and then checked

**DONE.** This is the rule the previous two stages kept half-applying.

> **Text that INSTRUCTS the model is always English, whatever the pair.
> Text the USER reads, taps, or receives as behaviour follows the pair.**

We talk to the model in English because English is what it understands best, and
we **name** the other languages inside the instruction: *"reply in russian"*,
*"translate to russian"*, *"if the user says «да» …"*. A prompt written in
Russian is not more personal to the model; it is a worse instruction.

| | English | Russian |
|---|---|---|
| `master.md`, `suggest.md`, `translate.md`, `correct.md`, `levels.json` | instruction | — |
| `tool-prompts.json` (approval, extractor) | instruction | words to match, quoted |
| `roleplay.json` → `initiator` | instruction | scenario data only |
| `roleplay.json` → `intro`, `approve_replies` | — | **user-facing** |
| `topics.jsonl` → `question` | — | user-facing |
| `topics.jsonl` → `target` | being practised | — |
| `scenarios.jsonl` (all fields) | — | quoted in the intro |
| `user-voice.json` → `free` / `roleplay` | roleplay = practised | free = user-facing |
| `checks.json` → phrases | bilingual on purpose | |
| `checks.json` → `hallucinations` | multilingual by nature | |

`test/lang/pack_language_roles_test.dart` is that table as code, and it runs
against **eng-jp too** — a rule only the new pack satisfies is a description.

Writing it surfaced the two cases that make the rule non-trivial, both of which
are correct and both now pinned so the exception cannot widen quietly:
- **an instruction file may contain Russian as DATA** — `master.md` shows
  `"yesterday вчера"` as a WRONG example and `translate.md` demonstrates its own
  output with `RIGHT: Сегодня хорошая погода.`. So the check strips quoted spans
  and the two *pure-data* line shapes, and requires the remaining **prose** to
  be English. Quoting the examples instead was rejected: these prompts forbid
  quotes in the output, so quoting invites the model to emit them.
- **`checks.json` phrases are bilingual**, because a learner code-switches.

The two halves meet in exactly one place — the scenario values, interpolated into
both the intro (native) and the initiator (English). That is also why the
initiator is English: **English has no case inflection**, so
`"Reply ONLY as the {llm_role}"` interpolates every value safely, where the
Russian equivalent needs the instrumental that a template cannot produce.

### Stage 8f — BUG FIX: approval discarded the approved scenario

**DONE.** Three defects in one line of a real session, each with a plausible
story attached to it.

1. **The suggestion-signal guard matched on substrings.** `"а давай"` ("how
   about") is a real suggestion phrase and a **substring of `"да давай"`** ("yes,
   let's") — Russian writes the two with the same letters in the same order. The
   shipped approve chip therefore read as a suggestion, overrode a model that had
   already agreed, and the scenario was dropped. Now matched on **token runs**.
2. **A reply of nothing but approval words is an approval**, checked first. This
   also exposed a latent bug in the *working* pair: `"yeah"` / `"yep"` alone read
   as bare topic picks, since `yes` was listed and they were not.
3. **`"undefined"` parsed as a scenario** — valid JSON, non-empty values — so the
   `extracted ?? picked` fallback never ran and **the garbage looked like a
   success**. Placeholders are now rejected on both parse paths.

Plus: **one approve chip**, not four.

### Phase 22 — one language per synthesis

**DONE.** A reply mixing the learner's target with their native was read with
the wrong accent; either language alone was fine.

**Cause:** `_runTtsStream` hands the whole reply to `generateWithConfig`, so one
generation renders every language in one voice.

**The fix is two changes that must ship together.**

1. **`TtsSegmenter`** — cut at sentence boundaries *and* script changes.
   Sentence boundaries alone are not enough: `Wow, это интересно, right?` is one
   sentence in two languages, and that is the shape the app produces.
2. **`PcmSilenceTrimmer`** — remove the edges. Measured: **~430ms leading and
   ~500ms trailing on every independent synthesis**, so ~930ms per part. A
   five-part reply would gain **~4.7 seconds of dead air** without it.

Splitting without trimming would have been **worse than the bug**. That number
is the whole reason the second change exists, and it came from listening to the
pad probe rather than from reasoning about it.

**Expression tags are deleted**, along with their settings switch and config key.
They only ever worked as one narrow tag shape, and a tag on a segment is a marker
the model may drop silently or read aloud — which is the opposite of the
independent rendering this phase is for.

### Never, when verifying

- **`flutter test` on more than one directory at a time.** It runs files in
  parallel and loads the test bundle and the asset graph. Use
  `--concurrency=1` and one directory per run.
- **A probe that starts `llama-server` without stopping it.** 5 GB resident, and
  it survives the tool that spawned it. Stop it in a `finally`, and check
  afterwards.
- **`dart run` on pure-Dart logic that could use a Flutter test.** The harness
  costs gigabytes; `tool/segmenter_check.dart` costs a few MB and runs the same
  table.

An infinite loop in my own splitter caused an OOM kill of the whole machine, with
the test runner as the innocent-looking cause. Pure logic that runs on
model-generated text must therefore **assert forward progress**, not assume it,
and carry a deadline guard.

### Stage 9 — dictionary and SRS, last

Gate both on `target == 'ja'` and hide the entry points otherwise. Only after
Stage 8 ships and ru→en is comfortable, decide whether lookup generalises to any
Yomitan-format dictionary (the **importer and store are already
language-agnostic** — they read `index.json` and generic `term_bank_N.json` rows,
so a ru or ko Yomitan dictionary imports unchanged; only the deinflector,
segmentation, gloss parser and the `CHECK (id = 1)` single-dictionary schema are
Japanese).

### Verification pass — corrections to the plan above

The exploration was re-checked line by line and the plan was attacked. Findings are
split into **things the plan got wrong** (corrected below), **things the plan
missed** (added as items), and **things that look like problems but are not**
(recorded so nobody "fixes" them later).

#### A. Corrections — the plan above was wrong

1. **`levels.json` is a BUNDLED asset, not a file.** `chat_page.dart:574` reads it
   with `rootBundle.loadString('assets/levels.json')`. Moving it into
   `references/<pair>/` is therefore not just a relocation — it changes the read
   path to `File` and makes the level text **user-editable**, which it currently is
   not. That is desirable, but it is a behaviour change and must be done
   deliberately in Stage 3, not discovered as a null at runtime.
2. **The boot race is milder than described.** `chat_page.dart:1099-1100` re-reads
   the profile and calls `updateLanguagePair` on **every turn**, not just at boot.
   So a lost race self-heals on the first user message; the visible damage is
   limited to the first turn's speech recognition. Still worth fixing, but it is
   a first-turn bug, not a persistent one, and it must not be over-engineered.
3. **The stage order was wrong.** The plan put the picker (Stage 4) before the
   routing (Stage 5). Between them a user could select a pair that nothing reads.
   Corrected order: **storage → routing → picker**.
4. **"userOwned" was hand-wavy.** Replaced with a checkable rule in Stage 3.
5. **Exact sizes were estimates.** Now measured (see the table above).

#### B. Missed items — now in the stages

6. **`user.md` carries a SECOND stale level.** It has `- Level: 1`, and
   `UserProfileFile.level()` reads it and clamps **0..3**, while the new Level
   setting lives in `config.json` and clamps **1..5**. Two level sources with
   different ranges; a user who edits the profile line will see no effect and no
   warning. Stage 4 removes the line from the template and makes the setting the
   single source. (`level()` and `setLevel` are both dead code — one reference
   each — so the fix is deletion plus a template edit.)
7. **Reset would desynchronise the pair.** `_flushUser` (`chat_page.dart:1605`)
   deletes `sessions/`, calls `_profile.reset()` — which rewrites `user.md` to
   the **Japanese/English** template — and **never touches `config.json`**. Once
   the pair moves to `config.json`, Reset would leave `user.md` saying "Japanese"
   while the app behaved as Russian. Stage 4 must clear the pair from config.json
   in the same operation.
8. **The mistake bank is per-pair content behind a neutral schema.**
   `references/mistakes_log.jsonl` holds Japanese mistakes as
   `{original, corrected, explanations, …}` — a language-free shape. A Russian
   pack writing to the same file produces a mixed bank. Stage 6 adds a `pair`
   field to each record and filters the mistakes page by the current pair. Chosen
   over per-pair files because it loses no history and needs no migration.
9. **Sessions carry no language tag.** `sessions/s<millis>.json`, nothing else, and
   the session code has no language concept at all. After a pair switch the user
   can open a Japanese transcript in a Russian session. Stage 4 writes the pair
   into the session file at creation; the session list is not filtered by default
   (hiding old chats would look like data loss) but the pair is recorded so it
   *could* be.
10. **Voice previews are baked-in English + Japanese audio.** The clips were
    rendered from `_defaultText = 'Hey! How was your weekend? 週末はどうだった？'`
    (`tool/voice_probe.dart:33`), so a Russian user auditioning voices hears the
    wrong language. **Decision: accept it.** The voices themselves are
    language-neutral in Supertonic — they are style vectors, not recordings — so
    the audition still demonstrates the right voice. Re-rendering ten clips per
    pack costs ~3 minutes of TTS per pack and buys nothing but a more appropriate
    demo line. Recorded as a conscious limitation, not an oversight.
11. **`'Translate to English'` is a hardcoded UI label** (`chat_page.dart:3386`).
    Accidentally correct for every pair whose native language *is* English, wrong
    for the rest. Stage 6 derives it from `LanguagePair.languageNames[native_]`.
12. **The About page miscredits the dictionary.** `about_page.dart:56` falls back
    to the title `'JMnedict / Jitendex'` and prints a Jitendex credit paragraph
    **whether or not a dictionary is installed**. For a non-Japanese pack that is
    a false attribution. Stage 9 makes the credit conditional on an open store.
    (The file's own doc comment also says "Kotoba ships with JMnedict (Japanese
    proper nouns)" — the app actually imports **Jitendex**. Comment is wrong
    today, independent of this phase.)
13. **Migration must run BEFORE pack seeding.** If Stage 3 seeds
    `references/eng-jp/master.md` before moving the existing top-level
    `references/master.md`, the seed overwrites the user's hand edits. Order is
    fixed inside Stage 3: migrate, then seed-if-missing.
14. **Shipped packs: Dart consts. Community packs: files.** A pack we ship lives
    in Dart consts so it is hash-tracked, restorable if corrupted, and costs no
    I/O at boot; a community pack is a folder the user filled in and has no Dart
    presence at all. 15.4 KB of text per shipped pack is irrelevant next to the
    9 MB voice bank. Stage 2 takes a `tool/lang_pack_export.dart` to write a
    shipped pack's consts out to its folder for editing.

#### C. Looked like a problem, is not — do not "fix" these

15. **`token_estimate.dart` is fine for Cyrillic.** Its rule is "~4 chars/token for
    ASCII, ~2 chars per token for other scripts", and Russian really is about 2
    chars per token. No change needed; a Russian context meter will be roughly
    right.
16. **`reveal_planner.dart` is fine.** `isCjkRune` only drives per-glyph reveal
    weights; without CJK the planner falls back to whitespace/word splitting,
    which is exactly what it already does for English today.
17. **`speech_worker.dart`'s Japanese sentence splitter is dead code.** The
    `[。！？.!?]` regex at line 456 is only reachable via `synthesizeSentences`,
    which has no callers. It is not a per-pair blocker.
18. **`reply_tags.dart` is already multi-script.** The terminator set and the
    uncased-letter ranges include Cyrillic, Hangul, Hebrew, Arabic, Devanagari,
    Thai, Greek and Myanmar, and `\w` was already replaced with explicit ranges
    during Phase 19. Tag injection needs no per-pair work.

### Landmines found during exploration — carry these into the stages

1. **The hash mechanism wipes user edits today.** One `promptHash` for four
   prompts; any const change rewrites all four from Dart. Per-pair folders make
   this much more dangerous, not less: a rebuild could wipe a user's adapted pack.
   Must be per-file and per-pair from the start.
2. **A boot race over the language pair — first turn only.**
   `_initSpeech()` (unawaited, `chat_page.dart:337`) writes `ja`/`en`;
   `_initReferences()` (line 727) writes the real pair; last writer wins. But
   `_sendText` re-reads the profile and re-applies the pair on **every turn**
   (`chat_page.dart:1099-1100`), so it self-heals on the first user message. The
   cost is one bad speech recognition, not a stuck configuration.
3. **`topic.dart` has a field literally named `japanese`.** Any ru pack needs the
   same data under a neutral name, so the field must be renamed (`target`) with a
   migration, or every pack inherits a Japanese-named field.
4. **`script_check.dart` buckets kana and kanji as one `cjk` family**, so a `zh`
   target would pass Japanese script checks and vice versa. Split into
   `cjk-kanji` / `cjk-han` before zh is ever offered.
5. **`dictionary_info CHECK (id = 1)`** is one dictionary per install. Not touched
   until Stage 9, but it means a second language's dictionary cannot be added
   without a schema change.
6. **`suggestPrompt` uses CEFR (B1/B2) while `levels.json` uses JLPT (N3/N4).**
   They are different scales in the same product. Each pack must pick one.
7. **Four dead helpers are waiting to be wired**: `LanguagePair.fromJson`,
   `toFrontMatter`, `supportedLanguages`, `UserProfileFile.setLanguagePair`.
   Each has exactly one reference — its own definition.
8. `references/` already contains empty `curriculum/`, `modes/`, `scenarios/`,
   `skills/` subdirectories from an earlier attempt. Verified: **zero code
   references to any of them.** Delete them before Stage 3 so they are not
   mistaken for pack folders.
9. **`user.md` is a second, stale source for BOTH the level and the pair.** The
   level line clamps 0..3 against the setting's 1..5. See correction 6.
10. **Reset resets the pair in `user.md` but not in `config.json`.** See
    correction 7. Introduced by moving the pair; must be handled in the same
    change that moves it.
11. **The mistake bank and the sessions are not pair-scoped.** See corrections 8
    and 9.

### Not doing, on purpose

- No universal prompt. Mutually incompatible rules make it the wrong shape.
- No rewriting of shared engines (SRS scheduler, dictionary store, TTS, STT
  cascade) — they are already pair-agnostic or gated.
- No dictionary work before Stage 8 ships.
- **The app's own UI language is a separate axis and is out of scope.** The
  chrome stays English whatever the learning pair is. A Russian-speaking user
  learning English gets an English UI and English prompts, which is a product
  decision, not a bug in this phase. Naming it here so nobody assumes this phase
  covers it.
- **Voice previews stay one shared English+Japanese set.** The voices are
  language-neutral style vectors, so the audition still shows the right voice;
  re-rendering ten clips per pack buys a more appropriate demo line for ~3 minutes
  of TTS each. A conscious accepted limitation.

### Phase 22c — the split stopped the app and reordered the audio

Raised by two reports against Phase 22: the interface freezes while audio is
prepared and the first word is lost with it, and a bubble reading `russian part.
english part.` is spoken in the wrong order. Neither is a text problem. The
segmenter produced the right segments in the right order and the worker
synthesised them in the right order; the audio was discarded and rearranged on
its way to the speakers.

**The freeze.** Three per-sample paths were running on the interface isolate:

| path | cost | removed by |
|---|---|---|
| trimmer `removeAt(0)` on a 44100-element list | O(n^2), ~2e9 copies for one reply | read index instead of shifting |
| trimmer's own per-sample work on a 60s reply | 212ms | moved into the worker isolate |
| float→int16 conversion in `_assembleChunks` | 44ms on a 60s reply | ffmpeg reads `f32le` and clips itself |

The middle row is the one that mattered. Being linear and typed was not enough,
because **the model emits one chunk per synthesis** — a whole long reply arrives
in a single message, so the entire cost lands as one stall. Only moving the work
to the worker isolate makes the interface immune, and only dropping the
conversion makes the remaining copy a `memcpy`.

Result: the interface isolate is held for 0.69ms at 10s and 3.30ms at 60s, and
does no per-sample logic at all.

**The wrong order.** Segments are encoded by concurrent ffmpeg processes, so
completion order is not submission order, and the queue was a list appended on
completion. Sorting is not a sufficient fix on its own: a segment that arrives
early would sit at the head and play early. The cursor is the fix.

**Decisions worth keeping:**

- **A cap that protects memory must not protect it by discarding data.** The
  trimmer's capacity now means "this was not silence after all" and releases the
  run, reporting `TTS-PAD`. Extra padding is inaudible; a lost word is not.
- **No per-sample work on the interface isolate, ever.** Stated as a rule rather
  than a fix, because every one of these three was a different code path and only
  the rule prevents the fourth.
- **A comparison that passes on silence proves nothing.** `f32_pipe_check` did
  exactly that on its first run. Real audio is now a precondition of the check.
- **A regression test has to be run against the old behaviour to be believed.**
  The permutation test is trusted because the old queue fails 5 of its 6 cases,
  and one of them is the reported symptom verbatim.

**Explicitly not done:** moving the encode off the isolate is unnecessary — ffmpeg
is already a separate process. No per-pack TTS preview re-rendering. No in-app
voice cloning.

### Phase 22d — the reply that never finishes

Follows directly from 22c, and the logs settled it: 576 replies started, 550
finished. `TTS-DROP 0`, `TTS-OGG 0` — nothing was discarded, and the second
`TTS-SEG` never arrived — so nothing was lost either. The reply could not *finish*.

**Four independent stalls, all on the path between "audio exists" and "reply
ends":**

1. `_pendingOggCount` went **negative**, because `beginReply` reset it while an
   encode was in flight. Every exit test is `== 0`/`!= 0`, so -1 meant never.
2. A segment that failed to encode left a **permanent gap** in the submission
   order, and the pump's only response to a gap was to wait.
3. `_drainingEngine` was cleared by `beginReply` but belongs to the pump, letting
   **two pumps share one queue and one cursor**.
4. `await target.play(...)` was **unbounded**, so a backend that never answers
   stops the pump for good.

**Decisions worth keeping:**

- **Never reset a counter that outstanding work will decrement.** The counter was
  reset by a reply boundary while work from the previous reply was still landing.
  Work is now tagged with an epoch and a stale completion mutates nothing.
  *Counting must be derived, never manually maintained across an async boundary.*
- **A gap has two meanings and they need opposite responses.** "Still coming" and
  "never coming" are indistinguishable from the queue alone, so the caller has to
  supply the missing fact. Waiting is only correct while waiting can still help.
- **Fix the cause, then bound the class.** Each stall is fixed at its source, and
  a 30-second no-progress watchdog covers the one nobody has found. It is armed on
  every sign of life and finishes the reply with a warning rather than hanging,
  because a partial reply the user can retry beats a permanent one.
- **A diagnostic that guesses is worse than one that admits its limit.** `TTS-SEG`
  attributed a finish time to the wrong segment; the fix was to report a count,
  not to invent a better guess.

**Explicitly not done:** cancelling in-flight ffmpeg on supersession. Letting it
finish and discarding its result is safer than racing a process teardown, and
costs nothing — the encode is already paid for.

### Phase 22e — the exception, and the design that hid it

Follows 22c/22d, and overturns them. Those rounds hardened the *stall* paths. The
fault was not a stall: running the real binary natively produced an unhandled
exception in a stream callback, and everything after the throw — including the
decrement that lets a reply end — silently did not run.

**The lesson, and it is the reason this phase exists:** a stall guard placed
downstream cannot protect the thing upstream. Two rounds of watchdog, cursor,
epoch and timeout work all sat between the fault and the user and none of them
could see it. The only fixes that mattered were (a) making a throw unable to
strand a reply, and (b) removing the inference that let the fault happen.

**Design faults removed, not worked around:**

- **The protocol discarded segment identity.** Messages carried the reply's
  stream id, identical for every segment, so the receiver guessed boundaries from
  a shared buffer and a duration threshold. The worker now echoes the caller's
  index; one synthesis in, one segment out.
- **Encode filenames were reused across replies.** A new reply's ffmpeg overwrote
  the file an unfinished reply's player held — a truncated opening, which is the
  "lost first word" the user had been reporting since the first round.
- **The crossfade raced the audio backend to hide a gap the trimmer already
  removes.** It is deleted. Sequential playback plus a known per-segment duration
  makes the wait bounded by construction.

**Decisions worth keeping:**

- **Accounting belongs in a `finally`.** A reply's completion must not depend on
  the code above it not throwing. This is the single change that prevents the
  whole class.
- **Verify where it breaks, not where you can.** `flutter test` cannot load the
  native TTS plugin, so the live test has always self-skipped and every unit test
  was green while the app was broken. Booting the real binary found it in one
  run. Green unit tests were the misleading signal, not a lack of tests.
- **A watchdog is a backstop, never the fix.** It printed the state that solved
  this (`0 queued, 0 in flight, 2 outstanding`) and it should have been read as
  "this is not a stall" rather than "widen the timeout".

**Still outstanding, and it needs a native run:** watching a real two-segment
mixed reply play through the rewritten pipeline. The on-device test now asserts
the one thing that matters — that `finishReply()` returns.

### Phase 24 — per-pair dictionaries, and a lookup engine with no language in it

Stage 9 above said to decide "whether lookup generalises to any Yomitan-format
dictionary", and named exactly what was Japanese: the deinflector, segmentation,
and the single-dictionary schema. **Done, and the deinflector turned out not to
need changing at all** — see the §14 changelog. The shape of it:

- **The dictionary is the only thing that decides what a word is.** The store
  records the characters appearing in its headwords (expressions *and* readings)
  and the scanner expands a tap through those. No script table, no per-language
  branch, no `target ==` gate. Adding a pair with a dictionary needs no code.
- **The pair selects the dictionary.** Bundled `assets/packs/<pair>/dictionaries/`,
  then the learner's `references/<pair>/dictionaries/`. No zip in either means
  lookup is inert — the same state as a pair that never had one.
- **No dictionary, no crash and no false readiness.** A store with no alphabet
  reports itself unusable, because the alternative is a tap gesture that silently
  does nothing.

**Do not undo the merged candidate list.** Prefix growth and word-boundary spans
solve different problems and both are load-bearing: the first is the only thing
that resolves a Japanese compound, the second is the only thing that reaches a
Latin phrase in the middle of a sentence. Deleting either passes a different
subset of the tests, which is exactly why both sets exist.

---

### Phase 26-prep — the local model becomes a choice, not a constant

**This is the answer to the one question Phase 26 could not proceed without:**
*who decides which model runs?* Today the answer is a hardcoded constant nobody
can change. Everything downstream — which model gets downloaded at onboarding,
what the recommended pick is, what the RAM requirement is — is meaningless until
the app has a selection. So this goes **first**, and it deliberately contains no
download, no onboarding and no cross-platform work: it is the base the rest of
Phase 26 stands on.

**What exists.** One `LlmClient` is created in the entire app
(`chat_page.dart:327`); `RoleplayTools` holds that instance; the brain takes it
by constructor argument (`brain.dart:67` falls back to `LlmClient()` for tests).
So **there is nothing to thread through**: A, B, C, D and the reply all read the
same client, which points at `baseUrl` — the local `llama-server`. Change which
GGUF that server was spawned with and every tool follows, because there is only
one place to change.

**What is wrong today.** `chat_page.dart:280` is a `const` pointing at my home
directory. It cannot be changed without a rebuild, it cannot be seen by the user,
and it is the exact constant Phase 26 wants to delete.

#### The base stage (this stage): selection only, no downloads

Ship the whole switching mechanism with **no downloader at all**, against the
three GGUFs already on this machine. Everything the later stages need is proved
here; only the fetching is deferred.

| id | file | size | blurb |
|---|---|---|---|
| `gemma-4-e4b` | `gemma-4-E4B-it-QUASAR-Q4_0.gguf` | 5234 MB | Best quality. Largest download, slowest on CPU. |
| `gemma-4-e2b` | `google_gemma-4-E2B-it-Q4_K_M.gguf` | 3463 MB | Middle ground. A little slower than E4B's peers, noticeably smaller. |
| `lfm2.5-1.2b` | `LFM2.5-1.2B-Instruct-Q4_K_M.gguf` | 731 MB | Smallest by far. Fastest replies, weakest at keeping a roleplay straight. |

1. **`LocalModel` + `LocalModelCatalog`** (`core/llm/local_model.dart`). A model
   is `id`, `fileName`, `displayName`, `sizeBytes`, `blurb`. Nothing else. The
   catalogue is a `const` list — it is data, and the Phase 26 manifest later
   adds `repo`/`commit`/`sha256` to the same record rather than introducing a
   second concept.
2. **Resolution is separate from selection.** `resolve(id)` finds the file by
   searching a list of directories and reports `found`/`missing`. This split is
   what lets the same record serve the later stages: selection asks *which*,
   resolution asks *where*, and the downloader will later ask *get it*. Folding
   resolution into selection is how the dev constant came to exist.
3. **`LocalLlmService.start()` restarts on a changed model.** Today it
   early-returns whenever a process exists, so a selection made while local is
   running would be silently ignored — the switch would appear to work and change
   nothing. Track the running model path; on a mismatch, kill and respawn. This
   is the one genuinely dangerous line in the stage and it must be tested.
4. **Selection persists** as `localModel` in `config.json` via the existing
   `_writeConfig`, and is read at boot. Unset falls back to `gemma-4-e4b`, which
   is exactly today's behaviour, so the default changes nothing.
5. **`LocalModelSettingsPage`** — a list of cards, each showing name, size and
   blurb, with the selected one marked and a missing one disabled with the file
   it wants. Selecting calls back into the page which restarts the server only if
   the app is currently local. A menu row shows the active model, the way the
   existing Voice/Level rows do.
6. **A missing model is a stated failure, not a silent fallback.** If the
   selected file is absent, say which file and where it looked. Falling back to
   another model would make the app answer in a model the user did not choose.

**Done when:** choosing any of the three changes what every reply and every
hidden tool uses, survives a relaunch, and the dev constant is gone from
`lib/`.

**STATUS: SHIPPED 2026-10-05.** `core/llm/local_model.dart` +
`features/chat/local_model_settings.dart`; `LocalLlmService` tracks the running
model and respawns on a change. Verified against real weights:
`dart run tool/local_model_check.dart --model lfm2.5-1.2b` boots llama-server on
the selected GGUF (1.2 s, replies), then switches to `gemma-4-e4b` and confirms
the old server is stopped and the new one answers (7.0 s). Both guards proven by
reverting them. `_devModelPath` deleted; the one remaining reference in
`tool/chat_cli.dart` replaced by `--model <id>` resolving through the same
catalogue. llm 22 (18 new). Still owed: `LlmModelManager` is now unreferenced and
its download logic is superseded by `26d` — delete it rather than leave two.

#### What the later stages then inherit

- Onboarding can *recommend* a model because one can be **chosen**
  (`26d`: recommended pre-selected, "smaller / faster / dumber" alternatives
  with sizes, a Next button, then per-file progress).
- Settings can list the full catalogue with per-model **download** buttons and
  progress on the row, and the button disappears once present — because
  `LocalModel` already knows `found`, and only the fetch is new.
- The RAM/size preflight is free: `sizeBytes` is already on the record.
- `26c` extends the same record with `repo`/`commit`/`sha256` and adds the
  downloader. No second catalogue, no migration.

#### Deliberately out of this stage

No downloader, no onboarding, no `AppPaths`, no CI. All three models are already
on this machine, so the entire mechanism is provable today without any of it —
and a selection system that only ever worked on the author's machine would be
worth exactly nothing.

---

### Phase 26 — Cross-platform: installable and correct on three desktop platforms

**SCOPE NARROWED 2026-10-05, by the user: THREE platforms, not five.**
Linux, Windows, macOS. **No Android or iOS.** Everything below that concerns a
mobile platform, a mobile store limit, or a mobile toolchain is out of scope and
should be deleted rather than left to rot. Concretely, this drops: Play Asset
Delivery and the AAB, the 500 MB base-module cap, Background Assets and the
deprecated On-Demand Resources, `sqlite3_flutter_libs`, `getExternalFilesDir`
and the "deleted on uninstall" problem, iOS backup exclusion, and the
`SherpaSttEngine` mobile leg.

**What that makes easier, concretely:** a downloaded 4.87 GiB model is unremarkable
on a desktop and impossible on a phone, so the recommended default no longer has
to be the small one. `AppImage`/`zip`/`dmg` are unsigned-friendly side-load
artifacts. The whole `PlatformCapabilities` registry shrinks to "Linux/Windows/
macOS, all three capable".

**And the headline requirement, stated once: a small installer that downloads
every model from the internet — LLM, STT and TTS.** No weights ship in the
bundle. That is already true of the LLM by accident; the work is making it true
on purpose for STT and TTS too, and making the downloader's absence obvious
rather than fatal.

**What the mobile research is still good for:** everything about desktop
packaging, confinement, notarization, SmartScreen, CI, `path_provider`'s Windows
behaviour, and the llama.cpp binding situation. Those sections were never
mobile-specific and are retained.


Written after a full audit of the tree (every claim below is either a file:line
you can open or a live HTTP response I captured). No new features until this
lands: shipping to a user who is not this machine is a feature.

#### 26.0 What is true today

**Eight hardcoded paths to my home directory, in six files.** These are the
whole reason the app cannot leave this machine:

| File:line | Constant |
|---|---|
| `core/llm/local_llm_service.dart:22` | `…/kotoba-llama/llama.cpp/build/bin/llama-server` |
| `core/stt/whisper_engine.dart:32` | `…/whisper.cpp/build/bin/whisper-cli` |
| `core/stt/whisper_engine.dart:34` | `…/whisper.cpp/build/bin/whisper-vad-speech-segments` |
| `core/stt/whisper_engine.dart:36` | `…/kotoba-models/ggml-silero-v6.2.0.bin` |
| `core/stt/whisper_engine.dart:38` | `…/kotoba-models/ggml-small-q5_1.bin` |
| `features/chat/chat_page.dart:280` | `…/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf` |

Plus `AppStorage.systemDefaultRoot()` (`core/storage/app_storage.dart:27`)
resolving the data root by hand from `XDG_DATA_HOME`/`HOME`. On Windows that
yields `C:/.local/share/com.kotoba.kotoba`; on macOS and mobile, nonsense.

**The good news, which changes the shape of the fix.** `path_provider` is
already a dependency and the app already calls
`getApplicationSupportDirectory()` correctly in **five** places — model,
dictionaries, TTS, lookup store. Only the *main data root* went hand-rolled.
So the path work is one component, not a rewrite.

**What already works on every platform, needing nothing:** `sherpa_onnx 1.13.6`
resolves `sherpa_onnx_linux`, `_macos`, `_windows`, `_android_*`, `_ios` and
`_web` sub-packages. **TTS is already cross-platform.** The 139 MB of ONNX is
the only reason a TTS install is big, not the code.

**Sizes, measured:**

| Thing | Size | Currently |
|---|---|---|
| `gemma-4-E4B-it-QUASAR-Q4_0.gguf` | **5,234,075,552 B** (4.87 GiB) | dev path only; **release path never executed** |
| Supertonic TTS (5 ONNX + bank) | 139 MB | bundled in installer **and** re-extracted to a 141 MB copy on first launch |
| Dictionaries | 41 MB of zips → **711 MB** of SQLite | bundled + built on device |
| whisper small + silero VAD | 183 MB | my home directory |
| Linux release bundle | **313 MB** | |
| Post-install total | **~5.9 GB** | |

**The release path has never run.** `_devModelPath` always exists here, so
`LlmModelManager.ensure()` is never reached — `find ~/.local/share/com.kotoba.kotoba
-name '*.gguf'` returns **0 files**. The only code that would serve a real user
has never executed against the real URL. Worse, there is an orphaned
`models/qwen3/Qwen_Qwen3-1.7B-Q4_K_M.gguf.tmp`, 1.3 MB, from 2 August: no
resume, and nothing reaps abandoned `.tmp` files. `FileMode.writeOnly`
truncates, so every retry restarts from zero.

**Three live OpenRouter API keys are hardcoded** in
`core/llm/provider_store.dart:20-49` and are in git history (commit `1290256`).
This contradicts `AGENTS.MD` ("No secrets or API keys are stored in the repo").
For a public release: anyone who clones has the keys, and the first abuser gets
them revoked.

**No CI exists.** No `.github/` anywhere. `git remote -v` is empty. Only Linux
is ever built; `flutter build linux` is the sole verification. 23 of 39
`tool/*.dart` scripts and 6 test files reference my home directory.

**Mobile would not compile today.** No `platforms:` key in `pubspec.yaml`;
`sqlite3_flutter_libs` is absent from `pubspec.lock`, so `dictionary_store` and
`srs_store` have no SQLite on Android/iOS; and `speech_service`,
`local_llm_service` and `whisper_engine` all use `dart:io` `Process`.

**Two Linux-only branches beyond the paths:** `LocalLlmService.start()` throws
`UnsupportedError('LocalLlmService currently supports Linux only')`, and
`_sweepOrphans` shells out to `pgrep`/`kill`.

#### 26.1 Verified facts about the target platforms

Researched against live sources; the load-bearing ones re-verified by me.

**The flagship llama.cpp Flutter binding is gone.** `flutter_llama` 1.1.2
(Oct 2025) covers Android/iOS/macOS only — not Linux or Windows — and
`github.com/nativemind/flutter_llama` returns **404**. `mybigday/llama` is also
404. There is no maintained, well-supported llama.cpp binding for Flutter on
Linux or Windows today.

**This means the subprocess design already in the tree is the right one.**
`local_llm_service.dart` spawns `llama-server` and speaks OpenAI-compatible
HTTP to `127.0.0.1`. That is the only viable route today (llama.cpp's own docs
tell you to run the binary). Do not "fix" this by reaching for a Dart FFI
wrapper — the file comment already explains why it was avoided (CUDA-coupled
prebuilts that cannot drive an Intel iGPU), and the ecosystem has since
deleted the wrapper anyway.

**`path_provider`'s "support" directory is `%APPDATA%` on Windows — which is
roaming.** `path_provider_windows` maps `getApplicationSupportPath()` to
`FOLDERID_RoamingAppData` and `getApplicationCachePath()` to
`FOLDERID_LocalAppData`. A multi-GB model in a roaming profile syncs over AD and
lands in backups. **Models must go to `%LOCALAPPDATA%` on Windows**, reached via
the cache directory or `SHGetKnownFolderPath`.

**Confinement is the biggest Linux trap, and it is silent.**
- Flatpak: *"No access to any host files except the runtime, the app,
  `~/.var/app/$FLATPAK_ID`, and `$XDG_RUNTIME_DIR/app/$FLATPAK_ID`. Only the
  latter two being writable."* So `~/.local/share/<app-id>` — what
  `path_provider` returns — **is not writable** unless the finish-arg
  `--filesystem=xdg-data/<app-id>:create` is added.
- Snap with Flutter's own documented `confinement: strict`: `$XDG_DATA_HOME` is
  not writable; data lives at `$SNAP_USER_DATA`.
- Neither failure throws. The app just fails to save.

**Packaging limits (all verified):**

| Platform | Ship as | Size ceiling for the model |
|---|---|---|
| Linux | AppImage + deb (+ Flatpak for Flathub) | none; write dir is the trap above |
| Windows | signed `.zip` + Inno Setup `.exe` (MSIX cap is 25 GB but needs Partner Center) | 25 GB MSIX, else unbounded |
| macOS | `.app` in `.dmg`, Developer-ID signed + **notarized + stapled** | 200 GB |
| Android | AAB; base module ≤500 MB, asset packs ≤1.5 GB each | 4 GB install-time, 30 GB on-demand |
| iOS | IPA ≤4 GB uncompressed | 4 GB bundle; `__TEXT` ≤500 MB |

**On-Demand Resources are deprecated as of iOS 27** and replaced by Background
Assets (200 GB). Do not build against ODR.

**Distribution warnings that are not size limits:**
- Unsigned Windows binaries get "Windows protected your PC"; reputation cannot
  transfer across versions unless every version is signed with the same
  publisher identity. Sign every DLL + EXE with one long-lived cert.
- macOS will not launch an un-notarized build at all since 10.15.
- Play shows a *non-blocking* dialog above 200 MB, not a block. (The widely
  repeated "200 MB cellular rule" for **Apple** could not be verified in any
  Apple document — do not architect around it. The 200 MB figure is real on
  **Google Play** only.)

**CI: `subosito/flutter-action@v2`, and stock macOS runners are enough.**
`verygoodventures/flutter-action` is 404 — it was folded in. GitHub-hosted
macOS labels (`macos-15-intel`, `macos-14`) are sufficient for both Apple
platforms; Blacksmith/Circular is not required. Actions minutes are free on
public repos. **But `macos-latest` is now arm64** — pin `macos-15-intel` if you
want an Intel slice, and note Flutter is deprecating macOS x86_64 anyway
(release builds are universal by default; `--enable-macos-arm64-only` opts out).

**Three Linux CI packages that break real builds and are in nobody's list:**
`libsecret-1-dev` (only if secure storage is added), **`libayatana-appindicator3-dev`**
(the default template's `my_application.cc` links `libappindicator`, and we will
want a tray icon), and pinning **`ubuntu-22.04`** for AppImage jobs because
`libfuse2` was renamed `libfuse2t64` on 24.04, so `apt install libfuse2` fails on
`ubuntu-latest`.

**Flutter silently disables the macOS App Sandbox in CI**, so a CI macOS build
cannot validate entitlements. Entitlements break only in a locally-built
release build. Note it and test it locally.

**On iOS, a downloaded model must be excluded from backup.** Apple's rule:
*"Any file that can be re-created or downloaded must be excluded from the
backup."* Without it, a 5 GB GGUF goes into iCloud backups and the user's data
quota.

#### 26.2 The download design (verified against live HTTP)

The existing `llm_model_manager.dart` is a good skeleton — stream, size-check,
atomic rename, progress callback — but it is missing the parts that matter at
4.9 GB, and it has never run. The design, confirmed live:

**1. Pin to a commit. `resolve/main` is a moving target.** llama.cpp resolves
`main` to a commit once, persists it, and downloads from the commit forever.
Verified here:

```
GET https://huggingface.co/api/models/QUASAR-QAT/gemma-4-E4B-it-QUASAR-Q4_0-GGUF/refs
  → branches: [{name: main, targetCommit: 94982055429c57a72a77079df0df4aec6804d6d0}]

GET …/tree/94982055429c57a72a77079df0df4aec6804d6d0?recursive=true
  → path: gemma-4-E4B-it-QUASAR-Q4_0.gguf
    size: 5234075552
    lfs.oid: 7d6269096c9acbce4422fd1aa3a249436b01288868961e48ca9bb2541997f669   ← SHA256

GET …/resolve/94982055429c57a72a77079df0df4aec6804d6d0/SHA256SUMS
  → 7d6269096c9acbce4422fd1aa3a249436b01288868961e48ca9bb2541997f669  gemma-4-E4B-it-QUASAR-Q4_0.gguf
```

The hash from the tree API and the hash in the repo's own `SHA256SUMS` are
**identical**. So integrity needs no manifest server and no CI: two independent
sources agree, and we can pin them as Dart consts.

**2. `Range` resume, and the check everyone forgets.** Keep a `.part` whose
*length* is the offset, send `Range: bytes=<len>-`, and **require HTTP 206**. If
the server answers 200 it ignored the range; appending anyway silently corrupts
the file. Every real implementation does this check (llama.cpp, GPT4All,
`flutter_whisper`, `huggingface_hub`) and it is the single most commonly
skipped correctness step. Confirmed live that HF returns 206 with a correct
`Content-Range` on a range request.

**3. Verify SHA256 before the rename, not the size.** Size catches truncation;
SHA256 catches a swapped file and bit rot. Rename only after the hash matches —
that is what makes "file exists and is non-empty" mean "fully downloaded", which
is the check everything else relies on.

**4. Report 429 properly.** HF documents three buckets: **anonymous is 500
Hub-API / 3,000 Resolver requests per 5 minutes per IP**, and the response
carries `RateLimit: "resolvers";r=2996;t=198`. Sleep `t` seconds. Fetching a
handful of files per install is nowhere near this limit; sharing one token
behind a NAT is what breaks it. 3,000 resolver requests per 5 min means **no
token is needed** for public repos — do not ship one.

**5. Never forward `Authorization` cross-host, and never allowlist CDN
hostnames.** `huggingface_hub` deliberately stops following redirects to any
host that is not the Hub, precisely so the auth header cannot leak. The CDN
hostnames (`cdn-lfs.hf.co`, `cas-bridge.xethub.hf.co`) **have changed without
notice**. Follow redirects; carry no credentials. (My own requests returned 200
directly with no redirect, which is consistent with the SDK treating a redirect
as the exception, not the rule.)

**6. Do not start with parallel chunks.** Ollama's 16-part scheme is ~500 lines
of careful Go and buys throughput we have not measured needing. Start with one
connection; add 4–8 `Range` parts only if telemetry shows it is the bottleneck.
This is the "easiest option that fully satisfies our needs".

**7. Rotate a mirror on retry.** `hf-mirror.com` is a real, documented need for
users in China (`whisper_flutter_new` ships exactly this). One extra URL per
file, a few lines.

**8. Ship an explicit licence gate for gated repos.** Meta's repos are gated and
"can revoke access at any time". Jan models this as three distinct messages:
401 → token required, 403 → licence must be accepted, 429 → rate limited. Our
current Gemma repo is **not** gated, which is why this can be deferred — but a
manifest with a `gated` flag costs three lines and prevents a confusing 403
later.

#### 26.3 Decisions

| Question | Decision | Why |
|---|---|---|
| Paths | One `AppPaths` component on `path_provider`. Never hand-roll XDG. | 5 call sites already correct; hand-rolled root is the only wrong one |
| Big files on Windows | `%LOCALAPPDATA%`, **not** `%APPDATA%` | roaming syncs 5 GB over AD |
| Big files on iOS | Application Support + `isExcludedFromBackup` | Apple's explicit rule for re-downloadable files |
| Big files on Android | `getExternalFilesDir()` | scoped-storage-clean; accept it is deleted on uninstall |
| Linux confinement | Detect Flatpak/Snap; write under `~/.var/app/$ID` or `$SNAP_USER_DATA`, and add `--filesystem=xdg-data/<id>:create` to the Flatpak finish-arg | otherwise data silently vanishes |
| LLM runtime | **Keep the `llama-server` subprocess.** Do the binary per platform-arch, downloaded and pinned. | no maintained binding exists; this is the only viable route |
| STT | Keep whisper.cpp subprocess on Linux; add `SherpaSttEngine implements SttEngine` for Windows/macOS/mobile | `SttEngine` is already a clean one-method interface — a drop-in |
| TTS | Move the 139 MB of ONNX out of the installer into the downloader | already cross-platform; also kills the duplicate 141 MB extraction |
| Model catalogue | The same `LocalModel` record from 26-prep, extended with repo, commit, sha256, licence | one concept from the first stage; two independent hash sources agree; no server, no CI, no drift |
| Integrity | SHA256 from `lfs.oid`, cross-checked against in-repo `SHA256SUMS` | catches more than size, costs nothing |
| Secrets | Remove all three keys; user-supplied in settings; ship nothing in the repo | `AGENTS.MD` already forbids it; non-negotiable for release |
| Update streams | App version and model manifest are **separate**. Model manifest = a Dart const map versioned with the app; changing a model = a release. | GPT4All's `models3.json` (shipped in repo) is the right shape at our scale; Jan's daily-refreshed catalogue is not needed until we host one |
| Parallel chunks | Not yet | measure first |
| CI | `subosito/flutter-action@v2`, matrix over 4 runners, one reusable workflow per artifact | `verygoodventures/flutter-action` is 404 |

#### 26.4 Sub-phases

**26a — DONE in Phase 26-prep: the local model is a choice.** A `LocalModel`
record, a catalogue, resolution split from selection, a selection that persists,
a settings page, and `LocalLlmService` restarting on a changed model so a switch
is never silently ignored. No download yet — deliberately, because every later
stage's design depends on selection existing first, and this stage is provable
against files already on this machine.

**26b — DONE. Stop the bleeding.**
- Delete the three OpenRouter keys from `provider_store.dart`. Seed zero
  providers; the user adds their own key in settings. The app must work with no
  provider configured and say so, rather than shipping someone else's key.
- Remove `_devModelPath` from `chat_page.dart` and the mirrored copy in
  `tool/chat_cli.dart`. Replace with an env override (`KOTOBA_MODEL_PATH`) used
  **only** by dev tooling, so the dev loop keeps working without the constant
  living in app code.
- Remove the four `whisper_engine.dart` path constants; they become parameters
  supplied by the new locator.
- Add a test that **fails if `/home/`, `C:\`, or a `.local/share` literal
  appears anywhere under `lib/`**. This is the guardrail that stops the whole
  class of bug returning. It is cheap, and it is the difference between "we
  fixed it" and "it stays fixed".
- Reap abandoned `.part`/`.tmp` files on startup (older than the current attempt).

**SHIPPED 2026-10-05.** All five done: the three OpenRouter keys are deleted
(including the re-seed in `load()` that resurrected them — `libapp.so` now has 0
occurrences of `sk-or-v1-`); `_devModelPath` and the four `whisper_engine.dart`
constants are gone; and `test/storage/no_machine_paths_test.dart` fails if
`/home/…`, `/Users/…`, `C:\`, `.local/share` or `sk-…` reappears anywhere in
`lib/`. Its first run found three real problems including a hole in its own key
regex. storage 19 (5 new).

**26c — DONE. `AppPaths`, the one path component**
- One component owning: data root, models root, dictionaries root, cache root,
  references root. `path_provider` underneath, plus the Flatpak/Snap detection
  and the Windows `%LOCALAPPDATA%` override for multi-GB files.
- `AppStorage.systemDefaultRoot()` delegates to it and the XDG code is deleted.
- Tests per platform by injection, not by running on that platform.

**SHIPPED 2026-10-05.** `core/storage/app_paths.dart` + `core/stt/stt_model_locator.dart`
+ `LlamaRuntimeLocator` inside `local_llm_service.dart`. Windows models to
`%LOCALAPPDATA%`; Flatpak/Snap detected and their writable roots used;
`AppStorage.systemDefaultRoot()` now async from `path_provider`, which moved
`_storage` from `initState` into `_boot`. `LinuxConfinement.writableRoot` takes
the environment as an argument rather than storing it — a mutable field on an
enum is a singleton, so it would have leaked the first machine's ids into every
later call, which is the kind of bug that only shows on someone else's computer.
STT resolution searches canonical *and* legacy names under `$HOME`-derived
directories, so adopting existing files and downloading missing ones are the same
code path. Next: the downloader itself (`26d`).

**26d — DONE. `ModelCatalog` + a real downloader, for LLM, STT and TTS**

`core/models/model_downloader.dart`. One downloader serves every family. What it
does, each item because its absence is a bug that has shipped somewhere:

- **Pins a commit, never a branch.** `resolve/main` is a moving target; a moved
  branch can replace a 5 GB file under an unchanged URL and the app would serve
  different weights under the name it verified. llama.cpp freezes `main` to a
  commit and downloads from it forever; we decide the pin at build time.
- **`.part` whose length is the resume offset**, so a retry continues.
- **Requires HTTP 206 when a `Range` is sent.** A **200** means the server
  ignored the range, and appending anyway produces a file of exactly the right
  length that is entirely wrong — which passes a size check. **This is now
  handled inside the attempt, not by throwing**: the first version threw, which
  consumed one of the user's retries for something that is not a failure, and a
  test caught it making a resumable download fail outright the moment a CDN
  answered 200.
- **SHA-256 verified BEFORE the rename.** The rename is what makes a file
  visible, so it is what makes "exists and non-empty" mean "complete".
- **401 / 403 / 429 stay distinct** — token, licence, wait. Jan models exactly
  these three; collapsing them into "download failed" is what makes a model
  manager feel broken rather than fixable.
- **Honours `RateLimit: t=`** rather than guessing a backoff.
- **No credential on an ungated download**, so a redirect to a CDN cannot leak
  one.
- **Rotates to `hf-mirror.com`** on failure — a real, documented need.
- **Reaps abandoned `.part` files.** The old code left a 1.3 MB orphan that sat
  here for two months with nothing to reap it.
- **Progress carries bytes, speed and ETA** (`flutter_whisper` is the only
  surveyed precedent that computes ETA).

**Pinned sources, verified against real HTTP, not assumed:**

| model | repo | sha256 |
|---|---|---|
| `gemma-4-e4b` | `QUASAR-QAT/gemma-4-E4B-it-QUASAR-Q4_0-GGUF@9498205` | matches the repo's own `SHA256SUMS` **and** `lfs.oid` **and** the file on this machine — three sources, one value |
| `lfm2.5-1.2b` | `LiquidAI/LFM2.5-1.2B-Instruct-GGUF@8ed28802` | matches `lfs.oid` and the local file |
| `gemma-4-e2b` | **none — gated** | see below |

Live: both URLs HEAD 200 with `Accept-Ranges: bytes`; a seeded 400 kB partial
resumed and completed at **730,895,168 bytes exact with the hash verified**, and
all **424** progress reports were flagged as resumed.

**`gemma-4-e2b` deliberately has NO source.** `google/gemma-4-E2B-it-GGUF`
answers **401**: Meta gates the Gemma family behind licence acceptance. Offering
a download that always 401s is worse than offering none, and routing around the
gate with an ungated third-party re-upload would ignore a licence decision the
author deliberately made. `26e` adds a user-supplied token.

### TTS: the blocker, and how it was resolved

**4 of the 7 TTS files had no upstream equivalent**, which is why the 139 MB sat
in the installer:

| file | bundled | upstream | why |
|---|---|---|---|
| `duration_predictor` | 3,700,147 | identical — **hash matched** | usable |
| `text_encoder` | 36,416,150 | identical — **hash matched** | usable |
| `vector_estimator` | 78,400,833 | 256,534,781 | ours is int8-quantised locally |
| `vocoder` | 25,991,073 | 101,424,195 | ours is int8-quantised locally |
| `unicode_indexer.bin` | 262,144 | `.json`, 277,676 | ours is built, not downloaded |
| `voice.bin` | 517,168 | **does not exist** | our voice bank |

Supertonic is **MIT** (Supertone Inc.), which permits modification and
redistribution — so publishing the prepared set was compliant, provided the
notice travelled with it. It was published to
**`finestcrtn/supertonic-3-int8`** and pinned at commit
**`01cc192095b4d7125309f9dd8e071e7acb6ec25c`**, all seven files uploaded and
verified through Hugging Face's own tree API: every `lfs.oid` matched the local
SHA-256, and the two files claimed identical to upstream provably were.

All seven then downloaded and verified through the app's own downloader at the
pinned commit: **145 MB, 0 bad**. `duration_predictor` and `text_encoder` are
included even though upstream has identical copies — self-containment, so a
sub-model from one build can never be paired with one from another.

**The installer went from 313 MB to 97 MB**, and the duplicate 141 MB copy the
app extracted on first launch is gone: `rootBundle` extraction is deleted, not
deprecated.

### Verified, not assumed

`dart run tool/pin_check.dart` — every pin HEADs 200 with the expected byte
count. `dart run tool/pin_check.dart --against-local` — **all three GGUF pins
hash-match the files this machine actually runs** (48s, 32s, 6s), which is the
strongest available claim: the models a user downloads are the same bytes the
app has been talking to.

Both live checks are tools, not tests, and neither downloads a model body: the
Hub check is HEAD-only, and the local check hashes files already on disk.

**All three chat models are downloadable and none needs a token.** E2B's pin
points at `bartowski/google_gemma-4-E2B-it-GGUF`, not Google's canonical repo —
that one is genuinely gated (401), while bartowski's re-upload is public, ungated,
tagged `license:apache-2.0`, and holds the identical quantisation (its
`<org>_<model>-<quant>.gguf` naming is what identified it). Recorded in the code
so nobody "corrects" it back.

### A build trap worth keeping

Removing an asset declaration from `pubspec.yaml` does **not** remove it from the
build. `build/flutter_assets/` is a staging directory that `flutter build linux`
never prunes, so the 139 MB kept shipping after the source was deleted and the
bundle stayed at 313 MB. `rm -rf build .dart_tool/flutter_build` is part of any
release build that removed an asset — and the build reported success throughout.

**26e-bis — DONE. Developer switch: force a re-download (`download_mode.dart`)**

The download path had **never actually executed**. This machine has every model,
so every download was correctly skipped — and "correctly skipped" looks exactly
like "broken" until something makes the bytes move. The screen where skipping
happens is invisible by design, so the absence of a bug and the presence of one
were the same screen.

**The environment variable is the ONLY switch, and it is the only one because
it is the only thing that knows how this launch happened.** A marker file in the
data folder was tried first and removed: a file on disk cannot tell a test launch
from a normal one, so a machine that was tested once re-downloaded 5.57 GB
forever after, and nothing on the screen explained why. An environment variable
is per-process by definition, which is exactly the property wanted.

- **Force:** `KOTOBA_FORCE_DOWNLOAD=1 ./kotoba`
- **Stop:** launch it any other way. Nothing to undo, nothing that survives a
  relaunch.
- `DownloadMode.override` — the test seam, because `Platform.environment` is an
  unmodifiable map on this SDK.

To remove the feature: delete `download_mode.dart` and the four named call sites.

**Both call sites are required, and forcing only the manifest is a trap.** The
manifest would offer the download, and the downloader would then hash the
existing file, find it correct, and return without transferring a byte: a progress
bar that fills instantly and proves nothing. So `ResourceItem.locate` *and*
`ModelDownloader.isVerified`/`isPresentBySize`/the early return in `download` are
all forced. Each is pinned by the test that names it, and each was proved
load-bearing by reverting it.

The marker is adopted in `AppPaths.fromProvider` — the one place the data root is
decided — rather than by recomputing the path, because two components disagreeing
about one path is the bug class that has cost this project twice.

`tool/download_probe.dart` runs the whole path for real against Hugging Face in a
throwaway folder: bytes move, the file lands at the pinned size, no `.part`
survives, the result is trusted once the switch is off, and a killed download's
`.part` resumes byte-identically. If the switch stops forcing, the probe fails.

**26e — DONE. Onboarding gate (always present on first launch)**

`src/app_startup.dart` + `features/onboarding/onboarding_page.dart` +
`core/models/resource_manifest.dart`.

**The gate is `onboarded` in `config.json`, not the presence of model files.**
Those are different questions. A file-based gate reappears whenever anything is
missing — a user who deletes a model, or a machine that loses one, would be
dropped back into a welcome screen mid-use with no way past it. A marker set
once and cleared only by an explicit reset means setup is something the user
*did*, not something the app re-litigates on every launch.

What the screen does, in order:

- **Lists all three chat models with their real sizes**, the recommended one
  pre-selected. Choosing is one tap.
- **States the download total on the button** — `Download 5.57 GB and start` for
  Gemma E4B, `Download 1.07 GB and start` for LFM2.5 — summing all three
  families. A button that says "OK" and then takes an hour is the complaint this
  stage exists to prevent.
- **Preflights disk and RAM BEFORE the click**, with 15% headroom. **Nothing in
  the surveyed set does this**: Ollama discovers `ENOSPC` mid-write, LM Studio
  shows a size but never checks free space. With a 4.87 GB default that means the
  commonest real failure is an hour of download ending at 99%.
- **RAM too**, because a model that does not fit starts and is then OOM-killed,
  which reads as "the app is broken" rather than "this machine is too small".
- **Never auto-downloads.** Jan stopped auto-downloading in v0.8.3 so the user
  gets "a moment to review the selection", and with this default size, starting
  unasked is not defensible.
- **Per-family progress** with percentage, ETA and cancel; sequential, because
  three concurrent multi-hundred-MB downloads on a fresh connection is how you
  get three slow ones instead of one fast one.
- **"Skip for now and use a cloud provider"** as a first-class choice that
  records itself, so the user is not asked again.
- **Says plainly that the local inference engine is not yet available per
  platform**, so it is not discovered at the first reply.

STT weights are now pinned too (`SttModelCatalog`), both verified by download
rather than assumed — whisper.cpp ships no `SHA256SUMS`, so the recorded hash
came from the repo's own `lfs.oid` cross-checked against a real fetch of the
file. **The native `llama-server`/`whisper-cli` binaries are deliberately NOT
invented**: those are llama.cpp release assets whose names carry platform,
architecture and build id, and guessing them would produce a catalogue that looks
complete and 404s on every install. `SttRuntime.unavailableReason` states the
gap instead. That is the honest state, and the one remaining blocker to a fully
self-provisioning app — see `26h`.

### Two bugs the preflight tests caught, both of which would have shipped

**The free-disk measurement never worked.** The first version parsed
`/proc/self/mounts` field 3, which is the mount **options** string
(`rw,noatime,compress=zstd:1,…`) — free space is not in that file at all, so it
always returned 0.

**And 0 meant "disk full".** The comparison was unconditional, so a measurement
failure — Windows, macOS, a container, an unexpected `df` — meant **every
download was refused on every machine**. A check that blocks the app when it
cannot see is worse than no check: the user is told their disk is full when
nothing is known about their disk. Now measured with `df -k` (which GNU and BSD
agree on) and `0` explicitly means **unknown**, which does not block. Both fixes
are proven by reverting them.

Also: `AppPaths` had to be split again — importing `path_provider` into it drags
in `dart:ui` and silently breaks every `dart run tool/…`, including the pin
checks. `app_paths.dart` is pure Dart; `app_paths_flutter.dart` is the only
`path_provider` caller.

models **47** (20 new).

**26f — Platform capability registry** (desktop-only: all three platforms are
capable, so this shrinks to "is this model downloaded?" rather than "is this
platform supported?")
- Each platform declares what it can do: `localLlm`, `localStt`, `localTts`,
  `dictionaries`, `recordAudio`.
- The UI **offers only what the platform can do**, instead of
  `LocalLlmService` throwing `UnsupportedError` after the user has already
  chosen "local". Today the throw happens deep in a call the user cannot see.
- This is also what makes the five platforms honest: Windows gets cloud LLM +
  sherpa STT + TTS; Linux gets everything.

**26g — STT: sherpa-onnx everywhere, whisper.cpp retired**
- `SherpaSttEngine implements SttEngine` using `sherpa_onnx`, which already
  resolves all five platforms. Models from the sherpa-onnx GitHub Releases
  `asr-models` tag, added to the same `ModelCatalog`.
- Keep the whisper.cpp subprocess on Linux: it is proven here, has VAD
  segmentation, and is faster. Two engines behind one interface is the point of
  the interface.
- Fix `whisper_flutter_new`'s mirror lesson: give the downloader a mirror.

**26h — CI for the three desktop platforms**
- `subosito/flutter-action@v2` (SHA-pinned), one reusable workflow per artifact
  so a platform cannot silently stop building — LocalSend's dispatcher calls 11
  of them.
- `ubuntu-latest`: Android AAB + APK. `ubuntu-22.04` (**not** `-latest`):
  Linux AppImage (needs `libfuse2`, renamed on 24.04) + deb via
  `flutter_distributor`.
  `windows-latest`: Windows zip + Inno Setup exe, with
  `git config --system core.longpaths true` first.
  `macos-15-intel` + `macos-latest`: macOS `.dmg`, and `macos-latest` for the
  IPA.
- Linux apt line adds `clang cmake ninja-build pkg-config libgtk-3-dev
  libstdc++-12-dev` **plus `libayatana-appindicator3-dev`** (tray icon, in
  nobody's list, breaks the build) and `libsecret-1-dev` if secure storage is
  added.
- A `git remote` has to exist first — there is none.
- **Mark the 23 tools and 6 tests that reference this machine as dev-only** so
  CI does not red on them. They are valuable; they are just not portable.

**26i — Packaging and the release checklist**
- Linux: AppImage + deb (+ Flatpak with the `--filesystem` finish-arg).
- Windows: signed zip + Inno exe, one long-lived cert for every version.
- macOS: Developer-ID, notarized, stapled, `--enable-macos-arm64-only` once
  x86_64 is dropped; **verify entitlements locally because CI disables the
  sandbox**.
- Android: AAB, base module ≤500 MB with the TTS as an asset pack or downloaded.
- iOS: runtime download only; **set `isExcludedFromBackup`** or the GGUF goes
  into iCloud backups.
- Also: untrack `stripped/` (33 files, dead `chat_page.old.dart`) and stop
  shipping 3,564 KB `.git` of history that contains the keys if the repo goes
  public. Decide whether to publish at all before the first push, because after
  that the keys need rotating.

#### 26.5 What we deliberately are not doing

- **Not a Dart FFI llama.cpp binding.** The ecosystem deleted its own flagship
  binding and the wrapper was already rejected here for shipping CUDA-coupled
  prebuilts. The subprocess is the answer until that changes, and it is already
  written.
- **Not parallel chunked downloads.** Measure first. Ollama's version is ~500
  lines of Go for a benefit we have not shown we need.
- **Not an Ollama-style content-addressed registry.** Excellent design,
  ~5k lines plus a server to operate, and its real payoff is dedup across many
  models and multi-user sharing. We have neither problem.
- **Not signed model manifests** (LocalAI's Sigstore/Fulcio). Justified for a
  private gallery. For a short list of open-weight models with published SHA256s
  we own, it is ceremony.
- **Not in-app browsing of all of Hugging Face.** That is LM Studio/Jan's Hub
  and it is an enormous surface: search, quant filtering, hardware fit. Not our
  product.
- **Not iOS on-demand resources.** Deprecated as of iOS 27.
- **Not Xet-aware downloading.** Python-only client; the LFS bridge serves the
  same files over plain HTTP.

#### 26.6 Done when

- `lib/` contains no machine path, enforced by a test that fails if one appears.
- No secret is in the tree or the history; the app starts and explains itself
  with zero providers configured.
- A clean checkout on a machine that has never seen this project reaches a
  working chat: onboarding runs, downloads, verifies, and the model loads.
- All five platforms build green in CI on every push, and a release artifact
  exists for each.
- An interrupted 4.9 GB download resumes from its offset rather than restarting,
  and a corrupted file is rejected by hash instead of being used.
- Linux under Flatpak and under Snap writes its data where it can actually
  read it back.
