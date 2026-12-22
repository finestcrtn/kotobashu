// Turns one [DrillResource] into a balanced, Duolingo-style session.
//
// Pure Dart + deterministic with an injected Random. Key rules:
//   * punctuation is never a word/tile; full stops and commas are ignored in
//     word-order banks/cloze/error-correction choices
//   * word-level drills share a focus-word allocation so no word is the
//     correct answer over and over while other lesson words never get a turn
//   * each drill type can be switched on/off from the CustomDrill drill menu
library;

import 'dart:math';

import 'custom_drill_resource.dart';

enum DrillKind {
  matchPairs(
    'matchPairs',
    'Match pairs',
    'Tap a word and its meaning to pair them.',
  ),
  wordOrder(
    'wordOrder',
    'Word order',
    'Arrange the shuffled words into a sentence.',
  ),
  wordBank(
    'wordBank',
    'Word bank',
    'Build the sentence from a bank that also has extra words.',
  ),
  multipleChoice(
    'multipleChoice',
    'Multiple choice',
    'Pick the correct translation.',
  ),
  cloze('cloze', 'Fill in the blank', 'Choose the missing word in a sentence.'),
  errorCorrection(
    'errorCorrection',
    'Fix the mistake',
    'Tap the wrong word, then pick the fix.',
  ),
  typedTranslation(
    'typedTranslation',
    'Type the translation',
    'Type the meaning of a word.',
  );

  const DrillKind(this.id, this.label, this.description);
  final String id;
  final String label;
  final String description;

  static DrillKind? fromId(String? raw) {
    if (raw == null) return null;
    for (final k in values) {
      if (k.id == raw) return k;
    }
    return null;
  }
}

const List<DrillKind> kAllDrillKinds = DrillKind.values;

sealed class DrillExercise {
  const DrillExercise();
  DrillKind get kind;

  /// Word this exercise tests when it has one clear focus (used for drills
  /// balance and resurfacing missed deck words). Default null.
  String? get focusWord => null;
}

class MatchPairsExercise extends DrillExercise {
  const MatchPairsExercise({required this.pairs});
  final List<DrillWord> pairs;
  @override
  DrillKind get kind => DrillKind.matchPairs;
}

class WordOrderExercise extends DrillExercise {
  const WordOrderExercise({
    required this.tokens,
    required this.bank,
    required this.native,
    required this.target,
    required this.targetLang,
    this.extraDistractors = const [],
  });

  /// Correct word order (punctuation excluded).
  final List<String> tokens;

  /// Shuffled bank: same words as [tokens] plus optional distractors.
  final List<String> bank;
  final String native;

  /// Full natural sentence with punctuation, shown in feedback.
  final String target;
  final String targetLang;
  final List<String> extraDistractors;

  bool get hasDistractors => extraDistractors.isNotEmpty;

  @override
  DrillKind get kind =>
      extraDistractors.isEmpty ? DrillKind.wordOrder : DrillKind.wordBank;
}

class MultipleChoiceExercise extends DrillExercise {
  const MultipleChoiceExercise({
    required this.prompt,
    required this.options,
    required this.correctIndex,
    this.isSentence = false,
    this.focusWord,
  });

  /// Target word or sentence to translate.
  final String prompt;
  final List<String> options;
  final int correctIndex;
  final bool isSentence;
  @override
  final String? focusWord;

  @override
  DrillKind get kind => DrillKind.multipleChoice;
}

class ClozeExercise extends DrillExercise {
  const ClozeExercise({
    required this.tokens,
    required this.blankIndex,
    required this.answer,
    required this.options,
    required this.correctIndex,
    required this.native,
    required this.target,
    required this.targetLang,
    this.focusWord,
  });

  /// Display tokens (punctuation is separate and never blanked).
  final List<String> tokens;
  final int blankIndex;
  final String answer;
  final List<String> options;
  final int correctIndex;
  final String native;
  final String target;
  final String targetLang;
  @override
  final String? focusWord;

  @override
  DrillKind get kind => DrillKind.cloze;
}

class ErrorCorrectionExercise extends DrillExercise {
  const ErrorCorrectionExercise({
    required this.tokens,
    required this.wrongIndex,
    required this.wrongToken,
    required this.correction,
    required this.options,
    required this.correctIndex,
    required this.native,
    required this.target,
    required this.targetLang,
    this.focusWord,
  });

  /// Sentence tokens with the one wrong word already substituted.
  final List<String> tokens;
  final int wrongIndex;
  final String wrongToken;
  final String correction;
  final List<String> options;
  final int correctIndex;
  final String native;

  /// The correct full sentence.
  final String target;
  final String targetLang;
  @override
  final String? focusWord;

  @override
  DrillKind get kind => DrillKind.errorCorrection;
}

class TypedTranslationExercise extends DrillExercise {
  TypedTranslationExercise({
    required this.word,
    required this.meaning,
    required this.pos,
  }) : acceptedAnswers = _acceptedAnswersFor(word.meaning);

  final DrillWord word;
  final String meaning;
  final String pos;

  /// Normalized accepted answers (meaning split on `/ , ; | or`, optional
  /// leading "to ", parenthetical gloss stripped).
  final Set<String> acceptedAnswers;

  bool isCorrect(String input) {
    final normalized = normalizeTypedAnswer(input);
    return normalized.isNotEmpty && acceptedAnswers.contains(normalized);
  }

  @override
  String get focusWord => word.word;

  @override
  DrillKind get kind => DrillKind.typedTranslation;
}

class DrillSession {
  const DrillSession({
    required this.resource,
    required this.exercises,
    this.introWords = const [],
  });
  final DrillResource resource;
  final List<DrillExercise> exercises;

  /// The short "New words" intro shown before the first exercise (up to 5).
  final List<DrillWord> introWords;
}

// ---------------------------------------------------------------- building

DrillSession buildDrillSession(
  DrillResource resource, {
  Random? random,
  Set<DrillKind>? enabledKinds,
}) {
  final rng = random ?? Random();
  final enabled = enabledKinds == null
      ? kAllDrillKinds.toSet()
      : Set<DrillKind>.from(enabledKinds);
  final words = [...resource.words];
  final sentences = resource.sentences
      .map((s) => _SentenceData.from(s, resource.targetLang))
      .where((s) => s.wordTokens.length >= 2)
      .toList();
  final shuffledWords = [...words]..shuffle(rng);
  final introWords = shuffledWords.take(min(5, shuffledWords.length)).toList();
  final exercises = <DrillExercise>[];
  if (words.isEmpty) {
    return DrillSession(
      resource: resource,
      exercises: exercises,
      introWords: introWords,
    );
  }

  // ---- Match pairs --------------------------------------------------
  if (enabled.contains(DrillKind.matchPairs)) {
    final groups = _evenGroups(shuffledWords, maxSize: 4);
    for (final group in groups.take(2)) {
      if (group.length >= 2) {
        exercises.add(MatchPairsExercise(pairs: [...group]));
      }
    }
  }

  // ---- Word-level focus allocation ----------------------------------
  // Every word-level drill (multiple choice, typed translation, cloze, error
  // correction) draws a distinct focus word until all lesson words have had
  // one turn, so the same word (e.g. a topic word) cannot dominate the lesson.
  final quotas = _focusQuotas(
    words.length,
    enabled,
    hasSentences: sentences.isNotEmpty,
  );
  final remaining = [...shuffledWords];
  List<DrillWord> takeWords(bool Function(DrillWord) test, int count) {
    if (count <= 0) return [];
    final picked = <DrillWord>[];
    for (var i = 0; i < remaining.length && picked.length < count;) {
      if (test(remaining[i])) {
        picked.add(remaining.removeAt(i));
      } else {
        i++;
      }
    }
    return picked;
  }

  final sentenceMatchedKeys = <String>{};
  final exactMatchedKeys = <String>{};
  for (final w in words) {
    for (final s in sentences) {
      final match = _findTokenForWord(
        s,
        w,
        resource.targetLang,
        exactOnly: false,
      );
      if (match != null) sentenceMatchedKeys.add(_key(w.word));
      final exact = _findTokenForWord(
        s,
        w,
        resource.targetLang,
        exactOnly: true,
      );
      if (exact != null) exactMatchedKeys.add(_key(w.word));
    }
  }
  // Allocate the sentence-based focus words first (they need a sentence that
  // contains them), then multiple-choice / typed words from what remains.
  final clozeWords = takeWords(
    (w) => sentenceMatchedKeys.contains(_key(w.word)),
    quotas[DrillKind.cloze] ?? 0,
  );
  final errorWords = takeWords(
    (w) => exactMatchedKeys.contains(_key(w.word)) && !clozeWords.contains(w),
    quotas[DrillKind.errorCorrection] ?? 0,
  );
  final typedWords = takeWords(
    (_) => true,
    quotas[DrillKind.typedTranslation] ?? 0,
  );
  final mcWords = takeWords((_) => true, quotas[DrillKind.multipleChoice] ?? 0);

  final sentencePool = _SentencePool(sentences, rng);

  // ---- Cloze --------------------------------------------------------
  for (final word in clozeWords) {
    final found = sentencePool.findForWord(
      word,
      resource.targetLang,
      exactOnly: false,
    );
    if (found == null) continue;
    final exercise = _buildCloze(
      found.sentence,
      found.tokenIndex,
      word,
      words,
      resource.targetLang,
      rng,
    );
    if (exercise != null) exercises.add(exercise);
  }

  // ---- Error correction --------------------------------------------
  for (final word in errorWords) {
    final found = sentencePool.findForWord(
      word,
      resource.targetLang,
      exactOnly: true,
    );
    if (found == null) continue;
    final exercise = _buildErrorCorrection(
      found.sentence,
      found.tokenIndex,
      word,
      words,
      resource.targetLang,
      rng,
    );
    if (exercise != null) exercises.add(exercise);
  }

  // ---- Multiple choice (word) --------------------------------------
  for (final word in mcWords) {
    final exercise = _wordMultipleChoice(word, words, rng);
    if (exercise != null) exercises.add(exercise);
  }

  // ---- Typed translation -------------------------------------------
  for (final word in typedWords) {
    exercises.add(
      TypedTranslationExercise(
        word: word,
        meaning: word.meaning,
        pos: word.pos,
      ),
    );
  }

  // ---- Word order ---------------------------------------------------
  final sentenceCount = sentences.length;
  if (enabled.contains(DrillKind.wordOrder) && sentenceCount > 0) {
    final maxOrder = sentenceCount >= 6 ? 3 : 2;
    for (var i = 0; i < maxOrder; i++) {
      final sentence = sentencePool.next();
      final tokens = [...sentence.wordTokens];
      if (tokens.length < 2) continue;
      exercises.add(
        WordOrderExercise(
          tokens: tokens,
          bank: _shuffledTokens(tokens, rng),
          native: sentence.native,
          target: sentence.target,
          targetLang: resource.targetLang,
        ),
      );
    }
  }

  // ---- Word bank sentence completion -------------------------------
  if (enabled.contains(DrillKind.wordBank) && sentenceCount > 0) {
    final sentence = sentencePool.next();
    final tokens = [...sentence.wordTokens];
    final extras = _wordBankDistractors(
      sentence,
      sentences,
      words,
      resource.targetLang,
      rng,
    );
    if (tokens.length >= 2 && extras.isNotEmpty) {
      final bank = [...tokens, ...extras]..shuffle(rng);
      if (_sameTokens(bank, tokens)) bank.shuffle(rng);
      exercises.add(
        WordOrderExercise(
          tokens: tokens,
          bank: bank,
          native: sentence.native,
          target: sentence.target,
          targetLang: resource.targetLang,
          extraDistractors: extras,
        ),
      );
    }
  }

  // ---- Multiple choice (sentence) ----------------------------------
  if (enabled.contains(DrillKind.multipleChoice) && sentenceCount >= 3) {
    final exercise = _sentenceMultipleChoice(sentences, rng);
    if (exercise != null) exercises.add(exercise);
  }

  // Easy recognition first, harder production/error-fixing last.
  int difficulty(DrillExercise e) => switch (e) {
    MatchPairsExercise() => 0,
    MultipleChoiceExercise e => e.isSentence ? 2 : 1,
    WordOrderExercise e => e.hasDistractors ? 4 : 2,
    ClozeExercise() => 3,
    TypedTranslationExercise() => 5,
    ErrorCorrectionExercise() => 6,
  };
  final ordered = <DrillExercise>[];
  for (var tier = 0; tier <= 6; tier++) {
    final bucket = exercises.where((e) => difficulty(e) == tier).toList()
      ..shuffle(rng);
    ordered.addAll(bucket);
  }
  return DrillSession(
    resource: resource,
    exercises: ordered,
    introWords: introWords,
  );
}

Map<DrillKind, int> _focusQuotas(
  int wordCount,
  Set<DrillKind> enabled, {
  required bool hasSentences,
}) {
  if (wordCount <= 0) return const {};
  const maxQuota = {
    DrillKind.multipleChoice: 4,
    DrillKind.typedTranslation: 4,
    DrillKind.cloze: 3,
    DrillKind.errorCorrection: 3,
  };
  Map<DrillKind, int> base;
  if (wordCount <= 3) {
    base = {DrillKind.multipleChoice: 1, DrillKind.typedTranslation: 1};
  } else if (wordCount == 4) {
    base = {
      DrillKind.multipleChoice: 1,
      DrillKind.typedTranslation: 1,
      DrillKind.cloze: 1,
      DrillKind.errorCorrection: 1,
    };
  } else if (wordCount == 5) {
    base = {
      DrillKind.multipleChoice: 2,
      DrillKind.typedTranslation: 1,
      DrillKind.cloze: 1,
      DrillKind.errorCorrection: 1,
    };
  } else {
    base = {
      DrillKind.multipleChoice: 2,
      DrillKind.typedTranslation: 1,
      DrillKind.cloze: 2,
      DrillKind.errorCorrection: 1,
    };
  }
  final quotas = <DrillKind, int>{};
  for (final entry in base.entries) {
    if (!enabled.contains(entry.key)) continue;
    if ((entry.key == DrillKind.cloze ||
            entry.key == DrillKind.errorCorrection) &&
        !hasSentences) {
      continue;
    }
    quotas[entry.key] = entry.value;
  }
  final focusSlots = min(wordCount, wordCount <= 6 ? wordCount : 7);
  var total = quotas.values.fold<int>(0, (a, b) => a + b);
  const expandOrder = [
    DrillKind.multipleChoice,
    DrillKind.cloze,
    DrillKind.errorCorrection,
    DrillKind.typedTranslation,
  ];
  var changed = true;
  while (total < focusSlots && changed) {
    changed = false;
    for (final kind in expandOrder) {
      if (!quotas.containsKey(kind)) continue;
      if (quotas[kind]! >= maxQuota[kind]!) continue;
      quotas[kind] = quotas[kind]! + 1;
      total++;
      changed = true;
      if (total >= focusSlots) break;
    }
  }
  // If the base quotas already exceed the slot budget (small word lists with
  // every drill enabled), trim in reverse priority order.
  if (total > focusSlots) {
    var excess = total - focusSlots;
    for (final kind in expandOrder.reversed) {
      while (excess > 0 && (quotas[kind] ?? 0) > 0) {
        quotas[kind] = quotas[kind]! - 1;
        excess--;
      }
    }
  }
  return quotas;
}

// ----------------------------------------------------------- sentence data

class _SentenceData {
  _SentenceData({
    required this.sentence,
    required this.displayTokens,
    required this.wordTokens,
    required this.target,
    required this.native,
  });

  factory _SentenceData.from(DrillSentence sentence, String targetLang) {
    final display = displayDrillTokens(sentence.tokens);
    final words = [
      for (final t in display)
        if (!isDrillPunctuation(t)) t,
    ];
    final target = sentence.target.trim().isNotEmpty
        ? sentence.target.trim()
        : joinDrillTokens(display, targetLang);
    return _SentenceData(
      sentence: sentence,
      displayTokens: display,
      wordTokens: words,
      target: target,
      native: sentence.native.trim(),
    );
  }

  final DrillSentence sentence;
  final List<String> displayTokens;
  final List<String> wordTokens;
  final String target;
  final String native;
}

class _SentencePool {
  _SentencePool(List<_SentenceData> sentences, this._rng)
    : _sentences = [...sentences];

  final List<_SentenceData> _sentences;
  final Random _rng;
  final Set<int> _used = {};
  int _cursor = 0;

  _SentenceData next() {
    if (_sentences.isEmpty) {
      throw StateError('No sentences');
    }
    for (var i = 0; i < _sentences.length; i++) {
      final index = _cursor % _sentences.length;
      _cursor++;
      if (_used.add(index)) return _sentences[index];
    }
    // Every sentence was used once: start a new pass in random order.
    _used.clear();
    final first = _rng.nextInt(_sentences.length);
    _used.add(first);
    _cursor = first + 1;
    return _sentences[first];
  }

  ({_SentenceData sentence, int tokenIndex})? findForWord(
    DrillWord word,
    String targetLang, {
    required bool exactOnly,
  }) {
    final preferred = <({_SentenceData sentence, int tokenIndex})>[];
    final fallback = <({_SentenceData sentence, int tokenIndex})>[];
    for (var i = 0; i < _sentences.length; i++) {
      final s = _sentences[i];
      final index = _findTokenForWord(
        s,
        word,
        targetLang,
        exactOnly: exactOnly,
      );
      if (index == null) continue;
      final hit = (sentence: s, tokenIndex: index);
      if (_used.contains(i)) {
        fallback.add(hit);
      } else {
        preferred.add(hit);
      }
    }
    final pool = preferred.isNotEmpty ? preferred : fallback;
    if (pool.isEmpty) return null;
    final pick = pool[_rng.nextInt(pool.length)];
    final sentenceIndex = _sentences.indexOf(pick.sentence);
    if (sentenceIndex >= 0) _used.add(sentenceIndex);
    return pick;
  }
}

int? _findTokenForWord(
  _SentenceData sentence,
  DrillWord word,
  String targetLang, {
  required bool exactOnly,
}) {
  final wanted = _key(word.word);
  int? bestIndex;
  var bestScore = 0;
  for (var i = 0; i < sentence.displayTokens.length; i++) {
    final token = sentence.displayTokens[i];
    if (isDrillPunctuation(token)) continue;
    final key = _key(token);
    if (key == wanted) return i;
    if (exactOnly) continue;
    final common = _commonPrefix(token, word.word);
    final minPrefix = targetLang.trim().toLowerCase() == 'ja' ? 1 : 3;
    if (common >= minPrefix && common > bestScore) {
      bestScore = common;
      bestIndex = i;
    }
  }
  return bestIndex;
}

int _commonPrefix(String a, String b) {
  var n = 0;
  while (n < a.length && n < b.length && _key(a[n]) == _key(b[n])) {
    n++;
  }
  return n;
}

String _key(String s) => s.trim().toLowerCase();

// -------------------------------------------------------------- exercises

MultipleChoiceExercise? _wordMultipleChoice(
  DrillWord target,
  List<DrillWord> all,
  Random rng,
) {
  final options = <String>[target.meaning];
  final samePos =
      all.where((w) => w.word != target.word && w.pos == target.pos).toList()
        ..shuffle(rng);
  final others =
      all.where((w) => w.word != target.word && w.pos != target.pos).toList()
        ..shuffle(rng);
  for (final candidate in [...samePos, ...others]) {
    if (options.length >= 4) break;
    final meaning = candidate.meaning.trim();
    if (meaning.isEmpty) continue;
    if (options.any((o) => o.toLowerCase() == meaning.toLowerCase())) continue;
    options.add(meaning);
  }
  if (options.length < 2) return null;
  final correctMeaning = target.meaning;
  options.shuffle(rng);
  return MultipleChoiceExercise(
    prompt: target.word,
    options: options,
    correctIndex: options.indexOf(correctMeaning),
    focusWord: target.word,
  );
}

MultipleChoiceExercise? _sentenceMultipleChoice(
  List<_SentenceData> sentences,
  Random rng,
) {
  final pool = [...sentences]..shuffle(rng);
  final target = pool.first;
  final options = <String>[target.native];
  for (final candidate in pool.skip(1)) {
    if (options.length >= 4) break;
    final native = candidate.native;
    if (native.isEmpty) continue;
    if (options.any((o) => o.toLowerCase() == native.toLowerCase())) continue;
    options.add(native);
  }
  if (options.length < 3) return null;
  final correctNative = target.native;
  options.shuffle(rng);
  return MultipleChoiceExercise(
    prompt: target.target,
    options: options,
    correctIndex: options.indexOf(correctNative),
    isSentence: true,
  );
}

ClozeExercise? _buildCloze(
  _SentenceData sentence,
  int blankIndex,
  DrillWord focus,
  List<DrillWord> words,
  String targetLang,
  Random rng,
) {
  if (blankIndex < 0 || blankIndex >= sentence.displayTokens.length) {
    return null;
  }
  final answer = sentence.displayTokens[blankIndex];
  if (isDrillPunctuation(answer)) return null;
  final distractors = _pickDistractorWords(
    focus,
    words,
    rng,
    count: 3,
    exclude: {_key(answer)},
  );
  if (distractors.isEmpty) return null;
  final seen = <String>{_key(answer)};
  final options = <String>[answer];
  for (final d in distractors) {
    if (seen.add(_key(d.word))) options.add(d.word);
  }
  if (options.length < 2) return null;
  options.shuffle(rng);
  return ClozeExercise(
    tokens: [...sentence.displayTokens],
    blankIndex: blankIndex,
    answer: answer,
    options: options,
    correctIndex: options.indexOf(answer),
    native: sentence.native,
    target: sentence.target,
    targetLang: targetLang,
    focusWord: focus.word,
  );
}

ErrorCorrectionExercise? _buildErrorCorrection(
  _SentenceData sentence,
  int wrongIndex,
  DrillWord focus,
  List<DrillWord> words,
  String targetLang,
  Random rng,
) {
  if (wrongIndex < 0 || wrongIndex >= sentence.displayTokens.length) {
    return null;
  }
  final correction = sentence.displayTokens[wrongIndex];
  if (isDrillPunctuation(correction)) return null;
  final wrongCandidates = _pickDistractorWords(
    focus,
    words,
    rng,
    count: 1,
    exclude: {_key(correction)},
  );
  if (wrongCandidates.isEmpty) return null;
  final wrongWord = wrongCandidates.first;
  if (_key(wrongWord.word) == _key(correction)) return null;
  final tokens = [...sentence.displayTokens];
  tokens[wrongIndex] = wrongWord.word;

  // Replacement bank: the correct token plus plausible distractors.
  final seen = <String>{_key(correction)};
  final options = <String>[correction];
  final distractors = _pickDistractorWords(
    focus,
    words,
    rng,
    count: 3,
    exclude: {_key(correction), _key(wrongWord.word)},
  );
  for (final d in distractors) {
    if (seen.add(_key(d.word))) options.add(d.word);
  }
  if (options.length < 2) return null;
  options.shuffle(rng);
  return ErrorCorrectionExercise(
    tokens: tokens,
    wrongIndex: wrongIndex,
    wrongToken: wrongWord.word,
    correction: correction,
    options: options,
    correctIndex: options.indexOf(correction),
    native: sentence.native,
    target: sentence.target,
    targetLang: targetLang,
    focusWord: focus.word,
  );
}

List<DrillWord> _pickDistractorWords(
  DrillWord focus,
  List<DrillWord> all,
  Random rng, {
  required int count,
  Set<String> exclude = const {},
}) {
  final seen = <String>{_key(focus.word), ...exclude};
  final samePos = <DrillWord>[];
  final others = <DrillWord>[];
  for (final w in all) {
    if (seen.contains(_key(w.word))) continue;
    if (w.word.trim().isEmpty) continue;
    if (w.pos == focus.pos) {
      samePos.add(w);
    } else {
      others.add(w);
    }
  }
  samePos.shuffle(rng);
  others.shuffle(rng);
  final out = <DrillWord>[];
  for (final candidate in [...samePos, ...others]) {
    if (out.length >= count) break;
    if (!seen.add(_key(candidate.word))) continue;
    out.add(candidate);
  }
  return out;
}

List<String> _wordBankDistractors(
  _SentenceData target,
  List<_SentenceData> all,
  List<DrillWord> words,
  String targetLang,
  Random rng,
) {
  final seen = <String>{for (final t in target.wordTokens) _key(t)};
  final extras = <String>[];
  // Prefer words from other lesson sentences (they look like real tokens).
  final raw = <String>[];
  for (final s in all) {
    if (identical(s, target)) continue;
    for (final t in s.wordTokens) {
      if (!seen.contains(_key(t))) raw.add(t);
    }
  }
  raw.shuffle(rng);
  for (final t in raw) {
    if (extras.length >= 2) break;
    if (seen.add(_key(t))) extras.add(t);
  }
  if (extras.length < 2) {
    final wordPool = [...words]..shuffle(rng);
    for (final w in wordPool) {
      if (extras.length >= 2) break;
      final token = w.word.trim();
      if (token.isEmpty || isDrillPunctuation(token)) continue;
      if (seen.add(_key(token))) extras.add(token);
    }
  }
  return extras;
}

// ------------------------------------------------------------- punctuation

const String _drillPunctuationChars = '。、．，！？!?.,;:：…‥・「」『』（）()[]{}"“”\'‘’—–-';
final Set<int> _drillPunctuationRunes = _drillPunctuationChars.runes.toSet();

bool isDrillPunctuation(String token) {
  final t = token.trim();
  if (t.isEmpty) return true;
  return t.runes.every((r) => _drillPunctuationRunes.contains(r));
}

/// Splits punctuation stuck to a word edge into its own display token, so
/// chips/options can ignore punctuation while sentences still show it.
List<String> displayDrillTokens(List<String> rawTokens) {
  final out = <String>[];
  for (final raw in rawTokens) {
    final token = raw.trim();
    if (token.isEmpty) continue;
    if (isDrillPunctuation(token)) {
      out.add(token);
      continue;
    }
    final runes = token.runes.toList();
    var start = 0;
    while (start < runes.length &&
        _drillPunctuationRunes.contains(runes[start])) {
      start++;
    }
    var end = runes.length;
    while (end > start && _drillPunctuationRunes.contains(runes[end - 1])) {
      end--;
    }
    if (start > 0) out.add(String.fromCharCodes(runes.sublist(0, start)));
    if (end > start) out.add(String.fromCharCodes(runes.sublist(start, end)));
    if (end < runes.length) out.add(String.fromCharCodes(runes.sublist(end)));
  }
  return out;
}

// --------------------------------------------------------- typed answers

String normalizeTypedAnswer(String input) {
  final cleaned = input
      .toLowerCase()
      .replaceAll(RegExp(r'\([^)]*\)'), ' ')
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.startsWith('to ')) return cleaned.substring(3).trim();
  return cleaned;
}

Set<String> _acceptedAnswersFor(String meaning) {
  final out = <String>{};
  void add(String raw) {
    final n = normalizeTypedAnswer(raw);
    if (n.isNotEmpty) out.add(n);
  }

  add(meaning);
  final parts = meaning.split(RegExp(r'\s*(?:/|,|;|\||\bor\b)\s*'));
  for (final part in parts) {
    add(part);
  }
  return out;
}

// ---------------------------------------------------------------- helpers

List<List<T>> _evenGroups<T>(List<T> items, {required int maxSize}) {
  if (items.isEmpty) return [];
  final groupCount = (items.length + maxSize - 1) ~/ maxSize;
  final base = items.length ~/ groupCount;
  final remainder = items.length % groupCount;
  final groups = <List<T>>[];
  var index = 0;
  for (var g = 0; g < groupCount; g++) {
    final size = base + (g < remainder ? 1 : 0);
    groups.add(items.sublist(index, index + size));
    index += size;
  }
  return groups;
}

List<String> _shuffledTokens(List<String> tokens, Random rng) {
  final bank = [...tokens];
  if (bank.length <= 1) return bank;
  for (var attempt = 0; attempt < 8; attempt++) {
    bank.shuffle(rng);
    if (!_sameTokens(bank, tokens)) return bank;
  }
  return [...tokens.skip(1), tokens.first];
}

bool _sameTokens(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
