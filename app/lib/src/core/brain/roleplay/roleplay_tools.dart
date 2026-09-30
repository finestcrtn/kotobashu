// The two hidden 0-context LLM "tool" calls behind roleplay mode.
//
// They run the ACTIVE LLM (whatever provider the app uses) but with a dedicated
// tool prompt and a tiny message list — no master prompt, no session history,
// nothing recorded. Their job:
//   1. classifyApproval — "did the user approve the proposed scenario (yes) or
//      propose their own (no)?" → strict one-word answer.
//   2. extractScenario — turn the user's own proposal into the 4 scenario
//      values → strict JSON.
//
// Parsing is deliberately strict for classification and lenient-but-exact for
// JSON extraction. Failures return null; the caller (RoleplayModeController)
// degrades gracefully. Retries are intentionally NOT added yet — the plan adds
// them only after the prompts are measured (tool/roleplay_eval.dart).
import 'dart:convert';

import '../../debug/debug_log.dart';
import '../llm_client.dart';
import 'scenario.dart';
import 'tool_prompts.dart';
import '../../lang/pack_content.dart';

class RoleplayTools {
  RoleplayTools(this.client, {this.temperature = 0.2, this.content});

  final LlmClient client;

  /// The pack's `tool-prompts.json`, or null before boot / for a caller that has
  /// no pack (the QC harness, headless tests).
  ///
  /// Null means the consts are used, which is exactly what every caller did
  /// before Phase 21. It is a fallback rather than a hard failure because these
  /// are two hidden tool calls: an empty prompt would make the classifier
  /// meaningless and the flow would silently always take the suggest path, which
  /// is far harder to notice than "it behaved in English".
  final PackContent? content;

  /// Sampling temperature for the tool calls — low for deterministic one-word
  /// JSON answers. Saved/restored around each call.
  final double temperature;

  /// Hidden call #1. Returns:
  ///   true  — user approved the proposed scenario,
  ///   false — user proposed their own scenario,
  ///   null  — answer unparseable (caller falls back).
  Future<bool?> classifyApproval(String userText, RpScenario proposed) async {
    final prompt = content == null
        ? approvalToolPrompt
            .replaceAll('{setting}', proposed.setting)
            .replaceAll('{llm_role}', proposed.llmRole)
            .replaceAll('{user_role}', proposed.userRole)
            .replaceAll('{message}', userText)
        : await content!.approvalPrompt(proposed, userText);
    return _runTool('RP-TOOL-APPROVE', prompt, userText, parseApprovalVerdict);
  }

  /// Hidden call #2. Extracts the 4 scenario values from the user's own
  /// proposal; null when the JSON answer is unusable.
  Future<RpScenario?> extractScenario(String userText) async {
    final prompt = content == null
        ? createSettingToolPrompt.replaceAll('{message}', userText)
        : await content!.createSettingPrompt(userText);
    return _runTool('RP-TOOL-SETTING', prompt, userText, parseScenarioJson);
  }

  /// Runs one non-streaming tool request, logs both sides, parses strictly.
  Future<T?> _runTool<T>(
      String tag, String prompt, String userText, T? Function(String) parse) async {
    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': prompt},
      {'role': 'user', 'content': userText},
    ];
    DebugLog.log(tag, '«$userText»');
    final saved = client.temperature;
    client.temperature = temperature;
    try {
      final raw = (await client.chatCompletion(
        messages: messages,
        stream: false,
      )).trim();
      final result = parse(raw);
      DebugLog.log(tag, 'raw=«$raw» parsed=$result');
      return result;
    } catch (e) {
      DebugLog.log(tag, 'FAILED: $e');
      return null;
    } finally {
      client.temperature = saved;
    }
  }

  /// Strict binary parse. Accepts any response that starts with yes/no/ok/sure
  /// (tolerating trailing punctuation/whitespace/newlines that a small model
  /// appends despite the instruction). "ok"/"sure" count as approval — the
  /// model only produces them as agreement, never as a suggestion.
  static bool? parseApprovalVerdict(String raw) {
    final t = raw.trim().toLowerCase();
    if (t.startsWith('yes')) return true;
    if (t.startsWith('no')) return false;
    if (t.startsWith('ok') || t.startsWith('sure')) return true;
    return null;
  }

  /// Deterministic safety net for the approval classifier. LFM2.5-1.2B — the
  /// model in use when this was measured, not the current gemma-4-E4B — was
  /// ~64% accurate on approvals and systematically answered "yes" when the user
  /// PROPOSED their own scenario ("let's do an airport", "how about a
  /// bookstore", or just "cafe"). This guard recognizes those suggestion
  /// signals and lets the app treat the reply as a suggestion — it is only
  /// consulted when the LLM said "yes", so real approvals are never touched.
  ///
  /// Ground truth on the eval set: every approval is signal-free, every
  /// suggestion carries at least one signal → 34/34 when combined with the
  /// LLM "yes" verdict.
  ///
  /// [phrases] and [approvalWords] come from the pack's `checks.json`, so a
  /// Russian pack can say "да" and "давай в кафе" and be classified correctly.
  /// Null falls back to the shipped lists, which is what every caller did before
  /// Phase 21 and what the QC harness still does.
  ///
  /// They had to become parameters because the words in this list ARE the target
  /// language: the shipped one is English plus three Japanese ones, and a Russian
  /// pack would otherwise classify "да" as a bare topic pick and take the suggest
  /// path on every single approval.
  static bool classifySuggestionSignal(
    String userText, {
    List<String>? phrases,
    Set<String>? approvalWords,
  }) {
    final t = userText.trim().toLowerCase();
    if (t.isEmpty) return false;
    final folded = t.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ');

    // Folded form: punctuation (incl. apostrophes) became spaces, so phrases
    // are written apostrophe-free ("let s do a" = "let's do a").
    for (final p in phrases ?? roleplayPhrases) {
      if (folded.contains(p)) return true;
    }
    // A single-word reply that is not an approval word is a bare topic pick
    // ("cafe", "airport", "hotel") — a suggestion.
    final words = folded
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.length == 1) {
      if (!(approvalWords ?? roleplayApprovalWords).contains(words.single)) {
        return true;
      }
    }
    return false;
  }

  /// Lenient JSON extraction of the 4 scenario keys. Prefers a full valid JSON
  /// object; falls back to per-key regex pull (small models mangle formatting,
  /// not content). A missing setting or roles → null. A missing description is
  /// synthesized from setting+user_role so a good 3-key reply still works.
  static RpScenario? parseScenarioJson(String raw) {
    Map<String, dynamic>? asMap;
    final jsonStart = raw.indexOf('{');
    final jsonEnd = raw.lastIndexOf('}');
    if (jsonStart >= 0 && jsonEnd > jsonStart) {
      try {
        final decoded = jsonDecode(raw.substring(jsonStart, jsonEnd + 1));
        if (decoded is Map<String, dynamic>) asMap = decoded;
      } catch (_) {}
    }

    if (asMap != null) {
      final s = RpScenario.tryParse(asMap);
      if (s != null) return s;
    }

    String? grab(String key) {
      final re = RegExp('"$key"\\s*:\\s*"((?:[^"\\\\]|\\\\.)*)"');
      final m = re.firstMatch(raw);
      if (m == null) return null;
      return m.group(1)!
          .replaceAll(r'\"', '"')
          .replaceAll(r'\\', r'\')
          .trim();
    }

    final setting = grab('setting');
    final llmRole = grab('llm_role');
    final userRole = grab('user_role');
    var desc = grab('setting_description');
    if (setting == null || setting.isEmpty || llmRole == null ||
        llmRole.isEmpty || userRole == null || userRole.isEmpty) {
      return null;
    }
    if (desc == null || desc.isEmpty) {
      desc = 'a $userRole arrives at a $setting';
    }
    return RpScenario(
      setting: setting,
      llmRole: llmRole,
      userRole: userRole,
      settingDescription: desc,
    );
  }
}

/// Phrases that mean the user is SUGGESTING a scene rather than approving the
/// proposed one.
///
/// Folded form: punctuation (incl. apostrophes) becomes spaces, so entries are
/// written apostrophe-free ("let s do a" matches "let's do a").
///
/// Hoisted to file scope and exposed for `LanguagePack`, which seeds this list
/// per language pair. The entries are unchanged by that move; the three Japanese
/// ones (`はい`, `いいよ`, `うん`) are what make the list eng-jp-specific, and a
/// ru pack supplies its own.
const List<String> roleplayPhrases = [
  'let s do a', 'let s do an', 'lets do a', 'lets do an',
  'how about', 'what about', 'instead', 'we could',
  'let s pretend', 'lets pretend', 'i want', 'i d like', 'i would like',
  'let s roleplay', 'lets roleplay', 'let s go to', 'lets go to',
  'go to a', 'go to the', 'would be fun', 'scene',
  'another scenario', 'my own',
];

/// Words that mean "yes" when the user is asked to approve a scenario.
const Set<String> roleplayApprovalWords = {
  'yes', 'ok', 'okay', 'go', 'good', 'sure', 'perfect', 'start',
  'approve', 'begin', 'great', 'fine', 'nice', 'agreed', 'deal', 'done',
  'はい', 'いいよ', 'うん',
};
