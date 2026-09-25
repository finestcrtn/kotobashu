import 'dart:convert';

/// Lightweight token estimate used for context budgeting, without a real
/// tokenizer. Meaningfully accurate for a teaching app: CJK characters ~1
/// token each (Japanese is roughly 1 token per kana/kanji), ~4 chars per token
/// for ASCII, ~2 chars per token for other scripts. This drives the
/// opencode-style "compaction when the request approaches the window" budget.
int estimateTokens(Object value) {
  final text = value is String ? value : jsonEncode(value);
  var cjk = 0;
  var ascii = 0;
  var other = 0;
  for (final r in text.runes) {
    if (_isCjkOrSymbol(r)) {
      cjk++;
    } else if (r <= 0x7F) {
      ascii++;
    } else {
      other++;
    }
  }
  return cjk + (other / 2).ceil() + (ascii / 4).ceil();
}

bool _isCjkOrSymbol(int r) =>
    (r >= 0x4E00 && r <= 0x9FFF) || // CJK unified ideographs
    (r >= 0x3040 && r <= 0x30FF) || // Hiragana + Katakana
    (r >= 0xAC00 && r <= 0xD7AF) || // Hangul syllables
    (r >= 0x2E80 && r <= 0x2FDF) || // radicals + compat forms
    (r >= 0xFF00 && r <= 0xFFEF); // full-width forms (。、！！)

/// Trims [text] so its estimated token count stays under [maxTokens], cutting
/// at a code-point boundary. Used to cap stored summaries.
String capByTokens(String text, int maxTokens) {
  var tokens = 0;
  final buf = StringBuffer();
  for (final r in text.runes) {
    final t = estimateTokens(String.fromCharCode(r));
    if (tokens + t > maxTokens) break;
    tokens += t;
    buf.writeCharCode(r);
  }
  return buf.toString();
}