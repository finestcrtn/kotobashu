// Word extraction shared by the translation-API lookup backend.
//
// The local engine has richer candidate generation (phrases, inflections,
// near matches). The API is asked for ONE word, so this stays deliberately
// simple: expand from the tapped character over Unicode word characters.
library;

import 'word_characters.dart';
import 'word_resolver.dart';

/// The single word containing [tapIndex], or the word just after a tapped gap.
///
/// Returns null for punctuation, an out-of-range tap, or trailing whitespace.
TappedWord? tappedWord(String text, int tapIndex) {
  if (tapIndex < 0 || tapIndex >= text.length) return null;
  var i = tapIndex;
  // Tapping a gap should reach the following word, not do nothing.
  if (!isWordCharacter(text.codeUnitAt(i))) {
    while (i < text.length && text.codeUnitAt(i) == kSpaceCodeUnit) i++;
    if (i >= text.length || !isWordCharacter(text.codeUnitAt(i))) return null;
  }
  var start = i;
  var end = i + 1;
  while (start > 0 && isWordCharacter(text.codeUnitAt(start - 1))) start--;
  while (end < text.length && isWordCharacter(text.codeUnitAt(end))) end++;
  return (word: text.substring(start, end), start: start, end: end);
}
