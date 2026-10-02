// Fuzzy lookup: when no entry matches, find the nearest one and accept it if it
// is close enough.
//
// This is what makes a dictionary forgiving of the two things a rule table can
// never cover: typos, and inflections that are not regular. "recieve" is one
// transposition from "receive"; "ran" is one letter from "run" but no suffix rule
// will ever produce it, because English irregular verbs are not rule-shaped. Both
// are single taps away from a correct answer and both used to return nothing.
//
// ## The trade, stated plainly
//
// A near match is a CONFIDENT answer. If the learner taps a word that is not in
// the dictionary at all — a proper noun, an abbreviation, a foreign word — the
// nearest entry within the threshold is returned and it may well be the wrong
// word. That is the deal the threshold buys: above it, the app guesses and says
// so; below it, it stays silent.
//
// So the result is deliberately marked as a near match rather than presented as
// an exact hit, and the threshold is adjustable rather than fixed. At 1.0 fuzzy
// lookup is off, which is the old behaviour.
//
// ## Why this is for alphabetic scripts and not for kanji
//
// Edit distance measures spelling difference. In an alphabetic script a small
// spelling difference usually means the learner meant a nearby word, which is
// what we want to recover. In a logographic script one character IS the word:
// 勉強 and 本質 differ by two characters and share nothing, so "nearest" carries no
// meaning there — and Japanese already has a working rule-based system that this
// would only interfere with.
//
// Nothing in this file decides that. The caller gates on whether the dictionary
// delimits its words with spaces, which is a property of the data: Jitendex has
// no space in any of its 435,448 expressions, so it never qualifies, and no
// statement about Japan appears anywhere in the lookup path.
library;

/// Similarity above which a near match is shown.
///
/// 0.80 rather than the 0.90 this started at, and the reason is arithmetic rather
/// than taste: similarity is `1 - distance / length`, so a single-letter typo is
/// only accepted in words of at least `1 / (1 - threshold)` characters. At 0.90
/// that is ten characters, so a misspelling of "friend" or "language" finds
/// nothing and the feature looks broken. 0.80 reaches a single typo from five
/// characters up. Adjustable in settings; 1.0 switches the mechanism off.
const double kDefaultFuzzyThreshold = 0.80;

/// Distance beyond which two words are not worth comparing at all.
///
/// Bounds the search: a word of length n cannot match anything longer than
/// n + maxDistance, and the banded matrix below makes each comparison cheap.
int maxDistanceFor(String word, double threshold) {
  final d = ((1.0 - threshold) * word.length).floor();
  return d < 1 ? 1 : d;
}

/// Damerau-Levenshtein distance (optimal string alignment), abandoned early once
/// it is known to exceed [limit]. Returns [limit] + 1 in that case.
///
/// Damerau rather than plain Levenshtein because a transposition is the most
/// common typo there is — "recieve", "teh", "adn" — and plain Levenshtein scores
/// a swap as two edits. At these thresholds that is the difference between finding
/// the word and missing it.
///
/// Written out longhand rather than banded. A banded version was tried and was
/// WRONG: it reused rows as scratch buffers and returned 2 for
/// "recieve"→"receive" where the correct answer is 1 — precisely the case the
/// function exists for. The banding bought nothing, because words are short and
/// the caller already filters candidates by length in SQL. The two early exits are
/// what keep it cheap.
int editDistance(String a, String b, int limit) {
  if (a == b) return 0;
  final n = a.length, m = b.length;
  if (n == 0) return m > limit ? limit + 1 : m;
  if (m == 0) return n > limit ? limit + 1 : n;
  // Length alone rules most candidates out before a single cell is computed.
  if ((n - m).abs() > limit) return limit + 1;

  var prevPrev = List<int>.generate(m + 1, (j) => j); // row 0
  var prev = List<int>.generate(m + 1, (j) => j); // row 1, filled per iteration
  for (var i = 1; i <= n; i++) {
    final cur = List<int>.generate(m + 1, (j) => j);
    cur[0] = i;
    var rowMin = i;
    for (var j = 1; j <= m; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      var best = prev[j] + 1;
      final del = cur[j - 1] + 1;
      if (del < best) best = del;
      final sub = prev[j - 1] + cost;
      if (sub < best) best = sub;
      // Transposition: "ab" → "ba" in one edit. The branch the function is for.
      // `prevPrev` is row i-2 and `prev` is row i-1, because both are advanced at
      // the end of each iteration.
      if (i > 1 &&
          j > 1 &&
          a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
          a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
        final swap = prevPrev[j - 2] + 1;
        if (swap < best) best = swap;
      }
      cur[j] = best;
      if (best < rowMin) rowMin = best;
    }
    // Every cell in this row is already over the limit, and adding rows can only
    // raise the distance, so nothing below can win.
    if (rowMin > limit) return limit + 1;
    prevPrev = prev;
    prev = cur;
  }
  final distance = prev[m];
  return distance > limit ? limit + 1 : distance;
}

/// Whether a match is close enough to show.
///
/// Pure ratio, with no special case for short words, and that is a deliberate
/// decision rather than an omission. One edit in a three-letter word is 67%, so a
/// "teh" is either found or not found depending on nothing but its length — and a
/// rule that rescues short words would have to pick between "the", "tech" and
/// "ted", which are all one edit away and not separable without frequency data
/// this dictionary does not have (its `sequence` column is alphabetical row
/// order, not a ranking). Returning an arbitrary one of three is worse than
/// returning nothing, so short words must simply be spelled correctly.
///
/// The cost is that the threshold sets the shortest word near matching can reach:
/// one typo needs a word of at least `1 / (1 - threshold)` characters, which is 5
/// at the default of 0.80. Lower it to reach further, raise it to 1.0 to switch
/// near matching off.
bool acceptMatch({required double score, required double threshold}) =>
    score >= threshold;

/// How alike [a] and [b] are, from 1.0 (identical) down.
double similarity(String a, String b, int limit) {
  final d = editDistance(a, b, limit);
  if (d > limit) return 0;
  final longest = a.length > b.length ? a.length : b.length;
  if (longest == 0) return 1;
  return 1.0 - d / longest;
}
/// A near match: the headword found and how close it was.
class FuzzyMatch {
  const FuzzyMatch({
    required this.expression,
    required this.score,
    required this.distance,
  });

  /// The headword as the dictionary spells it, which is what is displayed.
  final String expression;

  /// 1.0 is identical; see [similarity].
  final double score;

  /// Edits between the tapped word and [expression].
  final int distance;

  @override
  String toString() => 'FuzzyMatch($expression, ${score.toStringAsFixed(2)})';
}
