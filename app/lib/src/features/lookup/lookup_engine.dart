// Word-boundary lookup engine — the Yomitan core, ported.
//
// Yomitan's mechanism (translator.js + text-scanner.js): a tap fixes the START
// of a search, the source expands FORWARD through contiguous text, and a
// prefix-shrink loop tries the longest prefix first, keeping the longest
// source that resolves. We harden it for the user's requirement ("tap any
// single character → the FULL word") in two passes:
//
// 1) Candidates must COVER the tapped character, not merely start at or after
//    it — so tapping 強 in 勉強 still resolves 勉強, and tapping the "d" of
//    "adding" resolves "adding machine" rather than the fragment "ding".
// 2) If nothing spanning the tap resolves, fall back to Yomitan's literal scan
//    direction: prefixes starting AT the tap (longest first) — so a tap on へ in
//    東京タワーへ resolves the へ particle entry, and a tap on じ in 大丈夫です
//    resolves じ, instead of missing outright.
//
// **The engine has no language in it.** It does not know what script it is
// looking at, and it must not acquire that knowledge: the dictionary says what
// its own headwords contain (DictionaryStore.isWordChar) and that is the only
// definition of a word character anywhere below. Everything language-shaped
// that used to live here — the Japanese-run helper, the `isJapanese` gate on the
// deinflector — was removed, and the tests that let it back in are named after
// what they broke.
//
// Lookups are exact-key on expression+reading (with dedup inside the store).
// Ranking mirrors Yomitan's placement of score BELOW match quality.
library;

import 'dictionary_data.dart';
import 'dictionary_store.dart';
import 'japanese_deinflector.dart';

/// A resolved lookup: the matched [source] text at [start..end) plus ranked
/// entries.
class LookupResult {
  const LookupResult({
    required this.source,
    required this.start,
    required this.end,
    required this.entries,
  });

  final String source;
  final int start;
  final int end;
  final List<TermEntry> entries;

  /// Highest-ranked entry (the one the popup leads with).
  TermEntry get primary => entries.first;
}

class LookupEngine {
  const LookupEngine(this.store);
  final DictionaryStore store;

  /// Resolves the term under [tapIndex] in [text]. Returns null when the tap is
  /// not on a character this dictionary has headwords for, or nothing resolves.
  ///
  /// What counts as a word is decided by [DictionaryStore.isWordChar], i.e. by the
  /// dictionary's own alphabet -- not by a script test. That is what makes one
  /// engine serve any pair: the Japanese dictionary answers for kana and kanji,
  /// a Russian learner's English dictionary answers for Latin letters, and a pair
  /// with no dictionary installed answers for nothing at all.
  LookupResult? resolve(String text, int tapIndex) {
    if (text.isEmpty || tapIndex < 0 || tapIndex >= text.length) return null;
    if (!store.isWordChar(text.codeUnitAt(tapIndex))) return null;
    final run = _runContaining(text, tapIndex);
    final start = run[0];
    final runEnd = run[1];

    // Candidates that COVER the tapped character, longest first.
    //
    // Two families, merged into one length-ordered list rather than tried in
    // sequence, so the priority stays a single rule: the LONGEST term covering
    // the tap wins, whichever family produced it.
    //
    //  * Prefix growth from the run's start -- Yomitan's own shape, and the only
    //    family that can resolve a Japanese compound, since there the run IS the
    //    word and shrinking is what finds the headword inside it.
    //  * Word-boundary spans -- for a space-separated language the run is the
    //    whole SENTENCE, so prefix growth can only ever match a term sitting at
    //    its very front. "ad hoc" mid-line was unreachable, not missing.
    //
    // Both are needed: dropping the first breaks Japanese, dropping the second
    // makes every Latin phrase unreachable except at the start of a run.
    final candidates = <List<int>>[];
    final seen = <String>{};
    void add(int from, int to) {
      if (to > runEnd) return;
      if (!seen.add('$from:$to')) return;
      candidates.add([from, to]);
    }

    final minLen = tapIndex - start + 1;
    // A prefix may only END at a word boundary when the dictionary delimits its
    // words. This is the same trap as the forward scan, in the other family:
    // shrinking "athelete" one character at a time reaches "at", which is a real
    // headword, so the tap answered confidently and wrongly. For a dictionary
    // with spaces in its headwords a word cannot contain a shorter word, so the
    // shrink stops at the first space.
    //
    // A dictionary without spaces -- Japanese, whose 435,448 expressions contain
    // none -- is unrestricted, which is what lets 勉強します shrink to 勉強.
    // Whether spaces exist is read off the dictionary, not assumed.
    final delimited = store.hasDelimitedWords;
    for (var len = runEnd - start; len >= minLen; len--) {
      final to = start + len;
      if (delimited && to < runEnd && text.codeUnitAt(to) != _space) continue;
      add(start, to);
    }
    for (final span in _wordSpans(text, start, runEnd, tapIndex)) {
      add(span[0], span[1]);
    }
    candidates.sort((a, b) {
      final la = a[1] - a[0], lb = b[1] - b[0];
      return lb != la ? lb.compareTo(la) : a[0].compareTo(b[0]);
    });
    for (final span in candidates) {
      final found = _match(text, span[0], span[1]);
      if (found != null) return found;
    }

    // Pass 2: Yomitan's literal scan — the longest prefix starting exactly where
    // the tap is (particles, copulas, kana words that begin where the tap landed).
    //
    // Only for dictionaries whose words are NOT delimited. It exists for へ and
    // です — entries in their own right, following another word with nothing
    // between them — and that situation cannot arise in a language that writes a
    // space between its words.
    //
    // It is not merely unnecessary there, it is WRONG. Shrinking from the tapped
    // word finds any shorter word nested inside it, and the shorter word is a
    // real entry, so it answers confidently and wrongly: a tap anywhere in
    // "athelete" came back as "at". Narrowing the scan to begin at the word
    // start only moved the same bug one character along — "at" begins at a word
    // start too. A word in this dictionary cannot contain a shorter word in it,
    // so the scan is skipped rather than narrowed.
    //
    // Whether words are delimited is read off the dictionary. Japanese has no
    // spaces among its headwords and no middle of a word, so the particle case
    // is untouched.
    if (!store.hasDelimitedWords) {
      for (var len = runEnd - tapIndex; len >= 1; len--) {
        final found = _match(text, tapIndex, tapIndex + len);
        if (found != null) return found;
      }
    }
    return null;
  }

  /// Spans that cover [tapIndex], longest first.
  ///
  /// For a script without spaces the run IS the word and prefix growth finds
  /// everything. A Latin dictionary is not like that: it has 1,967 multi-word
  /// entries in this one, and because its spaces are word characters the run
  /// becomes the whole SENTENCE. So the run is split back into words and spans are
  /// enumerated word-by-word -- otherwise only a term sitting at the very front of
  /// the sentence could ever match, and "ad hoc" in the middle of a line was
  /// unreachable rather than missing.
  ///
  /// Both edges sit on word boundaries. An edge inside a word can only ever
  /// produce a fragment, and a fragment is never an answer.
  ///
  /// Longest-first preserves the priority: the longest phrase covering the tap
  /// beats the bare word inside it.
  Iterable<List<int>> _wordSpans(
      String text, int start, int end, int tapIndex) sync* {
    final words = <List<int>>[];
    var i = start;
    while (i < end) {
      if (text.codeUnitAt(i) == _space) {
        i++;
        continue;
      }
      final ws = i;
      while (i < end && text.codeUnitAt(i) != _space) {
        i++;
      }
      words.add([ws, i]);
    }
    if (words.isEmpty) return;

    // Which word the tap belongs to. A tap landing on a space takes the word
    // after it, falling back to the word before, so tapping the gap in
    // "ad hoc" still reaches the phrase rather than nothing.
    var t = -1;
    for (var w = 0; w < words.length; w++) {
      if (tapIndex >= words[w][0] && tapIndex < words[w][1]) {
        t = w;
        break;
      }
    }
    if (t < 0) {
      for (var w = 0; w < words.length; w++) {
        if (words[w][1] <= tapIndex) {
          t = w;
        }
      }
      if (t < 0) t = 0;
    }

    // Bounded to a handful of words either side: a run is the whole sentence for
    // a space-separated language, and enumerating every span of a 30-word line
    // is 465 queries to find a two-word phrase. No entry in any real dictionary
    // is nine words long.
    final lo = t - _maxPhraseWords < 0 ? 0 : t - _maxPhraseWords;
    final hi = t + _maxPhraseWords >= words.length
        ? words.length - 1
        : t + _maxPhraseWords;
    final spans = <List<int>>[];
    for (var w = t; w >= lo; w--) {
      for (var u = t; u <= hi; u++) {
        spans.add([words[w][0], words[u][1]]);
      }
    }
    spans.sort((a, b) {
      final la = a[1] - a[0], lb = b[1] - b[0];
      return lb != la ? lb.compareTo(la) : a[0].compareTo(b[0]);
    });
    yield* spans;
  }

  static const int _space = 0x20;

  /// How many words either side of the tap a phrase may span.
  static const int _maxPhraseWords = 8;

  /// The maximal run of this dictionary's word characters containing [index].
  ///
  /// Non-nullable because it cannot fail: the caller has already established that
  /// [index] is a word character, so the run containing it always contains at
  /// least that one character. It used to return null, inherited from the
  /// Japanese helper it replaced, and the caller checked -- a branch that cannot
  /// fail, reading as though run detection might.
  List<int> _runContaining(String text, int index) {
    var start = index;
    while (start > 0 && store.isWordChar(text.codeUnitAt(start - 1))) {
      start--;
    }
    var end = index + 1;
    while (end < text.length && store.isWordChar(text.codeUnitAt(end))) {
      end++;
    }
    return [start, end];
  }

  /// Exact-key lookup of `text[start..end)`; tries deinflected variants
  /// (知りたい → 知る) when the surface form itself misses. Returns null when
  /// nothing resolves.
  LookupResult? _match(String text, int start, int end) {
    final source = text.substring(start, end);
    // Deinflection runs for every dictionary, with no language test anywhere.
    //
    // It used to be gated on "is this dictionary Japanese?", which was the last
    // place the engine knew what language it was looking at -- the one thing this
    // design is not supposed to need. The gate was never necessary: measured over
    // all 50,481 headwords of the English dictionary, the deinflector produced
    // zero non-identity candidates, because its rules match Japanese inflectional
    // endings and match nothing in Latin script. So it was never rewriting an
    // English word into a wrong answer; it was simply never doing anything.
    //
    // That was worth measuring rather than assuming, because the failure this
    // guards against is silent and confident: had any rule mapped "makes" onto
    // "make", a tap would have returned a real entry from the dictionary and been
    // wrong. It does not, so the branch can go.
    for (final candidate in deinflect(source)) {
      final entries = store.findBySurface(candidate);
      if (entries.isEmpty) continue;
      // Keep source as the original tapped substring (so the popup anchor
      // covers what the user touched), but entries from the deinflected hit.
      // Rank against the deinflected candidate — surface match means the
      // dictionary headword equals the deinflected form.
      return LookupResult(
        source: source,
        start: start,
        end: end,
        entries: rank(entries, candidate),
      );
    }
    return null;
  }

  /// Yomitan-style ranking (simplified for one installed dictionary):
  /// 1) the term's EXPRESSION equals the source surface (vs. a reading-only
  ///    hit), 2) bank score desc, 3) longer headword first, 4) richer
  ///    definition list first, 5) deterministic text tiebreak.
  static List<TermEntry> rank(List<TermEntry> entries, String source) {
    final sorted = [...entries];
    sorted.sort((a, b) {
      final aSurface = a.expression == source;
      final bSurface = b.expression == source;
      if (aSurface != bSurface) return aSurface ? -1 : 1;
      if (a.score != b.score) return a.score > b.score ? -1 : 1;
      if (a.expression.length != b.expression.length) {
        return b.expression.length - a.expression.length;
      }
      if (a.glossary.length != b.glossary.length) {
        return b.glossary.length - a.glossary.length;
      }
      return a.expression.compareTo(b.expression);
    });
    return sorted;
  }
}