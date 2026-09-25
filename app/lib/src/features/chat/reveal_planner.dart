/// Pure-Dart planner that turns arbitrary text (Japanese, English, mixed)
/// into weighted reveal tokens and maps audio progress to how much text
/// should be visible. No Flutter imports — unit-testable.
class RevealToken {
  /// End index (exclusive) in the original string. Revealing through this
  /// token means showing `original.substring(0, end)` — the exact original
  /// text, never re-joined or re-formatted.
  final int end;

  /// Weight scales with how long this token takes to speak. For each token
  /// the weight equals its character count (a Japanese character, or a
  /// Latin word's characters), so the audio duration is distributed in
  /// proportion to how much text is spoken at a given moment.
  final int weight;

  const RevealToken(this.end, this.weight);
}

class TextRevealPlanner {
  final String text;
  late final List<RevealToken> tokens;
  late final int totalWeight;

  TextRevealPlanner(this.text) {
    tokens = _tokenize(text);
    var w = 0;
    for (final t in tokens) {
      w += t.weight;
    }
    totalWeight = w;
  }

  /// How many tokens should be visible given an audio progress in [0, 1].
  /// Revealed tokens are always shown fully (cut at token boundaries), so
  /// no word or character is ever shown "half-way".
  int tokenCountForProgress(double progress) {
    if (tokens.isEmpty) return 0;
    final target = progress.clamp(0.0, 1.0) * totalWeight;
    var acc = 0;
    for (var i = 0; i < tokens.length; i++) {
      acc += tokens[i].weight;
      if (acc >= target) return i + 1;
    }
    return tokens.length;
  }

  /// The text that should be displayed when the first [count] tokens are
  /// visible. Returns a prefix of the original string.
  String revealText(int count) {
    if (count <= 0 || tokens.isEmpty) return '';
    final clamped = count > tokens.length ? tokens.length : count;
    return text.substring(0, tokens[clamped - 1].end);
  }

  static List<RevealToken> _tokenize(String text) {
    final runes = text.runes.toList();
    final tokens = <RevealToken>[];
    int? wordStart;
    var codeUnit = 0;

    void closeWord(int end) {
      if (wordStart != null) {
        tokens.add(RevealToken(end, end - wordStart!));
        wordStart = null;
      }
    }

    for (var i = 0; i < runes.length; i++) {
      final r = runes[i];
      final unitLen = r > 0xFFFF ? 2 : 1;
      if (isWhitespaceRune(r)) {
        closeWord(codeUnit);
      } else if (isCjkRune(r)) {
        closeWord(codeUnit);
        tokens.add(RevealToken(codeUnit + unitLen, 1));
      } else {
        wordStart ??= codeUnit;
      }
      codeUnit += unitLen;
    }
    closeWord(codeUnit);
    return tokens;
  }

  static bool isWhitespaceRune(int r) {
    return r == 0x20 || r == 0x09 || r == 0x0A || r == 0x0D;
  }

  static bool isCjkRune(int r) =>
      (r >= 0x3000 && r <= 0x303F) || // CJK punctuation/symbols
      (r >= 0x3040 && r <= 0x30FF) || // Hiragana + Katakana
      (r >= 0x3400 && r <= 0x4DBF) || // CJK Extension A
      (r >= 0x4E00 && r <= 0x9FFF) || // CJK Unified Ideographs
      (r >= 0xF900 && r <= 0xFAFF) || // CJK Compatibility Ideographs
      (r >= 0xFF61 && r <= 0xFF9F);    // Halfwidth Katakana
}