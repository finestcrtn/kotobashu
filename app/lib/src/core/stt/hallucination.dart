/// Detects whisper hallucinations and anomalous transcriptions.
class HallucinationFilter {
  /// Known whisper hallucination phrases.
  static const _blocklist = <String>[
    'ご視聴ありがとうございました',
    'ご視聴ありがとうございます',
    'チャンネル登録',
    'おやすみなさい',
    'thank you for watching',
    'subtitles by',
    'thanks for watching',
    'продолжение следует',
    'subscribe',
  ];

  /// Common romaji patterns that indicate Japanese spoken but transcribed
  /// as Latin characters by whisper. Maps romaji to kana equivalents.
  static const _romajiPatterns = <String>[
    'ohio', 'ohayou', 'konnichiwa', 'konbanwa', 'sayonara',
    'arigatou', 'sumimasen', 'gomennasai', 'itadakimasu',
    'gochisousama', 'desu', 'masu', 'deshita', 'mashita',
    'watashi', 'anata', 'kore', 'sore', 'are',
    'nani', 'doko', 'itsu', 'doushite', 'wakarimasen',
    'hai', 'iie', 'chotto', 'daijoubu', 'okagesama',
    'gozaimasu', 'onegaishimasu', 'yoroshiku', 'dozo',
    'tadaima', 'okaeri', 'ittekimasu', 'itterasshai',
    'oyasumi', 'ohayou', 'konnichiwa',
    'cafe', 'menu', 'coffee',
  ];

  /// Checks if [text] is a hallucination given [audioLength].
  static bool isHallucination(String text, {required Duration audioLength}) {
    final t = text.toLowerCase().trim();
    if (t.isEmpty) return false;

    // Blocklist check.
    for (final b in _blocklist) {
      if (t.contains(b.toLowerCase())) return true;
    }

    // Repetition check: if >55% of trigrams repeat, it's a hallucination.
    if (_repetitionRatio(text) > 0.55) return true;

    // Speed check: too many chars for the audio length.
    if (audioLength.inMilliseconds > 0) {
      final charsPerSec = text.runes.length / audioLength.inMilliseconds * 1000;
      if (audioLength.inMilliseconds < 1500 && charsPerSec > 20) return true;
    }

    return false;
  }

  /// Returns true if [text] looks like romanized Japanese (romaji).
  /// Useful when target language is Japanese but whisper outputs Latin.
  static bool looksLikeRomaji(String text) {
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
      for (final pattern in _romajiPatterns) {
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
