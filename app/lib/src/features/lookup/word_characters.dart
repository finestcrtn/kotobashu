// What counts as a character inside a word.
//
// The lookup engine used to take this from the dictionary: the store records the
// characters that appear in its headwords and the scanner expands through those.
// That was a step towards language-agnosticism and it was still wrong, in a way
// that only showed up once inflections were handled.
//
// **A dictionary of base forms does not contain the letters its inflections
// use.** A dictionary of `job` and `study` has no `d` and no `e`, so a scan
// bounded by its alphabet stopped three characters into "studied" and the word
// was never offered to the matcher at all. Every plural failed for that reason,
// and it would have failed for any dictionary whose base forms happen not to
// cover every letter — a failure with nothing to indicate it.
//
// So the boundary is Unicode's, not the dictionary's: a character is inside a
// word if it is a letter, a combining mark, a digit, a hyphen or an apostrophe.
// That is a statement about writing systems, not about any language, and it holds
// for a script nobody has a dictionary for yet. Japanese is covered by the same
// test — ー (U+30FC, the long vowel mark), 々 (iteration mark) and ヶ are all
// letters or modifier letters — which is why this replaces the Japanese-specific
// character test rather than sitting beside it.
//
// What the dictionary still decides is everything that matters: which of these
// words *resolve*. A wider scan only ever produces more candidates, and a
// candidate is worthless unless the dictionary has it.
library;

/// Matches a single character that can appear inside a word.
///
/// `\p{L}` letters covers Latin, Cyrillic, Greek, kana, kanji and every other
/// script, plus modifier letters like ー and 々 which Japanese needs.
/// `\p{M}` keeps combining marks attached to their base letter, and `\p{N}`
/// keeps "3M" and "COVID19" whole. The two connectors are there for English
/// ("well-known", "don't") and cost one character class.
final RegExp kWordCharacter = RegExp(r"[\p{L}\p{M}\p{N}'’\-]", unicode: true);

/// True when [codeUnit] can be part of a word in any script.
bool isWordCharacter(int codeUnit) =>
    kWordCharacter.hasMatch(String.fromCharCode(codeUnit));

/// Matches a word character or the space between words.
final RegExp kWordOrSpace =
    RegExp(r"[\p{L}\p{M}\p{N}'’\- ]", unicode: true);

/// True when a scan may pass through [codeUnit]: a word character, or a space.
///
/// The space is included so a scan can CROSS a word boundary, which is what makes
/// a multi-word entry reachable: this dictionary has 1,967 phrases, and a run that
/// stopped at the space could only ever look inside one word. It does not make a
/// space part of a word — `_wordSpans` splits the run back into words, and a
/// candidate has to begin and end on a letter.
bool isWordCharacterOrSpace(int codeUnit) =>
    kWordOrSpace.hasMatch(String.fromCharCode(codeUnit));

/// The space, which no script puts inside a word.
const int kSpaceCodeUnit = 0x20;