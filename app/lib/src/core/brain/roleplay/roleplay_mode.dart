// Manual roleplay-mode controller — the state machine behind the two-mode UI.
//
// Flow (only reachable when the user taps the Roleplay mode button):
//   1. startRoleplay()   — NO LLM: pick a random scenario, return the prepared
//                          intro line (shown as an assistant message).
//   2. handleReply(text) — hidden 0-context tool calls ONLY:
//        a. classifyApproval(text): "yes" → start with the picked scenario.
//        b. "no"/unparseable → extractScenario(text) → build from the user's
//           own proposal; if extraction fails, fall back to the picked one.
//      Returns the roleplay initiator "user message" + the scenario. That
//      initiator then goes through the REAL pipeline (brain.send → master
//      prompt) as the first genuine session message — everything above (intro,
//      tool calls) never enters the session context.
//
// Tool retries are intentionally NOT implemented yet — they are the very last
// step of the plan, added only after the tool prompts are measured headlessly
// (tool/roleplay_eval.dart). Failures degrade to the picked-scenario fallback.
import 'dart:math';

import '../../debug/debug_log.dart';
import '../../lang/pack_checks.dart';
import '../../lang/language_content.dart';
import 'roleplay_tools.dart';
import 'scenario.dart';

/// Outcome of resolving the user's reply after the intro.
class RoleplayChoice {
  const RoleplayChoice({
    required this.scenario,
    required this.initiator,
    required this.usedSuggested,
  });

  final RpScenario scenario;

  /// The "user message" to feed into the real session (built by [buildInitiator]).
  final String initiator;

  /// True when the scenario came from the user's own proposal (tool #2), false
  /// when it is the randomly picked one.
  final bool usedSuggested;
}

class RoleplayModeController {
  RoleplayModeController({
    required this.tools,
    required this.scenarios,
    Random? rng,
    LanguageContent? content,
  }) : _rng = rng ?? Random(),
       _content = content;

  /// The active pack's content, or null when there is none (headless tests, the
  /// QC harness).
  ///
  /// Supplies the two texts that decide the language of the whole roleplay: the
  /// intro the user reads and the initiator the model receives. Null falls back
  /// to the shipped consts, which is what every caller did before Phase 21.
  ///
  /// NOT final, and set through [setContent] rather than only the constructor,
  /// because the controller is built in `initState` — before boot has loaded any
  /// pack. Passing it once meant it was permanently null in the app, so every
  /// roleplay used the eng-jp consts: a Russian learner was shown an English
  /// "Let's role-play in a cafe" and the model was told "let's roleplay in
  /// **japanese**", which it correctly refused ("I can only talk in English and
  /// Russian right now") because the initiator contradicted the master prompt.
  LanguageContent? _content;

  LanguageContent? get content => _content;

  /// Points the controller at the active pack. Called after boot and after every
  /// pair switch, so a mid-session switch cannot leave a roleplay half-switched.
  void setContent(LanguageContent? content) => _content = content;

  /// The pack's `checks.json`, for the approval words and suggestion phrases.
  PackChecks? get _checks => content?.checks();

  /// The intro template, from `roleplay.json`.
  String? get _introTemplate => content?.introTemplate();

  /// The initiator template, from `roleplay.json`.
  String? get _initiatorTemplate => content?.initiatorTemplate();

  /// Hidden tool calls (approval classifier + scenario extractor).
  final RoleplayTools tools;

  /// Loads the scenario pool from disk (seeded file). Called lazily on start.
  final Future<List<RpScenario>> Function() scenarios;

  /// Pass a seeded [Random] for reproducible picks (headless tests / E2E).
  final Random _rng;

  List<RpScenario> _pool = const [];
  RpScenario? _pending;

  /// The scenario actually running (set when the choice resolves, cleared on
  /// cancel). Exposed so the suggestion guard can phrase its user-seat call.
  RpScenario? _active;
  RpScenario? get active => _active;

  /// Whether we are between the intro and the user's choice. While true, the
  /// next user message is consumed by [handleReply] instead of the real send.
  bool _awaitingChoice = false;
  bool get awaitingChoice => _awaitingChoice;

  RpScenario? get pending => _pending;

  /// Step 1 — user tapped Roleplay. Picks a random scenario and returns the
  /// pre-prepared intro text (no LLM). Throws StateError when the pool is empty.
  Future<String> startRoleplay() async {
    if (_pool.isEmpty) {
      _pool = await scenarios();
    }
    if (_pool.isEmpty) {
      throw StateError('No roleplay scenarios available');
    }
    _pending = pickRandom(_pool, _rng);
    _awaitingChoice = true;
    final intro = buildIntro(_pending!, template: _introTemplate);
    DebugLog.log('RP-START', 'picked «${_pending!.setting}» intro=$intro');
    return intro;
  }

  /// Step 2 — user replied after the intro. Runs the hidden tool calls and
  /// resolves which scenario to start with. Clears [awaitingChoice].
  Future<RoleplayChoice> handleReply(String userText) async {
    final pending = _pending;
    if (pending == null) {
      throw StateError('RoleplayModeController.handleReply before startRoleplay');
    }

    bool? verdict;
    try {
      verdict = await tools.classifyApproval(userText, pending);
    } catch (e) {
      DebugLog.log('RP-DECISION', 'classify failed ($e) — treat as suggestion');
    }

    // Approve ONLY when the model said yes AND the reply carries no explicit
    // suggestion signal (the model's systematic blind spot: "let's do an
    // airport", "how about a cafe", bare "hotel" — all get "yes").
    // The approval words and suggestion phrases are the TARGET language's, so
    // they come from the pack's `checks.json`. Without this, a Russian pack
    // classifies "да" as a bare topic pick and every approval takes the suggest
    // path -- a roleplay that never starts the scenario you proposed.
    final suggestionSignal = RoleplayTools.classifySuggestionSignal(
      userText,
      phrases: _checks?.suggestionPhrases,
      approvalWords: _checks?.approvalWords,
    );
    if (verdict == true && !suggestionSignal) {
      DebugLog.log('RP-DECISION',
          'approve → start with picked «${pending.setting}» (no suggestion signal)');
      _awaitingChoice = false;
      _active = pending;
      return RoleplayChoice(
        scenario: pending,
        initiator: buildInitiator(pending, template: _initiatorTemplate),
        usedSuggested: false,
      );
    }
    DebugLog.log('RP-DECISION',
        'suggest path (verdict=$verdict signal=$suggestionSignal)');

    // "no" (or unparseable): the user proposed their own scenario.
    RpScenario? extracted;
    try {
      extracted = await tools.extractScenario(userText);
    } catch (e) {
      DebugLog.log('RP-DECISION', 'extract failed ($e)');
    }
    final scenario = extracted ?? pending;
    if (extracted == null) {
      DebugLog.log('RP-DECISION',
          'suggest but extract failed → fallback picked «${pending.setting}»');
    } else {
      DebugLog.log('RP-DECISION', 'suggest → extracted «${extracted.setting}»');
    }
    _awaitingChoice = false;
    _active = scenario;
    return RoleplayChoice(
      scenario: scenario,
      initiator: buildInitiator(scenario, template: _initiatorTemplate),
      usedSuggested: extracted != null,
    );
  }

  /// Leaves roleplay mode (user tapped Free mid-flow): drop the pending pick.
  void cancel() {
    _awaitingChoice = false;
    _pending = null;
    _active = null;
    _pool = const [];
  }
}