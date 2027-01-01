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
import '../../core/prompts/prompt_system.dart';
import '../lookup/japanese_text.dart';
import 'custom_drill_course.dart';
import 'custom_drill_engine.dart' show isDrillPunctuation;
import 'custom_drill_prompts.dart';
import 'custom_drill_resource.dart';

enum DrillGenStepState { running, ok, skipped, failed }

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
    this.optional = false,
  });

  final String id;
  final String label;
  final bool ok;
  final String? detail;

  /// Optional enrichment steps (dialogue, story, conjugation) never block a
  /// lesson when the small model fails to produce them.
  final bool optional;
}

class DrillGenerationOutcome {
  const DrillGenerationOutcome({required this.resource, required this.steps});

  final DrillResource resource;
  final List<DrillGenerationStep> steps;

  bool get allOk => steps.where((s) => !s.optional).every((s) => s.ok);
  bool get sentencesFailed => steps.any((s) => s.id == 'sentences' && !s.ok);
  DrillGenerationStep? get failedStep {
    for (final s in steps) {
      if (!s.ok && !s.optional) return s;
    }
    return null;
  }
}

class DrillCourseOutcome {
  const DrillCourseOutcome({
    required this.course,
    required this.lessons,
    required this.steps,
  });

  final DrillCourse course;
  final List<DrillResource> lessons;
  final List<DrillGenerationStep> steps;
  bool get allOk => lessons.length == course.lessonTopics.length;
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

  /// Whole course: plan fitting subtopics, then generate one lesson per
  /// subtopic with ~50% of the previous lesson's words mixed in.
  Future<DrillCourseOutcome> generateCourse({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required String courseId,
    int? lessonCount,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  });
}

class LlmDrillGenerator implements DrillGenerator {
  LlmDrillGenerator({
    required this.client,
    this.wordCount = 6,
    this.sentenceCount = 4,
    this.courseLessonCount = 4,
    this.maxAttempts = 3,
    Random? random,
    this.prompts,
  }) : _random = random ?? Random();

  final LlmClient client;
  final int wordCount;
  final int sentenceCount;
  final int courseLessonCount;
  final int maxAttempts;
  final Random _random;
  final PromptManager? prompts;

  static final PromptManager _defaultPrompts = PromptManager('');

  String _compose(PromptId id, LanguagePair pair) =>
      (prompts ?? _defaultPrompts).compose(id, pair: pair);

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

    final extras = await _runExtrasSteps(
      topic: cleanTopic,
      level: level,
      pair: pair,
      words: selectedWords,
      avoidSentences: [for (final s in sentenceResult.sentences) s.target],
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.addAll(extras.steps);

    final resource = DrillResource(
      topic: cleanTopic,
      level: level,
      targetLang: pair.target,
      nativeLang: pair.native_,
      source: DrillResourceSource.generated,
      words: selectedWords,
      sentences: sentenceResult.sentences,
      dialogues: extras.dialogues,
      stories: extras.stories,
      conjugations: extras.conjugations,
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
    final extras = await _runExtrasSteps(
      topic: cleanTopic,
      level: level,
      pair: pair,
      words: words,
      avoidSentences: [for (final s in sentenceResult.sentences) s.target],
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
      dialogues: extras.dialogues,
      stories: extras.stories,
      conjugations: extras.conjugations,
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
        ...extras.steps,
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

    final extras = await _runExtrasSteps(
      topic: cleanTopic,
      level: level,
      pair: pair,
      words: mixed,
      avoidSentences: [
        ...avoidSentences,
        for (final s in sentenceResult.sentences) s.target,
      ],
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.addAll(extras.steps);

    final resource = DrillResource(
      topic: cleanTopic,
      level: level,
      targetLang: pair.target,
      nativeLang: pair.native_,
      source: DrillResourceSource.generated,
      words: mixed,
      sentences: sentenceResult.sentences,
      dialogues: extras.dialogues,
      stories: extras.stories,
      conjugations: extras.conjugations,
      round: round,
    );
    return DrillGenerationOutcome(resource: resource, steps: steps);
  }

  @override
  Future<DrillCourseOutcome> generateCourse({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required String courseId,
    int? lessonCount,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    final cleanTopic = topic.trim();
    final count = lessonCount ?? courseLessonCount;
    final plan = await _runCoursePlanStep(
      topic: cleanTopic,
      level: level,
      pair: pair,
      count: count,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    final subtopics = plan.topics;
    final course = DrillCourse(
      id: courseId,
      topic: cleanTopic,
      level: level,
      targetLang: pair.target,
      nativeLang: pair.native_,
      lessonTopics: subtopics,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    final lessons = <DrillResource>[];
    final steps = <DrillGenerationStep>[
      DrillGenerationStep(
        id: 'course-plan',
        label: 'Planning lessons',
        ok: true,
        detail: '${subtopics.length} subtopics',
      ),
    ];
    final allUsedWords = <String>{};

    for (var i = 0; i < subtopics.length; i++) {
      final subtopic = subtopics[i];
      final lessonNumber = i + 1;
      void lessonUpdate(DrillStepUpdate u) => onUpdate?.call(
        DrillStepUpdate(
          id: 'lesson-$lessonNumber-${u.id}',
          label: 'Lesson $lessonNumber · ${u.label}',
          state: u.state,
          detail: u.detail,
        ),
      );
      _throwIfCancelled(cancelToken);

      // ~50% of the previous lesson's words return here; the rest are new
      // words that avoid every word already used earlier in the course.
      final previousWords = lessons.isEmpty
          ? <DrillWord>[]
          : lessons.last.words;
      final oldPool = [...previousWords]..shuffle(_random);
      final reused = oldPool
          .take(min(previousWords.length, wordCount ~/ 2))
          .toList();
      final newCount = wordCount - reused.length;
      final avoidLower = {for (final w in allUsedWords) w.trim().toLowerCase()};
      var newWords = <DrillWord>[];
      if (newCount > 0) {
        try {
          final wordResult = await _runWordStep(
            topic: subtopic,
            level: level,
            pair: pair,
            count: newCount,
            // Accept even one usable new word; any shortfall is filled by
            // reusing more words from the previous lesson below so a model
            // repeating old words never aborts a whole course.
            minWords: 1,
            avoidWords: allUsedWords.toList(),
            onUpdate: lessonUpdate,
            cancelToken: cancelToken,
            label: 'Finding words',
            stepId: 'words',
          );
          newWords = wordResult.words
              .where((w) => !avoidLower.contains(w.word.trim().toLowerCase()))
              .take(newCount)
              .toList();
        } on DrillGenerationException {
          newWords = <DrillWord>[];
        }
      }
      if (newWords.length < newCount) {
        final usedKeys = {
          for (final w in [...reused, ...newWords]) w.word.trim().toLowerCase(),
        };
        for (final w in oldPool) {
          if (reused.length + newWords.length >= wordCount) break;
          if (usedKeys.add(w.word.trim().toLowerCase())) reused.add(w);
        }
      }
      final mixed = [...reused, ...newWords];
      if (mixed.length < wordCount) {
        try {
          final fallback = await _runWordStep(
            topic: subtopic,
            level: level,
            pair: pair,
            count: wordCount - mixed.length,
            minWords: 1,
            avoidWords: const [],
            onUpdate: lessonUpdate,
            cancelToken: cancelToken,
            label: 'Finding words',
            stepId: 'words',
          );
          final existing = {for (final w in mixed) w.word.trim().toLowerCase()};
          for (final w in fallback.words) {
            if (mixed.length >= wordCount) break;
            if (existing.add(w.word.trim().toLowerCase())) mixed.add(w);
          }
        } on DrillGenerationException {
          // Keep whatever words we already have if at least two exist.
        }
      }
      if (mixed.length < 2) {
        lessonUpdate(
          const DrillStepUpdate(
            id: 'words',
            label: 'Finding words',
            state: DrillGenStepState.failed,
            detail: 'Not enough words for this lesson',
          ),
        );
        throw DrillGenerationException(
          part: 'words',
          message: 'Lesson $lessonNumber: not enough words',
        );
      }
      mixed.shuffle(_random);
      lessonUpdate(
        DrillStepUpdate(
          id: 'words',
          label: 'Finding words',
          state: DrillGenStepState.ok,
          detail: '${reused.length} review + ${newWords.length} new',
        ),
      );
      final avoidSentences = <String>[
        for (final l in lessons)
          for (final s in l.sentences) s.target,
      ];
      final sentenceResult = await _runSentenceStep(
        topic: subtopic,
        level: level,
        pair: pair,
        words: mixed,
        contextSentences: const [],
        avoidSentences: avoidSentences,
        onUpdate: lessonUpdate,
        cancelToken: cancelToken,
      );
      final extras = await _runExtrasSteps(
        topic: subtopic,
        level: level,
        pair: pair,
        words: mixed,
        avoidSentences: [
          ...avoidSentences,
          ...sentenceResult.sentences.map((s) => s.target),
        ],
        onUpdate: lessonUpdate,
        cancelToken: cancelToken,
      );
      final resource = DrillResource(
        topic: subtopic,
        level: level,
        targetLang: pair.target,
        nativeLang: pair.native_,
        source: DrillResourceSource.generated,
        words: mixed,
        sentences: sentenceResult.sentences,
        dialogues: extras.dialogues,
        stories: extras.stories,
        conjugations: extras.conjugations,
        courseId: courseId,
        round: lessonNumber,
      );
      lessons.add(resource);
      allUsedWords.addAll(mixed.map((w) => w.word.trim()));
      steps.add(
        DrillGenerationStep(
          id: 'lesson-$lessonNumber',
          label: 'Lesson $lessonNumber: $subtopic',
          ok: true,
          detail: '${reused.length} review + ${newWords.length} new words',
        ),
      );
      onUpdate?.call(
        DrillStepUpdate(
          id: 'lesson-$lessonNumber',
          label: 'Lesson $lessonNumber: $subtopic',
          state: DrillGenStepState.ok,
          detail: '${reused.length} review + ${newWords.length} new words',
        ),
      );
    }
    return DrillCourseOutcome(course: course, lessons: lessons, steps: steps);
  }

  Future<({List<String> topics, DrillGenerationStep step})> _runCoursePlanStep({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required int count,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    const id = 'course-plan';
    const label = 'Planning lessons';
    onUpdate?.call(
      const DrillStepUpdate(
        id: id,
        label: label,
        state: DrillGenStepState.running,
      ),
    );
    List<String> best = [];
    String? error;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final system = fillCustomDrillCoursePrompt(
          _compose(PromptId.customDrillCourse, pair),
          nativeLanguage: LanguagePair.nameOf(pair.native_),
          targetLanguage: LanguagePair.nameOf(pair.target),
          topic: topic,
          level: level.id,
          count: count,
        );
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': topic},
          ],
          stream: false,
          temperature: 0.45,
          maxTokens: 260,
          cancelToken: cancelToken,
        );
        final parsed = parseCustomDrillCourseTopics(
          raw,
          topic: topic,
          limit: count,
        );
        DebugLog.log(
          'DRILL-COURSE',
          'attempt=$attempt topics=${parsed.length}',
        );
        if (parsed.length > best.length) best = parsed;
        if (best.length >= 2) break;
        error = 'No usable subtopics in the reply';
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        error = _shortError(e);
        DebugLog.log('DRILL-COURSE', 'attempt=$attempt failed: $e');
      }
    }
    if (best.length < 2) {
      final detail = error ?? 'Could not plan lessons for this course';
      onUpdate?.call(
        DrillStepUpdate(
          id: id,
          label: label,
          state: DrillGenStepState.failed,
          detail: detail,
        ),
      );
      throw DrillGenerationException(part: 'course', message: detail);
    }
    onUpdate?.call(
      DrillStepUpdate(
        id: id,
        label: label,
        state: DrillGenStepState.ok,
        detail: '${best.length} subtopics',
      ),
    );
    return (
      topics: best,
      step: DrillGenerationStep(
        id: id,
        label: label,
        ok: true,
        detail: '${best.length} subtopics',
      ),
    );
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
          _compose(PromptId.customDrillWord, pair),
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
        _logRawReply('DRILL-WORDS-RAW', raw);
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
            ? 'No usable words in the reply${_replySnippet(raw)}'
            : 'Only ${parsed.length} usable words${_replySnippet(raw)}';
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
          _compose(PromptId.customDrillSentence, pair),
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
          temperature: 0.2,
          maxTokens: 750,
          cancelToken: cancelToken,
        );
        _logRawReply('DRILL-SENTENCES-RAW', raw);
        final parsed =
            parseCustomDrillSentences(
                  raw,
                  targetLang: pair.target,
                  nativeLang: pair.native_,
                )
                .where(
                  (s) => !avoidKeys.contains(_normalizeSentenceKey(s.target)),
                )
                .toList();
        DebugLog.log(
          'DRILL-SENTENCES',
          'attempt=$attempt parsed=${parsed.length}',
        );
        if (parsed.length > bestSentences.length) bestSentences = parsed;
        if (bestSentences.length >= 2) break;
        sentenceError = parsed.isEmpty
            ? 'No usable sentences in the reply${_replySnippet(raw)}'
            : 'Only ${parsed.length} usable sentence${_replySnippet(raw)}';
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

  Future<
    ({
      List<DrillDialogue> dialogues,
      List<DrillStory> stories,
      List<DrillConjugation> conjugations,
      List<DrillGenerationStep> steps,
    })
  >
  _runExtrasSteps({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required List<DrillWord> words,
    required List<String> avoidSentences,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    final wordList = words.map((w) => w.word).join('、');
    final avoid = <String>[];
    for (final s in avoidSentences) {
      final cleaned = s.trim();
      if (cleaned.isNotEmpty && !avoid.contains(cleaned)) avoid.add(cleaned);
    }
    final steps = <DrillGenerationStep>[];
    final dialogues = <DrillDialogue>[];
    final stories = <DrillStory>[];
    final conjugations = <DrillConjugation>[];
    // "Your cards" is a UI label, not a conversation topic. The small model
    // takes the topic literally ("I eat cards"), so use a neutral real-life
    // topic for the dialogue/story prompts in card lessons.
    final extrasTopic = topic.trim().toLowerCase() == 'your cards'
        ? 'daily life'
        : topic;

    final dialogueResult = await _runDialogueStep(
      topic: extrasTopic,
      level: level,
      pair: pair,
      wordList: wordList,
      avoidSentences: avoid,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    if (dialogueResult.dialogue != null) {
      dialogues.add(dialogueResult.dialogue!);
    }
    steps.add(dialogueResult.step);

    final storyAvoid = <String>[
      ...avoid,
      if (dialogueResult.dialogue != null)
        for (final l in dialogueResult.dialogue!.lines) l.target,
    ];
    final storyResult = await _runStoryStep(
      topic: extrasTopic,
      level: level,
      pair: pair,
      wordList: wordList,
      avoidSentences: storyAvoid,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    if (storyResult.story != null) stories.add(storyResult.story!);
    steps.add(storyResult.step);

    final verbs = words
        .where(
          (w) =>
              w.pos == 'verb' &&
              w.word.trim().isNotEmpty &&
              !w.word.contains(' '),
        )
        .take(4)
        .toList();
    if (verbs.isNotEmpty) {
      final conjResult = await _runConjugationStep(
        topic: topic,
        level: level,
        pair: pair,
        verbs: verbs,
        onUpdate: onUpdate,
        cancelToken: cancelToken,
      );
      conjugations.addAll(conjResult.items);
      steps.add(conjResult.step);
    }
    return (
      dialogues: dialogues,
      stories: stories,
      conjugations: conjugations,
      steps: steps,
    );
  }

  Future<({DrillDialogue? dialogue, DrillGenerationStep step})>
  _runDialogueStep({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required String wordList,
    required List<String> avoidSentences,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    const id = 'dialogue';
    const label = 'Writing a dialogue';
    onUpdate?.call(
      const DrillStepUpdate(
        id: id,
        label: label,
        state: DrillGenStepState.running,
      ),
    );
    DrillDialogue? best;
    String? error;
    final attempts = maxAttempts;
    for (var attempt = 0; attempt < attempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final system = fillCustomDrillDialoguePrompt(
          _compose(PromptId.customDrillDialogue, pair),
          nativeLanguage: LanguagePair.nameOf(pair.native_),
          targetLanguage: LanguagePair.nameOf(pair.target),
          targetCode: pair.target,
          nativeCode: pair.native_,
          topic: topic,
          level: level.id,
          words: wordList,
          count: 4,
          // Deliberately not put in the prompt: showing the existing
          // sentences makes the small model copy them into the dialogue.
        );
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': topic},
          ],
          stream: false,
          temperature: 0.3,
          maxTokens: 650,
          cancelToken: cancelToken,
        );
        _logRawReply('DRILL-DIALOGUE-RAW', raw);
        var parsed = parseCustomDrillDialogue(
          raw,
          targetLang: pair.target,
          nativeLang: pair.native_,
        );
        final avoidKeys = {
          for (final s in avoidSentences)
            if (s.trim().isNotEmpty) _normalizeSentenceKey(s),
        };
        if (parsed != null) {
          final fresh = parsed.lines
              .where(
                (l) =>
                    !avoidKeys.contains(_normalizeSentenceKey(l.target)) &&
                    !_looksLikeBrokenLine(l),
              )
              .toList();
          parsed = fresh.length >= 2
              ? DrillDialogue(
                  lines: [
                    for (var i = 0; i < fresh.length; i++)
                      DrillSentence(
                        target: fresh[i].target,
                        native: fresh[i].native,
                        tokens: fresh[i].tokens,
                        speaker: i.isEven ? 'A' : 'B',
                      ),
                  ],
                )
              : null;
        }
        DebugLog.log(
          'DRILL-DIALOGUE',
          'attempt=$attempt lines=${parsed?.lines.length ?? 0}',
        );
        if (parsed != null &&
            (best == null || parsed.lines.length > best.lines.length)) {
          best = parsed;
        }
        if (best != null && best.lines.length >= 2) break;
        error = 'No usable dialogue in the reply';
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        error = _shortError(e);
        DebugLog.log('DRILL-DIALOGUE', 'attempt=$attempt failed: $e');
      }
    }
    if (best == null) {
      final detail = error ?? 'No usable dialogue in the reply';
      onUpdate?.call(
        DrillStepUpdate(
          id: id,
          label: label,
          state: DrillGenStepState.skipped,
          detail: 'skipped (not added)',
        ),
      );
      return (
        dialogue: null,
        step: DrillGenerationStep(
          id: id,
          label: label,
          ok: false,
          detail: detail,
          optional: true,
        ),
      );
    }
    final detail = '${best.lines.length} lines';
    onUpdate?.call(
      DrillStepUpdate(
        id: id,
        label: label,
        state: DrillGenStepState.ok,
        detail: detail,
      ),
    );
    return (
      dialogue: best,
      step: DrillGenerationStep(
        id: id,
        label: label,
        ok: true,
        detail: detail,
        optional: true,
      ),
    );
  }

  Future<({DrillStory? story, DrillGenerationStep step})> _runStoryStep({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required String wordList,
    required List<String> avoidSentences,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    const id = 'story';
    const label = 'Writing a short story';
    onUpdate?.call(
      const DrillStepUpdate(
        id: id,
        label: label,
        state: DrillGenStepState.running,
      ),
    );
    DrillStory? best;
    String? error;
    final attempts = maxAttempts;
    for (var attempt = 0; attempt < attempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final system = fillCustomDrillStoryPrompt(
          _compose(PromptId.customDrillStory, pair),
          nativeLanguage: LanguagePair.nameOf(pair.native_),
          targetLanguage: LanguagePair.nameOf(pair.target),
          targetCode: pair.target,
          nativeCode: pair.native_,
          topic: topic,
          level: level.id,
          words: wordList,
          count: 3,
          // Like the dialogue, keep the earlier sentences out of the prompt
          // so the model writes a connected story instead of copying them.
        );
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': topic},
          ],
          stream: false,
          temperature: 0.3,
          maxTokens: 500,
          cancelToken: cancelToken,
        );
        _logRawReply('DRILL-STORY-RAW', raw);
        var parsed = parseCustomDrillStory(
          raw,
          targetLang: pair.target,
          nativeLang: pair.native_,
        );
        final avoidKeys = {
          for (final s in avoidSentences)
            if (s.trim().isNotEmpty) _normalizeSentenceKey(s),
        };
        if (parsed != null) {
          final fresh = parsed.lines
              .where(
                (l) =>
                    !avoidKeys.contains(_normalizeSentenceKey(l.target)) &&
                    !_looksLikeBrokenLine(l),
              )
              .toList();
          parsed = fresh.length >= 2 ? DrillStory(lines: fresh) : null;
        }
        DebugLog.log(
          'DRILL-STORY',
          'attempt=$attempt lines=${parsed?.lines.length ?? 0}',
        );
        if (parsed != null &&
            (best == null || parsed.lines.length > best.lines.length)) {
          best = parsed;
        }
        if (best != null && best.lines.length >= 2) break;
        error = 'No usable story in the reply';
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        error = _shortError(e);
        DebugLog.log('DRILL-STORY', 'attempt=$attempt failed: $e');
      }
    }
    if (best == null) {
      final detail = error ?? 'No usable story in the reply';
      onUpdate?.call(
        DrillStepUpdate(
          id: id,
          label: label,
          state: DrillGenStepState.skipped,
          detail: 'skipped (not added)',
        ),
      );
      return (
        story: null,
        step: DrillGenerationStep(
          id: id,
          label: label,
          ok: false,
          detail: detail,
          optional: true,
        ),
      );
    }
    final detail = '${best.lines.length} lines';
    onUpdate?.call(
      DrillStepUpdate(
        id: id,
        label: label,
        state: DrillGenStepState.ok,
        detail: detail,
      ),
    );
    return (
      story: best,
      step: DrillGenerationStep(
        id: id,
        label: label,
        ok: true,
        detail: detail,
        optional: true,
      ),
    );
  }

  Future<({List<DrillConjugation> items, DrillGenerationStep step})>
  _runConjugationStep({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required List<DrillWord> verbs,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    const id = 'conjugations';
    const label = 'Finding verb forms';
    onUpdate?.call(
      const DrillStepUpdate(
        id: id,
        label: label,
        state: DrillGenStepState.running,
      ),
    );
    var best = <DrillConjugation>[];
    String? error;
    final attempts = min(maxAttempts, 2);
    final verbText = verbs.map((v) => v.word).join('、');
    for (var attempt = 0; attempt < attempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final system = fillCustomDrillConjugationPrompt(
          _compose(PromptId.customDrillConjugation, pair),
          nativeLanguage: LanguagePair.nameOf(pair.native_),
          targetLanguage: LanguagePair.nameOf(pair.target),
          targetCode: pair.target,
          nativeCode: pair.native_,
          topic: topic,
          level: level.id,
          words: verbText,
          count: verbs.length,
        );
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': verbText},
          ],
          stream: false,
          temperature: 0.15,
          maxTokens: 420,
          cancelToken: cancelToken,
        );
        _logRawReply('DRILL-CONJUGATIONS-RAW', raw);
        final parsed = parseCustomDrillConjugations(
          raw,
          verbs: verbs,
          targetLang: pair.target,
          nativeLang: pair.native_,
        );
        DebugLog.log(
          'DRILL-CONJUGATIONS',
          'attempt=$attempt parsed=${parsed.length}',
        );
        if (parsed.length > best.length) best = parsed;
        if (best.isNotEmpty) break;
        error = 'No usable verb forms in the reply';
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        error = _shortError(e);
        DebugLog.log('DRILL-CONJUGATIONS', 'attempt=$attempt failed: $e');
      }
    }
    final items = best.take(4).toList();
    if (items.isEmpty) {
      final detail = error ?? 'No usable verb forms in the reply';
      onUpdate?.call(
        DrillStepUpdate(
          id: id,
          label: label,
          state: DrillGenStepState.skipped,
          detail: 'skipped (not added)',
        ),
      );
      return (
        items: items,
        step: DrillGenerationStep(
          id: id,
          label: label,
          ok: false,
          detail: detail,
          optional: true,
        ),
      );
    }
    final detail = '${items.length} verbs';
    onUpdate?.call(
      DrillStepUpdate(
        id: id,
        label: label,
        state: DrillGenStepState.ok,
        detail: detail,
      ),
    );
    return (
      items: items,
      step: DrillGenerationStep(
        id: id,
        label: label,
        ok: true,
        detail: detail,
        optional: true,
      ),
    );
  }

  static String _replySnippet(String raw) {
    final text = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return '';
    final short = text.length <= 100 ? text : '${text.substring(0, 100)}…';
    return ' (reply: $short)';
  }

  static void _logRawReply(String tag, String raw) {
    final text = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    final capped = text.length <= 500 ? text : '${text.substring(0, 500)}…';
    DebugLog.log(tag, 'chars=${raw.length} reply=$capped');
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

/// Parses the course-outline tool's JSON array of native-language subtopic
/// names, dropping duplicates and the course topic itself.
List<String> parseCustomDrillCourseTopics(
  String raw, {
  required String topic,
  int limit = 8,
}) {
  final decoded = _decodeJsonLoose(raw);
  Object? items = decoded;
  if (decoded is Map) {
    items = decoded['topics'] ?? decoded['subtopics'] ?? decoded['lessons'];
  }
  if (items is! List) {
    // Fallback for bullet/numbered lists only; ignore free-form prose.
    final lines = <String>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (RegExp(r'^(?:[-*•]|\d+[.)])\s+').hasMatch(trimmed)) {
        lines.add(_stripQuotes(_stripBullet(trimmed)));
      }
    }
    items = lines;
  }
  final out = <String>[];
  final seen = <String>{};
  final topicKey = _normalizeSentenceKey(topic);
  for (final item in items) {
    final text = _stripQuotes(_cleanCell(item?.toString()));
    if (text.isEmpty || text.length > 60) continue;
    final key = text.toLowerCase();
    if (key == topicKey || _meaningIsTopic(text, topic)) continue;
    if (!seen.add(key)) continue;
    out.add(text);
    if (out.length >= limit) break;
  }
  return out;
}

/// A translation with slashes or pipes is almost always the small model
/// translating word-by-word ("Anime / animation / latest episode / is.")
/// instead of writing a real sentence.
bool _looksLikeBrokenLine(DrillSentence line) =>
    line.native.contains('/') ||
    line.native.contains('／') ||
    line.native.contains('|');

bool _meaningIsTopic(String meaning, String topic) {
  String norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N} ]+', unicode: true), ' ')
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
String? _scriptFamilyOf(String lang) =>
    LanguagePair.scriptFamily[lang.trim().toLowerCase()];

bool _hasScript(String text, String lang) {
  if (text.trim().isEmpty) return false;
  switch (_scriptFamilyOf(lang)) {
    case 'cjk':
      return containsJapanese(text);
    case 'hangul':
      return RegExp(r'[\u1100-\u11FF\u3130-\u318F\uAC00-\uD7AF]')
          .hasMatch(text);
    case 'cyrillic':
      return RegExp(r'[\u0400-\u04FF]').hasMatch(text);
    case 'arabic':
      return RegExp(r'[\u0600-\u06FF\u0750-\u077F]').hasMatch(text);
    case 'greek':
      return RegExp(r'[\u0370-\u03FF]').hasMatch(text);
    case 'devanagari':
      return RegExp(r'[\u0900-\u097F]').hasMatch(text);
    case 'latin':
      return RegExp(r'[A-Za-z\u00C0-\u024F\u1E00-\u1EFF]').hasMatch(text);
    default:
      return true;
  }
}

/// Checks that target text is in the target language's script and, when the
/// pair uses different scripts, that the native side is in the native script.
/// Same-script pairs (en→de, en→es…) rely on the prompts instead.
bool _validPairText(
  String target,
  String native,
  String targetLang,
  String nativeLang,
) {
  if (target.isEmpty || native.isEmpty || target == native) return false;
  final tl = targetLang.trim().toLowerCase();
  final nl = nativeLang.trim().toLowerCase();
  if (tl == 'ja') {
    if (!containsJapanese(target)) return false;
    if (RegExp(r'[A-Za-z]').hasMatch(target)) return false;
    if (containsJapanese(native)) return false;
  } else if (!_hasScript(target, tl)) {
    return false;
  }
  if (nl.isNotEmpty) {
    final tf = _scriptFamilyOf(tl);
    final nf = _scriptFamilyOf(nl);
    if (tf != null && nf != null && tf != nf) {
      if (!_hasScript(native, nl)) return false;
      // Reject mixed-script leaks like "побе winning команда".
      if (_hasScript(native, tl)) return false;
      if (_hasScript(target, nl)) return false;
    }
  }
  return true;
}

({String text, String? pos}) _stripTrailingPos(String input) {
  final s = input.trim();
  final match = RegExp(
    r'^(.*?)\s*[\(（\[]\s*([A-Za-z][A-Za-z /-]*)\s*[\)）\]]\s*$',
  ).firstMatch(s);
  if (match != null && _looksLikePos(match.group(2))) {
    final text = match.group(1)!.trim();
    if (text.isNotEmpty) {
      return (text: text, pos: match.group(2)!.trim());
    }
  }
  return (text: s, pos: null);
}

({String left, String right})? _splitByNativeScript(
  String line,
  String targetLang,
  String nativeLang,
) {
  if (nativeLang.trim().isEmpty) return null;
  final tf = _scriptFamilyOf(targetLang);
  final nf = _scriptFamilyOf(nativeLang);
  if (tf == null || nf == null || tf == nf) return null;
  final matches = RegExp(r'\s*[/／]\s*').allMatches(line).toList();
  for (final m in matches.reversed) {
    final left = line.substring(0, m.start).trim();
    final right = line.substring(m.end).trim();
    if (left.isEmpty || right.isEmpty) continue;
    if (_hasScript(left, targetLang) &&
        !_hasScript(right, targetLang) &&
        _hasScript(right, nativeLang)) {
      return (left: left, right: right);
    }
  }
  return null;
}

({String left, String right})? _splitLinePair(
  String line,
  String targetLang,
  String nativeLang,
) {
  final triple = line.indexOf('|||');
  if (triple >= 0) {
    final left = line.substring(0, triple).trim();
    final right = line.substring(triple + 3).trim();
    if (left.isNotEmpty && right.isNotEmpty) {
      return (left: left, right: right);
    }
  }
  for (final pattern in [RegExp(r'\s+\|\s+'), RegExp(r'\s*\|\|\s*')]) {
    final match = pattern.firstMatch(line);
    if (match == null) continue;
    final left = line.substring(0, match.start).trim();
    final right = line.substring(match.end).trim();
    if (left.isNotEmpty && right.isNotEmpty) {
      return (left: left, right: right);
    }
  }
  return _splitByNativeScript(line, targetLang, nativeLang);
}

String _normalizeNativeText(String raw, String targetLang) {
  var text = _stripQuotes(raw.replaceAll(RegExp(r'[{}]'), '').trim());
  // Models sometimes mirror the target token slashes on the native side or
  // leak a trailing "||" separator.
  text = text.replaceAll(RegExp(r'[|｜]+'), ' ');
  if (text.contains(RegExp(r'[/／]'))) {
    text = text.replaceAll(RegExp(r'\s*[/／]\s*'), ' ');
  }
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

List<String> _splitTargetTokens(String left, String targetLang) {
  final isJa = targetLang.trim().toLowerCase() == 'ja';
  final cleaned = left.replaceAll(RegExp(r'[|｜]+'), ' ');
  if (isJa) {
    return cleaned
        .split(RegExp(r'\s*[/／]\s*'))
        .map((t) => _stripQuotes(t.trim()).replaceAll(RegExp(r'\s+'), ''))
        .where((t) => t.isNotEmpty)
        .toList();
  }
  // Spaced languages: slash-separated tokens and plain sentences both reduce
  // to ordinary word tokens (some models group phrases with slashes).
  return cleaned
      .replaceAll(RegExp(r'[/／]'), ' ')
      .split(RegExp(r'\s+'))
      .map((t) => _stripQuotes(t.trim()))
      .where((t) => t.isNotEmpty)
      .toList();
}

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
    String cleanField(Object? v) =>
        _stripQuotes(_cleanCell(v?.toString()))
            .replaceAll(RegExp(r'[|｜]+'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
    final word = cleanField(rawWord);
    final meaning = cleanField(rawMeaning);
    if (word.isEmpty || meaning.isEmpty) return;
    if (word.length > 60 || meaning.length > 200) return;
    if (word.toLowerCase() == meaning.toLowerCase()) return;
    var reading = cleanField(rawReading);
    if (!isJa) reading = '';
    if (!_validPairText(word, meaning, targetLang, nativeLang)) return;
    if (isJa) {
      if (RegExp(r'[A-Za-z]').hasMatch(word)) return;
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
    final structured = decoded.any((item) => item is List || item is Map);
    if (!structured) {
      // Some small models flatten the 4-field rows into one string array:
      // [word, reading, translation, pos, word, reading, ...].
      for (var i = 0; i + 3 < decoded.length; i += 4) {
        if (!_looksLikePos(decoded[i + 3])) break;
        add(decoded[i], decoded[i + 2], decoded[i + 3], decoded[i + 1]);
      }
      if (out.isEmpty) {
        for (var i = 0; i + 2 < decoded.length; i += 3) {
          add(decoded[i], decoded[i + 1], decoded[i + 2]);
        }
      }
    } else {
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
    // Some models emit a sequence of bracket rows without an outer array and
    // without quotes: [家族, かぞく, семья, noun] [父, ちち, отец, noun]
    for (final match in RegExp(r'\[([^\[\]]+)\]').allMatches(raw)) {
      final body = match.group(1)!;
      final cells = body
          .split(',')
          .map((c) => _stripQuotes(_cleanCell(c)))
          .where((c) => c.isNotEmpty)
          .toList();
      if (cells.length >= 4 && _looksLikePos(cells.last)) {
        add(
          cells[0],
          cells.sublist(2, cells.length - 1).join(', '),
          cells.last,
          cells[1],
        );
      } else if (cells.length >= 4 && _looksLikePos(cells[2])) {
        // Some models put POS before the translation: [word, reading, pos, meaning].
        add(cells[0], cells.sublist(3).join(', '), cells[2], cells[1]);
      } else if (cells.length == 3) {
        add(cells[0], cells[1], cells[2]);
      } else if (cells.length == 2) {
        add(cells[0], cells[1], 'other');
      }
    }
  }
  if (out.isEmpty) {
    // Plain-text fallback (also the primary format of the word prompt):
    //   Japanese: word | reading | translation (pos)
    //   others:   word | translation | pos
    // Accepts 2-4 fields and trailing "(pos)" on the translation.
    final jaTarget = targetLang.trim().toLowerCase() == 'ja';
    for (final rawLine in raw.split('\n')) {
      var line = _stripBullet(rawLine.trim()).replaceAll('｜', '|');
      if (line.isEmpty || !line.contains('|')) continue;
      final fields = line
          .split('|')
          .map((f) => _stripQuotes(_cleanCell(f)))
          .toList();
      while (fields.isNotEmpty && fields.last.isEmpty) {
        fields.removeLast();
      }
      if (fields.isEmpty || fields.first.isEmpty) continue;
      if (fields.length >= 4) {
        if (_looksLikePos(fields[3])) {
          add(fields[0], fields[2], fields[3], fields[1]);
        } else if (_looksLikePos(fields[2]) && !_looksLikePos(fields[3])) {
          add(fields[0], fields[3], fields[2], fields[1]);
        } else {
          final parsed = _stripTrailingPos(fields[2]);
          add(fields[0], parsed.text, parsed.pos ?? fields[3], fields[1]);
        }
      } else if (fields.length == 3) {
        final parsedLast = _stripTrailingPos(fields[2]);
        if (jaTarget &&
            (_isKanaOnly(fields[1]) || containsJapanese(fields[1]))) {
          add(fields[0], parsedLast.text, parsedLast.pos ?? 'other', fields[1]);
        } else if (_looksLikePos(fields[2]) || parsedLast.pos != null) {
          add(fields[0], fields[1], fields[2], '');
        } else {
          final parsedSecond = _stripTrailingPos(fields[1]);
          add(
            fields[0],
            parsedSecond.pos != null ? parsedSecond.text : fields[1],
            parsedSecond.pos ?? fields[2],
            '',
          );
        }
      } else if (fields.length == 2) {
        final parsedSecond = _stripTrailingPos(fields[1]);
        add(fields[0], parsedSecond.text, parsedSecond.pos ?? 'other');
      }
    }
  }
  return out;
}

/// Rejects placeholder text some small models emit instead of concrete words
/// (for example `私 / は / 〇〇 / を / 好き / です`).
bool _hasPlaceholderText(String text) {
  final t = text.trim();
  if (t.isEmpty) return true;
  return RegExp(r'XX|xx|〇〇|○○|［|］|\[\]|\{\}').hasMatch(t);
}

/// Parses the sentence tool's replies. Each valid line has
/// `token / token / ... ||| native translation`. Lines that are malformed,
/// lack target script (Japanese) or duplicate an earlier sentence are dropped.
List<DrillSentence> parseCustomDrillSentences(
  String raw, {
  required String targetLang,
  String nativeLang = '',
}) {
  final out = <DrillSentence>[];
  final seen = <String>{};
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

    final parts = _splitLinePair(line, targetLang, nativeLang);
    if (parts == null) continue;
    final left = parts.left;
    final right = parts.right;

    final tokens = _splitTargetTokens(left, targetLang);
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
    final native = _normalizeNativeText(right, targetLang);
    if (native.isEmpty || native.length > 300) continue;
    final target = joinDrillTokens(tokens, targetLang);
    if (_hasPlaceholderText(target) || _hasPlaceholderText(native)) continue;
    if (!_validPairText(target, native, targetLang, nativeLang)) continue;
    if (!seen.add(target)) continue;
    out.add(DrillSentence(target: target, native: native, tokens: tokens));
    if (out.length >= 8) break;
  }
  return out;
}

/// Parses a short dialogue reply (`A: token / token ||| native` per line).
/// Speaker labels are optional; lines without one alternate A/B. Returns null
/// when fewer than two usable lines are present.
DrillDialogue? parseCustomDrillDialogue(
  String raw, {
  required String targetLang,
  String nativeLang = '',
}) {
  final out = <DrillSentence>[];
  final seen = <String>{};
  final normalized = raw
      .replaceAll('｜', '|')
      .replaceAll('‖', '|')
      .replaceAll('│', '|');
  for (final rawLine in normalized.split('\n')) {
    var line = rawLine.trim();
    if (line.isEmpty || line.startsWith('```')) continue;
    line = _stripBullet(line);
    if (line.isEmpty) continue;
    if (line.contains('<') && line.contains('>')) continue;
    final speakerMatch = RegExp(r'^([A-Za-z][A-Za-z0-9 ]{0,12})\s*[:：]\s*')
        .firstMatch(line);
    if (speakerMatch != null) {
      line = line.substring(speakerMatch.end).trim();
    }
    final parsed = _parseDialogueLine(line, targetLang, nativeLang);
    if (parsed == null) continue;
    if (!seen.add(parsed.target)) continue;
    // The prompt asks for alternating A/B lines; enforce it so a model that
    // labels two lines in a row as the same speaker still produces a clean
    // conversation.
    out.add(
      DrillSentence(
        target: parsed.target,
        native: parsed.native,
        tokens: parsed.tokens,
        speaker: out.length.isEven ? 'A' : 'B',
      ),
    );
    if (out.length >= 8) break;
  }
  if (out.length < 2) return null;
  return DrillDialogue(lines: out);
}

DrillSentence? _parseDialogueLine(
  String line,
  String targetLang,
  String nativeLang,
) {
  final parts = _splitLinePair(line, targetLang, nativeLang);
  if (parts == null) return null;
  final left = parts.left;
  final right = parts.right;
  final tokens = _splitTargetTokens(left, targetLang);
  final wordCount = tokens.where((t) => !isDrillPunctuation(t)).length;
  if (wordCount < 1 || tokens.length > 30) return null;
  if (tokens.any(
    (t) =>
        t.contains('|||') ||
        t.contains('|') ||
        t.contains('{') ||
        t.contains('}') ||
        t.length > 40,
  )) {
    return null;
  }
  final native = _normalizeNativeText(right, targetLang);
  if (native.isEmpty || native.length > 300) return null;
  final target = joinDrillTokens(tokens, targetLang);
  if (_hasPlaceholderText(target) || _hasPlaceholderText(native)) return null;
  if (!_validPairText(target, native, targetLang, nativeLang)) return null;
  return DrillSentence(target: target, native: native, tokens: tokens);
}

/// Parses a short story reply (same line format as sentences) with 2–4 lines.
DrillStory? parseCustomDrillStory(
  String raw, {
  required String targetLang,
  String nativeLang = '',
}) {
  final sentences = parseCustomDrillSentences(
    raw,
    targetLang: targetLang,
    nativeLang: nativeLang,
  );
  final lines = sentences.take(4).toList();
  if (lines.length < 2) return null;
  return DrillStory(lines: lines);
}

/// Parses the conjugation tool's JSON array of
/// `[dictionary verb, conjugated form, grammar label, native meaning]`.
/// Entries must match one of the supplied verbs and differ from the
/// dictionary form.
List<DrillConjugation> parseCustomDrillConjugations(
  String raw, {
  required List<DrillWord> verbs,
  required String targetLang,
  String nativeLang = '',
}) {
  final out = <DrillConjugation>[];
  final byWord = {for (final v in verbs) v.word.trim().toLowerCase(): v};
  final seen = <String>{};
  final isJa = targetLang.trim().toLowerCase() == 'ja';
  final nativeEnglish = nativeLang.trim().toLowerCase() == 'en';

  void add(
    Object? rawWord,
    Object? rawForm,
    Object? rawLabel, [
    Object? rawMeaning,
  ]) {
    final word = _stripQuotes(_cleanCell(rawWord?.toString()));
    final form = _stripQuotes(_cleanCell(rawForm?.toString()));
    final label = _stripQuotes(_cleanCell(rawLabel?.toString()));
    if (word.isEmpty || form.isEmpty || label.isEmpty) return;
    final match = byWord[word.toLowerCase()];
    if (match == null) return;
    if (form.toLowerCase() == word.toLowerCase()) return;
    if (form.length > 60 || label.length > 60) return;
    if (isJa) {
      if (!containsJapanese(form)) return;
      if (RegExp(r'[A-Za-z]').hasMatch(form)) return;
    } else if (!_hasScript(form, targetLang)) {
      return;
    }
    if (!seen.add(word.toLowerCase())) return;
    var meaning = _cleanCell(rawMeaning?.toString());
    if (isJa && nativeEnglish && containsJapanese(meaning)) meaning = '';
    out.add(
      DrillConjugation(
        word: match.word,
        form: form,
        label: label,
        reading: match.reading,
        meaning: meaning.isNotEmpty ? meaning : match.meaning,
      ),
    );
  }

  void addItem(Object? item) {
    if (item is List && item.length >= 3) {
      add(item[0], item[1], item[2], item.length >= 4 ? item[3] : null);
    } else if (item is Map) {
      add(
        item['word'] ?? item['verb'] ?? item['dictionary'],
        item['form'] ?? item['conjugated'] ?? item['conjugation'],
        item['label'] ?? item['name'] ?? item['formLabel'],
        item['meaning'] ?? item['translation'] ?? item['native'],
      );
    }
  }

  final decoded = _decodeJsonLoose(raw);
  if (decoded is List) {
    for (final item in decoded) {
      addItem(item);
    }
  } else if (decoded is Map) {
    final list =
        decoded['verbs'] ?? decoded['items'] ?? decoded['conjugations'];
    if (list is List) {
      for (final item in list) {
        addItem(item);
      }
    }
  }
  if (out.isEmpty) {
    // Tolerant fallback for sequences of (possibly unquoted) bracket rows:
    // [料理する, 料理します, ます形, Готовить] [楽しむ, ...]
    for (final match in RegExp(r'\[([^\[\]]+)\]').allMatches(raw)) {
      final cells = match
          .group(1)!
          .split(',')
          .map((c) => _stripQuotes(_cleanCell(c)))
          .where((c) => c.isNotEmpty)
          .toList();
      if (cells.length >= 3) {
        add(
          cells[0],
          cells[1],
          cells[2],
          cells.length >= 4 ? cells.sublist(3).join(', ') : null,
        );
      }
    }
  }
  if (out.isEmpty) {
    for (final rawLine in raw.split('\n')) {
      final line = _stripBullet(rawLine.trim()).replaceAll('｜', '|');
      if (!line.contains('|')) continue;
      final fields = line.split('|').map((f) => f.trim()).toList();
      if (fields.length >= 3) {
        add(
          fields[0],
          fields[1],
          fields[2],
          fields.length >= 4 ? fields[3] : null,
        );
      }
    }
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
  try {
    return jsonDecode(_repairJsonBareWords(text));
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
    try {
      return jsonDecode(_repairJsonBareWords(candidate));
    } catch (_) {}
  }
  return null;
}

/// Small models sometimes leave unquoted enum-like words in JSON
/// (`["Mutter", "Mother", noun]`). Quote bare identifiers outside strings so
/// the reply still parses instead of being thrown away.
String _repairJsonBareWords(String input) {
  final out = StringBuffer();
  var i = 0;
  final identStart = RegExp(r'[A-Za-z_]');
  final identPart = RegExp(r'[A-Za-z0-9_]');
  const keep = {'true', 'false', 'null'};
  while (i < input.length) {
    final c = input[i];
    if (c == '"') {
      out.write(c);
      i++;
      while (i < input.length) {
        final ch = input[i];
        out.write(ch);
        i++;
        if (ch == '\\' && i < input.length) {
          out.write(input[i]);
          i++;
          continue;
        }
        if (ch == '"') break;
      }
      continue;
    }
    if (identStart.hasMatch(c)) {
      var j = i + 1;
      while (j < input.length && identPart.hasMatch(input[j])) {
        j++;
      }
      final token = input.substring(i, j);
      out.write(keep.contains(token) ? token : '"$token"');
      i = j;
      continue;
    }
    out.write(c);
    i++;
  }
  return out.toString();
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
