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
  ),
  typedSentence(
    'typedSentence',
    'Write the sentence',
    'Type the target-language translation of a sentence.',
  ),
  dialogue(
    'dialogue',
    'Dialogue',
    'Pick the missing line in a short conversation.',
  ),
  story(
    'story',
    'Story',
    'Read a short story, then fill a gap or answer a question.',
  ),
  particle(
    'particle',
    'Particle / article',
    'Choose the missing particle, article or preposition.',
  ),
  conjugation(
    'conjugation',
    'Conjugation',
    'Pick the correctly conjugated form of the verb.',
  ),
  listening(
    'listening',
    'Listening',
    'Hear a word or sentence and pick its meaning.',
  ),
  wordInSentence(
    'wordInSentence',
    'Word in sentence',
    'Choose the sentence that uses a word you just learned.',
  ),
  grammarChoice(
    'grammarChoice',
    'Which sentence is correct?',
    'Pick the correctly built sentence for a translation.',
  ),
  listenTap(
    'listenTap',
    'Tap what you hear',
    'Hear a sentence and tap its words in order.',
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

class TypedSentenceExercise extends DrillExercise {
  const TypedSentenceExercise({
    required this.prompt,
    required this.target,
    required this.targetLang,
  });

  /// Native-language sentence to translate.
  final String prompt;

  /// Expected target-language sentence.
  final String target;
  final String targetLang;

  bool isCorrect(String input) =>
      normalizeSentenceTyped(input, targetLang) ==
      normalizeSentenceTyped(target, targetLang);

  @override
  DrillKind get kind => DrillKind.typedSentence;
}

class DialogueExercise extends DrillExercise {
  const DialogueExercise({
    required this.lines,
    required this.blankIndex,
    required this.answer,
    required this.options,
    required this.correctIndex,
    required this.native,
    required this.targetLang,
  });

  /// Full dialogue; the line at [blankIndex] is the one to choose.
  final List<DrillSentence> lines;
  final int blankIndex;
  final String answer;
  final List<String> options;
  final int correctIndex;
  final String native;
  final String targetLang;

  @override
  DrillKind get kind => DrillKind.dialogue;
}

class StoryFillExercise extends DrillExercise {
  const StoryFillExercise({
    required this.lines,
    required this.blankLineIndex,
    required this.lineTokens,
    required this.blankTokenIndex,
    required this.answer,
    required this.options,
    required this.correctIndex,
    required this.native,
    required this.targetLang,
    this.focusWord,
  });

  final List<DrillSentence> lines;
  final int blankLineIndex;

  /// Display tokens of the line with the blank.
  final List<String> lineTokens;
  final int blankTokenIndex;
  final String answer;
  final List<String> options;
  final int correctIndex;
  final String native;
  final String targetLang;

  @override
  final String? focusWord;

  @override
  DrillKind get kind => DrillKind.story;
}

class StoryComprehensionExercise extends DrillExercise {
  const StoryComprehensionExercise({
    required this.lines,
    required this.question,
    required this.answer,
    required this.options,
    required this.correctIndex,
    required this.targetLang,
  });

  final List<DrillSentence> lines;

  /// Native line whose target-language match must be chosen.
  final String question;
  final String answer;
  final List<String> options;
  final int correctIndex;
  final String targetLang;

  @override
  DrillKind get kind => DrillKind.story;
}

class ParticleExercise extends DrillExercise {
  const ParticleExercise({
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
  DrillKind get kind => DrillKind.particle;
}

class ConjugationExercise extends DrillExercise {
  const ConjugationExercise({
    required this.word,
    required this.form,
    required this.label,
    required this.meaning,
    required this.options,
    required this.correctIndex,
    required this.targetLang,
  });

  /// Dictionary form of the verb.
  final DrillWord word;
  final String form;
  final String label;
  final String meaning;
  final List<String> options;
  final int correctIndex;
  final String targetLang;

  @override
  String get focusWord => word.word;

  @override
  DrillKind get kind => DrillKind.conjugation;
}

class ListeningExercise extends DrillExercise {
  const ListeningExercise({
    required this.prompt,
    required this.isSentence,
    required this.options,
    required this.correctIndex,
    required this.targetLang,
    this.focusWord,
  });

  /// Target-language text that is played by TTS (hidden until answered).
  final String prompt;
  final bool isSentence;

  /// Native-language meanings/translations to choose from.
  final List<String> options;
  final int correctIndex;
  final String targetLang;

  @override
  final String? focusWord;

  @override
  DrillKind get kind => DrillKind.listening;
}

class WordInSentenceExercise extends DrillExercise {
  const WordInSentenceExercise({
    required this.word,
    required this.options,
    required this.correctIndex,
    required this.native,
    required this.targetLang,
  });

  final DrillWord word;

  /// Target-language sentences; exactly one uses [word].
  final List<String> options;
  final int correctIndex;
  final String native;
  final String targetLang;

  @override
  String get focusWord => word.word;

  @override
  DrillKind get kind => DrillKind.wordInSentence;
}

class GrammarChoiceExercise extends DrillExercise {
  const GrammarChoiceExercise({
    required this.prompt,
    required this.options,
    required this.correctIndex,
    required this.targetLang,
  });

  /// Native translation to express.
  final String prompt;
  final List<String> options;
  final int correctIndex;
  final String targetLang;

  @override
  DrillKind get kind => DrillKind.grammarChoice;
}

class ListenTapExercise extends DrillExercise {
  const ListenTapExercise({
    required this.tokens,
    required this.bank,
    required this.target,
    required this.native,
    required this.targetLang,
  });

  final List<String> tokens;
  final List<String> bank;
  final String target;
  final String native;
  final String targetLang;

  @override
  DrillKind get kind => DrillKind.listenTap;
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

  // ---- Word in sentence (word → sentence bridge) --------------------
  if (enabled.contains(DrillKind.wordInSentence)) {
    final exercise = _buildWordInSentence(
      sentences,
      words,
      resource.targetLang,
      rng,
    );
    if (exercise != null) exercises.add(exercise);
  }

  // ---- Which sentence is correct? (grammar recognition) -------------
  if (enabled.contains(DrillKind.grammarChoice)) {
    final exercise = _buildGrammarChoice(
      sentences,
      words,
      resource.targetLang,
      rng,
    );
    if (exercise != null) exercises.add(exercise);
  }

  // ---- Listen and tap what you hear ---------------------------------
  if (enabled.contains(DrillKind.listenTap) && sentenceCount > 0) {
    final sentence = sentencePool.next();
    final exercise = _buildListenTap(
      sentence,
      sentences,
      words,
      resource.targetLang,
      rng,
    );
    if (exercise != null) exercises.add(exercise);
  }

  // ---- Typed sentence translation -----------------------------------
  if (enabled.contains(DrillKind.typedSentence) && sentenceCount > 0) {
    final sentence = sentencePool.next();
    if (sentence.target.trim().isNotEmpty &&
        sentence.native.trim().isNotEmpty) {
      exercises.add(
        TypedSentenceExercise(
          prompt: sentence.native,
          target: sentence.target,
          targetLang: resource.targetLang,
        ),
      );
    }
  }

  // ---- Dialogue completion -----------------------------------------
  if (enabled.contains(DrillKind.dialogue)) {
    final extraLines = <DrillSentence>[
      for (final d in resource.dialogues)
        for (final l in d.lines) l,
      ...resource.sentences,
    ];
    for (final dialogue in resource.dialogues.take(2)) {
      final exercise = _buildDialogueExercise(
        dialogue,
        extraLines,
        resource.targetLang,
        rng,
      );
      if (exercise != null) exercises.add(exercise);
    }
  }

  // ---- Story fill + comprehension ----------------------------------
  if (enabled.contains(DrillKind.story) && resource.stories.isNotEmpty) {
    final story = resource.stories.first;
    final data = story.lines
        .map((s) => _SentenceData.from(s, resource.targetLang))
        .where((s) => s.wordTokens.isNotEmpty)
        .toList();
    if (data.length >= 2) {
      final fill = _buildStoryFill(data, words, resource.targetLang, rng);
      if (fill != null) exercises.add(fill);
      final comprehension = _buildStoryComprehension(
        data,
        resource.targetLang,
        rng,
      );
      if (comprehension != null) exercises.add(comprehension);
    }
  }

  // ---- Particle / article choice -----------------------------------
  if (enabled.contains(DrillKind.particle)) {
    final exercise = _buildParticleExercise(
      sentences,
      resource.targetLang,
      rng,
    );
    if (exercise != null) exercises.add(exercise);
  }

  // ---- Conjugation -------------------------------------------------
  if (enabled.contains(DrillKind.conjugation)) {
    final items =
        resource.conjugations
            .where(
              (c) =>
                  c.word.trim().isNotEmpty &&
                  c.form.trim().isNotEmpty &&
                  _key(c.word) != _key(c.form),
            )
            .toList()
          ..shuffle(rng);
    if (items.isNotEmpty) {
      final exercise = _buildConjugationExercise(
        items.first,
        items,
        words,
        resource.targetLang,
        rng,
      );
      if (exercise != null) exercises.add(exercise);
    }
  }

  // ---- Listening ---------------------------------------------------
  if (enabled.contains(DrillKind.listening)) {
    final wordExercise = _buildListeningWord(
      shuffledWords,
      words,
      resource.targetLang,
      rng,
    );
    if (wordExercise != null) exercises.add(wordExercise);
    final sentenceExercise = _buildListeningSentence(
      sentences,
      resource.targetLang,
      rng,
    );
    if (sentenceExercise != null) exercises.add(sentenceExercise);
  }

  // Smooth path: word recognition → sentence-with-blank bridge → sentence
  // recognition/building → production/typing → error fixing.
  int difficulty(DrillExercise e) => switch (e) {
    MatchPairsExercise() => 0,
    MultipleChoiceExercise e => e.isSentence ? 3 : 1,
    ListeningExercise e => e.isSentence ? 3 : 1,
    ClozeExercise() => 2,
    WordInSentenceExercise() => 2,
    ConjugationExercise() => 3,
    GrammarChoiceExercise() => 3,
    StoryComprehensionExercise() => 3,
    WordOrderExercise e => e.hasDistractors ? 4 : 3,
    ParticleExercise() => 3,
    DialogueExercise() => 3,
    StoryFillExercise() => 3,
    ListenTapExercise() => 4,
    TypedTranslationExercise() => 5,
    TypedSentenceExercise() => 5,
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

DialogueExercise? _buildDialogueExercise(
  DrillDialogue dialogue,
  List<DrillSentence> extraLines,
  String targetLang,
  Random rng,
) {
  final lines = dialogue.lines
      .where((l) => l.target.trim().isNotEmpty && l.tokens.isNotEmpty)
      .toList();
  if (lines.length < 2) return null;
  final blankIndex = lines.length - 1;
  final answer = lines[blankIndex].target.trim();
  if (answer.isEmpty) return null;
  final seen = <String>{_key(answer)};
  final pool = <String>[];
  for (final l in extraLines) {
    final t = l.target.trim();
    if (t.isNotEmpty && seen.add(_key(t))) pool.add(t);
  }
  for (final l in lines) {
    final t = l.target.trim();
    if (t.isNotEmpty && seen.add(_key(t))) pool.add(t);
  }
  if (pool.isEmpty) return null;
  pool.shuffle(rng);
  final options = <String>[answer, ...pool.take(3)]..shuffle(rng);
  return DialogueExercise(
    lines: lines,
    blankIndex: blankIndex,
    answer: answer,
    options: options,
    correctIndex: options.indexOf(answer),
    native: lines[blankIndex].native,
    targetLang: targetLang,
  );
}

StoryFillExercise? _buildStoryFill(
  List<_SentenceData> data,
  List<DrillWord> words,
  String targetLang,
  Random rng,
) {
  final topicKeys = {for (final w in words) _key(w.word)};
  final preferred = <({int line, int token})>[];
  final fallback = <({int line, int token})>[];
  for (var i = 0; i < data.length; i++) {
    final tokens = data[i].displayTokens;
    for (var j = 0; j < tokens.length; j++) {
      if (isDrillPunctuation(tokens[j])) continue;
      final spot = (line: i, token: j);
      if (topicKeys.contains(_key(tokens[j]))) {
        preferred.add(spot);
      } else {
        fallback.add(spot);
      }
    }
  }
  final choices = preferred.isNotEmpty ? preferred : fallback;
  if (choices.isEmpty) return null;
  final pick = choices[rng.nextInt(choices.length)];
  final line = data[pick.line];
  final answer = line.displayTokens[pick.token];
  final seen = <String>{_key(answer)};
  final distractorPool = <String>[];
  for (final d in data) {
    for (final t in d.wordTokens) {
      if (seen.add(_key(t))) distractorPool.add(t);
    }
  }
  for (final w in words) {
    final t = w.word.trim();
    if (t.isEmpty || isDrillPunctuation(t)) continue;
    if (seen.add(_key(t))) distractorPool.add(t);
  }
  if (distractorPool.isEmpty) return null;
  distractorPool.shuffle(rng);
  final options = <String>[answer, ...distractorPool.take(3)]..shuffle(rng);
  if (options.length < 2) return null;
  final matched = words.where((w) => _key(w.word) == _key(answer)).toList();
  return StoryFillExercise(
    lines: [for (final d in data) d.sentence],
    blankLineIndex: pick.line,
    lineTokens: [...line.displayTokens],
    blankTokenIndex: pick.token,
    answer: answer,
    options: options,
    correctIndex: options.indexOf(answer),
    native: line.native,
    targetLang: targetLang,
    focusWord: matched.isEmpty ? null : matched.first.word,
  );
}

StoryComprehensionExercise? _buildStoryComprehension(
  List<_SentenceData> data,
  String targetLang,
  Random rng,
) {
  if (data.length < 2) return null;
  final target = data[rng.nextInt(data.length)];
  if (target.native.trim().isEmpty || target.target.trim().isEmpty) {
    return null;
  }
  final options = <String>[target.target];
  final seen = {_key(target.target)};
  for (final d in [...data]..shuffle(rng)) {
    if (options.length >= 4) break;
    final t = d.target.trim();
    if (t.isNotEmpty && seen.add(_key(t))) options.add(t);
  }
  if (options.length < 2) return null;
  options.shuffle(rng);
  return StoryComprehensionExercise(
    lines: [for (final d in data) d.sentence],
    question: target.native,
    answer: target.target,
    options: options,
    correctIndex: options.indexOf(target.target),
    targetLang: targetLang,
  );
}

WordInSentenceExercise? _buildWordInSentence(
  List<_SentenceData> sentences,
  List<DrillWord> words,
  String targetLang,
  Random rng,
) {
  if (sentences.length < 2 || words.isEmpty) return null;
  final minPrefix = targetLang.trim().toLowerCase() == 'ja' ? 1 : 3;
  final candidates =
      <({DrillWord word, _SentenceData correct, List<_SentenceData> others})>[];
  for (final word in words) {
    final matching = <_SentenceData>[];
    final others = <_SentenceData>[];
    for (final sentence in sentences) {
      final contains = sentence.wordTokens.any(
        (t) =>
            _key(t) == _key(word.word) ||
            _commonPrefix(t, word.word) >= minPrefix,
      );
      if (contains) {
        matching.add(sentence);
      } else {
        others.add(sentence);
      }
    }
    if (matching.isNotEmpty && others.isNotEmpty) {
      candidates.add((
        word: word,
        correct: matching[rng.nextInt(matching.length)],
        others: others,
      ));
    }
  }
  if (candidates.isEmpty) return null;
  final pick = candidates[rng.nextInt(candidates.length)];
  final options = <String>[pick.correct.target];
  final seen = <String>{_key(pick.correct.target)};
  final pool = [...pick.others]..shuffle(rng);
  for (final sentence in pool) {
    if (options.length >= 4) break;
    final target = sentence.target.trim();
    if (target.isNotEmpty && seen.add(_key(target))) options.add(target);
  }
  if (options.length < 2) return null;
  options.shuffle(rng);
  return WordInSentenceExercise(
    word: pick.word,
    options: options,
    correctIndex: options.indexOf(pick.correct.target),
    native: pick.correct.native,
    targetLang: targetLang,
  );
}

GrammarChoiceExercise? _buildGrammarChoice(
  List<_SentenceData> sentences,
  List<DrillWord> words,
  String targetLang,
  Random rng,
) {
  if (sentences.isEmpty) return null;
  final target = sentences[rng.nextInt(sentences.length)];
  final options = <String>[target.target];
  final seen = <String>{_key(target.target)};
  final nonPunct = <int>[
    for (var i = 0; i < target.displayTokens.length; i++)
      if (!isDrillPunctuation(target.displayTokens[i])) i,
  ];
  String joined(List<String> tokens) => joinDrillTokens(tokens, targetLang);

  // Wrong word order: swap two adjacent content words.
  if (nonPunct.length >= 3) {
    final at = rng.nextInt(nonPunct.length - 1);
    final a = nonPunct[at];
    final b = nonPunct[at + 1];
    final mutated = [...target.displayTokens];
    final tmp = mutated[a];
    mutated[a] = mutated[b];
    mutated[b] = tmp;
    final text = joined(mutated);
    if (seen.add(_key(text))) options.add(text);
  }
  // Wrong word: replace one token with another lesson word.
  if (nonPunct.isNotEmpty && words.length > 1) {
    final at = nonPunct[rng.nextInt(nonPunct.length)];
    final current = target.displayTokens[at];
    final candidates =
        words
            .where(
              (w) =>
                  _key(w.word) != _key(current) &&
                  _key(w.word) != _key(target.target),
            )
            .toList()
          ..shuffle(rng);
    for (final w in candidates.take(4)) {
      final mutated = [...target.displayTokens];
      mutated[at] = w.word;
      final text = joined(mutated);
      if (seen.add(_key(text))) {
        options.add(text);
        break;
      }
    }
  }
  // Missing word: drop one content word.
  if (nonPunct.length >= 3 && options.length < 4) {
    final at = nonPunct[rng.nextInt(nonPunct.length)];
    final mutated = [...target.displayTokens]..removeAt(at);
    final text = joined(mutated);
    if (seen.add(_key(text))) options.add(text);
  }
  if (options.length < 2) return null;
  options.shuffle(rng);
  return GrammarChoiceExercise(
    prompt: target.native,
    options: options,
    correctIndex: options.indexOf(target.target),
    targetLang: targetLang,
  );
}

ListenTapExercise? _buildListenTap(
  _SentenceData target,
  List<_SentenceData> all,
  List<DrillWord> words,
  String targetLang,
  Random rng,
) {
  final tokens = [...target.wordTokens];
  if (tokens.length < 2) return null;
  final extras = _wordBankDistractors(target, all, words, targetLang, rng);
  if (extras.isEmpty) return null;
  final bank = [...tokens, ...extras]..shuffle(rng);
  if (_sameTokens(bank, tokens)) bank.shuffle(rng);
  return ListenTapExercise(
    tokens: tokens,
    bank: bank,
    target: target.target,
    native: target.native,
    targetLang: targetLang,
  );
}

const Map<String, List<String>> _kFunctionWordsByLang = {
  'ja': [
    'は',
    'が',
    'を',
    'に',
    'で',
    'と',
    'も',
    'の',
    'へ',
    'や',
    'か',
    'から',
    'まで',
    'より',
    'ね',
    'よ',
  ],
  'en': [
    'a',
    'an',
    'the',
    'to',
    'of',
    'in',
    'on',
    'at',
    'for',
    'with',
    'from',
    'by',
    'and',
    'or',
    'but',
  ],
  'es': [
    'el',
    'la',
    'los',
    'las',
    'un',
    'una',
    'de',
    'a',
    'en',
    'con',
    'por',
    'para',
    'y',
    'o',
    'del',
    'al',
  ],
  'fr': [
    'le',
    'la',
    'les',
    'un',
    'une',
    'des',
    'de',
    'à',
    'en',
    'avec',
    'pour',
    'et',
    'ou',
    'du',
    'au',
    'aux',
  ],
  'de': [
    'der',
    'die',
    'das',
    'den',
    'dem',
    'ein',
    'eine',
    'einen',
    'in',
    'im',
    'am',
    'zu',
    'zum',
    'mit',
    'von',
    'für',
    'und',
    'oder',
  ],
  'it': [
    'il',
    'lo',
    'la',
    'i',
    'gli',
    'le',
    'un',
    'uno',
    'una',
    'di',
    'a',
    'in',
    'con',
    'per',
    'da',
    'e',
    'o',
  ],
  'pt': [
    'o',
    'a',
    'os',
    'as',
    'um',
    'uma',
    'de',
    'do',
    'da',
    'em',
    'no',
    'na',
    'com',
    'para',
    'por',
    'e',
    'ou',
  ],
  'ko': [
    '은',
    '는',
    '이',
    '가',
    '을',
    '를',
    '에',
    '에서',
    '와',
    '과',
    '도',
    '로',
    '으로',
    '의',
  ],
  'zh': ['的', '了', '在', '是', '和', '也', '就', '都', '很', '吗', '呢'],
  'ru': [
    'в',
    'на',
    'с',
    'к',
    'о',
    'об',
    'от',
    'до',
    'по',
    'за',
    'из',
    'у',
    'и',
    'а',
    'но',
  ],
};

List<String> _functionWordPool(
  String targetLang,
  List<_SentenceData> sentences,
) {
  final lang = targetLang.trim().toLowerCase();
  final known = _kFunctionWordsByLang[lang];
  if (known != null) return known;
  // Fallback for languages without a table: short tokens that repeat.
  final counts = <String, int>{};
  final original = <String, String>{};
  for (final s in sentences) {
    final seen = <String>{};
    for (final t in s.wordTokens) {
      final k = _key(t);
      if (k.isEmpty || !seen.add(k)) continue;
      counts[k] = (counts[k] ?? 0) + 1;
      original.putIfAbsent(k, () => t);
    }
  }
  final repeated = [
    for (final e in counts.entries)
      if (e.value >= 2 && e.key.length <= 3) original[e.key]!,
  ];
  if (repeated.length >= 2) return repeated;
  return [
    for (final e in counts.entries)
      if (e.key.length <= 2) original[e.key]!,
  ];
}

ParticleExercise? _buildParticleExercise(
  List<_SentenceData> sentences,
  String targetLang,
  Random rng,
) {
  if (sentences.isEmpty) return null;
  final pool = _functionWordPool(targetLang, sentences);
  if (pool.length < 2) return null;
  final poolKeys = {for (final p in pool) _key(p)};
  final candidates = <({int sentence, int token})>[];
  for (var i = 0; i < sentences.length; i++) {
    final tokens = sentences[i].displayTokens;
    for (var j = 0; j < tokens.length; j++) {
      if (isDrillPunctuation(tokens[j])) continue;
      if (poolKeys.contains(_key(tokens[j]))) {
        candidates.add((sentence: i, token: j));
      }
    }
  }
  if (candidates.isEmpty) return null;
  final pick = candidates[rng.nextInt(candidates.length)];
  final sentence = sentences[pick.sentence];
  final answer = sentence.displayTokens[pick.token];
  if (answer.trim().isEmpty) return null;
  final seen = <String>{_key(answer)};
  final distractors = <String>[];
  for (final p in [...pool]..shuffle(rng)) {
    if (distractors.length >= 3) break;
    final t = p.trim();
    if (t.isNotEmpty && seen.add(_key(t))) distractors.add(t);
  }
  if (distractors.isEmpty) return null;
  final options = <String>[answer, ...distractors]..shuffle(rng);
  return ParticleExercise(
    tokens: [...sentence.displayTokens],
    blankIndex: pick.token,
    answer: answer,
    options: options,
    correctIndex: options.indexOf(answer),
    native: sentence.native,
    target: sentence.target,
    targetLang: targetLang,
  );
}

ConjugationExercise? _buildConjugationExercise(
  DrillConjugation item,
  List<DrillConjugation> all,
  List<DrillWord> words,
  String targetLang,
  Random rng,
) {
  final answer = item.form.trim();
  if (answer.isEmpty) return null;
  final matched = words.where((w) => _key(w.word) == _key(item.word)).toList();
  final word = matched.isNotEmpty
      ? matched.first
      : DrillWord(
          word: item.word,
          meaning: item.meaning.trim().isEmpty ? item.word : item.meaning,
          pos: 'verb',
          reading: item.reading,
        );
  final options = <String>[answer];
  final seen = <String>{_key(answer)};
  void add(String raw) {
    if (options.length >= 4) return;
    final t = raw.trim();
    if (t.isEmpty) return;
    if (seen.add(_key(t))) options.add(t);
  }

  for (final other in all) {
    if (_key(other.word) == _key(item.word)) continue;
    add(other.form);
  }
  add(word.word);
  for (final w in words) {
    if (w.pos == 'verb' && _key(w.word) != _key(item.word)) add(w.word);
  }
  if (options.length < 2) return null;
  options.shuffle(rng);
  return ConjugationExercise(
    word: word,
    form: answer,
    label: item.label.trim().isEmpty ? 'correct form' : item.label.trim(),
    meaning: item.meaning.trim().isNotEmpty
        ? item.meaning.trim()
        : word.meaning,
    options: options,
    correctIndex: options.indexOf(answer),
    targetLang: targetLang,
  );
}

ListeningExercise? _buildListeningWord(
  List<DrillWord> shuffledWords,
  List<DrillWord> allWords,
  String targetLang,
  Random rng,
) {
  if (allWords.length < 2 || shuffledWords.isEmpty) return null;
  final target = shuffledWords.first;
  final built = _wordMeaningOptions(target, allWords, rng);
  if (built == null) return null;
  return ListeningExercise(
    prompt: target.word,
    isSentence: false,
    options: built.options,
    correctIndex: built.correctIndex,
    targetLang: targetLang,
    focusWord: target.word,
  );
}

ListeningExercise? _buildListeningSentence(
  List<_SentenceData> sentences,
  String targetLang,
  Random rng,
) {
  if (sentences.length < 2) return null;
  final pool = [...sentences]..shuffle(rng);
  final target = pool.first;
  if (target.native.trim().isEmpty || target.target.trim().isEmpty) return null;
  final options = <String>[target.native];
  final seen = {_key(target.native)};
  for (final candidate in pool.skip(1)) {
    if (options.length >= 4) break;
    final native = candidate.native.trim();
    if (native.isNotEmpty && seen.add(_key(native))) options.add(native);
  }
  if (options.length < 2) return null;
  options.shuffle(rng);
  return ListeningExercise(
    prompt: target.target,
    isSentence: true,
    options: options,
    correctIndex: options.indexOf(target.native),
    targetLang: targetLang,
  );
}

({List<String> options, int correctIndex})? _wordMeaningOptions(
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
  return (options: options, correctIndex: options.indexOf(correctMeaning));
}

MultipleChoiceExercise? _wordMultipleChoice(
  DrillWord target,
  List<DrillWord> all,
  Random rng,
) {
  final built = _wordMeaningOptions(target, all, rng);
  if (built == null) return null;
  return MultipleChoiceExercise(
    prompt: target.word,
    options: built.options,
    correctIndex: built.correctIndex,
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

/// Normalizes a typed sentence for comparison: ignores case, punctuation and
/// spacing (Japanese typing often has no spaces).
String normalizeSentenceTyped(String input, String targetLang) {
  final cleaned = input
      .toLowerCase()
      .replaceAll(RegExp(r'''[。、．，！？!?.,;:：…‥・「」『』（）()\[\]{}"“”'‘’—–-]'''), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (targetLang.trim().toLowerCase() == 'ja') {
    return cleaned.replaceAll(' ', '');
  }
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
