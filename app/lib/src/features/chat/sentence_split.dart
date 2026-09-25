/// Splits a fully-received spoken reply into subtitle-box sentences.
///
/// Pure and data-driven: it never touches the brain, TTS or STT. The subtitle
/// box pages through the result one sentence at a time, and TTS streams the
/// same reply via its own batch buffer — the two stay independent.
///
/// Contract: `split(...).join('')` returns the original text byte-for-byte
/// (modulo leading/trailing whitespace of the whole string). Inter-sentence
/// whitespace — the space after ". " in "I guess. Are you" — is folded into
/// the sentence it follows as trailing whitespace, so rejoining never loses a
/// space the way trimming both ends of every sentence did.
class SentenceSplitter {
  SentenceSplitter._();

  /// A single sentence this long (no terminator in sight) gets cut so one
  /// subtitle page never becomes a giant paragraph.
  static const int _hardCapChars = 80;

  static List<String> split(String text) {
    final t = text.trim();
    if (t.isEmpty) return const [];

    final parts = <String>[];
    final buf = StringBuffer();
    var i = 0;
    while (i < t.length) {
      final termLen = _terminatorAt(t, i);
      if (termLen > 0) {
        // Keep the terminator run attached to the sentence it closes, plus
        // any whitespace right after it (the inter-sentence gap). Channels
        // this way the next sentence starts at real content, and joining
        // reconstructs ". Are" instead of collapsing it to ".Are".
        buf.write(t.substring(i, i + termLen));
        i += termLen;
        var j = i;
        while (j < t.length && _isSpace(t.codeUnitAt(j))) {
          j++;
        }
        buf.write(t.substring(i, j));
        i = j;
        final seg = buf.toString();
        if (seg.isNotEmpty) parts.add(seg);
        buf.clear();
        continue;
      }
      buf.writeCharCode(t.codeUnitAt(i));
      i++;
      // No terminator yet but the sentence grew too long: cut at a natural
      // boundary so a single page never becomes a wall of text.
      _cutIfLong(buf, parts);
    }
    if (buf.isNotEmpty) parts.add(buf.toString());
    return parts;
  }

  /// Length of a terminator run at [i], or 0 when it is content.
  /// `.` is a terminator, but decimals like `3.5` keep the dot (digit before
  /// and after are content, not a sentence end).
  static int _terminatorAt(String t, int i) {
    if (t.codeUnitAt(i) == 0x2E) {
      final prev = i - 1;
      final next = i + 1;
      final decimal = prev >= 0 &&
          next < t.length &&
          _isDigit(t.codeUnitAt(prev)) &&
          _isDigit(t.codeUnitAt(next));
      if (decimal) return 0;
    }
    var run = 0;
    while (i + run < t.length && _isTerminatorChar(t.codeUnitAt(i + run))) {
      run++;
    }
    return run;
  }

  static bool _isTerminatorChar(int c) =>
      c == 0x3002 || // 。
      c == 0xFF01 || // ！
      c == 0xFF1F || // ？
      c == 0x21 || // !
      c == 0x3F || // ?
      c == 0x2E || // .
      c == 0x2026 || // …
      c == 0x0A; // \n

  static bool _isDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

  /// Horizontal whitespace that separates sentences: space, tab, and the
  /// ideographic space (U+3000).
  static bool _isSpace(int c) => c == 0x20 || c == 0x09 || c == 0x3000;

  static void _cutIfLong(StringBuffer buf, List<String> out) {
    if (buf.length < _hardCapChars) return;
    final s = buf.toString();
    final space = s.lastIndexOf(' ');
    if (space > 0) {
      // Cut just past the space so the gap stays attached to the cut
      // sentence (trailing) instead of becoming a lost leading space on
      // the next one.
      out.add(s.substring(0, space + 1));
      buf.clear();
      buf.write(s.substring(space + 1));
    } else {
      out.add(s.substring(0, _hardCapChars));
      buf.clear();
      buf.write(s.substring(_hardCapChars));
    }
  }
}