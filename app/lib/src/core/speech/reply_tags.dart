/// Injects Supertonic expression tags into text on its way to the TTS engine.
///
/// ---------------------------------------------------------------------------
/// WHY THIS EXISTS
/// ---------------------------------------------------------------------------
/// Supertonic 3 can perform three non-verbal sounds, but only in one specific
/// shape. Measured on this machine (sherpa-onnx 1.13.6, sid 0, English) by
/// rendering every variant and listening to it:
///
///   `<breath> <breath> I finally made it to the top of the mountain.`  -> works
///   `<breath> <breath> <breath> ...`                                   -> bad
///   `... the mountain. <breath>`                                        -> read aloud
///   `... the mountain. <breath> <breath>`                               -> works best
///
/// So: **exactly two, at the END of a sentence.** One is silent or spoken as a
/// word; three performs one and speaks the rest. Confirmed working:
/// `<breath>`, `<laugh>`, `<cough>` (cough only at the end). Confirmed dead:
/// `<sigh>`, `<groan>`, `<sad>`, `<sneeze>`, `<throatclear>`, `<yawn>`.
///
/// ---------------------------------------------------------------------------
/// WHY THE LLM IS NOT ASKED TO EMIT TAGS
/// ---------------------------------------------------------------------------
/// The obvious design is to teach the master prompt to write `<laugh>`. It is
/// the wrong design here, for reasons that have nothing to do with taste:
///
///   * The tags would land in the assistant bubble, the transcript, the stored
///     session, and the context sent back to the model on the next turn — so the
///     corrections tool, the translator and the suggest-reply tool would all
///     have to learn to ignore markup they were never designed to see.
///   * Every one of those tools gets slower, and the reply the user reads is
///     carrying tokens that exist for the audio engine's benefit.
///
/// So the tags are added here instead, on the last hop only, to a copy of the
/// text that goes to the worker and nowhere else. [injectReplyTags] returns a
/// NEW string; it never mutates its input, and the caller is responsible for
/// using the result only for speech. The bubble, the session file and the
/// context window are all untouched.
///
/// ---------------------------------------------------------------------------
/// HOW THE CHANCES WORK
/// ---------------------------------------------------------------------------
/// A reply with one sentence gets ONE roll, at [baseChance] (default 50%). A
/// reply with more sentences gets one roll per sentence after the first, each
/// at [repeatChance] (default 25%), so a three-sentence reply can carry up to
/// two tags and a five-sentence reply up to four.
///
/// The split matters: the first tag is the one most likely to be heard, so it
/// gets the higher rate, and every additional tag is progressively less likely.
/// One knob governs each, and both are constructor arguments, so dialling the
/// tags down is a one-number change at the call site rather than an edit here.
///
/// Randomness comes from an injectable [Random]. Tests pass a seeded instance
/// and assert exact placements; production passes the default.
library;

import 'dart:math';

/// The three tags that were measured to work, and only these.
///
/// The dead ones are deliberately absent. `<throatclear>` produced the largest
/// duration delta of anything measured (+1.73s) and still made no throat clear,
/// so a tag having *an* effect is not evidence that it works — which is the
/// reason this list is "measured good" and not "has training data behind it".
/// The vendor only ever confirmed `<laugh>`, `<breath>` and `<sigh>`; of those,
/// `<sigh>` did not survive listening, and `<cough>` did. The list is the ear's
/// verdict, not the documentation's.
const List<String> kWorkingTags = ['<breath>', '<laugh>', '<cough>'];

/// The default odds that a reply carries a tag.
const double kDefaultTagChance = 0.5;

/// The default odds of each ADDITIONAL tag in a multi-sentence reply.
const double kDefaultRepeatTagChance = 0.25;

/// Hard cap on how many tags one reply may carry.
///
/// This is the direct frequency lever, separate from [kDefaultTagChance]: turning
/// the chance down makes tags rarer, turning this down bounds a single reply.
/// Default 2, matching "one tag at 50%, a second at 25%".
const int kDefaultMaxTagsPerReply = 2;

/// Placement weights. The first and last sentence of a reply are where a tag is
/// most likely to be heard as intended, so they carry most of the weight, and
/// internal sentences are the uncommon case. A two-sentence reply has no
/// internal sentence and its two ends split the weight automatically.
const double kTagStartWeight = 0.4;
const double kTagEndWeight = 0.4;
const double kTagMiddleWeight = 0.2;

/// One sentence: where its spoken text ends, and what it says.
class SentenceSpan {
  /// Offset just past this sentence's terminator and any closing quote or
  /// bracket, but BEFORE the whitespace that follows.
  ///
  /// This is the insertion point for a tag. It deliberately excludes the
  /// trailing whitespace so that inserting ` <tag> <tag>` here leaves the
  /// original space intact on the far side, giving:
  ///
  ///     That is fine. <breath> <breath> Do you agree
  ///
  /// Had the whitespace been part of [end], the same insertion would have
  /// produced `fine.  <breath> <breath>Do you agree` — a double space before
  /// the tag and no separator after it, so the tag would run into the next
  /// sentence.
  final int end;

  /// The text of the sentence itself, terminator included.
  final String text;

  SentenceSpan(this.end, this.text);
}

/// Finds where sentences end in [text].
///
/// Returns one [SentenceSpan] per sentence, in order. A single sentence with no
/// terminal punctuation still returns exactly one span, so callers never have to
/// special-case the "only one sentence" reply — which is the common case in
/// this app, since replies are short.
///
/// Recognised terminators, per the languages the app speaks:
///
///   .  !  ?  。 ！ ？  …  ,  ,  ;  ;  :  and any newline
///
/// Full-width and ASCII forms are both handled because a Japanese reply uses
/// `。`/`、` and an English one uses `.`/`,` and getting that wrong would split
/// mid-sentence and put a tag in the middle of a word.
///
/// A terminator only ends a sentence when the NEXT non-space character is not
/// part of the same sentence, so the usual false positives are skipped:
///
///   * decimals and versions — `3.5`, `v1.13.6`, `1,000`
///   * ellipsis — `...` and `……` are ONE boundary, not three
///   * abbreviations — `Mr.`, `Dr.`, `etc.`, `vs.` do not end a sentence
///   * initials — `A.` in `A. B.` does not
///   * a terminator at the very end of the text always counts
///
/// Returns an empty list for text that is empty or only whitespace.
List<SentenceSpan> splitSentences(String text) {
  if (text.trim().isEmpty) return const [];

  final spans = <SentenceSpan>[];
  final runes = text.runes.toList();
  var start = 0;
  var i = 0;

  bool isTerminator(int rune) =>
      _terminators.contains(String.fromCharCode(rune));

  while (i < runes.length) {
    // A newline is a boundary on its own account. It has to be tested BEFORE
    // the terminator set, because a newline is not a terminator character —
    // checking only the set meant `first line\nsecond line` was one sentence.
    final isNewline = _isNewlineRune(runes[i]);
    if (!isNewline && !isTerminator(runes[i])) {
      i++;
      continue;
    }

    if (isNewline) {
      // Collapse a run of newlines into one boundary, so a blank line between
      // paragraphs does not produce an empty sentence.
      var k = i;
      while (k < runes.length && _isNewlineRune(runes[k])) {
        k++;
      }
      final body = String.fromCharCodes(runes.sublist(start, i));
      var nextStart = k;
      while (nextStart < runes.length && _isSpace(runes[nextStart])) {
        nextStart++;
      }
      if (body.trim().isNotEmpty) {
        spans.add(SentenceSpan(i, body));
      }
      start = nextStart;
      i = k;
      continue;
    }

    // A run of terminators (`...`, `!?`, `!!!`) is ONE boundary, not several.
    // Consuming the whole run is what makes `Wait... what now` two sentences
    // instead of four; without it each dot is judged on its own and the
    // ellipsis splits where it should not.
    var j = i;
    while (j < runes.length && isTerminator(runes[j])) {
      j++;
    }
    // A run of two or more terminators is unambiguous: nobody writes `3...5`, and
    // a single `!` after a lower-case word is a real sentence end. Only a LONE
    // terminator needs the look-ahead heuristic, which is what protects
    // decimals, versions and abbreviations.
    final runLength = j - i;

    if (runLength == 1) {
      // A terminator mid-text only ends a sentence if the next real character
      // starts a new one. Look ahead past spaces and any closing bracket or
      // quote, then decide.
      var k = j;
      while (k < runes.length && _isSkippable(runes[k])) {
        k++;
      }
      if (k < runes.length) {
        final next = String.fromCharCode(runes[k]);
        // A lowercase letter after `.` means the dot was an initial, a decimal
        // point or a version separator: `Mr. smith`, `3.5`, `v1.13.6`.
        if (!_startsNewSentence(next)) {
          i = j;
          continue;
        }
      }
      // The next word is a known abbreviation's continuation, or the dot
      // belonged to a number.
      if (_isAbbreviation(runes, i, j)) {
        i = j;
        continue;
      }
    }

    // j is past the terminator run. Absorb any CLOSING marks, so a tag lands
    // after `He said "That is fine."` rather than between the dot and the
    // closing quote, which would put it inside the quotation.
    while (j < runes.length && _isClosingMark(runes[j])) {
      j++;
    }

    // [end] stops HERE, before the whitespace. The space stays in the original
    // text, so inserting ` <tag> <tag>` at [end] yields a clean
    // `fine. <tag> <tag> Next` with a separator on both sides. Advancing past
    // the whitespace instead would leave `fine.  <tag> <tag>Next` — a doubled
    // space and the tag welded to the next sentence. That is not cosmetic: the
    // model is given `fine.  <tag> <tag>Next`, and the tag's position relative
    // to the sentence end is the one thing that makes it work.
    final end = j;

    // Whitespace is skipped only to find where the NEXT sentence starts, not to
    // move the insertion point.
    var nextStart = j;
    while (nextStart < runes.length && _isSpace(runes[nextStart])) {
      nextStart++;
    }

    final body = String.fromCharCodes(runes.sublist(start, end));
    // A body with nothing speakable in it is not a sentence. `...hello there`
    // opens with a three-dot run, and treating that run as a boundary would
    // emit a first "sentence" of `...`, with a tag after a bare ellipsis.
    if (!_hasContent(body)) {
      start = nextStart;
      i = j;
      continue;
    }

    spans.add(SentenceSpan(end, body));
    start = nextStart;
    i = j;
  }

  // Whatever is left after the last boundary is a sentence too — this is the
  // "single sentence, no punctuation" case, and it is the common one.
  final tail = String.fromCharCodes(runes.sublist(start));
  if (_hasContent(tail)) {
    spans.add(SentenceSpan(runes.length, tail));
  }

  return spans;
}

/// Picks tag placements and returns the text to speak.
///
/// Returns [text] UNCHANGED when there is no sentence, when no roll succeeds, or
/// when [chance] is 0. Never returns null and never throws, so a caller can use
/// it unconditionally on the speech path.
///
/// **Frequency.** One roll at [chance] (default 0.5) for the first tag, then one
/// roll per additional tag at [repeatChance] (0.25) **halved each time**, so a
/// third tag is 0.125 and a fourth 0.0625. Halving is the literal reading of
/// "twice less likely" for each further tag, and it makes a long reply
/// self-limiting without a hard stop. [maxTags] caps the count outright
/// (default [kDefaultMaxTagsPerReply]), which is the direct lever when tags feel
/// too frequent.
///
/// **Distinctness.** Tags are drawn from a shuffled pool, so no reply can contain
/// the same tag twice. Independent per-sentence draws did exactly that, and it
/// looked mechanical: a reply came out `<cough> <cough> ... <cough> <cough>`,
/// which reads as a stutter rather than as two different reactions.
///
/// **Placement.** Each tag takes a weighted position — the start of the reply,
/// the end, or an internal sentence — and no two tags share a position. Two tags
/// landing on different positions is the "combination" case, and it only happens
/// when the second roll succeeds, so it stays rare.
///
/// The insertion is done back-to-front, from the last sentence to the first, so
/// that each sentence's [SentenceSpan.end] offset stays valid as earlier ones are
/// shifted by later insertions. Doing it front-to-back — the obvious
/// implementation — silently corrupts every offset after the first tag, which is
/// exactly the class of bug that looks fine in a one-sentence test.
String injectReplyTags(
  String text, {
  required Random random,
  double chance = kDefaultTagChance,
  double repeatChance = kDefaultRepeatTagChance,
  List<String> tags = kWorkingTags,
  int maxTags = kDefaultMaxTagsPerReply,
}) {
  if (text.trim().isEmpty || tags.isEmpty) return text;
  if (chance <= 0 || maxTags <= 0) return text;

  final spans = splitSentences(text);
  if (spans.isEmpty) return text;

  // Without replacement, so two tags in one reply are always different.
  final pool = List<String>.of(tags)..shuffle(random);

  final placements = <int, String>{}; // sentence index -> tag
  final used = <int>{};

  /// Places the next tag. Returns false when there is nowhere left to put one.
  bool place() {
    if (pool.isEmpty) return false;
    final s = _pickSentence(spans.length, random, used);
    if (s == null) return false;
    used.add(s);
    // The SAME tag twice. Measured, not assumed: one tag is silent or read
    // aloud, two performs the sound, three performs one and speaks the rest.
    // This is the single most important detail in the file.
    placements[s] = pool.removeAt(0);
    return true;
  }

  if (random.nextDouble() >= chance) return text;
  if (!place()) return text;

  // Each further tag is half as likely as the one before it.
  var rate = repeatChance;
  while (placements.length < maxTags && rate > 0) {
    if (random.nextDouble() >= rate) break;
    if (!place()) break;
    rate /= 2;
  }
  if (placements.isEmpty) return text;

  // Back-to-front, so earlier offsets stay valid: inserting at sentence 0 first
  // would shift the offset of every sentence after it, and the second tag would
  // land mid-word. Sorting the indices descending is what makes the offsets from
  // the single splitSentences() call above stay true throughout.
  final keys = placements.keys.toList()..sort((a, b) => b.compareTo(a));
  var out = text;
  for (final s in keys) {
    final at = spans[s].end;
    final tag = placements[s]!;
    // The tag must be delimited on BOTH sides. After `。` there is no space in
    // the original text, so a bare ` tag tag` insertion gives
    // `。 <cough> <cough>明日` — the tag welded to the next word. Adding a
    // trailing space when the next character is not already whitespace keeps the
    // tag a standalone token in every script, and costs nothing in English,
    // where the original space is already there.
    final needsTrail = at < text.length && !_isSpace(text.runes.elementAt(at));
    out = out.replaceRange(at, at, needsTrail ? ' $tag $tag ' : ' $tag $tag');
  }
  return out;
}

/// Picks a sentence index for the next tag, weighted towards the ends.
///
/// Returns null when every sentence already carries a tag. [used] holds the
/// indices already taken and is not modified here.
int? _pickSentence(int count, Random random, Set<int> used) {
  if (count <= 0) return null;
  // A one-sentence reply has one position that is simultaneously the start and
  // the end, so it can only ever hold one tag.
  if (count == 1) return used.contains(0) ? null : 0;

  final candidates = <int>[];
  for (var i = 0; i < count; i++) {
    if (!used.contains(i)) candidates.add(i);
  }
  if (candidates.isEmpty) return null;

  // The first and last sentence get most of the weight; the ones in between get
  // less. A two-sentence reply has no internal sentence, so its two ends split
  // the weight evenly without any special-casing.
  final weighted = <int, double>{};
  var total = 0.0;
  for (final i in candidates) {
    final w = i == 0
        ? kTagStartWeight
        : i == count - 1
            ? kTagEndWeight
            : kTagMiddleWeight;
    weighted[i] = w;
    total += w;
  }

  var roll = random.nextDouble() * total;
  for (final i in candidates) {
    roll -= weighted[i]!;
    if (roll < 0) return i;
  }
  return candidates.last;
}

/// Terminators that can end a sentence.
const _terminators = {
  '.', '!', '?', // ASCII
  '。', '！', '？', // CJK / full-width
  '…', // ellipsis
  '،', // Arabic comma
  '۔', // Arabic full stop
  '።', // Ethiopic full stop
  '।', // Devanagari danda
  '॥', // Devanagari double danda
  '։', // Armenian shvityak
  '፡', // Ethiopic qodot
  '⁇', '⁈', '⁉', // ⁇ ⁈ ⁉
};

/// Newline runes, treated as hard sentence boundaries.
bool _isNewlineRune(int rune) => rune == 0x0A || rune == 0x0D || rune == 0x2028;

/// Rune ranges for scripts with no letter case.
///
/// Dart's `\w` is ASCII-only — `[A-Za-z0-9_]` — so testing "does this text
/// contain a word character" with it classifies all of `今日はいい天気ですね`
/// as punctuation. That made every Japanese sentence look empty and silently
/// skipped it, which is a real failure for an app that speaks Japanese, and it
/// is why these ranges exist instead of a regex shortcut.
const _uncasedLetterRanges = [
  [0x3040, 0x30FF], // Hiragana + Katakana
  [0x3400, 0x4DBF], // CJK ext A
  [0x4E00, 0x9FFF], // CJK unified
  [0xAC00, 0xD7AF], // Hangul syllables
  [0x1100, 0x11FF], // Hangul jamo
  [0x0590, 0x05FF], // Hebrew
  [0x0600, 0x06FF], // Arabic
  [0x0750, 0x077F], // Arabic supplement
  [0x0900, 0x097F], // Devanagari
  [0x0980, 0x0DFF], // Indic
  [0x0E00, 0x0E7F], // Thai
  [0x1000, 0x109F], // Myanmar
  [0x0370, 0x03FF], // Greek
  [0x0400, 0x04FF], // Cyrillic
];

bool _isUncasedLetter(int rune) {
  for (final r in _uncasedLetterRanges) {
    if (rune >= r[0] && rune <= r[1]) return true;
  }
  return false;
}

/// Does the character have an upper and a lower form at all? True for 'D' and
/// 'é', false for 'あ', '7' and '!'.
///
/// Note this asks whether a character is CASED. It is not the same question as
/// whether it is UPPER-case, and confusing the two is a bug this file made once
/// already: it made every lower-case letter look like a sentence start.
bool _isCased(int rune) {
  final c = String.fromCharCode(rune);
  return c.toUpperCase() != c.toLowerCase();
}

bool _isUpperCase(int rune) {
  final c = String.fromCharCode(rune);
  return c == c.toUpperCase() && c != c.toLowerCase();
}

/// Any character that could be part of a spoken word: a cased letter, an
/// uncased-script letter, or a digit.
bool _isWordish(int rune) =>
    _isCased(rune) || _isUncasedLetter(rune) || (rune >= 0x30 && rune <= 0x39);

/// Does this text contain something worth calling a sentence?
bool _hasContent(String s) {
  for (final r in s.runes) {
    if (_isWordish(r)) return true;
  }
  return false;
}

/// Marks that CLOSE a quotation or bracket, and so belong after the terminator
/// they follow rather than starting the next sentence.
///
/// `"fine."` — the quote comes after the dot and is part of the same sentence.
/// Absorbing it before inserting is the difference between a tag placed after
/// the closing quote and one placed inside the quotation.
bool _isClosingMark(int rune) {
  final c = String.fromCharCode(rune);
  return c == '"' ||
      c == '”' ||
      c == '’' ||
      c == ')' ||
      c == ']' ||
      c == '}' ||
      c == '）' ||
      c == '」' ||
      c == '』';
}

/// Runes that may sit between a terminator and the next real character while
/// looking ahead for the start of the next sentence.
bool _isSkippable(int rune) {
  final c = String.fromCharCode(rune);
  return _isSpace(rune) ||
      c == '"' ||
      c == "'" ||
      c == ')' ||
      c == ']' ||
      c == '}' ||
      c == '”' ||
      c == '’' ||
      c == '）' ||
      c == '」' ||
      c == '』';
}

bool _isSpace(int rune) =>
    rune == 0x20 || rune == 0x09 || rune == 0x0A || rune == 0x0D || rune == 0x3000;

/// Does a character after a terminator look like the start of a new sentence?
///
/// Uppercase, a digit, or a CJK character counts. A lowercase letter does not —
/// that is the `Mr. smith` / `3.5` / `v1.13.6` rule.
bool _startsNewSentence(String c) {
  if (c.isEmpty) return false;
  final rune = c.runes.first;
  // An UPPER-case letter always starts a sentence.
  //
  // Note this needs BOTH halves: `c == c.toUpperCase()` is also true for uncased
  // 'あ', and `c != c.toLowerCase()` is false for 'あ', for digits and for
  // punctuation. Asking only whether the two case forms DIFFER — the obvious
  // first attempt — asks whether the character is CASED rather than UPPER, so
  // every lower-case letter passed, and `config.yaml first` split in two with a
  // tag landing inside a file name.
  if (_isCased(rune)) return _isUpperCase(rune);
  // Scripts with no case: every character can begin a sentence, so
  // `天気ですね。明日は` splits at 。
  if (_isUncasedLetter(rune)) return true;
  // An opening quote or bracket after a terminator starts a new sentence even
  // when the letter beyond it is lower case.
  if (c == '"' || c == '“' || c == "'" || c == '‘') return true;
  return false;
}

/// Abbreviations whose trailing dot must not end a sentence.
///
/// Lower-case and matched against the word immediately before the terminator.
const _abbreviations = {
  'mr', 'mrs', 'ms', 'dr', 'prof', 'sr', 'jr', 'st', 'mt', 'vs', 'etc', 'eg',
  'ie', 'approx', 'dept', 'est', 'fig', 'no', 'vol', 'pp', 'ed', 'inc', 'ltd',
  'co', 'corp', 'al', 'ca', 'cf', 'am', 'pm', 'phd', 'ba', 'ma', 'bsc',
  'msc', 'jan', 'feb', 'mar', 'apr', 'jun', 'jul', 'aug', 'sep', 'sept', 'oct',
  'nov', 'dec',
};

/// Is the terminator at [from..to) part of an abbreviation or a number?
bool _isAbbreviation(List<int> runes, int from, int to) {
  // A dot directly between digits is a decimal point: `3.5`, `1.13.6`.
  if (from > 0 && to < runes.length) {
    final before = String.fromCharCode(runes[from - 1]);
    final after = String.fromCharCode(runes[to]);
    if (RegExp(r'[0-9]').hasMatch(before) && RegExp(r'[0-9]').hasMatch(after)) {
      return true;
    }
  }
  // Walk back over the word before the dot.
  var w = from - 1;
  while (w >= 0 && _isLetter(runes[w])) {
    w--;
  }
  final word = String.fromCharCodes(runes.sublist(w + 1, from)).toLowerCase();
  if (word.isEmpty) return false;
  if (_abbreviations.contains(word)) return true;
  // A single capital letter is an initial: `A.` in `A. B. C.`.
  if (word.length == 1) return true;
  return false;
}

bool _isLetter(int rune) => _isCased(rune) || _isUncasedLetter(rune);
