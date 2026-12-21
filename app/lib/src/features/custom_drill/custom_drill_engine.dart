// Turns one [DrillResource] into a mixed Duolingo-style exercise session.
// Pure Dart + deterministic with an injected Random, so every exercise type is
// unit-testable without the UI.
library;

import 'dart:math';

import 'custom_drill_resource.dart';

enum DrillKind { matchPairs, wordOrder, multipleChoice, cloze }

sealed class DrillExercise {
  const DrillExercise();
  DrillKind get kind;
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
  });

  /// Correct token order.
  final List<String> tokens;

  /// Shuffled word-bank order (same multiset as [tokens]).
  final List<String> bank;
  final String native;
  final String target;
  final String targetLang;

  @override
  DrillKind get kind => DrillKind.wordOrder;
}

class MultipleChoiceExercise extends DrillExercise {
  const MultipleChoiceExercise({
    required this.prompt,
    required this.options,
    required this.correctIndex,
    this.isSentence = false,
  });

  /// Target word or sentence to translate.
  final String prompt;
  final List<String> options;
  final int correctIndex;
  final bool isSentence;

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
  DrillKind get kind => DrillKind.cloze;
}

class DrillSession {
  const DrillSession({required this.resource, required this.exercises});
  final DrillResource resource;
  final List<DrillExercise> exercises;
}

/// Builds the mixed exercise playlist from [resource]. Any valid word list
/// yields at least pair/multiple-choice drills; sentences add word order,
/// cloze and sentence multiple choice.
DrillSession buildDrillSession(DrillResource resource, {Random? random}) {
  final rng = random ?? Random();
  final exercises = <DrillExercise>[];
  final words = [...resource.words];
  final sentences = resource.sentences
      .where((s) => s.tokens.length >= 2)
      .toList();

  // ---- Match pairs --------------------------------------------------
  final pairPool = [...words]..shuffle(rng);
  final groups = _evenGroups(pairPool, maxSize: 4);
  for (final group in groups.take(2)) {
    if (group.length >= 2) {
      exercises.add(MatchPairsExercise(pairs: group));
    }
  }

  // ---- Multiple choice (word) --------------------------------------
  final mcPool = [...words]..shuffle(rng);
  final wordMcLimit = sentences.isEmpty ? 4 : 3;
  var wordMcAdded = 0;
  for (final word in mcPool) {
    if (wordMcAdded >= wordMcLimit || wordMcAdded >= mcPool.length) break;
    final exercise = _wordMultipleChoice(word, words, rng);
    if (exercise != null) {
      exercises.add(exercise);
      wordMcAdded++;
    }
  }

  // ---- Multiple choice (sentence) ----------------------------------
  if (sentences.length >= 3) {
    final exercise = _sentenceMultipleChoice(sentences, rng);
    if (exercise != null) exercises.add(exercise);
  }

  // ---- Word order ---------------------------------------------------
  final orderPool = [...sentences]..shuffle(rng);
  for (final sentence in orderPool.take(3)) {
    exercises.add(
      WordOrderExercise(
        tokens: [...sentence.tokens],
        bank: _shuffledTokens(sentence.tokens, rng),
        native: sentence.native,
        target: joinDrillTokens(sentence.tokens, resource.targetLang),
        targetLang: resource.targetLang,
      ),
    );
  }

  // ---- Cloze --------------------------------------------------------
  final clozePool = [...sentences]..shuffle(rng);
  for (final sentence in clozePool.take(3)) {
    final exercise = _buildCloze(sentence, words, resource.targetLang, rng);
    if (exercise != null) exercises.add(exercise);
  }

  exercises.shuffle(rng);
  return DrillSession(resource: resource, exercises: exercises);
}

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
  // Rotate as a last resort so the answer is never already in order.
  return [...tokens.skip(1), tokens.first];
}

bool _sameTokens(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

MultipleChoiceExercise? _wordMultipleChoice(
  DrillWord target,
  List<DrillWord> all,
  Random rng,
) {
  final options = <String>[target.meaning];
  final samePos = all.where((w) => w != target && w.pos == target.pos).toList()
    ..shuffle(rng);
  final others = all.where((w) => w != target && w.pos != target.pos).toList()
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
  final correctIndex = options.indexOf(correctMeaning);
  return MultipleChoiceExercise(
    prompt: target.word,
    options: options,
    correctIndex: correctIndex,
  );
}

MultipleChoiceExercise? _sentenceMultipleChoice(
  List<DrillSentence> sentences,
  Random rng,
) {
  final pool = [...sentences]..shuffle(rng);
  final target = pool.first;
  final options = <String>[target.native];
  for (final candidate in pool.skip(1)) {
    if (options.length >= 4) break;
    final native = candidate.native.trim();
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
  DrillSentence sentence,
  List<DrillWord> words,
  String targetLang,
  Random rng,
) {
  final blank = _chooseBlank(sentence, words, targetLang, rng);
  if (blank == null) return null;
  final answer = sentence.tokens[blank.index];
  final distractors = <DrillWord>[];
  final samePos =
      words
          .where(
            (w) =>
                w.word != answer &&
                w.word.toLowerCase() != answer.toLowerCase() &&
                blank.word != null &&
                w.pos == blank.word!.pos &&
                w.word != blank.word!.word,
          )
          .toList()
        ..shuffle(rng);
  final others =
      words
          .where(
            (w) =>
                w.word.toLowerCase() != answer.toLowerCase() &&
                w.word != (blank.word?.word ?? ''),
          )
          .toList()
        ..shuffle(rng);
  final seen = <String>{answer.toLowerCase()};
  for (final candidate in [...samePos, ...others]) {
    if (distractors.length >= 3) break;
    final key = candidate.word.toLowerCase();
    if (!seen.add(key)) continue;
    distractors.add(candidate);
  }
  if (distractors.isEmpty) return null;
  final options = <String>[answer, ...distractors.map((d) => d.word)];
  options.shuffle(rng);
  return ClozeExercise(
    tokens: [...sentence.tokens],
    blankIndex: blank.index,
    answer: answer,
    options: options,
    correctIndex: options.indexOf(answer),
    native: sentence.native,
    target: joinDrillTokens(sentence.tokens, targetLang),
    targetLang: targetLang,
  );
}

({int index, DrillWord? word})? _chooseBlank(
  DrillSentence sentence,
  List<DrillWord> words,
  String targetLang,
  Random rng,
) {
  final exact = <({int index, DrillWord word})>[];
  final prefix = <({int index, DrillWord word})>[];
  for (var i = 0; i < sentence.tokens.length; i++) {
    final token = sentence.tokens[i];
    if (_isPunctuationToken(token)) continue;
    final match = _matchWordForToken(token, words, targetLang);
    if (match == null) continue;
    if (match.$2 == 1) {
      exact.add((index: i, word: match.$1));
    } else {
      prefix.add((index: i, word: match.$1));
    }
  }
  if (exact.isNotEmpty) {
    final pick = exact[rng.nextInt(exact.length)];
    return (index: pick.index, word: pick.word);
  }
  if (prefix.isNotEmpty) {
    final pick = prefix[rng.nextInt(prefix.length)];
    return (index: pick.index, word: pick.word);
  }
  // Fallback: longest non-punctuation token that is not a one-character
  // particle-like piece, so cloze still works for glue-heavy sentences.
  final candidates = <int>[];
  for (var i = 0; i < sentence.tokens.length; i++) {
    final token = sentence.tokens[i];
    if (_isPunctuationToken(token)) continue;
    if (targetLang.trim().toLowerCase() == 'ja' && token.length < 2) continue;
    candidates.add(i);
  }
  if (candidates.isEmpty) return null;
  final index = candidates[rng.nextInt(candidates.length)];
  return (index: index, word: null);
}

/// Finds the word-list entry matching a sentence token; returns the word and a
/// match score (2 = exact, 1 = shared word stem/prefix).
(DrillWord, int)? _matchWordForToken(
  String token,
  List<DrillWord> words,
  String targetLang,
) {
  final clean = token.replaceAll(RegExp(r'[。、．，！？!?.,「」『』]'), '').trim();
  if (clean.isEmpty) return null;
  final lower = clean.toLowerCase();
  DrillWord? bestPrefix;
  var bestPrefixLen = 0;
  for (final word in words) {
    if (word.word.toLowerCase() == lower) return (word, 2);
    final w = word.word.toLowerCase();
    final isJa = targetLang.trim().toLowerCase() == 'ja';
    var common = 0;
    while (common < clean.length &&
        common < w.length &&
        clean[common].toLowerCase() == w[common].toLowerCase()) {
      common++;
    }
    final minPrefix = isJa ? 1 : 3;
    if (common >= minPrefix && common > bestPrefixLen) {
      bestPrefix = word;
      bestPrefixLen = common;
    }
  }
  if (bestPrefix != null) return (bestPrefix, 1);
  return null;
}

bool _isPunctuationToken(String token) {
  final t = token.replaceAll(RegExp(r'[。、．，！？!?.,「」『』()]'), '').trim();
  return t.isEmpty;
}
