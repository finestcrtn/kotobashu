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
  meaningChoice(
    'meaningChoice',
    'Meaning to word',
    'Choose the target word that matches a meaning.',
  ),
  cloze('cloze', 'Fill in the blank', 'Choose the missing word in a sentence.'),
  typedCloze(
    'typedCloze',
    'Type the missing word',
    'Type the missing word in a sentence.',
  ),
  sentenceMatch(
    'sentenceMatch',
    'Match sentences',
    'Match each sentence with its translation.',
  ),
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

class MeaningChoiceExercise extends DrillExercise {
  const MeaningChoiceExercise({
    required this.word,
    required this.options,
    required this.correctIndex,
  });

  final DrillWord word;

  /// Target-language words; exactly one matches [word]'s meaning.
  final List<String> options;
  final int correctIndex;

  @override
  String get focusWord => word.word;

  @override
  DrillKind get kind => DrillKind.meaningChoice;
}

class TypedClozeExercise extends DrillExercise {
  const TypedClozeExercise({
    required this.tokens,
    required this.blankIndex,
    required this.answer,
    required this.native,
    required this.target,
    required this.targetLang,
    this.focusWord,
  });

  final List<String> tokens;
  final int blankIndex;
  final String answer;
  final String native;
  final String target;
  final String targetLang;
  @override
  final String? focusWord;

  bool isCorrect(String input) {
    if (input.trim().isEmpty) return false;
    final expected = normalizeSentenceTyped(answer, targetLang);
    final actual = normalizeSentenceTyped(input, targetLang);
    return expected.isNotEmpty && expected == actual;
  }

  @override
  DrillKind get kind => DrillKind.typedCloze;
}

class SentenceMatchExercise extends DrillExercise {
  const SentenceMatchExercise({required this.pairs});

  /// Pairs of target sentence and its native translation.
  final List<DrillSentence> pairs;

  @override
  DrillKind get kind => DrillKind.sentenceMatch;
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
    this.grammarIntro,
  });
  final DrillResource resource;
  final List<DrillExercise> exercises;

  /// The short "New words" intro shown before the first exercise (up to 5).
  final List<DrillWord> introWords;

  /// The structured grammar explanation shown before grammar exercises.
  final DrillGrammarIntro? grammarIntro;
}

// ---------------------------------------------------------------- building

DrillSession buildDrillSession(
  DrillResource resource, {
  Random? random,
  Set<DrillKind>? enabledKinds,
}) {
  if (resource.mode == DrillMode.grammar) {
    return buildGrammarSession(
      resource,
      random: random,
      enabledKinds: enabledKinds,
    );
  }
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
  if (enabled.contains(DrillKind.sentenceMatch) && sentences.length >= 2) {
    final match = _buildSentenceMatch(sentences, rng);
    if (match != null) exercises.add(match);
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
  // contains them), then word-only drills from what remains.
  final clozeWords = takeWords(
    (w) => sentenceMatchedKeys.contains(_key(w.word)),
    quotas[DrillKind.cloze] ?? 0,
  );
  final typedClozeWords = takeWords(
    (w) => exactMatchedKeys.contains(_key(w.word)),
    quotas[DrillKind.typedCloze] ?? 0,
  );
  final errorWords = takeWords(
    (w) => exactMatchedKeys.contains(_key(w.word)),
    quotas[DrillKind.errorCorrection] ?? 0,
  );
  final typedWords = takeWords(
    (_) => true,
    quotas[DrillKind.typedTranslation] ?? 0,
  );
  final meaningWords = takeWords(
    (_) => true,
    quotas[DrillKind.meaningChoice] ?? 0,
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

  // ---- Typed cloze -------------------------------------------------
  for (final word in typedClozeWords) {
    final found = sentencePool.findForWord(
      word,
      resource.targetLang,
      exactOnly: true,
    );
    if (found == null) continue;
    final tokens = [...found.sentence.displayTokens];
    if (found.tokenIndex < 0 || found.tokenIndex >= tokens.length) continue;
    final answer = tokens[found.tokenIndex];
    if (isDrillPunctuation(answer)) continue;
    exercises.add(
      TypedClozeExercise(
        tokens: tokens,
        blankIndex: found.tokenIndex,
        answer: answer,
        native: found.sentence.native,
        target: found.sentence.target,
        targetLang: resource.targetLang,
        focusWord: word.word,
      ),
    );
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

  // ---- Meaning to word choice --------------------------------------
  for (final word in meaningWords) {
    final exercise = _meaningChoiceExercise(word, words, rng);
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

  final deduped = _deduplicateExercises(exercises);

  // Smooth path: word recognition → sentence-with-blank bridge → sentence
  // recognition/building → production/typing → error fixing.
  int difficulty(DrillExercise e) => switch (e) {
    MatchPairsExercise() => 0,
    SentenceMatchExercise() => 1,
    MultipleChoiceExercise e => e.isSentence ? 3 : 1,
    MeaningChoiceExercise() => 1,
    ListeningExercise e => e.isSentence ? 3 : 1,
    ClozeExercise() => 2,
    TypedClozeExercise() => 3,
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
    final bucket = deduped.where((e) => difficulty(e) == tier).toList()
      ..shuffle(rng);
    ordered.addAll(bucket);
  }
  return DrillSession(
    resource: resource,
    exercises: ordered,
    introWords: introWords,
  );
}

// ------------------------------------------------------------- grammar mode

class _GrammarDiff {
  const _GrammarDiff({
    required this.sentence,
    required this.start,
    required this.end,
    required this.answer,
    required this.wrongTokens,
    required this.wrongAnswers,
  });

  final _SentenceData sentence;
  final int start;
  final int end;
  final String answer;
  final List<String> wrongTokens;
  final List<String> wrongAnswers;
}

/// Builds a grammar practice session from the resource's correct sentences
/// and the minimal-pair ungrammatical variants produced by the generator.
/// No word bank, match pairs, stories or dialogues — only grammar tasks:
/// correct-sentence choice, fill in the blank, build the sentence, fix the
/// mistake, and type the missing grammar form.
DrillSession buildGrammarSession(
  DrillResource resource, {
  Random? random,
  Set<DrillKind>? enabledKinds,
}) {
  final rng = random ?? Random();
  final enabled = enabledKinds == null
      ? kAllDrillKinds.toSet()
      : Set<DrillKind>.from(enabledKinds);
  final sentences = resource.sentences
      .map((s) => _SentenceData.from(s, resource.targetLang))
      .where((s) => s.wordTokens.length >= 3)
      .toList();
  final exercises = <DrillExercise>[];
  if (sentences.isEmpty) {
    return DrillSession(
      resource: resource,
      exercises: exercises,
      grammarIntro: resource.grammarIntro,
    );
  }

  final diffs = <_GrammarDiff>[];
  final wrongBySentence = <_SentenceData, List<String>>{};
  for (final s in sentences) {
    final variants = <String>[];
    for (final raw in s.sentence.targetDistractors) {
      final clean = raw.trim();
      if (clean.isEmpty || clean == s.target) continue;
      if (variants.any((v) => _key(v) == _key(clean))) continue;
      variants.add(clean);
      final diff = _grammarDiff(s, clean, resource.targetLang);
      if (diff != null) diffs.add(diff);
    }
    if (variants.isNotEmpty) wrongBySentence[s] = variants;
  }
  // Combine wrong forms produced for the same grammar slot so a fill-in-the-
  // blank or fix-the-mistake task can offer several plausible wrong forms
  // (e.g. "is" vs "are" vs "be") instead of just one.
  final bySlot = <String, _GrammarDiff>{};
  for (final d in diffs) {
    final key = '${_key(d.sentence.target)}:${d.start}:${_key(d.answer)}';
    final existing = bySlot[key];
    if (existing == null) {
      bySlot[key] = d;
    } else {
      final combined = <String>[...existing.wrongAnswers];
      for (final w in d.wrongAnswers) {
        if (combined.every((c) => _key(c) != _key(w))) combined.add(w);
      }
      bySlot[key] = _GrammarDiff(
        sentence: existing.sentence,
        start: existing.start,
        end: existing.end,
        answer: existing.answer,
        wrongTokens: existing.wrongTokens,
        wrongAnswers: combined,
      );
    }
  }
  final mergedDiffs = bySlot.values.toList()..shuffle(rng);

  void add(DrillExercise exercise) {
    if (enabled.contains(exercise.kind)) exercises.add(exercise);
  }

  // 1. Which sentence is correct? (recognition)
  if (enabled.contains(DrillKind.grammarChoice)) {
    final candidates = [...sentences]..shuffle(rng);
    for (final s in candidates) {
      final wrongs = wrongBySentence[s] ?? const <String>[];
      if (wrongs.length < 1) continue;
      final options = <String>[s.target, ...wrongs.take(3)]..shuffle(rng);
      add(
        GrammarChoiceExercise(
          prompt: s.native,
          options: options,
          correctIndex: options.indexOf(s.target),
          targetLang: resource.targetLang,
        ),
      );
      if (exercises.length >= 2) break;
    }
  }

  // 2. Fill in the blank — the missing item is a grammar form, not a vocab
  //    word (e.g. "The house ___ big" → is / are / be).
  if (enabled.contains(DrillKind.cloze)) {
    final used = <String>{};
    for (final d in mergedDiffs) {
      final key = '${_key(d.sentence.target)}:${d.start}';
      if (!used.add(key)) continue;
      final options = <String>[d.answer, ...d.wrongAnswers]..shuffle(rng);
      add(
        ClozeExercise(
          tokens: [...d.sentence.displayTokens],
          blankIndex: d.start,
          answer: d.answer,
          options: options,
          correctIndex: options.indexOf(d.answer),
          native: d.sentence.native,
          target: d.sentence.target,
          targetLang: resource.targetLang,
        ),
      );
      if (exercises.where((e) => e.kind == DrillKind.cloze).length >= 2) break;
    }
  }

  // 3. Build the correct sentence from its own words (no extra word bank).
  if (enabled.contains(DrillKind.wordOrder)) {
    final pool = [...sentences]..shuffle(rng);
    for (final s in pool.take(2)) {
      final tokens = [...s.wordTokens];
      if (tokens.length < 3) continue;
      add(
        WordOrderExercise(
          tokens: tokens,
          bank: _shuffledTokens(tokens, rng),
          native: s.native,
          target: s.target,
          targetLang: resource.targetLang,
        ),
      );
    }
  }

  // 4. Fix the mistake — tap the wrong grammar word, then pick the fix.
  if (enabled.contains(DrillKind.errorCorrection)) {
    final used = <String>{};
    for (final d in mergedDiffs) {
      final key = 'error:${_key(d.sentence.target)}:${d.start}';
      if (!used.add(key)) continue;
      final options = <String>[d.answer, ...d.wrongAnswers.take(2)]..shuffle(rng);
      add(
        ErrorCorrectionExercise(
          tokens: [...d.wrongTokens],
          wrongIndex: d.start,
          wrongToken: d.wrongAnswers.first,
          correction: d.answer,
          options: options,
          correctIndex: options.indexOf(d.answer),
          native: d.sentence.native,
          target: d.sentence.target,
          targetLang: resource.targetLang,
        ),
      );
      if (exercises.where((e) => e.kind == DrillKind.errorCorrection).length >= 2) {
        break;
      }
    }
  }

  // 5. Type the missing grammar form.
  if (enabled.contains(DrillKind.typedCloze)) {
    final used = <String>{};
    for (final d in mergedDiffs) {
      final key = 'typed:${_key(d.sentence.target)}:${d.start}';
      if (!used.add(key)) continue;
      add(
        TypedClozeExercise(
          tokens: [...d.sentence.displayTokens],
          blankIndex: d.start,
          answer: d.answer,
          native: d.sentence.native,
          target: d.sentence.target,
          targetLang: resource.targetLang,
        ),
      );
      if (exercises.where((e) => e.kind == DrillKind.typedCloze).length >= 1) {
        break;
      }
    }
  }

  // Recognition → choosing a form → building → fixing → producing.
  int difficulty(DrillExercise e) => switch (e) {
    GrammarChoiceExercise() => 0,
    ClozeExercise() => 1,
    WordOrderExercise() => 2,
    ErrorCorrectionExercise() => 3,
    TypedClozeExercise() => 4,
    _ => 5,
  };
  final deduped = _deduplicateExercises(exercises);
  final ordered = <DrillExercise>[];
  for (var tier = 0; tier <= 5; tier++) {
    final bucket = deduped.where((e) => difficulty(e) == tier).toList()
      ..shuffle(rng);
    ordered.addAll(bucket);
  }
  return DrillSession(
    resource: resource,
    exercises: ordered,
    grammarIntro: resource.grammarIntro,
  );
}

/// Finds the single minimal grammar difference between [sentence] and a
/// wrong variant [variant]. Returns null when the variant is not a clean
/// minimal pair (too many changed words, punctuation-only change, etc.).
_GrammarDiff? _grammarDiff(
  _SentenceData sentence,
  String variant,
  String targetLang,
) {
  final isJa = targetLang.trim().toLowerCase() == 'ja';
  final correct = sentence.displayTokens;
  final wrongTokens = isJa
      ? _jaWrongTokens(correct, variant)
      : _spacedWrongTokens(correct, variant);
  if (wrongTokens == null || wrongTokens.length != correct.length) return null;

  var start = -1;
  var end = -1;
  for (var i = 0; i < correct.length; i++) {
    if (_key(correct[i]) == _key(wrongTokens[i])) continue;
    if (start < 0) start = i;
    end = i + 1;
  }
  if (start < 0) return null;
  // Only one contiguous changed span of at most 2 tokens, never punctuation.
  for (var i = start; i < end; i++) {
    if (isDrillPunctuation(correct[i]) || isDrillPunctuation(wrongTokens[i])) {
      return null;
    }
  }
  if (end - start > 2) return null;
  for (var i = end; i < correct.length; i++) {
    if (_key(correct[i]) != _key(wrongTokens[i])) return null;
  }
  final answer = joinDrillTokens(correct.sublist(start, end), targetLang);
  final wrongAnswers = <String>[];
  final wrongSpan = joinDrillTokens(wrongTokens.sublist(start, end), targetLang);
  if (wrongSpan.isNotEmpty && _key(wrongSpan) != _key(answer)) {
    wrongAnswers.add(wrongSpan);
  }
  if (wrongAnswers.isEmpty) return null;
  return _GrammarDiff(
    sentence: sentence,
    start: start,
    end: end,
    answer: answer,
    wrongTokens: wrongTokens,
    wrongAnswers: wrongAnswers,
  );
}

List<String>? _spacedWrongTokens(List<String> correct, String variant) {
  final wrong = displayDrillTokens(
    variant.replaceAll(RegExp(r'[|｜/／]'), ' ').split(RegExp(r'\s+')),
  );
  if (wrong.length != correct.length) return null;
  return wrong;
}

/// Aligns a Japanese wrong sentence (no spaces) against the correct sentence's
/// existing tokenization by replacing only the changed character span.
List<String>? _jaWrongTokens(List<String> correct, String variant) {
  final correctText = correct.join();
  final wrongText = variant.replaceAll(RegExp(r'\s+'), '');
  if (correctText == wrongText || wrongText.isEmpty) return null;
  var prefix = 0;
  while (prefix < correctText.length &&
      prefix < wrongText.length &&
      correctText.codeUnitAt(prefix) == wrongText.codeUnitAt(prefix)) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < correctText.length - prefix &&
      suffix < wrongText.length - prefix &&
      correctText.codeUnitAt(correctText.length - 1 - suffix) ==
          wrongText.codeUnitAt(wrongText.length - 1 - suffix)) {
    suffix++;
  }
  final correctEnd = correctText.length - suffix;
  final changed = wrongText.substring(prefix, wrongText.length - suffix);
  if (changed.isEmpty) return null;
  final spans = <(int start, int end)>[];
  var pos = 0;
  for (final token in correct) {
    spans.add((pos, pos + token.length));
    pos += token.length;
  }
  var start = -1;
  var end = -1;
  for (var i = 0; i < spans.length; i++) {
    if (start < 0 && spans[i].$2 > prefix) start = i;
    if (spans[i].$1 < correctEnd) end = i + 1;
  }
  if (start < 0 || end <= start) return null;
  // Keep unchanged characters inside the affected token(s) so a single
  // conjugated form like 読みます → 読めます stays one clean token.
  final affected = correct.sublist(start, end).join();
  final lead = max(0, prefix - spans[start].$1);
  final tail = max(0, spans[end - 1].$2 - correctEnd);
  final replacement =
      affected.substring(0, lead) + changed + affected.substring(affected.length - tail);
  return [
    ...correct.take(start),
    replacement,
    ...correct.skip(end),
  ];
}

Map<DrillKind, int> _focusQuotas(
  int wordCount,
  Set<DrillKind> enabled, {
  required bool hasSentences,
}) {
  if (wordCount <= 0) return const {};
  const maxQuota = {
    DrillKind.multipleChoice: 3,
    DrillKind.meaningChoice: 3,
    DrillKind.typedTranslation: 3,
    DrillKind.cloze: 3,
    DrillKind.typedCloze: 2,
    DrillKind.errorCorrection: 2,
  };
  Map<DrillKind, int> base;
  if (wordCount <= 2) {
    base = {DrillKind.multipleChoice: 1, DrillKind.meaningChoice: 1};
  } else if (wordCount == 3) {
    base = {
      DrillKind.multipleChoice: 1,
      DrillKind.meaningChoice: 1,
      DrillKind.typedTranslation: 1,
    };
  } else if (wordCount == 4) {
    base = {
      DrillKind.multipleChoice: 1,
      DrillKind.meaningChoice: 1,
      DrillKind.typedTranslation: 1,
      DrillKind.cloze: 1,
    };
  } else if (wordCount == 5) {
    base = {
      DrillKind.multipleChoice: 1,
      DrillKind.meaningChoice: 1,
      DrillKind.typedTranslation: 1,
      DrillKind.cloze: 1,
      DrillKind.typedCloze: 1,
    };
  } else {
    base = {
      DrillKind.multipleChoice: 1,
      DrillKind.meaningChoice: 1,
      DrillKind.typedTranslation: 1,
      DrillKind.cloze: 1,
      DrillKind.typedCloze: 1,
      DrillKind.errorCorrection: 1,
    };
  }
  final quotas = <DrillKind, int>{};
  for (final entry in base.entries) {
    if (!enabled.contains(entry.key)) continue;
    if ((entry.key == DrillKind.cloze ||
            entry.key == DrillKind.typedCloze ||
            entry.key == DrillKind.errorCorrection) &&
        !hasSentences) {
      continue;
    }
    quotas[entry.key] = entry.value;
  }
  final focusSlots = min(wordCount, wordCount <= 7 ? wordCount : 7);
  var total = quotas.values.fold<int>(0, (a, b) => a + b);
  const expandOrder = [
    DrillKind.multipleChoice,
    DrillKind.meaningChoice,
    DrillKind.cloze,
    DrillKind.typedCloze,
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
  final Map<int, int> _counts = {};
  int _cursor = 0;

  _SentenceData next({Set<String>? avoidTargets}) {
    if (_sentences.isEmpty) {
      throw StateError('No sentences');
    }
    final avoid = {
      for (final t in avoidTargets ?? const <String>[]) _key(t),
    };
    var pick = -1;
    var pickCount = 1 << 30;
    // First pass: least used and not avoided.
    for (var offset = 0; offset < _sentences.length; offset++) {
      final index = (_cursor + offset) % _sentences.length;
      final key = _key(_sentences[index].target);
      if (avoid.contains(key)) continue;
      final count = _counts[index] ?? 0;
      if (pick < 0 || count < pickCount) {
        pick = index;
        pickCount = count;
      }
    }
    // If every sentence is avoided (e.g. small resources), allow repeats.
    if (pick < 0) {
      for (var offset = 0; offset < _sentences.length; offset++) {
        final index = (_cursor + offset) % _sentences.length;
        final count = _counts[index] ?? 0;
        if (pick < 0 || count < pickCount) {
          pick = index;
          pickCount = count;
        }
      }
    }
    _counts[pick] = (_counts[pick] ?? 0) + 1;
    _cursor = (pick + 1) % _sentences.length;
    return _sentences[pick];
  }

  ({_SentenceData sentence, int tokenIndex})? findForWord(
    DrillWord word,
    String targetLang, {
    required bool exactOnly,
  }) {
    final hits = <({int index, _SentenceData sentence, int tokenIndex})>[];
    for (var i = 0; i < _sentences.length; i++) {
      final s = _sentences[i];
      final index = _findTokenForWord(
        s,
        word,
        targetLang,
        exactOnly: exactOnly,
      );
      if (index == null) continue;
      hits.add((index: i, sentence: s, tokenIndex: index));
    }
    if (hits.isEmpty) return null;
    // Prefer the least-used sentence so blanks are spread around the lesson.
    hits.sort(
      (a, b) => (_counts[a.index] ?? 0).compareTo(_counts[b.index] ?? 0),
    );
    final minCount = _counts[hits.first.index] ?? 0;
    final best = hits
        .where((h) => (_counts[h.index] ?? 0) == minCount)
        .toList();
    final pick = best[_rng.nextInt(best.length)];
    _counts[pick.index] = (_counts[pick.index] ?? 0) + 1;
    return (sentence: pick.sentence, tokenIndex: pick.tokenIndex);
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
  final options = <String>[answer];
  final generated = [...lines[blankIndex].targetDistractors]..shuffle(rng);
  for (final raw in generated) {
    if (options.length >= 4) break;
    final t = raw.trim();
    if (t.isNotEmpty && seen.add(_key(t))) options.add(t);
  }
  final pool = <String>[];
  for (final l in extraLines) {
    final t = l.target.trim();
    if (t.isNotEmpty && seen.add(_key(t))) pool.add(t);
  }
  for (final l in lines) {
    final t = l.target.trim();
    if (t.isNotEmpty && seen.add(_key(t))) pool.add(t);
  }
  if (options.length < 2 && pool.isEmpty) return null;
  pool.shuffle(rng);
  for (final t in pool) {
    if (options.length >= 4) break;
    options.add(t);
  }
  if (options.length < 2) return null;
  options.shuffle(rng);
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
  final options = <String>[answer];
  final matched = words.where((w) => _key(w.word) == _key(answer)).toList();
  if (matched.isNotEmpty) {
    final generated = [...matched.first.targetDistractors]..shuffle(rng);
    for (final raw in generated) {
      if (options.length >= 4) break;
      final t = raw.trim();
      if (t.isEmpty || isDrillPunctuation(t)) continue;
      if (seen.add(_key(t))) options.add(t);
    }
  }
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
  if (distractorPool.isEmpty && options.length < 2) return null;
  distractorPool.shuffle(rng);
  for (final t in distractorPool) {
    if (options.length >= 4) break;
    options.add(t);
  }
  if (options.length < 2) return null;
  options.shuffle(rng);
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
  final generated = [...target.sentence.targetDistractors]..shuffle(rng);
  for (final raw in generated) {
    if (options.length >= 4) break;
    final t = raw.trim();
    if (t.isNotEmpty && seen.add(_key(t))) options.add(t);
  }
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
  final generated = [...target.sentence.targetDistractors]..shuffle(rng);
  for (final raw in generated) {
    if (options.length >= 4) break;
    final text = raw.trim();
    if (text.isNotEmpty && seen.add(_key(text))) options.add(text);
  }

  // Wrong word order: swap two adjacent content words.
  if (options.length < 4 && nonPunct.length >= 3) {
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
  if (options.length < 4 && nonPunct.isNotEmpty && words.length > 1) {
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
  final seen = <String>{_key(target.meaning)};
  void addMeaning(String raw) {
    if (options.length >= 4) return;
    final meaning = raw.trim();
    if (meaning.isEmpty) return;
    if (!seen.add(_key(meaning))) return;
    options.add(meaning);
  }

  final generated = [...target.meaningDistractors]..shuffle(rng);
  for (final meaning in generated) {
    addMeaning(meaning);
  }
  final samePos =
      all
          .where(
            (w) =>
                _key(w.word) != _key(target.word) && w.pos == target.pos,
          )
          .toList()
        ..shuffle(rng);
  final others =
      all
          .where(
            (w) =>
                _key(w.word) != _key(target.word) && w.pos != target.pos,
          )
          .toList()
        ..shuffle(rng);
  for (final candidate in [...samePos, ...others]) {
    addMeaning(candidate.meaning);
  }
  if (options.length < 2) return null;
  final correctMeaning = target.meaning;
  options.shuffle(rng);
  return (options: options, correctIndex: options.indexOf(correctMeaning));
}

MeaningChoiceExercise? _meaningChoiceExercise(
  DrillWord target,
  List<DrillWord> all,
  Random rng,
) {
  final options = <String>[target.word];
  final seen = <String>{_key(target.word)};
  void addWord(String raw) {
    if (options.length >= 4) return;
    final word = raw.trim();
    if (word.isEmpty || isDrillPunctuation(word)) return;
    if (!seen.add(_key(word))) return;
    options.add(word);
  }

  final generated = [...target.targetDistractors]..shuffle(rng);
  for (final word in generated) {
    addWord(word);
  }
  final samePos =
      all
          .where(
            (w) =>
                _key(w.word) != _key(target.word) && w.pos == target.pos,
          )
          .toList()
        ..shuffle(rng);
  final others =
      all
          .where(
            (w) =>
                _key(w.word) != _key(target.word) && w.pos != target.pos,
          )
          .toList()
        ..shuffle(rng);
  for (final candidate in [...samePos, ...others]) {
    addWord(candidate.word);
  }
  if (options.length < 2) return null;
  options.shuffle(rng);
  return MeaningChoiceExercise(
    word: target,
    options: options,
    correctIndex: options.indexOf(target.word),
  );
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
  final seen = <String>{_key(target.native)};
  void addNative(String raw) {
    if (options.length >= 4) return;
    final native = raw.trim();
    if (native.isEmpty) return;
    if (!seen.add(_key(native))) return;
    options.add(native);
  }

  final generated = [...target.sentence.nativeDistractors]..shuffle(rng);
  for (final native in generated) {
    addNative(native);
  }
  for (final candidate in pool.skip(1)) {
    addNative(candidate.native);
  }
  if (options.length < 2) return null;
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
  final seen = <String>{_key(answer)};
  final options = <String>[answer];
  final generated = [...focus.targetDistractors]..shuffle(rng);
  for (final raw in generated) {
    if (options.length >= 4) break;
    final token = raw.trim();
    if (token.isEmpty || isDrillPunctuation(token)) continue;
    if (seen.add(_key(token))) options.add(token);
  }
  final distractors = _pickDistractorWords(
    focus,
    words,
    rng,
    count: 3,
    exclude: seen,
  );
  for (final d in distractors) {
    if (options.length >= 4) break;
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
  final generated = [...focus.targetDistractors]
    ..removeWhere(
      (t) =>
          _key(t) == _key(correction) ||
          t.trim().isEmpty ||
          isDrillPunctuation(t),
    )
    ..shuffle(rng);
  String? wrongToken;
  if (generated.isNotEmpty) {
    wrongToken = generated.first.trim();
  } else {
    final wrongCandidates = _pickDistractorWords(
      focus,
      words,
      rng,
      count: 1,
      exclude: {_key(correction)},
    );
    if (wrongCandidates.isEmpty) return null;
    wrongToken = wrongCandidates.first.word;
  }
  if (_key(wrongToken) == _key(correction)) return null;
  final tokens = [...sentence.displayTokens];
  tokens[wrongIndex] = wrongToken;

  // Replacement bank: the correct token plus plausible distractors.
  final seen = <String>{_key(correction)};
  final options = <String>[correction];
  for (final raw in generated) {
    if (options.length >= 4) break;
    final token = raw.trim();
    if (seen.add(_key(token))) options.add(token);
  }
  final distractors = _pickDistractorWords(
    focus,
    words,
    rng,
    count: 3,
    exclude: {_key(correction), _key(wrongToken)},
  );
  for (final d in distractors) {
    if (options.length >= 4) break;
    if (seen.add(_key(d.word))) options.add(d.word);
  }
  if (options.length < 2) return null;
  options.shuffle(rng);
  return ErrorCorrectionExercise(
    tokens: tokens,
    wrongIndex: wrongIndex,
    wrongToken: wrongToken,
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

SentenceMatchExercise? _buildSentenceMatch(
  List<_SentenceData> sentences,
  Random rng,
) {
  final unique = <String, _SentenceData>{};
  for (final s in sentences) {
    final key = _key(s.target);
    if (key.isEmpty || s.native.isEmpty) continue;
    unique.putIfAbsent(key, () => s);
  }
  final pool = unique.values.toList()..shuffle(rng);
  if (pool.length < 2) return null;
  return SentenceMatchExercise(
    pairs: [for (final s in pool.take(3)) s.sentence],
  );
}

List<DrillExercise> _deduplicateExercises(List<DrillExercise> exercises) {
  final seen = <String>{};
  final out = <DrillExercise>[];
  for (final exercise in exercises) {
    final signature = _exerciseSignature(exercise);
    if (signature.isEmpty || seen.add(signature)) out.add(exercise);
  }
  return out;
}

String _exerciseSignature(DrillExercise e) {
  String norm(String value) => value.trim().toLowerCase().replaceAll(
    RegExp(r'\s+'),
    ' ',
  );
  switch (e) {
    case MatchPairsExercise x:
      final keys = [
        for (final p in x.pairs) '${norm(p.word)}:${norm(p.meaning)}',
      ]..sort();
      return 'match:${keys.join('|')}';
    case SentenceMatchExercise x:
      final keys = [for (final p in x.pairs) norm(p.target)]..sort();
      return 'sentence-match:${keys.join('|')}';
    case WordOrderExercise x:
      return 'build-sentence:${norm(x.target)}';
    case MultipleChoiceExercise x:
      return x.isSentence
          ? 'sentence-mc:${norm(x.prompt)}'
          : 'word-mc:${norm(x.prompt)}';
    case MeaningChoiceExercise x:
      return 'meaning-choice:${norm(x.word.word)}';
    case ClozeExercise x:
      return 'blank:${norm(x.target)}:${norm(x.answer)}';
    case TypedClozeExercise x:
      return 'typed-blank:${norm(x.target)}:${norm(x.answer)}';
    case ErrorCorrectionExercise x:
      return 'error:${norm(x.target)}:${norm(x.wrongToken)}:${norm(x.correction)}';
    case TypedTranslationExercise x:
      return 'typed-word:${norm(x.word.word)}';
    case TypedSentenceExercise x:
      return 'typed-sentence:${norm(x.target)}';
    case DialogueExercise x:
      return 'dialogue:${x.blankIndex}:${norm(x.answer)}';
    case StoryFillExercise x:
      return 'story-fill:${x.blankLineIndex}:${norm(x.lineTokens.join(' '))}';
    case StoryComprehensionExercise x:
      return 'story-comp:${norm(x.answer)}';
    case ParticleExercise x:
      return 'particle:${norm(x.target)}:${x.blankIndex}';
    case ConjugationExercise x:
      return 'conjugation:${norm(x.word.word)}:${norm(x.form)}';
    case ListeningExercise x:
      return x.isSentence
          ? 'listening-sentence:${norm(x.prompt)}'
          : 'listening-word:${norm(x.prompt)}';
    case GrammarChoiceExercise x:
      return 'grammar:${norm(x.prompt)}:${norm(x.options[x.correctIndex])}';
    case ListenTapExercise x:
      return 'listen-tap:${norm(x.target)}';
  }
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
