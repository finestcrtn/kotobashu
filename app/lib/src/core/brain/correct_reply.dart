// LLM-D corrections tool — hidden 0-context check of the user's LATEST
// message only (Phase 13).
//
// Same hidden-call family as LLM-B (suggest_reply) and LLM-C (translate):
// system = prompt with {msg} filled, user = raw user text, stream:false,
// low temp (save/restored). Never enters session context, never touches TTS.
//
// Contract: the model MUST reply with exactly one JSON object:
//   {"has_mistakes": bool, "corrected_message": "...", "explanations": ["...", ...]}
// `explanations` holds ONE short plain-English sentence PER mistake — every
// mistake in the message must be explained, not just the first one.
// App-side rules (enforced here, not by the model):
// - Empty input, native-only input, or a different-script message with no
//   target-language text → return null WITHOUT any LLM call. For same-script
//   pairs (e.g. en-de) a Latin letter is not enough: see correction_gate.dart.
// - Malformed output (missing/invalid keys) → null → the app shows a plain
//   bubble with NO tick and saves nothing.
// - has_mistakes=true with an empty `explanations` → null (an unbacked
//   correction is worse than no correction at all).
import 'dart:convert';

import '../debug/debug_log.dart';
import '../prompts/prompt_system.dart';
import 'correction_gate.dart';
import 'llm_client.dart';

/// Parsed correction verdict. `correctedMessage` is the mistake-free version
/// of the user's line (== original when [hasMistakes] is false).
class CorrectionResult {
  const CorrectionResult({
    required this.hasMistakes,
    required this.correctedMessage,
    required this.explanations,
  });

  final bool hasMistakes;
  final String correctedMessage;
  final List<String> explanations;

  @override
  String toString() =>
      'CorrectionResult(mistakes=$hasMistakes, corrected=«$correctedMessage», why=$explanations)';
}

/// App-side correction attached to one user message, built in chat_page from
/// a [CorrectionResult] — never by the model directly. A null correction on
/// a message means "not checked" (plain bubble, NO tick).
class UserCorrection {
  const UserCorrection({
    required this.corrected,
    required this.explanations,
    required this.hasMistakes,
  });

  /// The mistake-free line (== original when [hasMistakes] is false).
  final String corrected;

  /// One short plain-English sentence per mistake (empty when clean).
  final List<String> explanations;

  final bool hasMistakes;
}

/// Hidden corrections call (LLM-D). Returns null when skipped (empty or
/// full-English input), when the call failed, or when the JSON is unusable.
/// [systemPrompt] is the live composed correction prompt (from PromptManager/
/// `correctPrompt` const) — edit the MD, no rebuild needed.
Future<CorrectionResult?> correctUserMessage({
  required LlmClient client,
  required String message,
  required String systemPrompt,
  required String targetLang,
  String nativeLang = 'en',
  double temperature = 0.2,
  CancelToken? cancelToken,
}) async {
  // App-side skip: empty, or nothing in the TARGET language → no LLM call at
  // all. Without this gate a Russian pack runs a proofreader over every English
  // message the user types, pays for it, and concludes there is nothing to fix.
  if (!hasTargetLanguageText(
    text: message,
    target: targetLang,
    native: nativeLang,
  )) {
    return null;
  }

  final sys = systemPrompt.trim().isEmpty
      ? PromptRegistry.correctBase
      : systemPrompt;
  final messages = <Map<String, dynamic>>[
    {'role': 'system', 'content': sys},
    {'role': 'user', 'content': message},
  ];
  DebugLog.log('CORRECT-SYS', 'chars=${sys.length}');
  DebugLog.log('CORRECT-REQ', '«$message»');

  try {
    // Per-call temperature: the tool no longer mutates the shared
    // client.temperature, so it cannot race the main reply's sampling.
    final raw = (await client.chatCompletion(
      messages: messages,
      stream: false,
      temperature: temperature,
      cancelToken: cancelToken,
    )).trim();
    DebugLog.log('CORRECT-RAW', '«$raw»');
    final parsed = parseCorrectionText(raw, original: message);
    DebugLog.log(
      'CORRECT-OUT',
      parsed == null ? 'null (skip visual)' : '$parsed',
    );
    return parsed;
  } on LlmCancelledException {
    // Retired at a turn boundary — expected, not an error.
    DebugLog.log('CORRECT', 'cancelled');
    return null;
  } catch (e) {
    DebugLog.log('CORRECT', 'call failed: $e');
    return null;
  }
}

/// Minimal fallback prompt (used only when the composed prompt is missing
/// AND the baked const is empty — normally unreachable). The real prompt is
/// the QC winner baked into `correctPrompt` in prompts.dart.
/// Shorter corrections prompt used as a last-resort fallback.
const correctPromptFallback = '''
You are a careful {target} proofreader. Reply with exactly OK if there are no mistakes. Otherwise reply with exactly two lines: FIX: <corrected full message> and NOTE: <short explanation in {native}>.''';

/// Strict parse of the corrections JSON. Full-object decode preferred
/// (balanced-brace scan, trailing commas tolerated); per-key regex fallback
/// for mangled formatting (same lenient-exact philosophy as
/// `parseScenarioJson`). `has_mistakes` accepts a real bool or a
/// "true"/"false" string (any case). `corrected_message` must be a non-empty
/// string. `explanations` is normally an array with ONE entry per mistake;
/// a bare string is accepted too and treated as a single explanation.
///
/// ANY missing/invalid key → null (caller shows a plain bubble: no tick,
/// no diff, no save). has_mistakes=true with zero explanations → null.
/// Parses the plain-text correction format used by the universal prompt:
///   OK
/// or exactly two lines:
///   FIX: <corrected full message>
///   NOTE: <short native explanation>
/// Tolerates markdown fences, a bullet prefix, and multiple NOTE lines.
CorrectionResult? parseCorrectionText(String raw, {required String original}) {
  var t = raw.trim();
  if (t.startsWith('```')) {
    final firstBreak = t.indexOf('\n');
    if (firstBreak > 0) t = t.substring(firstBreak + 1);
    final fence = t.lastIndexOf('```');
    if (fence >= 0) t = t.substring(0, fence);
    t = t.trim();
  }
  if (t.isEmpty) return null;
  if (RegExp(r'^ok[.!]?$', caseSensitive: false).hasMatch(t)) {
    return CorrectionResult(
      hasMistakes: false,
      correctedMessage: original.trim(),
      explanations: const [],
    );
  }
  String? fix;
  final notes = <String>[];
  for (final line in t.split(RegExp(r'[\r\n]+'))) {
    var l = line.trim();
    l = l.replaceFirst(RegExp(r'^[-*•]\s+'), '');
    final fixMatch = RegExp(r'^FIX\s*:\s*(.+)$', caseSensitive: false).firstMatch(l);
    if (fixMatch != null) {
      var v = fixMatch.group(1)!.trim();
      if (v.length >= 2 &&
          ((v.startsWith('"') && v.endsWith('"')) ||
              (v.startsWith('“') && v.endsWith('”')))) {
        v = v.substring(1, v.length - 1).trim();
      }
      if (v.isNotEmpty && fix == null) fix = v;
      continue;
    }
    final noteMatch = RegExp(r'^NOTE\s*:\s*(.+)$', caseSensitive: false).firstMatch(l);
    if (noteMatch != null) {
      final v = noteMatch.group(1)!.trim();
      if (v.isNotEmpty) notes.add(v);
    }
  }
  if (fix == null) return null;
  return CorrectionResult(
    hasMistakes: true,
    correctedMessage: fix,
    explanations: notes,
  );
}

CorrectionResult? parseCorrectionJson(String raw) {
  final asMap = _decodeObject(raw);
  if (asMap != null) {
    final r = _fromMap(asMap);
    if (r != null) return r;
  }
  // Fallback: pull each key straight out of the raw text.
  final hasMistakes = _grabBool(raw, 'has_mistakes');
  final corrected = _grabString(raw, 'corrected_message');
  final explanations = _grabExplanations(raw);
  if (hasMistakes == null || corrected == null || corrected.isEmpty) {
    return null;
  }
  if (hasMistakes && explanations.isEmpty) return null;
  return CorrectionResult(
    hasMistakes: hasMistakes,
    correctedMessage: corrected,
    explanations: explanations,
  );
}

CorrectionResult? _fromMap(Map<String, dynamic> m) {
  final hasMistakes = _coerceBool(m['has_mistakes']);
  final corrected = m['corrected_message'];
  if (hasMistakes == null) return null;
  if (corrected is! String || corrected.trim().isEmpty) return null;
  final exps = _coerceExplanations(m['explanations'] ?? m['explanation']);
  if (hasMistakes && exps.isEmpty) return null;
  return CorrectionResult(
    hasMistakes: hasMistakes,
    correctedMessage: corrected.trim(),
    explanations: exps,
  );
}

/// Normalises the many shapes a small model uses for "the explanations" into
/// a clean list of non-empty strings:
/// - `List` of strings            → as-is
/// - `List` with junk entries      → strings kept, non-strings stringified
/// - a single `String`            → one-element list, blank lines dropped
///                                   (a model that ignores the array and
///                                   puts a numbered list in one string
///                                   still yields N explanations)
/// - anything else                → empty
List<String> _coerceExplanations(Object? v) {
  if (v is String) return _splitExplanationBlob(v);
  if (v is List) {
    return [
      for (final e in v) ..._splitExplanationBlob(e is String ? e : '$e'),
    ];
  }
  return const [];
}

/// Splits one explanation blob into individual explanations.
///
/// A NEWLINE is always a hard boundary: "a\nb" is two mistakes, never one
/// run-on sentence. Merging lines would silently collapse several mistakes
/// into a single explanation, which is precisely what this feature must not
/// do. A leading `1.` / `-` / `•` marker is stripped, and markers appearing
/// mid-line ("1. a  2. b" on one line) are split on too.
List<String> _splitExplanationBlob(String s) {
  final out = <String>[];
  for (final line in s.split(RegExp(r'[\r\n]+'))) {
    final t = line.trim();
    if (t.isEmpty) continue;
    for (final part in _splitInlineMarkers(t)) {
      final clean = _stripMarker(part);
      if (clean.isNotEmpty) out.add(clean);
    }
  }
  return out;
}

final RegExp _itemMarker = RegExp(r'^(?:\d+[.)]|[-–—•*])\s+');

String _stripMarker(String t) => t.replaceFirst(_itemMarker, '').trim();

/// Splits "1. first thing  2. second thing" (markers mid-line, no newlines).
List<String> _splitInlineMarkers(String t) {
  final matches = _itemMarker.allMatches(t).toList();
  if (matches.length < 2) return [t];
  final out = <String>[];
  var prev = 0;
  for (final m in matches) {
    final chunk = t.substring(prev, m.start);
    if (chunk.trim().isNotEmpty) out.add(chunk);
    prev = m.start;
  }
  final tail = t.substring(prev);
  if (tail.trim().isNotEmpty) out.add(tail);
  return out;
}

bool? _coerceBool(Object? v) {
  if (v is bool) return v;
  if (v is String) {
    final t = v.trim().toLowerCase();
    if (t == 'true') return true;
    if (t == 'false') return false;
  }
  return null;
}

/// Finds balanced {…} objects (string-aware), tries each as JSON (trailing
/// commas tolerated), returns the first Map found.
Map<String, dynamic>? _decodeObject(String text) {
  var t = text.replaceAll('```json', '').replaceAll('```', '').trim();
  for (final obj in _extractJsonObjects(t)) {
    final candidate = obj.replaceAll(RegExp(r',(?=\s*[}\]])'), '');
    try {
      final decoded = jsonDecode(candidate);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
    } catch (_) {}
  }
  return null;
}

List<String> _extractJsonObjects(String text) {
  final objects = <String>[];
  var idx = 0;
  final n = text.length;
  while (true) {
    final start = text.indexOf('{', idx);
    if (start < 0) break;
    var depth = 0;
    var inString = false;
    var escape = false;
    var end = -1;
    for (var i = start; i < n; i++) {
      final c = text.codeUnitAt(i);
      if (escape) {
        escape = false;
        continue;
      }
      if (c == 92) {
        escape = true;
        continue;
      }
      if (c == 34) {
        inString = !inString;
        continue;
      }
      if (inString) continue;
      if (c == 123) depth++;
      if (c == 125) {
        depth--;
        if (depth == 0) {
          end = i;
          break;
        }
      }
    }
    if (end < 0) break;
    objects.add(text.substring(start, end + 1));
    idx = end + 1;
  }
  return objects;
}

bool? _grabBool(String raw, String key) {
  final re = RegExp(
    '"$key"\\s*:\\s*(true|false|"true"|"false")',
    caseSensitive: false,
  );
  final m = re.firstMatch(raw);
  if (m == null) return null;
  return _coerceBool(m.group(1));
}

String? _grabString(String raw, String key) {
  final re = RegExp('"$key"\\s*:\\s*"((?:[^"\\\\]|\\\\.)*)"');
  final m = re.firstMatch(raw);
  if (m == null) return null;
  return m
      .group(1)!
      .replaceAll(r'\"', '"')
      .replaceAll(r'\\', r'\')
      .replaceAll(r'\n', ' ')
      .trim();
}

/// Regex counterpart of [_coerceExplanations] for output too mangled to
/// jsonDecode. Reads the `explanations` array, else the legacy singular
/// `explanation` string.
List<String> _grabExplanations(String raw) {
  final arr = RegExp(
    r'"explanations"\s*:\s*\[(.*?)\]',
    dotAll: true,
  ).firstMatch(raw);
  if (arr != null) {
    final items = RegExp(r'"((?:[^"\\]|\\.)*)"')
        .allMatches(arr.group(1) ?? '')
        .map((m) => m.group(1)!.replaceAll(r'\"', '"').replaceAll(r'\\', r'\\'))
        .toList();
    return _coerceExplanations(items);
  }
  final single = _grabString(raw, 'explanation');
  if (single != null) return _coerceExplanations(single);
  return const [];
}
