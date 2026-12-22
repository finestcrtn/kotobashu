// CustomDrill resource generation tools.
//
// The small local model is deliberately not asked to build the whole resource
// in one shot. Each tool owns one small prompt and one small output shape:
//   1. word list  → JSON array of [target word, reading, native meaning, pos]
//   2. sentences  → one line per sentence: token / token / ... ||| native
//   3. next round → new words for half the bank, reuse half the old words,
//                   and write fresh sentences (same sentence tool)
// The generator validates each part on its own, retries only the failed part,
// and returns clear per-step status so the UI can show which part failed.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../../core/brain/llm_client.dart';
import '../../core/debug/debug_log.dart';
import '../../core/stt/language_pair.dart';
import '../lookup/japanese_text.dart';
import 'custom_drill_engine.dart' show isDrillPunctuation;
import 'custom_drill_prompts.dart';
import 'custom_drill_resource.dart';

enum DrillGenStepState { running, ok, failed }

class DrillStepUpdate {
  const DrillStepUpdate({
    required this.id,
    required this.label,
    required this.state,
    this.detail,
  });

  final String id;
  final String label;
  final DrillGenStepState state;
  final String? detail;
}

class DrillGenerationStep {
  const DrillGenerationStep({
    required this.id,
    required this.label,
    required this.ok,
    this.detail,
  });

  final String id;
  final String label;
  final bool ok;
  final String? detail;
}

class DrillGenerationOutcome {
  const DrillGenerationOutcome({required this.resource, required this.steps});

  final DrillResource resource;
  final List<DrillGenerationStep> steps;

  bool get allOk => steps.every((s) => s.ok);
  bool get sentencesFailed => steps.any((s) => s.id == 'sentences' && !s.ok);
  DrillGenerationStep? get failedStep {
    for (final s in steps) {
      if (!s.ok) return s;
    }
    return null;
  }
}

class DrillGenerationException implements Exception {
  const DrillGenerationException({required this.part, required this.message});
  final String part;
  final String message;
  @override
  String toString() => '$part: $message';
}

/// Interface the page uses. Tests inject a fake; production uses
/// [LlmDrillGenerator] with the shared app [LlmClient].
abstract class DrillGenerator {
  /// Full topic lesson: word list tool, then sentence tool.
  Future<DrillGenerationOutcome> generate({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  });

  /// Cards lesson: the words already come from the learner's deck; only the
  /// sentence tool runs, optionally nudged by the cards' saved contexts.
  Future<DrillGenerationOutcome> generateFromWords({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required List<DrillWord> words,
    List<String> contextSentences = const [],
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  });

  /// Next round for an existing topic: half the previous words + half new
  /// words, then fresh sentences from the mixed bank.
  Future<DrillGenerationOutcome> generateNextRound({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required List<DrillWord> previousWords,
    List<String> avoidWords = const [],
    List<String> avoidSentences = const [],
    required int round,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  });
}

class LlmDrillGenerator implements DrillGenerator {
  LlmDrillGenerator({
    required this.client,
    this.wordCount = 6,
    this.sentenceCount = 4,
    this.maxAttempts = 3,
    Random? random,
  }) : _random = random ?? Random();

  final LlmClient client;
  final int wordCount;
  final int sentenceCount;
  final int maxAttempts;
  final Random _random;

  static const _wordStep = 'words';
  static const _sentenceStep = 'sentences';

  @override
  Future<DrillGenerationOutcome> generate({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    final cleanTopic = topic.trim();
    final steps = <DrillGenerationStep>[];

    // ---- Tool 1: word list -------------------------------------------
    final wordResult = await _runWordStep(
      topic: cleanTopic,
      level: level,
      pair: pair,
      count: wordCount,
      minWords: wordCount >= 6 ? 4 : wordCount,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
      label: 'Finding words',
      stepId: _wordStep,
    );
    final selectedWords = wordResult.words.take(wordCount).toList();
    steps.add(
      DrillGenerationStep(
        id: _wordStep,
        label: 'Finding words',
        ok: true,
        detail: '${selectedWords.length} words',
      ),
    );
    onUpdate?.call(
      DrillStepUpdate(
        id: _wordStep,
        label: 'Finding words',
        state: DrillGenStepState.ok,
        detail: '${selectedWords.length} words',
      ),
    );

    // ---- Tool 2: sentences (takes the word list) ----------------------
    final sentenceResult = await _runSentenceStep(
      topic: cleanTopic,
      level: level,
      pair: pair,
      words: selectedWords,
      contextSentences: const [],
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.add(sentenceResult.step);

    final resource = DrillResource(
      topic: cleanTopic,
      level: level,
      targetLang: pair.target,
      nativeLang: pair.native_,
      source: DrillResourceSource.generated,
      words: selectedWords,
      sentences: sentenceResult.sentences,
    );
    return DrillGenerationOutcome(resource: resource, steps: steps);
  }

  /// Used by "Learn from cards": words are already chosen, only the sentence
  /// tool runs (with the cards' context sentences offered as hints).
  @override
  Future<DrillGenerationOutcome> generateFromWords({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required List<DrillWord> words,
    List<String> contextSentences = const [],
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    final cleanTopic = topic.trim();
    final sentenceResult = await _runSentenceStep(
      topic: cleanTopic,
      level: level,
      pair: pair,
      words: words,
      contextSentences: contextSentences,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    final resource = DrillResource(
      topic: cleanTopic,
      level: level,
      targetLang: pair.target,
      nativeLang: pair.native_,
      source: DrillResourceSource.cards,
      words: words,
      sentences: sentenceResult.sentences,
    );
    return DrillGenerationOutcome(
      resource: resource,
      steps: [
        DrillGenerationStep(
          id: 'words',
          label: 'Reading cards',
          ok: true,
          detail: '${words.length} words',
        ),
        sentenceResult.step,
      ],
    );
  }

  /// Deepen an existing topic: mix half old words with half new ones and
  /// generate a completely new set of sentences from that mixed bank.
  @override
  Future<DrillGenerationOutcome> generateNextRound({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required List<DrillWord> previousWords,
    List<String> avoidWords = const [],
    List<String> avoidSentences = const [],
    required int round,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    final cleanTopic = topic.trim();
    final oldCount = min(previousWords.length, wordCount ~/ 2);
    final newCount = max(0, wordCount - oldCount);
    final oldPool = [...previousWords]..shuffle(_random);
    final oldMix = oldPool.take(oldCount).toList();
    final avoid = <String>{
      for (final w in avoidWords) w.trim(),
      for (final w in previousWords) w.word.trim(),
    }..removeWhere((w) => w.isEmpty);

    final steps = <DrillGenerationStep>[];
    var newWords = <DrillWord>[];
    if (newCount > 0) {
      final wordResult = await _runWordStep(
        topic: cleanTopic,
        level: level,
        pair: pair,
        count: newCount,
        minWords: newCount,
        avoidWords: avoid.toList(),
        onUpdate: onUpdate,
        cancelToken: cancelToken,
        label: 'Finding new words',
        stepId: _wordStep,
      );
      final avoidLower = {for (final w in avoid) w.toLowerCase()};
      newWords = wordResult.words
          .where((w) => !avoidLower.contains(w.word.trim().toLowerCase()))
          .take(newCount)
          .toList();
      if (newWords.length < newCount) {
        const detail = 'Not enough new words for this topic';
        onUpdate?.call(
          const DrillStepUpdate(
            id: _wordStep,
            label: 'Finding new words',
            state: DrillGenStepState.failed,
            detail: detail,
          ),
        );
        throw const DrillGenerationException(part: 'words', message: detail);
      }
    }
    final mixed = [...oldMix, ...newWords]..shuffle(_random);
    final wordDetail = '${oldMix.length} review + ${newWords.length} new';
    steps.add(
      DrillGenerationStep(
        id: _wordStep,
        label: 'Finding new words',
        ok: true,
        detail: wordDetail,
      ),
    );
    onUpdate?.call(
      DrillStepUpdate(
        id: _wordStep,
        label: 'Finding new words',
        state: DrillGenStepState.ok,
        detail: wordDetail,
      ),
    );

    final sentenceResult = await _runSentenceStep(
      topic: cleanTopic,
      level: level,
      pair: pair,
      words: mixed,
      contextSentences: const [],
      avoidSentences: avoidSentences,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.add(sentenceResult.step);

    final resource = DrillResource(
      topic: cleanTopic,
      level: level,
      targetLang: pair.target,
      nativeLang: pair.native_,
      source: DrillResourceSource.generated,
      words: mixed,
      sentences: sentenceResult.sentences,
      round: round,
    );
    return DrillGenerationOutcome(resource: resource, steps: steps);
  }

  Future<({List<DrillWord> words})> _runWordStep({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required int count,
    required int minWords,
    required String label,
    required String stepId,
    List<String> avoidWords = const [],
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    onUpdate?.call(
      DrillStepUpdate(
        id: stepId,
        label: label,
        state: DrillGenStepState.running,
      ),
    );
    var best = <DrillWord>[];
    String? wordError;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final system = fillCustomDrillWordPrompt(
          customDrillWordPrompt,
          nativeLanguage: LanguagePair.nameOf(pair.native_),
          targetLanguage: LanguagePair.nameOf(pair.target),
          targetCode: pair.target,
          nativeCode: pair.native_,
          topic: topic,
          level: level.id,
          // Ask for one extra: the topic word itself is filtered out below if
          // the model still includes it despite the instruction.
          count: count + 1,
          avoidWords: avoidWords,
        );
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': topic},
          ],
          stream: false,
          temperature: 0.15,
          maxTokens: 650,
          cancelToken: cancelToken,
        );
        final avoidLower = {for (final w in avoidWords) w.trim().toLowerCase()};
        final parsed =
            parseCustomDrillWords(
                  raw,
                  targetLang: pair.target,
                  nativeLang: pair.native_,
                )
                .where(
                  (w) =>
                      !avoidLower.contains(w.word.trim().toLowerCase()) &&
                      !_meaningIsTopic(w.meaning, topic),
                )
                .toList();
        DebugLog.log('DRILL-WORDS', 'attempt=$attempt parsed=${parsed.length}');
        if (parsed.length > best.length) best = parsed;
        if (best.length >= minWords) break;
        wordError = parsed.isEmpty
            ? 'No usable words in the reply'
            : 'Only ${parsed.length} usable words';
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        wordError = _shortError(e);
        DebugLog.log('DRILL-WORDS', 'attempt=$attempt failed: $e');
      }
    }
    if (best.length < minWords) {
      final detail = wordError ?? 'The model did not return usable words';
      onUpdate?.call(
        DrillStepUpdate(
          id: stepId,
          label: label,
          state: DrillGenStepState.failed,
          detail: detail,
        ),
      );
      throw DrillGenerationException(part: 'words', message: detail);
    }
    return (words: best);
  }

  Future<({List<DrillSentence> sentences, DrillGenerationStep step})>
  _runSentenceStep({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required List<DrillWord> words,
    required List<String> contextSentences,
    List<String> avoidSentences = const [],
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    onUpdate?.call(
      const DrillStepUpdate(
        id: _sentenceStep,
        label: 'Writing sentences',
        state: DrillGenStepState.running,
      ),
    );
    var bestSentences = <DrillSentence>[];
    String? sentenceError;
    final wordList = words.map((w) => w.word).join('、');
    final avoidKeys = {
      for (final s in avoidSentences)
        if (s.trim().isNotEmpty) _normalizeSentenceKey(s),
    };
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final system = fillCustomDrillSentencePrompt(
          customDrillSentencePrompt,
          nativeLanguage: LanguagePair.nameOf(pair.native_),
          targetLanguage: LanguagePair.nameOf(pair.target),
          targetCode: pair.target,
          nativeCode: pair.native_,
          topic: topic,
          level: level.id,
          words: wordList,
          count: sentenceCount,
          contextSentences: contextSentences,
          avoidSentences: avoidSentences,
        );
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': topic},
          ],
          stream: false,
          temperature: 0.3,
          maxTokens: 750,
          cancelToken: cancelToken,
        );
        final parsed = parseCustomDrillSentences(raw, targetLang: pair.target)
            .where((s) => !avoidKeys.contains(_normalizeSentenceKey(s.target)))
            .toList();
        DebugLog.log(
          'DRILL-SENTENCES',
          'attempt=$attempt parsed=${parsed.length}',
        );
        if (parsed.length > bestSentences.length) bestSentences = parsed;
        if (bestSentences.length >= 2) break;
        sentenceError = parsed.isEmpty
            ? 'No usable sentences in the reply'
            : 'Only ${parsed.length} usable sentence';
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        sentenceError = _shortError(e);
        DebugLog.log('DRILL-SENTENCES', 'attempt=$attempt failed: $e');
      }
    }
    final sentences = bestSentences.take(6).toList();
    if (sentences.isEmpty) {
      final detail =
          sentenceError ?? 'The model did not return usable sentences';
      onUpdate?.call(
        DrillStepUpdate(
          id: _sentenceStep,
          label: 'Writing sentences',
          state: DrillGenStepState.failed,
          detail: detail,
        ),
      );
      return (
        sentences: sentences,
        step: DrillGenerationStep(
          id: _sentenceStep,
          label: 'Writing sentences',
          ok: false,
          detail: detail,
        ),
      );
    }
    onUpdate?.call(
      DrillStepUpdate(
        id: _sentenceStep,
        label: 'Writing sentences',
        state: DrillGenStepState.ok,
        detail: '${sentences.length} sentences',
      ),
    );
    return (
      sentences: sentences,
      step: DrillGenerationStep(
        id: _sentenceStep,
        label: 'Writing sentences',
        ok: true,
        detail: '${sentences.length} sentences',
      ),
    );
  }

  static void _throwIfCancelled(CancelToken? token) {
    if (token?.isCancelled ?? false) throw const LlmCancelledException();
  }

  static String _shortError(Object e) {
    final text = e.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.length <= 160 ? text : '${text.substring(0, 157)}…';
  }
}

String _normalizeSentenceKey(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[\s。、．，！？!?.,「」『』]'), '');

bool _meaningIsTopic(String meaning, String topic) {
  String norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final m = norm(meaning);
  final t = norm(topic);
  if (m.isEmpty || t.isEmpty) return false;
  if (m == t) return true;
  // Simple singular/plural tolerance ("sports" vs "sport").
  if (m == '${t}s' || t == '${m}s') return true;
  return false;
}

/// Parses the word tool's reply. Tolerant of fences, surrounding prose,
/// object-shaped items, extra reading fields and simple pipe-separated lines;
/// invalid/duplicate entries (including romaji/reading used as the meaning)
/// are dropped.
List<DrillWord> parseCustomDrillWords(
  String raw, {
  required String targetLang,
  String nativeLang = '',
}) {
  final out = <DrillWord>[];
  final seen = <String>{};
  final isJa = targetLang.trim().toLowerCase() == 'ja';
  final nativeEnglish = nativeLang.trim().toLowerCase() == 'en';

  void add(
    Object? rawWord,
    Object? rawMeaning,
    Object? rawPos, [
    Object? rawReading,
  ]) {
    final word = _stripQuotes(_cleanCell(rawWord?.toString()));
    final meaning = _stripQuotes(_cleanCell(rawMeaning?.toString()));
    if (word.isEmpty || meaning.isEmpty) return;
    if (word.length > 60 || meaning.length > 200) return;
    if (word.toLowerCase() == meaning.toLowerCase()) return;
    var reading = _stripQuotes(_cleanCell(rawReading?.toString()));
    if (isJa) {
      if (!containsJapanese(word)) return;
      if (RegExp(r'[A-Za-z]').hasMatch(word)) return;
      if (containsJapanese(meaning)) return;
      if (_looksLikeRomajiMeaning(meaning, reading, word)) return;
      if (reading.isNotEmpty && !_isKanaOnly(reading)) reading = '';
      if (nativeEnglish && containsJapanese(meaning)) return;
    }
    final key = word.toLowerCase();
    if (!seen.add(key)) return;
    out.add(
      DrillWord(
        word: word,
        meaning: meaning,
        pos: normalizeDrillPos(rawPos),
        reading: reading,
      ),
    );
  }

  final decoded = _decodeJsonLoose(raw);
  if (decoded is List) {
    for (final item in decoded) {
      if (item is List) {
        if (item.length >= 4 && _looksLikePos(item[3])) {
          add(item[0], item[2], item[3], item[1]);
        } else if (item.length >= 3) {
          add(item[0], item[1], item[2]);
        } else if (item.length == 2) {
          add(item[0], item[1], 'other');
        }
      } else if (item is Map) {
        add(
          item['word'] ?? item['expression'] ?? item['term'] ?? item['target'],
          item['meaning'] ??
              item['translation'] ??
              item['english'] ??
              item['native'],
          item['pos'] ?? item['part_of_speech'] ?? item['type'],
          item['reading'] ?? item['pronunciation'],
        );
      }
    }
  } else if (decoded is Map) {
    final list = decoded['words'] ?? decoded['items'] ?? decoded['vocabulary'];
    if (list is List) {
      for (final item in list) {
        if (item is List && item.length >= 4 && _looksLikePos(item[3])) {
          add(item[0], item[2], item[3], item[1]);
        } else if (item is List && item.length >= 3) {
          add(item[0], item[1], item[2]);
        } else if (item is Map) {
          add(
            item['word'] ??
                item['expression'] ??
                item['term'] ??
                item['target'],
            item['meaning'] ??
                item['translation'] ??
                item['english'] ??
                item['native'],
            item['pos'] ?? item['part_of_speech'] ?? item['type'],
            item['reading'] ?? item['pronunciation'],
          );
        }
      }
    }
  }

  if (out.isEmpty) {
    // Fallback for a model that ignored JSON and wrote "word | meaning | pos"
    // lines.
    for (final rawLine in raw.split('\n')) {
      final line = _stripBullet(rawLine.trim()).replaceAll('｜', '|');
      if (!line.contains('|')) continue;
      final fields = line.split('|').map((f) => f.trim()).toList();
      if (fields.length >= 4) {
        add(fields[0], fields[2], fields[3], fields[1]);
      } else if (fields.length == 3) {
        add(fields[0], fields[1], fields[2]);
      }
    }
  }
  return out;
}

/// Parses the sentence tool's replies. Each valid line has
/// `token / token / ... ||| native translation`. Lines that are malformed,
/// lack target script (Japanese) or duplicate an earlier sentence are dropped.
List<DrillSentence> parseCustomDrillSentences(
  String raw, {
  required String targetLang,
}) {
  final out = <DrillSentence>[];
  final seen = <String>{};
  final isJa = targetLang.trim().toLowerCase() == 'ja';
  final normalized = raw
      .replaceAll('｜', '|')
      .replaceAll('‖', '|')
      .replaceAll('│', '|');

  for (final rawLine in normalized.split('\n')) {
    var line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('```')) continue;
    line = _stripBullet(line);
    if (line.isEmpty) continue;
    if (line.contains('<') && line.contains('>')) continue;

    String left;
    String right;
    final triple = line.indexOf('|||');
    if (triple >= 0) {
      left = line.substring(0, triple).trim();
      right = line.substring(triple + 3).trim();
    } else {
      final match = RegExp(r'\s+\|\s+').firstMatch(line);
      if (match == null) continue;
      left = line.substring(0, match.start).trim();
      right = line.substring(match.end).trim();
    }
    if (left.isEmpty || right.isEmpty) continue;

    var tokens = left
        .split(RegExp(r'\s*[/／]\s*'))
        .map((t) => _stripQuotes(t.trim()))
        .where((t) => t.isNotEmpty)
        .toList();
    if (isJa) {
      tokens = tokens
          .map((t) => t.replaceAll(RegExp(r'\s+'), ''))
          .where((t) => t.isNotEmpty)
          .toList();
    }
    final wordCount = tokens.where((t) => !isDrillPunctuation(t)).length;
    if (wordCount < 2 || tokens.length > 30) continue;
    if (tokens.any(
      (t) =>
          t.contains('|||') ||
          t.contains('|') ||
          t.contains('{') ||
          t.contains('}') ||
          t.length > 40,
    )) {
      continue;
    }
    final native = _stripQuotes(right.replaceAll(RegExp(r'[{}]'), '').trim());
    if (native.isEmpty || native.length > 300) continue;
    final target = joinDrillTokens(tokens, targetLang);
    if (target.isEmpty || target == native) continue;
    if (isJa) {
      if (!containsJapanese(target)) continue;
      if (RegExp(r'[A-Za-z]').hasMatch(target)) continue;
      if (containsJapanese(native)) continue;
    }
    if (!seen.add(target)) continue;
    out.add(DrillSentence(target: target, native: native, tokens: tokens));
    if (out.length >= 8) break;
  }
  return out;
}

const Set<String> _englishLoanwordsFromJapanese = {
  'anime',
  'manga',
  'karaoke',
  'sushi',
  'ramen',
  'origami',
  'samurai',
  'ninja',
  'kimono',
  'futon',
  'tatami',
  'tofu',
  'sake',
  'wasabi',
  'teriyaki',
  'tempura',
  'emoji',
  'haiku',
  'bonsai',
  'karate',
  'judo',
  'aikido',
  'kendo',
  'zen',
  'tycoon',
  'sudoku',
  'otaku',
  'senpai',
  'kawaii',
  'isekai',
  'pokemon',
  'cosplay',
  'udon',
  'soba',
  'matcha',
  'mochi',
  'yakitori',
  'bento',
};

bool _looksLikeRomajiMeaning(String meaning, String reading, String word) {
  final m = _normalizeRomaji(meaning);
  if (m.isEmpty) return false;
  if (_englishLoanwordsFromJapanese.contains(m)) return false;
  final candidates = <String>{
    _normalizeRomaji(reading),
    _normalizeRomaji(word),
  };
  if (reading.isNotEmpty && _isKanaOnly(reading)) {
    final romaji = _romajiFromKana(reading);
    if (romaji != null) {
      final norm = _normalizeRomaji(romaji);
      candidates.add(norm);
      candidates.add(norm.replaceAll('ou', 'o'));
      candidates.add(norm.replaceAll('oo', 'o'));
      candidates.add(norm.replaceAll('uu', 'u'));
      candidates.add(norm.replaceAll('aa', 'a'));
      candidates.add(norm.replaceAll('ii', 'i'));
      candidates.add(norm.replaceAll('ee', 'e'));
      candidates.add(norm.replaceAll('ei', 'e'));
    }
  }
  candidates.remove('');
  return candidates.contains(m);
}

String _normalizeRomaji(String value) {
  final buffer = StringBuffer();
  for (final rune in value.toLowerCase().runes) {
    final ch = String.fromCharCode(rune);
    const macrons = {
      'ā': 'a',
      'ī': 'i',
      'ū': 'u',
      'ē': 'e',
      'ō': 'o',
      'â': 'a',
      'î': 'i',
      'û': 'u',
      'ê': 'e',
      'ô': 'o',
    };
    final mapped = macrons[ch] ?? ch;
    if (RegExp(r'[a-z]').hasMatch(mapped)) buffer.write(mapped);
  }
  return buffer.toString();
}

bool _isKanaOnly(String text) {
  if (text.isEmpty) return false;
  for (final rune in text.runes) {
    final kana =
        (rune >= 0x3041 && rune <= 0x309F) ||
        (rune >= 0x30A1 && rune <= 0x30FF) ||
        rune == 0x30FC ||
        rune == 0x3099 ||
        rune == 0x309A;
    if (!kana) return false;
  }
  return true;
}

String? _romajiFromKana(String input) {
  if (!_isKanaOnly(input)) return null;
  final s = convertKatakanaToHiragana(input);
  const basic = {
    'あ': 'a',
    'い': 'i',
    'う': 'u',
    'え': 'e',
    'お': 'o',
    'か': 'ka',
    'き': 'ki',
    'く': 'ku',
    'け': 'ke',
    'こ': 'ko',
    'さ': 'sa',
    'し': 'shi',
    'す': 'su',
    'せ': 'se',
    'そ': 'so',
    'た': 'ta',
    'ち': 'chi',
    'つ': 'tsu',
    'て': 'te',
    'と': 'to',
    'な': 'na',
    'に': 'ni',
    'ぬ': 'nu',
    'ね': 'ne',
    'の': 'no',
    'は': 'ha',
    'ひ': 'hi',
    'ふ': 'fu',
    'へ': 'he',
    'ほ': 'ho',
    'ま': 'ma',
    'み': 'mi',
    'む': 'mu',
    'め': 'me',
    'も': 'mo',
    'や': 'ya',
    'ゆ': 'yu',
    'よ': 'yo',
    'ら': 'ra',
    'り': 'ri',
    'る': 'ru',
    'れ': 're',
    'ろ': 'ro',
    'わ': 'wa',
    'を': 'o',
    'ん': 'n',
    'が': 'ga',
    'ぎ': 'gi',
    'ぐ': 'gu',
    'げ': 'ge',
    'ご': 'go',
    'ざ': 'za',
    'じ': 'ji',
    'ず': 'zu',
    'ぜ': 'ze',
    'ぞ': 'zo',
    'だ': 'da',
    'ぢ': 'ji',
    'づ': 'zu',
    'で': 'de',
    'ど': 'do',
    'ば': 'ba',
    'び': 'bi',
    'ぶ': 'bu',
    'べ': 'be',
    'ぼ': 'bo',
    'ぱ': 'pa',
    'ぴ': 'pi',
    'ぷ': 'pu',
    'ぺ': 'pe',
    'ぽ': 'po',
    'ぁ': 'a',
    'ぃ': 'i',
    'ぅ': 'u',
    'ぇ': 'e',
    'ぉ': 'o',
    'ゔ': 'vu',
  };
  const digraphs = {
    'きゃ': 'kya',
    'きゅ': 'kyu',
    'きょ': 'kyo',
    'しゃ': 'sha',
    'しゅ': 'shu',
    'しょ': 'sho',
    'ちゃ': 'cha',
    'ちゅ': 'chu',
    'ちょ': 'cho',
    'にゃ': 'nya',
    'にゅ': 'nyu',
    'にょ': 'nyo',
    'ひゃ': 'hya',
    'ひゅ': 'hyu',
    'ひょ': 'hyo',
    'みゃ': 'mya',
    'みゅ': 'myu',
    'みょ': 'myo',
    'りゃ': 'rya',
    'りゅ': 'ryu',
    'りょ': 'ryo',
    'ぎゃ': 'gya',
    'ぎゅ': 'gyu',
    'ぎょ': 'gyo',
    'じゃ': 'ja',
    'じゅ': 'ju',
    'じょ': 'jo',
    'びゃ': 'bya',
    'びゅ': 'byu',
    'びょ': 'byo',
    'ぴゃ': 'pya',
    'ぴゅ': 'pyu',
    'ぴょ': 'pyo',
    'ふぁ': 'fa',
    'ふぃ': 'fi',
    'ふぇ': 'fe',
    'ふぉ': 'fo',
  };
  final out = StringBuffer();
  final runes = s.runes.map(String.fromCharCode).toList();
  String? lastVowel;
  for (var i = 0; i < runes.length; i++) {
    final ch = runes[i];
    if (ch == 'っ') {
      if (i + 1 < runes.length) {
        final next = runes[i + 1];
        final nextR = digraphs[next] ?? basic[next] ?? '';
        if (nextR.isNotEmpty) out.write(nextR[0]);
      }
      continue;
    }
    if (ch == 'ー') {
      if (lastVowel != null) out.write(lastVowel);
      continue;
    }
    if (i + 1 < runes.length) {
      final pair = ch + runes[i + 1];
      final d = digraphs[pair];
      if (d != null) {
        out.write(d);
        lastVowel = d[d.length - 1];
        i++;
        continue;
      }
    }
    final r = basic[ch];
    if (r == null) continue;
    out.write(r);
    lastVowel = r[r.length - 1];
  }
  return out.toString();
}

bool _looksLikePos(Object? raw) {
  final value = raw is String ? raw.trim().toLowerCase() : '';
  if (value.isEmpty) return false;
  return value.contains('noun') ||
      value.contains('verb') ||
      value.contains('adjective') ||
      value.contains('adverb') ||
      value.contains('expression') ||
      value.contains('phrase') ||
      value.contains('particle') ||
      value == 'other';
}

String _cleanCell(String? value) =>
    (value ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

String _stripBullet(String line) =>
    line.replaceFirst(RegExp(r'^\s*(?:[-*•]|\d+[.)])\s+'), '').trim();

String _stripQuotes(String value) {
  var v = value.trim();
  if (v.length >= 2) {
    const pairs = {'"': '"', "'": "'", '“': '”', '‘': '’', '「': '」', '『': '』'};
    final close = pairs[v[0]];
    if (close != null && v.endsWith(close)) {
      v = v.substring(1, v.length - 1).trim();
    }
  }
  return v;
}

Object? _decodeJsonLoose(String raw) {
  var text = raw.trim();
  if (text.isEmpty) return null;
  // Drop a UTF-8 BOM / markdown fences if present.
  if (text.startsWith('\ufeff')) text = text.substring(1).trim();
  if (text.startsWith('```')) {
    final firstBreak = text.indexOf('\n');
    if (firstBreak > 0) text = text.substring(firstBreak + 1).trim();
    if (text.endsWith('```')) {
      text = text.substring(0, text.length - 3).trim();
    }
  }
  try {
    return jsonDecode(text);
  } catch (_) {}
  // Find the first balanced JSON array/object inside surrounding prose.
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (c != '[' && c != '{') continue;
    final end = _matchingBracket(text, i);
    if (end == null) continue;
    var candidate = text.substring(i, end + 1);
    candidate = candidate.replaceAll(RegExp(r',\s*([\]}])'), r'$1');
    try {
      return jsonDecode(candidate);
    } catch (_) {}
  }
  return null;
}

int? _matchingBracket(String text, int start) {
  final stack = <String>[];
  var inString = false;
  var quote = '';
  var escape = false;
  for (var i = start; i < text.length; i++) {
    final c = text[i];
    if (inString) {
      if (escape) {
        escape = false;
      } else if (c == '\\') {
        escape = true;
      } else if (c == quote) {
        inString = false;
      }
      continue;
    }
    if (c == '"' || c == "'") {
      inString = true;
      quote = c;
      continue;
    }
    if (c == '[' || c == '{') {
      stack.add(c == '[' ? ']' : '}');
    } else if (c == ']' || c == '}') {
      if (stack.isEmpty) return null;
      if (stack.removeLast() != c) return null;
      if (stack.isEmpty) return i;
    }
  }
  return null;
}
