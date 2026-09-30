import 'dart:convert';

import '../session/session_store.dart';
import '../llm_client.dart';
import '../token_estimate.dart';
import '../../debug/debug_log.dart';

/// Structured result of reviewing one finished scene/topic.
class SceneReport {
  const SceneReport({
    required this.spokenWrap,
    this.errors = const [],
    this.strengths = const [],
    this.nextProposal,
    this.nextScene,
  });

  /// A short, kind target-language line acknowledging the session. It never
  /// lists errors aloud — that's for the UI.
  final String spokenWrap;

  final List<SceneError> errors;
  final List<String> strengths;

  /// A target-language question proposing the next practice (e.g.
  /// 次はレストランの注文を練習しようか？).
  final String? nextProposal;

  /// Matching scenario name from the roleplay library, or null.
  final String? nextScene;

  bool get hasErrors => errors.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'spoken_wrap': spokenWrap,
        'errors': errors.map((e) => e.toJson()).toList(),
        'strengths': strengths,
        if (nextProposal != null) 'next_proposal': nextProposal,
        if (nextScene != null) 'next_scene': nextScene,
      };

  /// Tolerant restore: fields default to empty/null when absent or malformed.
  factory SceneReport.fromJson(Map<String, dynamic> json) {
    final wrap = SceneReviewer._string(json['spoken_wrap']);
    return SceneReport(
      spokenWrap: wrap ?? '',
      errors: SceneReviewer._errors(json['errors']),
      strengths: SceneReviewer._strings(json['strengths']),
      nextProposal: SceneReviewer._string(json['next_proposal']),
      nextScene: SceneReviewer._string(json['next_scene']),
    );
  }
}

class SceneError {
  const SceneError({
    required this.said,
    required this.shouldSay,
    required this.why,
    this.topic,
  });

  final String said;
  final String shouldSay;
  final String why;
  final String? topic;

  Map<String, dynamic> toJson() => {
        'said': said,
        'should_say': shouldSay,
        'why': why,
        if (topic != null) 'topic': topic,
      };

  factory SceneError.fromJson(Map<String, dynamic> json) => SceneError(
        said: SceneReviewer._string(json['said']) ?? '',
        shouldSay: SceneReviewer._string(json['should_say']) ?? '',
        why: SceneReviewer._string(json['why']) ?? '',
        topic: SceneReviewer._string(json['topic']),
      );

  bool get isValid => said.trim().isNotEmpty && shouldSay.trim().isNotEmpty;
}

/// The end-of-scene reviewer prompt. Exposed for `LanguagePack`, which seeds it
/// per language pair; the text itself is unchanged.
const sceneReviewTemplate = '''
You are reviewing a short roleplay or topic conversation that just ended, to help a language learner.

Return ONLY a valid JSON object, no fences:
{"spoken_wrap": "one short target-language line (under 50 chars) that gently acknowledges the session — say mistakes happened, or that they did well. NEVER list errors aloud.",
 "errors": [{"said": "their exact words", "should_say": "corrected target-language phrase", "why": "one short reason", "topic": "short tag"}],
 "strengths": ["up to 2 short target-language strengths"],
 "next_proposal": "one target-language question proposing the next practice, e.g. 次はレストランの注文を練習しようか？",
 "next_scene": "name from <available-scenes> below that will practise the weak points, or null"}

Rules:
- List up to 4 REAL errors ONLY: wrong particle, wrong conjugation, wrong word, missing word.
- NEVER list style preferences or "more polite wording" as errors (e.g. アイスでお願いします →
  アイスコーヒーをお願いします is a style suggestion, not an error) — mention such things in
  strengths or omit them.
- Keep everything short.
- If there were no real errors, errors: [] and next_proposal can suggest a slightly harder topic.
- next_scene MUST be from <available-scenes> or null.

<available-scenes>
<SCENES>
</available-scenes>

Conversation:
''';

/// Program-side scene reviewer: reads a finished scene's transcript tail,
/// asks the model for a short wrap-up + error list + next-scene proposal, and
/// returns a validated [SceneReport] (or null if the model produced nothing
/// usable). Never throws.
class SceneReviewer {
  SceneReviewer({LlmClient? client}) : _client = client ?? LlmClient();

  final LlmClient _client;

  static const int maxTurns = 8;
  static const int maxErrors = 4;

  Future<SceneReport?> review({
    required String sceneName,
    required List<StoredTurn> turns,
    List<String> availableScenes = const [],
  }) async {
    final recent = turns.length > maxTurns
        ? turns.sublist(turns.length - maxTurns)
        : turns;
    if (recent.isEmpty) return null;
    if (estimateTokens(recent) > 1600) return null;

    final conversation = recent.map(_serialize).join('\n');
    final scenes = availableScenes.isEmpty ? '(none named)' : availableScenes.join(', ');
    final prompt = '${sceneReviewTemplate.replaceAll('<SCENES>', scenes)}'
    '\n\n<conversation>\n$conversation\n</conversation>';
    DebugLog.log('SCENE-REVIEW', '«$sceneName» turns=${recent.length}');

    try {
      final out = await _client.chatCompletion(
        messages: [
          {'role': 'user', 'content': prompt},
        ],
        stream: false,
      );
      final report = _parse(out);
      if (report == null) {
        DebugLog.log('SCENE-REVIEW', '«$sceneName» unparseable');
        return null;
      }
      DebugLog.log(
        'SCENE-REVIEW',
        '«$sceneName» errors=${report.errors.length} '
        'strengths=${report.strengths.length} next=${report.nextScene ?? '-'}',
      );
      return report;
    } catch (e) {
      DebugLog.log('SCENE-REVIEW', 'failed: $e');
      return null;
    }
  }

  static String _serialize(StoredTurn t) =>
      t.isAssistant ? '[Assistant]: ${t.text}' : '[User]: ${t.text}';

  /// Tolerant parser: strip fences, take the first balanced JSON object.
  static SceneReport? _parse(String out) {
    final noFence =
        out.replaceAll('```json', '').replaceAll('```', '').trim();
    final start = noFence.indexOf('{');
    if (start < 0) return null;
    var depth = 0;
    for (var i = start; i < noFence.length; i++) {
      final c = noFence.codeUnitAt(i);
      if (c == 123) depth++;
      if (c == 125) {
        depth--;
        if (depth == 0) {
          var candidate = noFence.substring(start, i + 1);
          candidate = candidate.replaceAll(RegExp(r',(?=\s*[}\]])'), '');
          try {
            final decoded = jsonDecode(candidate);
            if (decoded is! Map) return null;
            final map =
                decoded.map((k, v) => MapEntry(k.toString(), v));
            final wrap = map['spoken_wrap'];
            if (wrap is! String || wrap.trim().isEmpty) return null;
            return SceneReport(
              spokenWrap: wrap,
              errors: _errors(map['errors']),
              strengths: _strings(map['strengths']),
              nextProposal: _string(map['next_proposal']),
              nextScene: _string(map['next_scene']),
            );
          } catch (_) {
            return null;
          }
        }
      }
    }
    return null;
  }

  static List<SceneError> _errors(Object? v) {
    if (v is! List) return const [];
    final out = <SceneError>[];
    for (final e in v) {
      if (e is! Map) continue;
      final said = _string(e['said']);
      final shouldSay = _string(e['should_say']);
      if (said == null || shouldSay == null) continue;
      // Drop non-errors where the "correction" is identical to what was said.
      if (said.trim() == shouldSay.trim()) continue;
      out.add(SceneError(
        said: said,
        shouldSay: shouldSay,
        why: _string(e['why']) ?? '',
        topic: _string(e['topic']),
      ));
      if (out.length >= maxErrors) break;
    }
    return out;
  }

  static List<String> _strings(Object? v) {
    if (v is! List) return const [];
    return v
        .whereType<String>()
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .take(2)
        .toList();
  }

  static String? _string(Object? v) =>
      v is String && v.trim().isNotEmpty ? v : null;
}