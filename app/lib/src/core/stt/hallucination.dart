import '../lang/pack_checks.dart';

/// Detects whisper hallucinations and anomalous transcriptions.
///
/// The two lists are per language pack (see `PackChecks`) and default to the
/// shipped eng-jp ones, so every existing call site behaves exactly as before.
/// They are not defaulted by a mutable static, because a mutable static here
/// would be shared process-wide and a test for one pack would silently change
/// the behaviour of another.
class HallucinationFilter {
  /// Checks if [text] is a hallucination given [audioLength].
  static bool isHallucination(
    String text, {
    required Duration audioLength,
    List<String>? blocklist,
    bool allowRepeats = false,
  }) {
    final t = text.toLowerCase().trim();
    if (t.isEmpty) return false;

    // Blocklist check.
    for (final b in blocklist ?? PackChecks.defaultHallucinationBlocklist) {
      if (t.contains(b.toLowerCase())) return true;
    }

    // Repetition check: if >55% of trigrams repeat, it's usually a
    // hallucination. Users practising a language legitimately say the same
    // phrase several times, so Android push-to-talk skips this check and
    // relies on the blocklist instead.
    if (!allowRepeats && _repetitionRatio(text) > 0.55) return true;

    // Speed check: too many chars for the audio length.
    if (audioLength.inMilliseconds > 0) {
      final charsPerSec = text.runes.length / audioLength.inMilliseconds * 1000;
      if (audioLength.inMilliseconds < 1500 && charsPerSec > 20) return true;
    }

    return false;
  }

  /// Returns true if [text] looks like romanized Japanese (romaji).
  /// Useful when target language is Japanese but whisper outputs Latin.
  ///
  /// Meaningless for a non-Japanese target, and the caller is expected to have
  /// gated on the target script already — this measures a Whisper mishearing,
  /// not the target language.
  static bool looksLikeRomaji(String text, {List<String>? patterns}) {
    final lower = text.toLowerCase().trim();
    if (lower.isEmpty) return false;

    // Must be mostly Latin characters.
    final latinCount = lower.runes.where((r) =>
        (r >= 0x61 && r <= 0x7A) || (r >= 0x41 && r <= 0x5A)).length;
    final total = lower.runes.length;
    if (total == 0) return false;
    if (latinCount / total < 0.7) return false; // Not mostly Latin

    // Check if it matches romaji patterns.
    final words = lower.split(RegExp(r'[\s,.!?]+'));
    var matches = 0;
    for (final word in words) {
      if (word.isEmpty) continue;
      for (final pattern in patterns ?? PackChecks.defaultRomajiPatterns) {
        if (word.contains(pattern)) {
          matches++;
          break;
        }
      }
    }

    // If >30% of words match romaji patterns, it's likely romaji.
    return words.isNotEmpty && matches / words.length > 0.3;
  }

  static double _repetitionRatio(String s) {
    if (s.runes.length < 9) return 0;
    final cs = s.runes.toList();
    final seen = <String>{};
    var total = 0, dup = 0;
    for (var i = 0; i + 3 <= cs.length; i++) {
      final g = String.fromCharCodes(cs.sublist(i, i + 3));
      total++;
      if (!seen.add(g)) dup++;
    }
    return total == 0 ? 0 : dup / total;
  }
}
