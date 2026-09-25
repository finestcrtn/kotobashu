// Japanese text utilities for the word-lookup feature (Phase 11).
//
// Pure, synchronous, dependency-free Dart (no Flutter imports) so it runs off
// the UI isolate and is trivially unit-testable. Mirrors the core helpers of
// Yomitan's `ext/js/language/ja/japanese.js`: mora splitting, katakana→hiragana
// normalization (used ONLY for internal comparison, never displayed), and
// furigana distribution with the whole-term fallback.
library;

/// A furigana segment: [text] is the term characters it covers and [reading]
/// is the ruby to show above them ('' when the text is already kana).
class FuriganaSegment {
  const FuriganaSegment(this.text, this.reading);
  final String text;
  final String reading;

  @override
  bool operator ==(Object other) =>
      other is FuriganaSegment &&
      other.text == text &&
      other.reading == reading;
  @override
  int get hashCode => Object.hash(text, reading);
  @override
  String toString() => reading.isEmpty ? text : '$text($reading)';
}

/// True when [c] is a Japanese word character for the purposes of tap-lookup:
/// kanji, hiragana, katakana, the long-vowel mark ー, the repeat mark 々, the
/// iteration marks ヽヾゝゞ, and the middle dot ・ (used inside names). Latin,
/// digits, and ordinary punctuation end a word run.
bool isJapaneseWordChar(int c) {
  if (c >= 0x3040 && c <= 0x309F) return true; // Hiragana
  if (c >= 0x30A0 && c <= 0x30FF) return true; // Katakana + ー・
  if (c >= 0x4E00 && c <= 0x9FFF) return true; // CJK unified (kanji)
  if (c >= 0x3400 && c <= 0x4DBF) return true; // CJK ext A
  if (c >= 0xF900 && c <= 0xFAFF) return true; // CJK compatibility
  if (c >= 0xFF66 && c <= 0xFF9F) return true; // Half-width katakana
  if (c == 0x3005 || c == 0x303B) return true; // 々 〻
  if (c == 0x30FC || c == 0x30FB) return true; // ー ・
  if (c == 0x3099 || c == 0x309A) return true; // dakuten/handakuten combining
  return false;
}

/// True when [text] contains at least one Japanese word character.
bool containsJapanese(String text) {
  for (final c in text.codeUnits) {
    if (isJapaneseWordChar(c)) return true;
  }
  return false;
}

/// The maximal run of Japanese word characters in [text] that contains
/// [index], as `[start, end)` (both clamped). Returns null when the character
/// at [index] is not a Japanese word character.
List<int>? japaneseRunContaining(String text, int index) {
  if (index < 0 || index >= text.length) return null;
  if (!isJapaneseWordChar(text.codeUnitAt(index))) return null;
  var start = index;
  while (start > 0 && isJapaneseWordChar(text.codeUnitAt(start - 1))) {
    start--;
  }
  var end = index + 1;
  while (end < text.length && isJapaneseWordChar(text.codeUnitAt(end))) {
    end++;
  }
  return [start, end];
}

/// Converts katakana to hiragana (used for comparison, never for display).
String convertKatakanaToHiragana(String text) {
  final sb = StringBuffer();
  for (final c in text.codeUnits) {
    // ァ(0x30A1) … ヶ(0x30F6) shifts into the hiragana block. The long-vowel
    // mark ー and middle dot ・ are outside this range and pass through.
    if (c >= 0x30A1 && c <= 0x30F6) {
      sb.writeCharCode(c - 0x60);
    } else {
      sb.writeCharCode(c);
    }
  }
  return sb.toString();
}

/// Splits kana text into morae: a small kana (ゃゅょぁぃぅぇぉゎヵヶ and the
/// katakana equivalents) attaches to the previous mora; with no predecessor it
/// starts its own mora. Code-point safe (iterates runes, not UTF-16 units).
List<String> getKanaMorae(String text) {
  final morae = <String>[];
  for (final r in text.runes) {
    if (_isSmallKana(r) && morae.isNotEmpty) {
      morae[morae.length - 1] += String.fromCharCode(r);
    } else {
      morae.add(String.fromCharCode(r));
    }
  }
  return morae;
}

bool _isSmallKana(int r) {
  const small = <int>{
    0x3041, 0x3043, 0x3045, 0x3047, 0x3049, // ぁぃぅぇぉ
    0x3083, 0x3085, 0x3087, 0x308E, // ゃゅょゎ
    0x30A1, 0x30A3, 0x30A5, 0x30A7, 0x30A9, // ァィゥェォ
    0x30E3, 0x30E5, 0x30E7, 0x30EE, // ャュョヮ
    0x30F5, 0x30F6, // ヵヶ
  };
  return small.contains(r);
}

/// Whether [c] is a kana character (hiragana or katakana, incl. half-width).
bool isKanaChar(int c) =>
    (c >= 0x3040 && c <= 0x309F) ||
    (c >= 0x30A0 && c <= 0x30FF) ||
    (c >= 0xFF66 && c <= 0xFF9F);

/// Whether [c] is a kanji character.
bool isKanjiChar(int c) =>
    (c >= 0x4E00 && c <= 0x9FFF) ||
    (c >= 0x3400 && c <= 0x4DBF) ||
    (c >= 0xF900 && c <= 0xFAFF);

/// Distributes [reading] across [term]'s characters to produce ruby segments.
///
/// Deliberately conservative (never shows wrong furigana):
/// - term already kana (or reading == term) → one segment, no ruby;
/// - term is kanji with a trailing kana (okurigana, e.g. 食べる/たべる) → the
///   kana tail matches the reading tail, the kanji gets the rest;
/// - everything else (irregular readings, mixed scripts, alignment failure) →
///   the ENTIRE reading above the whole term — the same fallback Yomitan uses.
List<FuriganaSegment> distributeFurigana(String term, String reading) {
  if (reading.isEmpty || reading == term) {
    return [FuriganaSegment(term, '')];
  }

  final normReading = convertKatakanaToHiragana(reading);
  final termEndsInKana = isKanaChar(term.codeUnitAt(term.length - 1));

  // Okurigana split: trailing kana run of the term consumes the matching tail
  // of the reading (normalized); the leading part gets the rest.
  if (termEndsInKana) {
    var kanaStart = term.length - 1;
    while (kanaStart > 0 && isKanaChar(term.codeUnitAt(kanaStart - 1))) {
      kanaStart--;
    }
    final okurigana = convertKatakanaToHiragana(term.substring(kanaStart));
    if (normReading.endsWith(okurigana) &&
        normReading.length > okurigana.length) {
      final stem = term.substring(0, kanaStart);
      final stemReading = reading.substring(0, normReading.length - okurigana.length);
      return [FuriganaSegment(stem, stemReading), FuriganaSegment(term.substring(kanaStart), '')];
    }
  }

  // Whole-term fallback (covers kanji compounds, irregular readings, and any
  // alignment failure): one ruby segment over the entire term.
  return [FuriganaSegment(term, reading)];
}