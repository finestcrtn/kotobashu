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

import 'boundary_oracle.dart';
import 'dictionary_data.dart';
import 'fuzzy.dart';
import 'inflection.dart';
import 'dictionary_store.dart';
import 'japanese_deinflector.dart';
import 'word_characters.dart';
import 'word_resolver.dart';

/// What the popup should show. Local dictionary hits are always [definition];
/// the translation backend can also be waiting, missing or offline.
enum LookupCardPresentation { definition, loading, noDefinition, error }

/// A resolved lookup: the matched [source] text at [start..end) plus ranked
/// entries.
class LookupResult {
  const LookupResult({
    required this.source,
    required this.start,
    required this.end,
    required this.entries,
    this.nearMatch,
    this.viaInflection = false,
    this.presentation = LookupCardPresentation.definition,
    this.presentationDetail,
  });

  /// The word + translations from a dictionary (the default).
  factory LookupResult.loading(String word, int start, int end) => LookupResult(
    source: word,
    start: start,
    end: end,
    entries: const [],
    presentation: LookupCardPresentation.loading,
  );

  factory LookupResult.noDefinition(
    String word,
    int start,
    int end,
    String languageName,
  ) => LookupResult(
    source: word,
    start: start,
    end: end,
    entries: const [],
    presentation: LookupCardPresentation.noDefinition,
    presentationDetail: languageName,
  );

  factory LookupResult.lookupError(
    String word,
    int start,
    int end,
    String message,
  ) => LookupResult(
    source: word,
    start: start,
    end: end,
    entries: const [],
    presentation: LookupCardPresentation.error,
    presentationDetail: message,
  );

  /// Non-definition cards have no entry; the popup branches on this before
  /// touching [primary].
  final LookupCardPresentation presentation;
  final String? presentationDetail;

  final String source;
  final int start;
  final int end;
  final List<TermEntry> entries;

  /// Set when this is the nearest entry rather than the tapped word itself.
  ///
  /// Carried so the popup can say so. A near match presented as an exact one is
  /// the dangerous case: the learner has no way to tell a guess from a fact.
  final FuzzyMatch? nearMatch;

  /// True when the tapped word was not in the dictionary and this is the closest
  /// entry to it.
  bool get isNearMatch => nearMatch != null;

  /// True when the entry is an inflected form of the tapped word rather than the
  /// word itself.
  ///
  /// Recorded so the caller knows this answer is only as good as the suffix rule
  /// that produced it. "begining" is served by stripping "-ing" to "begin", which
  /// is three edits from what the learner typed, while "beginning" is one — so
  /// this answer has to be allowed to lose to a near match.
  final bool viaInflection;

  /// Highest-ranked entry (the one the popup leads with).
  TermEntry get primary => entries.first;
}

class LookupEngine implements WordResolver, WordBoundaryOracle {
  const LookupEngine(
    this.store, {
    this.fuzzyThreshold = kDefaultFuzzyThreshold,
    bool? fuzzyEnabled,
  }) : _fuzzyEnabled = fuzzyEnabled;

  final DictionaryStore store;

  /// Resolves the term under [tapIndex] in [text]. Returns null when the tap is
  /// not on a character this dictionary has headwords for, or nothing resolves.
  ///
  /// What counts as a word is decided by [DictionaryStore.isWordChar], i.e. by the
  /// dictionary's own alphabet -- not by a script test. That is what makes one
  /// engine serve any pair: the Japanese dictionary answers for kana and kanji,
  /// a Russian learner's English dictionary answers for Latin letters, and a pair
  /// with no dictionary installed answers for nothing at all.
  /// Similarity at or above which a near match is shown. 1.0 disables the whole
  /// mechanism, which is the behaviour this app had before it existed.
  final double fuzzyThreshold;

  /// Whether near matching runs at all.
  ///
  /// Left unset, it is decided **by the dictionary**, here rather than at the call
  /// site. That placement is the point: with the decision made by the page that
  /// opened the dictionary, every other caller silently got near matching whether
  /// it wanted it or not, and a Japanese test fixture duly started answering kana
  /// with a near neighbour. A default that depends on a caller remembering is not
  /// a default.
  ///
  /// The test is [DictionaryStore.hasDelimitedWords] — whether the dictionary's own
  /// headwords contain spaces. Jitendex has none in 435,448 expressions, so it
  /// never qualifies, and no statement about any language appears here.
  final bool? _fuzzyEnabled;

  bool get fuzzyEnabled => _fuzzyEnabled ?? store.hasDelimitedWords;

  @override
  bool get showsLoadingCard => false;

  @override
  bool isKnownMiss(String text, int tapIndex) => false;

  @override
  TappedWord? tappedAt(String text, int tapIndex) {
    final r = resolve(text, tapIndex);
    return r == null ? null : (word: r.source, start: r.start, end: r.end);
  }

  @override
  LookupResult? resolveSync(String text, int tapIndex) =>
      resolve(text, tapIndex);

  @override
  Future<LookupResult?> resolveAsync(String text, int tapIndex) async =>
      resolve(text, tapIndex);

  LookupResult? resolve(String text, int tapIndex) {
    if (text.isEmpty || tapIndex < 0 || tapIndex >= text.length) return null;
    // A space counts as tappable. Tapping the gap inside "ad hoc" should reach
    // the phrase, and the run has to be allowed to start there -- the guard used
    // to accept it because the dictionary's alphabet contained a space, and lost
    // that the moment the boundary became a Unicode letter test.
    if (!isWordCharacterOrSpace(text.codeUnitAt(tapIndex))) return null;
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
    // Two independent pieces of evidence that this script separates its words,
    // and either is enough. The dictionary's own headwords are the reliable one —
    // it has 1,967 phrases, so it cannot be mistaken. The text is the fallback
    // that removes the fragility: a dictionary of single words with no phrase in
    // it says nothing about its script, but the sentence around the tap plainly
    // does, so fragment suppression still applies. Relying on the dictionary
    // alone let a two-word fixture answer "at" for "athelete".
    final delimited =
        store.hasDelimitedWords || text.substring(start, runEnd).contains(' ');
    for (var len = runEnd - start; len >= minLen; len--) {
      final to = start + len;
      if (delimited && to < runEnd && text.codeUnitAt(to) != kSpaceCodeUnit)
        continue;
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

    return _fuzzyMatch(text, start, runEnd, tapIndex);
  }

  /// The last resort: the nearest entry to the tapped word, if it is close enough.
  ///
  /// Run once per tap and only after EVERY exact and inflected candidate has
  /// missed, because it is the only step whose cost scales with the size of the
  /// dictionary. Per-span would be wrong: a run yields several candidate spans and
  /// paying for each turns a 10ms search into 100ms.
  ///
  /// ## Why it does not compete with the inflection rules
  ///
  /// Letting a near match beat an inflection answer was tried, on the reasoning
  /// that the closest word is the intended one. It is wrong, and "studies" is why:
  /// the `-ies` rule finds "study", which is correct and two edits away; fuzzy
  /// finds "studied", which is one edit away and wrong. Distance prefers it, and
  /// distance is not what correctness means here.
  ///
  /// So the mechanisms do not compete. A suffix rule that produces a real entry
  /// answers, and near matching only speaks when nothing else can. The cost is
  /// that "begining" answers "begin" rather than "beginning" — three edits via the
  /// `-ing` rule against one edit via fuzzy — which is a defensible answer since
  /// "begin" is the word's root, and it is better than the alternative of letting
  /// spelling distance decide which of two real words was meant.
  ///
  /// The word searched is the whole tapped word, not each span, so a phrase cannot
  /// half-match: "adding machine" is looked up as itself and, failing that, "adding"
  /// and "machine" are not separately guessed at.
  LookupResult? _fuzzyMatch(String text, int start, int runEnd, int tapIndex) {
    if (!fuzzyEnabled || fuzzyThreshold >= 1.0) return null;
    final span = _tappedWord(text, start, runEnd, tapIndex);
    if (span == null) return null;
    final word = text.substring(span[0], span[1]);
    final match = store.findFuzzy(word, threshold: fuzzyThreshold);
    if (match == null) return null;
    final entries = store.findBySurface(match.expression);
    if (entries.isEmpty) return null;
    // The anchor still covers what the learner touched, not the word that happened
    // to match it, so the popup appears where they tapped.
    return LookupResult(
      source: text.substring(start, runEnd),
      start: start,
      end: runEnd,
      entries: rank(entries, match.expression),
      nearMatch: match,
    );
  }

  /// The single word the tap landed in, or null when there is none.
  ///
  /// A tap on a space takes the word AFTER it, matching `_wordSpans`. The two
  /// must agree: when only this one was fixed, an exact tap in a phrase resolved
  /// while the near-match fallback for the same tap returned nothing, which is
  /// indistinguishable from "the dictionary does not have that word".
  List<int>? _tappedWord(String text, int start, int runEnd, int tapIndex) {
    List<int>? before;
    var i = start;
    while (i < runEnd) {
      if (text.codeUnitAt(i) == kSpaceCodeUnit) {
        i++;
        continue;
      }
      final ws = i;
      while (i < runEnd && text.codeUnitAt(i) != kSpaceCodeUnit) {
        i++;
      }
      if (tapIndex >= ws && tapIndex < i) return [ws, i];
      if (tapIndex < ws) {
        // The tap is in the gap before this word, so this is the one it means.
        return [ws, i];
      }
      before = [ws, i];
    }
    return before;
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
    String text,
    int start,
    int end,
    int tapIndex,
  ) sync* {
    final words = <List<int>>[];
    var i = start;
    while (i < end) {
      if (text.codeUnitAt(i) == kSpaceCodeUnit) {
        i++;
        continue;
      }
      final ws = i;
      while (i < end && text.codeUnitAt(i) != kSpaceCodeUnit) {
        i++;
      }
      words.add([ws, i]);
    }
    if (words.isEmpty) return;

    // Which word the tap belongs to.
    var t = -1;
    for (var w = 0; w < words.length; w++) {
      if (tapIndex >= words[w][0] && tapIndex < words[w][1]) {
        t = w;
        break;
      }
    }
    if (t < 0) {
      // The tap is on a space, so it belongs to no word. Take the word AFTER it,
      // which is what someone tapping a gap means, and fall back to the one
      // before only when the gap is at the end.
      //
      // Taking the one BEFORE was wrong, and wrong in a way that hid a word
      // completely: spans then all began at that earlier word, so the only
      // candidates were phrases anchored on it. In "Я читаю книгу", tapping the
      // gap before "книгу" produced the phrase "читаю книгу" and nothing else —
      // "книгу" itself was never tried, and it missed the lookup entirely. With
      // "ad hoc" this looked fine, because the word before the gap is also the
      // start of the phrase.
      for (var w = 0; w < words.length; w++) {
        if (words[w][0] > tapIndex) {
          t = w;
          break;
        }
      }
      if (t < 0) {
        for (var w = 0; w < words.length; w++) {
          if (words[w][1] <= tapIndex) t = w;
        }
        if (t < 0) t = 0;
      }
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

  /// How many words either side of the tap a phrase may span.
  static const int _maxPhraseWords = 8;

  /// The maximal run of word characters containing [index].
  ///
  /// Bounded by Unicode rather than by the dictionary — see word_characters.dart
  /// for why deriving the boundary from the dictionary's own alphabet was wrong.
  ///
  /// Non-nullable because it cannot fail: the caller has already established that
  /// [index] is a word character, so the run containing it always contains at
  /// least that one character. It used to return null, inherited from the
  /// Japanese helper it replaced, and the caller checked -- a branch that cannot
  /// fail, reading as though run detection might.
  List<int> _runContaining(String text, int index) {
    var start = index;
    while (start > 0 && isWordCharacterOrSpace(text.codeUnitAt(start - 1))) {
      start--;
    }
    var end = index + 1;
    while (end < text.length && isWordCharacterOrSpace(text.codeUnitAt(end))) {
      end++;
    }
    return [start, end];
  }

  /// Exact-key lookup of `text[start..end)`; tries deinflected variants
  /// (知りたい → 知る) when the surface form itself misses. Returns null when
  /// nothing resolves.
  LookupResult? _match(String text, int start, int end) {
    final source = text.substring(start, end);
    // The surface form first, always.
    //
    // This ordering is the safety property the whole inflection mechanism rests
    // on: a word that IS in the dictionary must never be "inflected" into a
    // different one. "is" is in this dictionary and "i" is too, so a lookup that
    // tried -s first would answer the letter i for the verb "is".
    final exact = store.findBySurface(source);
    if (exact.isNotEmpty) {
      return LookupResult(
        source: source,
        start: start,
        end: end,
        entries: rank(exact, source),
      );
    }

    // Nothing matched, so the learner typed something the dictionary does not
    // spell that way: an inflection of a word it does. Candidates come from
    // every source available, and each is accepted ONLY if it resolves -- so a
    // wrong guess costs a query and produces silence, never a wrong translation.
    for (final candidate in _inflectionsOf(source)) {
      final entries = store.findBySurface(candidate);
      if (entries.isEmpty) continue;
      // `source` stays the tapped substring so the popup covers what the learner
      // touched; the entries come from the base form, ranked against it.
      return LookupResult(
        source: source,
        start: start,
        end: end,
        entries: rank(entries, candidate),
        viaInflection: true,
      );
    }
    return null;
  }

  /// Every base form worth trying for [source], most specific first.
  ///
  /// Three sources, in descending authority:
  ///   1. rules the dictionary declares in `transforms.json` -- the fully general
  ///      path, since a language can bring its own morphology;
  ///   2. the universal suffix table, restricted to the suffixes THIS dictionary
  ///      demonstrably uses, so "jobs" finds "job" and a dictionary that does
  ///      not inflect that way never has the rule applied to it;
  ///   3. the legacy Japanese rule table, which exists only because Jitendex
  ///      ships no transforms.json. Skipped as soon as a dictionary declares its
  ///      own rules, because then those are strictly better.
  ///
  /// None of this is language-specific in the engine: what applies is decided by
  /// the dictionary's own contents, never by what the language is.
  List<String> _inflectionsOf(String source) {
    final out = <String>[];
    final seen = <String>{source.toLowerCase()};

    // 1. Rules the dictionary declares. Authoritative when present, and checked
    //    first so a dictionary that brings its own morphology never falls through
    //    to the universal table.
    applyDeclaredTransforms(store, source, out);

    // 2. A dictionary's own legacy rule table, when it has no declared rules and
    //    does not delimit its words. Ahead of the universal table because a
    //    Japanese word can end in a Latin letter — バス ends in "s", and stripping
    //    that must never be preferred over conjugating it properly.
    if (store.declaredTransforms.isEmpty && !store.hasDelimitedWords) {
      for (final candidate in deinflect(source)) {
        if (seen.add(candidate.toLowerCase())) out.add(candidate);
      }
    }

    // 3. Contractions, before the suffix table because they are not a suffix.
    //
    //    "don't" is "do" and "not" fused together, so no amount of shortening
    //    reaches "do" — every contraction in English is a whole second word
    //    joined on, and the endings appear exactly once each, which is why they
    //    are data rather than a rule. This is the case Japanese never needs: its
    //    conjugation is regular, English contraction is not.
    for (final base in contractionForms(source)) {
      if (seen.add(base)) out.add(base);
    }

    // 4. The universal suffix table. Last, because it is the guess: it is the
    //    right tool for a dictionary that delimits its words and inflects by
    //    suffix ("jobs" → "job"), and the wrong one to reach for first anywhere
    //    else.
    for (final base in baseForms(source)) {
      if (seen.add(base)) out.add(base);
    }
    return out;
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
