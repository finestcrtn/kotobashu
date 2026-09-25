import 'dart:convert';

import '../../text/wire_clean.dart';

/// Structured metadata from the model's JSON reply.
/// Required keys: reply (spoken text), suggested_reply (one follow-up).
class StructuredReply {
  const StructuredReply({
    required this.speechText,
    this.hasCorrection = false,
    this.suggestedReplies = const [],
  });

  /// What TTS reads / the UI shows — the "reply" field from JSON.
  final String speechText;

  /// Only true when the user made a real Japanese mistake.
  final bool hasCorrection;

  /// The follow-up suggestion the user could say next (one element for the
  /// singular "suggested_reply" key; legacy plural keys may carry more).
  final List<String> suggestedReplies;

  bool get isValid => speechText.trim().isNotEmpty;
}

/// Checks if a reply contains both English and Japanese.
/// Returns true if valid, false if missing one language.
bool hasEnglishAndJapanese(String text) {
  final hasEn = text.contains(RegExp(r'[a-zA-Z]{2,}'));
  final hasJa = text.contains(RegExp(r'[\u3040-\u309f\u30a0-\u30ff]'));
  return hasEn && hasJa;
}

/// Checks if a reply contains Japanese dialogue in 「」brackets.
bool hasJapaneseDialogue(String text) {
  return text.contains('「') && text.contains('」');
}

/// Checks if a reply contains romaji (ASCII Japanese pronunciation).
bool hasRomaji(String text) {
  final romajiWords = [
    'arigatou', 'sumimasen', 'konnichiwa', 'ohayou', 'sayounara',
    'kudasai', 'doumo', 'ikaga', 'desu', 'masu', 'gozaimasu',
    'ohayou', 'oyasumi', 'itadakimasu', 'gochisousama', 'shitsurei',
  ];
  final lower = text.toLowerCase();
  return romajiWords.any(lower.contains);
}

/// Checks if a reply has parentheses with Japanese translations/romaji.
/// Pattern: English word in parentheses after a Japanese word, or romaji in parens.
bool hasTranslationParentheses(String text) {
  // Matches (anything) that looks like a translation hint after Japanese text
  // or romaji pronunciation in parentheses
  return RegExp(r'[\u3040-\u309f\u30a0-\u30ff\u3000-\u303f]\s*\(').hasMatch(text) ||
         RegExp(r'\([\u3040-\u309f\u30a0-\u30ff]').hasMatch(text);
}

/// Validates language structure for a given mode.
/// Returns null if valid, error message if invalid.
/// Checks language mixing (English + Japanese) and rejects romaji/translations.
String? validateLanguage(String reply, String mode) {
  switch (mode) {
    case 'free':
    case 'roleplay':
    case 'learn':
      if (!hasEnglishAndJapanese(reply)) {
        return 'Reply must contain both English and Japanese.';
      }
      if (hasRomaji(reply)) {
        return 'Reply contains romaji. Use only hiragana, katakana, kanji for Japanese. No Latin spellings.';
      }
      if (hasTranslationParentheses(reply)) {
        return 'Reply contains translation parentheses. Use Japanese characters directly without parentheses or translation hints.';
      }
      return null;
    default:
      return null;
  }
}

/// Removes stray wire-format markers from [text].
String stripWireMarkers(String text) => text
    .replaceAll('<speech>', '')
    .replaceAll('</speech>', '')
    .replaceAll('<json>', '')
    .replaceAll('</json>', '');

/// Parses the model's output (JSON-only wire format).
///
/// The model replies with ONE JSON object; the spoken text lives in its
/// "reply" key. The speech is taken from the JSON (or, failing that, pulled
/// out of the raw text by regex — small models mangle keys/commas or truncate
/// the object). Everything after the speech is dropped; no JSON escapes reach
/// the UI or TTS. Fallback: plain text becomes the reply (graceful degrade).
StructuredReply parseStructuredReply(String raw) {
  final meta = _parseJson(raw);

  // Extract speech: the "reply" key of the JSON (also accepts legacy key).
  var speechText = '';
  if (meta != null) {
    final reply = meta['reply'];
    if (reply is String && reply.trim().isNotEmpty) {
      speechText = reply.trim();
    }
    if (speechText.isEmpty) {
      final legacy = meta['speech_text'];
      if (legacy is String && legacy.trim().isNotEmpty) {
        speechText = legacy.trim();
      }
    }
  }
  // Tolerant fallback: even if the surrounding JSON failed to decode, find
  // the speech value ("the speech part of the json") directly in the text.
  if (speechText.isEmpty) {
    speechText = _replyByRegex(raw);
  }
  // Legacy hybrid replies carried the speech BEFORE the <json> block; keep
  // that fallback so old format still works (small models are inconsistent).
  if (speechText.isEmpty) {
    speechText = _textBeforeJson(raw);
  }
  if (speechText.isEmpty) {
    speechText = raw;
  }
  speechText = cleanSpeechText(speechText);

  // Extract the suggestion(s). New format: ONE suggestion in the singular
  // "suggested_reply" string key. Legacy plural keys ("suggested_replies" /
  // "suggestedreplies" arrays) still tolerated — old models emit them.
  List<String> suggestions = const [];
  if (meta != null) {
    // Singular key (new format): also tolerate the underscore-less variant.
    final single = meta['suggested_reply'] ?? meta['suggestedreply'];
    if (single is String && single.trim().isNotEmpty) {
      suggestions = [single.trim()];
    } else {
      suggestions = _stringList(meta['suggested_replies']);
      if (suggestions.isEmpty) {
        suggestions = _stringList(meta['suggestedreplies']);
      }
    }
  }
  if (suggestions.isEmpty) suggestions = _extractSuggestedFromText(raw);
  // Guarantee ONE suggestion: the UI always shows a next-step chip. If the
  // model omitted the key (small models are inconsistent), provide a natural
  // generic follow-up that rotates by the reply content.
  if (suggestions.isEmpty) suggestions = _guaranteeSuggestion(speechText);

  return StructuredReply(
    speechText: speechText,
    hasCorrection: meta?['has_correction'] == true,
    suggestedReplies: suggestions,
  );
}

/// Natural generic follow-ups used only when the model omitted the suggestion.
/// Rotated by the reply's hash so consecutive turns aren't identical.
List<String> _guaranteeSuggestion(String speechText) {
  if (speechText.trim().isEmpty) return const [];
  const pool = [
    'Can you tell me more?',
    'Really? How come?',
    'What do you think?',
    'That sounds interesting — what else?',
  ];
  var h = 0;
  for (final r in speechText.runes) {
    h = (h * 31 + r) & 0x7fffffff;
  }
  return [pool[h % pool.length]];
}

/// Regex-based speech extraction: pulls the `"reply"` field value straight out
/// of the raw text even when the object around it is malformed/truncated.
/// Handles escaped quotes inside the value; JSON escapes are unescaped. The
/// closing quote is optional so a reply cut off mid-string (the small model
/// sometimes stops generating before the object is finished) still yields the
/// speech instead of leaking the raw JSON.
String _replyByRegex(String raw) {
  final re = RegExp(
    r'"(?:reply|speech_text)"\s*:\s*"((?:[^"\\]|\\.)*)"?',
    caseSensitive: false,
  );
  final m = re.firstMatch(raw);
  if (m == null) return '';
  return _unescapeJson(m.group(1)!);
}

/// Unescapes JSON string escapes back to plain text (\" \ \/ \n \t \r).
String _unescapeJson(String s) => s
    .replaceAll(r'\"', '"')
    .replaceAll(r'\\', r'\')
    .replaceAll(r'\/', '/')
    .replaceAll(r'\r', '')
    .replaceAll(r'\n', ' ')
    .replaceAll(r'\t', ' ');

String _textBeforeJson(String raw) {
  final brace = raw.indexOf('{');
  if (brace >= 0) return raw.substring(0, brace).trim();
  return raw.trim();
}

/// JSON extraction: finds balanced {…} objects respecting strings, code
/// fences and (tolerantly) trailing commas. When the model emitted several
/// objects, prefers the one carrying a non-empty "reply" ("the speech part of
/// the JSON") — small models sometimes emit a stub `{}` or a junk object
/// first. Everything after the chosen object's closing brace is ignored.
Map<String, dynamic>? _parseJson(String text) {
  if (text.trim().isEmpty) return null;
  var noFence =
      text.replaceAll('```json', '').replaceAll('```', '').trim();
  // Old wire format may still wrap the JSON in <json>…</json> tags.
  noFence = noFence.replaceAll('<json>', '').replaceAll('</json>', '').trim();

  Map<String, dynamic>? fallback;
  for (final objText in _extractJsonObjects(noFence)) {
    final candidate = objText.replaceAll(RegExp(r',(?=\s*[}\]])'), '');
    Object? decoded;
    try {
      decoded = jsonDecode(candidate);
    } catch (_) {}
    if (decoded is! Map) continue;
    final map =
        decoded.map((k, v) => MapEntry(k.toString(), v));
    final reply = map['reply'];
    if (reply is String && reply.trim().isNotEmpty) return map;
    fallback ??= map;
  }
  return fallback;
}

/// Returns every complete (balanced) `{…}` object in [text], in order.
/// String-aware: braces inside quoted strings and escaped quotes don't count.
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
      if (c == 92 /* \ */) {
        escape = true;
        continue;
      }
      if (c == 34 /* " */) {
        inString = !inString;
        continue;
      }
      if (inString) continue;
      if (c == 123 /* { */) depth++;
      if (c == 125 /* } */) {
        depth--;
        if (depth == 0) {
          end = i;
          break;
        }
      }
    }
    if (end < 0) break; // unterminated object — stop scanning
    objects.add(text.substring(start, end + 1));
    idx = end + 1;
  }
  return objects;
}

List<String> _stringList(Object? v) {
  if (v is! List) return const [];
  return v
      .whereType<String>()
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
}

/// Fallback: extract the suggestion from raw text when JSON decoding failed.
/// Prefers the singular `suggested_reply: "…"` (new format), falls back to the
/// plural array `suggested_replies: [ ... ]` (legacy format).
List<String> _extractSuggestedFromText(String raw) {
  final singleRe = RegExp(
    r'"?suggested[_\s]*reply"?\s*:\s*"((?:[^"\\]|\\.)*)"',
    caseSensitive: false,
  );
  final single = singleRe.firstMatch(raw);
  if (single != null) {
    final s = _unescapeJson(single.group(1)!).trim();
    if (s.isNotEmpty) return [s];
  }
  final re = RegExp(
    r'suggested[_\s]*replies\s*:\s*\[(.*?)\]',
    caseSensitive: false,
    dotAll: true,
  );
  final match = re.firstMatch(raw);
  if (match == null) return const [];
  final inner = match.group(1) ?? '';
  final strRe = RegExp(r'"([^"]+)"');
  return strRe.allMatches(inner).map((m) => m.group(1)!).toList();
}
