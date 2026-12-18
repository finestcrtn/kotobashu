// Output guards for the two "How to say that" calls.
//
// Small local models ignore formatting rules sometimes, so nothing from a raw
// completion is shown until it has passed these guards. Plain text in, plain
// text out; no JSON parsing, no markup.

/// Translation is one short line: fences, enclosing quotes and newlines are
/// removed, and an echo of the native phrase is treated as a failure.
const int kMaxHowToSayTranslationChars = 240;

/// Explanation is compact enough to read next to the translation in a popup.
const int kMaxHowToSayExplanationChars = 700;

String _stripWrapping(String raw) {
  var t = raw.trim();
  if (t.startsWith('```')) {
    final firstBreak = t.indexOf('\n');
    if (firstBreak > 0) {
      t = t.substring(firstBreak + 1);
      final fence = t.lastIndexOf('```');
      if (fence >= 0) t = t.substring(0, fence);
      t = t.trim();
    }
  }
  if (t.length >= 2 &&
      ((t.startsWith('"') && t.endsWith('"')) ||
          (t.startsWith('「') && t.endsWith('」')) ||
          (t.startsWith("'") && t.endsWith("'")))) {
    t = t.substring(1, t.length - 1).trim();
  }
  return t;
}

bool _isRefusal(String t) {
  final lower = t.toLowerCase();
  return lower == '(none)' ||
      lower == '(нет)' ||
      lower == '(keine)' ||
      lower.startsWith('i cannot') ||
      lower.startsWith('i can\'t');
}

String? _cap(String t, int limit) {
  if (t.length <= limit) return t;
  final cut = t.lastIndexOf(' ', limit);
  final end = cut > limit ~/ 2 ? cut : limit;
  return '${t.substring(0, end).trimRight()}…';
}

/// Cleans the translation call's output. Returns null for junk so the popup
/// can show a retry instead of a broken "translation".
String? cleanHowToSayTranslation(String raw, {required String original}) {
  var t = _stripWrapping(raw).replaceAll('\n', ' ').replaceAll('\r', ' ');
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.isEmpty || t == original.trim() || _isRefusal(t)) return null;
  return _cap(t, kMaxHowToSayTranslationChars);
}

/// Cleans the explanation call's output. An explanation that merely repeats
/// the translation is useless, so it is rejected like an empty reply.
String? cleanHowToSayExplanation(String raw, {required String original}) {
  final t = _stripWrapping(raw);
  if (t.isEmpty || t == original.trim() || _isRefusal(t)) return null;
  return _cap(t, kMaxHowToSayExplanationChars);
}
