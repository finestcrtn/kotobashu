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

class _DistractorItem {
  const _DistractorItem({
    required this.key,
    required this.target,
    required this.native,
    this.pos = '',
  });

  final String key;
  final String target;
  final String native;
  final String pos;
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
    List<DrillSentence> previousSentences = const [],
    List<String> avoidWords = const [],
    List<String> avoidSentences = const [],
    required int round,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  });

  /// Grammar lesson: explain the user's grammar topic, write example and
  /// practice sentences that use it, and generate minimal-pair wrong variants
  /// for grammar tasks. No vocabulary bank, level or word drills.
  Future<DrillGenerationOutcome> generateGrammar({
    required String topic,
    required LanguagePair pair,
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
    int? wordCount,
    int? sentenceCount,
    this.courseLessonCount = 4,
    this.maxAttempts = 3,
    Random? random,
    this.prompts,
  }) : _wordCountOverride = wordCount,
       _sentenceCountOverride = sentenceCount,
       _random = random ?? Random();

  final LlmClient client;
  final int? _wordCountOverride;
  final int? _sentenceCountOverride;
  final int courseLessonCount;
  final int maxAttempts;
  final Random _random;
  final PromptManager? prompts;

  static final PromptManager _defaultPrompts = PromptManager('');

  String _compose(PromptId id, LanguagePair pair) =>
      (prompts ?? _defaultPrompts).compose(id, pair: pair);

  int _wordCountFor(DrillLevel level) =>
      _wordCountOverride ?? level.wordCount;

  int _sentenceCountFor(DrillLevel level) =>
      _sentenceCountOverride ?? level.sentenceCount;

  PromptId _levelPromptId(DrillLevel level) => switch (level) {
    DrillLevel.beginner => PromptId.customDrillLevelBeginner,
    DrillLevel.normal => PromptId.customDrillLevelNormal,
    DrillLevel.intermediate => PromptId.customDrillLevelIntermediate,
    DrillLevel.advanced => PromptId.customDrillLevelAdvanced,
  };

  String _levelRules(DrillLevel level, LanguagePair pair) =>
      _compose(_levelPromptId(level), pair);

  String _levelName(DrillLevel level) => level.label.toLowerCase();

  int _contentMaxTokens(DrillLevel level, int count) {
    final perLine = switch (level) {
      DrillLevel.beginner => 70,
      DrillLevel.normal => 90,
      DrillLevel.intermediate => 115,
      DrillLevel.advanced => 150,
    };
    return (240 + count * perLine).clamp(420, 1500);
  }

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

    // Natural content first: sentences, dialogue and story are written in the
    // target language without a forced word bank, then translated separately.
    final sentenceResult = await _runSentenceStep(
      topic: cleanTopic,
      level: level,
      pair: pair,
      contextSentences: const [],
      avoidSentences: const [],
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.add(sentenceResult.step);

    final extras = await _runExtrasContent(
      topic: cleanTopic,
      level: level,
      pair: pair,
      avoidSentences: [for (final s in sentenceResult.sentences) s.target],
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.addAll(extras.steps);

    final contentLines = <String>[
      for (final s in sentenceResult.sentences) s.target,
      ...extras.targetLines,
    ];

    // Vocabulary is now picked from the natural content, so every lesson word
    // is actually used in the lesson's sentences/stories.
    final targetWordCount = _wordCountFor(level);
    final wordResult = await _runWordStep(
      topic: cleanTopic,
      level: level,
      pair: pair,
      count: targetWordCount,
      minWords: min(4, targetWordCount),
      sourceLines: contentLines,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
      label: 'Finding words',
      stepId: _wordStep,
    );
    final selectedWords = wordResult.words.take(targetWordCount).toList();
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

    final conjResult = await _maybeRunConjugations(
      topic: cleanTopic,
      level: level,
      pair: pair,
      words: selectedWords,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    if (conjResult != null) steps.add(conjResult.step);

    final draft = DrillResource(
      topic: cleanTopic,
      level: level,
      targetLang: pair.target,
      nativeLang: pair.native_,
      source: DrillResourceSource.generated,
      words: selectedWords,
      sentences: sentenceResult.sentences,
      dialogues: extras.dialogues,
      stories: extras.stories,
      conjugations: conjResult?.items ?? const [],
    );
    final enriched = await _runDistractorStep(
      resource: draft,
      pair: pair,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.add(enriched.step);
    return DrillGenerationOutcome(resource: enriched.resource, steps: steps);
  }

  /// Grammar mode: several small, focused calls build the intro page
  /// (explanation, key patterns, examples) and then grammar practice
  /// sentences plus minimal-pair wrong variants for the exercises.
  /// No vocabulary bank, no level rules, no word drills.
  @override
  Future<DrillGenerationOutcome> generateGrammar({
    required String topic,
    required LanguagePair pair,
    List<String> avoidSentences = const [],
    required int round,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    final cleanTopic = topic.trim();
    final steps = <DrillGenerationStep>[];
    final native = LanguagePair.nameOf(pair.native_);
    final target = LanguagePair.nameOf(pair.target);
    final avoidKeys = {
      for (final s in avoidSentences)
        if (s.trim().isNotEmpty) _normalizeSentenceKey(s),
    };

    // 1. Short explanation — one small call, plain text.
    final introResult = await _runGrammarOverviewStep(
      topic: cleanTopic,
      pair: pair,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.add(introResult.step);
    if (introResult.overview.isEmpty) {
      throw DrillGenerationException(
        part: 'Grammar explanation',
        message: 'The model did not return an explanation',
      );
    }

    // 2. Key rules/patterns — a separate small call.
    final rulesResult = await _runGrammarRulesStep(
      topic: cleanTopic,
      pair: pair,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.add(rulesResult.step);

    // 3. Intro examples — separate call, translated and tokenized separately.
    final exampleLines = await _grammarLines(
      promptId: PromptId.customDrillGrammarExamples,
      topic: cleanTopic,
      pair: pair,
      count: 3,
      minLines: 2,
      native: native,
      target: target,
      cancelToken: cancelToken,
    );
    final examples = await _buildGrammarSentences(
      exampleLines.where((l) => !avoidKeys.contains(_normalizeSentenceKey(l))).toList(),
      pair,
      cancelToken: cancelToken,
    );
    final examplesOk = examples.length >= 2;
    steps.add(
      DrillGenerationStep(
        id: 'grammar-examples',
        label: 'Writing examples',
        ok: examplesOk,
        optional: true,
        detail: examplesOk ? '${examples.length} examples' : 'No usable examples',
      ),
    );
    onUpdate?.call(
      DrillStepUpdate(
        id: 'grammar-examples',
        label: 'Writing examples',
        state: examplesOk ? DrillGenStepState.ok : DrillGenStepState.skipped,
        detail: examplesOk ? '${examples.length} examples' : null,
      ),
    );

    // 4. Practice sentences — another small call with different vocabulary.
    final avoidBlock = avoidSentences.isEmpty
        ? ''
        : 'Do not reuse these sentences (write completely new lines):\n'
              '${avoidSentences.take(12).map((s) => '- $s').join('\n')}';
    final sentLines = <String>[];
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      final lines = await _grammarLines(
        promptId: PromptId.customDrillGrammarSentences,
        topic: cleanTopic,
        pair: pair,
        count: 6,
        minLines: 4,
        native: native,
        target: target,
        avoidBlock: avoidBlock,
        cancelToken: cancelToken,
      );
      for (final line in lines) {
        final key = _normalizeSentenceKey(line);
        if (avoidKeys.contains(key) || sentLines.contains(line)) continue;
        sentLines.add(line);
        if (sentLines.length >= 6) break;
      }
      if (sentLines.length >= 4) break;
    }
    onUpdate?.call(
      const DrillStepUpdate(
        id: 'grammar-sentences',
        label: 'Writing practice sentences',
        state: DrillGenStepState.running,
      ),
    );
    var sentences = await _buildGrammarSentences(sentLines, pair, cancelToken: cancelToken);
    if (sentences.length < 3) {
      final detail = 'The model did not return enough usable sentences';
      steps.add(
        DrillGenerationStep(
          id: 'grammar-sentences',
          label: 'Writing practice sentences',
          ok: false,
          detail: detail,
        ),
      );
      onUpdate?.call(
        DrillStepUpdate(
          id: 'grammar-sentences',
          label: 'Writing practice sentences',
          state: DrillGenStepState.failed,
          detail: detail,
        ),
      );
      throw DrillGenerationException(part: 'Grammar sentences', message: detail);
    }
    steps.add(
      DrillGenerationStep(
        id: 'grammar-sentences',
        label: 'Writing practice sentences',
        ok: true,
        detail: '${sentences.length} sentences',
      ),
    );
    onUpdate?.call(
      DrillStepUpdate(
        id: 'grammar-sentences',
        label: 'Writing practice sentences',
        state: DrillGenStepState.ok,
        detail: '${sentences.length} sentences',
      ),
    );

    // 5. Minimal-pair wrong variants — one more small tool over the sentences.
    final wrong = await _runGrammarWrongStep(
      topic: cleanTopic,
      pair: pair,
      sentences: sentences,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.add(wrong.step);
    sentences = wrong.sentences;

    final resource = DrillResource(
      mode: DrillMode.grammar,
      topic: cleanTopic,
      // Grammar lessons have no level selection; normal is a neutral default
      // for cache grouping and stored metadata only.
      level: DrillLevel.normal,
      targetLang: pair.target,
      nativeLang: pair.native_,
      source: DrillResourceSource.generated,
      words: const [],
      sentences: sentences,
      grammarIntro: DrillGrammarIntro(
        overview: introResult.overview,
        rules: rulesResult.rules,
        examples: examples.take(3).toList(),
      ),
      round: round,
    );
    return DrillGenerationOutcome(resource: resource, steps: steps);
  }

  Future<({String overview, DrillGenerationStep step})> _runGrammarOverviewStep({
    required String topic,
    required LanguagePair pair,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    const id = 'grammar-intro';
    const label = 'Explaining grammar';
    onUpdate?.call(
      const DrillStepUpdate(id: id, label: label, state: DrillGenStepState.running),
    );
    final system = _grammarPrompt(
      PromptId.customDrillGrammarIntro,
      topic: topic,
      pair: pair,
      count: 3,
    );
    String best = '';
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': 'Explain how this $topic works for ${LanguagePair.nameOf(pair.target)} using ${LanguagePair.nameOf(pair.native_)}.'},
          ],
          stream: false,
          temperature: 0.25,
          maxTokens: 260,
          cancelToken: cancelToken,
        );
        _logRawReply('DRILL-GRAMMAR-INTRO-RAW', raw);
        final parsed = _parseGrammarOverview(raw);
        if (parsed.length > best.length) best = parsed;
        if (best.length >= 60) break;
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        DebugLog.log('DRILL-GRAMMAR-INTRO', 'attempt=$attempt failed: $e');
      }
    }
    final ok = best.isNotEmpty;
    stepsUpdate(onUpdate, id, label, ok, detail: ok ? 'Overview ready' : 'No explanation');
    return (
      overview: best,
      step: DrillGenerationStep(
        id: id,
        label: label,
        ok: ok,
        detail: ok ? 'Overview ready' : 'No explanation',
      ),
    );
  }

  Future<({List<String> rules, DrillGenerationStep step})> _runGrammarRulesStep({
    required String topic,
    required LanguagePair pair,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    const id = 'grammar-rules';
    const label = 'Listing key patterns';
    onUpdate?.call(
      const DrillStepUpdate(id: id, label: label, state: DrillGenStepState.running),
    );
    final system = _grammarPrompt(
      PromptId.customDrillGrammarRules,
      topic: topic,
      pair: pair,
      count: 4,
    );
    var best = <String>[];
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': topic},
          ],
          stream: false,
          temperature: 0.25,
          maxTokens: 260,
          cancelToken: cancelToken,
        );
        _logRawReply('DRILL-GRAMMAR-RULES-RAW', raw);
        final parsed = _parseGrammarRules(raw);
        if (parsed.length > best.length) best = parsed;
        if (best.length >= 3) break;
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        DebugLog.log('DRILL-GRAMMAR-RULES', 'attempt=$attempt failed: $e');
      }
    }
    final ok = best.isNotEmpty;
    stepsUpdate(
      onUpdate,
      id,
      label,
      ok,
      optional: true,
      detail: ok ? '${best.length} rules' : 'No rules',
    );
    return (
      rules: best.take(4).toList(),
      step: DrillGenerationStep(
        id: id,
        label: label,
        ok: ok,
        optional: true,
        detail: ok ? '${best.length} rules' : 'No rules',
      ),
    );
  }

  /// Runs one grammar line-generation tool and parses plain target lines.
  Future<List<String>> _grammarLines({
    required PromptId promptId,
    required String topic,
    required LanguagePair pair,
    required String native,
    required String target,
    required int count,
    required int minLines,
    String avoidBlock = '',
    CancelToken? cancelToken,
  }) async {
    final system = _grammarPrompt(
      promptId,
      topic: topic,
      pair: pair,
      count: count,
      avoidBlock: avoidBlock,
      native: native,
      target: target,
    );
    var best = <String>[];
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': topic},
          ],
          stream: false,
          temperature: 0.3,
          maxTokens: 220 + count * 75,
          cancelToken: cancelToken,
        );
        _logRawReply('DRILL-${promptId.name.toUpperCase()}-RAW', raw);
        final parsed = _parseNaturalTargetLines(raw, pair: pair, dialogue: false);
        if (parsed.length > best.length) best = parsed;
        if (best.length >= minLines) break;
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        DebugLog.log('DRILL-GRAMMAR', '${promptId.name} attempt=$attempt failed: $e');
      }
    }
    return best.take(count).toList();
  }

  String _grammarPrompt(
    PromptId promptId, {
    required String topic,
    required LanguagePair pair,
    required int count,
    String avoidBlock = '',
    String? native,
    String? target,
  }) =>
      fillCustomDrillGrammarPrompt(
        _compose(promptId, pair),
        nativeLanguage: native ?? LanguagePair.nameOf(pair.native_),
        targetLanguage: target ?? LanguagePair.nameOf(pair.target),
        topic: topic,
        count: count,
        avoidBlock: avoidBlock,
      );

  /// Translates and tokenizes grammar lines with the shared small tools.
  Future<List<DrillSentence>> _buildGrammarSentences(
    List<String> lines,
    LanguagePair pair, {
    CancelToken? cancelToken,
  }) async {
    if (lines.isEmpty) return const [];
    final translations = await _translateLines(lines, pair, cancelToken: cancelToken);
    final tokens = await _tokenizeLines(lines, pair, cancelToken: cancelToken);
    final out = <DrillSentence>[];
    for (var i = 0; i < lines.length && i < tokens.length; i++) {
      if (tokens[i].length < 2 || i >= translations.length) continue;
      if (!_validPairText(lines[i], translations[i], pair.target, pair.native_)) {
        continue;
      }
      out.add(
        DrillSentence(
          target: lines[i],
          native: translations[i],
          tokens: tokens[i],
        ),
      );
    }
    return out;
  }

  Future<({List<DrillSentence> sentences, DrillGenerationStep step})>
  _runGrammarWrongStep({
    required String topic,
    required LanguagePair pair,
    required List<DrillSentence> sentences,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    const id = 'grammar-wrong';
    const label = 'Writing wrong forms';
    onUpdate?.call(
      const DrillStepUpdate(id: id, label: label, state: DrillGenStepState.running),
    );
    if (sentences.isEmpty) {
      return (
        sentences: sentences,
        step: const DrillGenerationStep(
          id: id,
          label: label,
          ok: true,
          optional: true,
          detail: 'using lesson choices',
        ),
      );
    }
    final system = _grammarPrompt(
      PromptId.customDrillGrammarWrong,
      topic: topic,
      pair: pair,
      count: 2,
    );
    final numbered = <String>[
      for (var i = 0; i < sentences.length; i++)
        '${i + 1}: ${sentences[i].target}',
    ].join('\n');
    final variants = <int, List<String>>{};
    for (var attempt = 0; attempt < min(2, maxAttempts); attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': numbered},
          ],
          stream: false,
          temperature: 0.35,
          maxTokens: 250 + sentences.length * 70,
          cancelToken: cancelToken,
        );
        _logRawReply('DRILL-GRAMMAR-WRONG-RAW', raw);
        final parsed = _parseNumberedAlternatives(raw, sentences.length);
        for (final entry in parsed.entries) {
          final cleaned = <String>[];
          for (final alt in entry.value) {
            final text = _cleanDistractorText(alt)
                .replaceAll(RegExp(r'^\d+\s*[:.)-]\s*'), '');
            if (text.isEmpty || !_isValidTargetLine(text, pair)) continue;
            if (_normalizeSentenceKey(text) ==
                _normalizeSentenceKey(sentences[entry.key].target)) continue;
            if (cleaned.any((c) => _normalizeSentenceKey(c) == _normalizeSentenceKey(text))) {
              continue;
            }
            cleaned.add(text);
            if (cleaned.length >= 2) break;
          }
          if (cleaned.isNotEmpty) variants[entry.key] = cleaned;
        }
        if (variants.length >= min(3, sentences.length)) break;
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        DebugLog.log('DRILL-GRAMMAR-WRONG', 'attempt=$attempt failed: $e');
      }
    }
    final updated = <DrillSentence>[
      for (var i = 0; i < sentences.length; i++)
        sentences[i].copyWith(targetDistractors: variants[i] ?? const []),
    ];
    final count = variants.values.fold<int>(0, (a, b) => a + b.length);
    final ok = variants.isNotEmpty;
    final detail = ok ? '$count wrong variants' : 'using lesson choices';
    stepsUpdate(onUpdate, id, label, ok, optional: true, detail: detail);
    return (
      sentences: updated,
      step: DrillGenerationStep(
        id: id,
        label: label,
        ok: ok,
        optional: true,
        detail: detail,
      ),
    );
  }

  String _parseGrammarOverview(String raw) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      final firstBreak = text.indexOf('\n');
      if (firstBreak > 0) text = text.substring(firstBreak + 1);
      final fence = text.lastIndexOf('```');
      if (fence >= 0) text = text.substring(0, fence);
    }
    final lines = <String>[];
    for (final rawLine in text.split('\n')) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;
      line = line.replaceFirst(RegExp(r'^#{1,6}\s*'), '');
      line = _stripBullet(line);
      line = _stripQuotes(line);
      if (line.isEmpty || _hasPlaceholderText(line)) continue;
      lines.add(line);
      if (lines.length >= 6) break;
    }
    final joined = lines.join('\n');
    return joined.length > 650 ? joined.substring(0, 650).trim() : joined;
  }

  List<String> _parseGrammarRules(String raw) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      final firstBreak = text.indexOf('\n');
      if (firstBreak > 0) text = text.substring(firstBreak + 1);
      final fence = text.lastIndexOf('```');
      if (fence >= 0) text = text.substring(0, fence);
    }
    final out = <String>[];
    for (final rawLine in text.split('\n')) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;
      line = line.replaceFirst(RegExp(r'^#{1,6}\s*'), '');
      line = _stripBullet(line);
      line = _stripQuotes(line);
      if (line.isEmpty || _hasPlaceholderText(line)) continue;
      // Drop a trailing "Rule 1" style label if a model adds one.
      if (line.length > 180) line = line.substring(0, 180).trim();
      if (out.contains(line)) continue;
      out.add(line);
      if (out.length >= 4) break;
    }
    return out;
  }

  void stepsUpdate(
    void Function(DrillStepUpdate update)? onUpdate,
    String id,
    String label,
    bool ok, {
    bool optional = false,
    String? detail,
  }) {
    onUpdate?.call(
      DrillStepUpdate(
        id: id,
        label: label,
        state: ok
            ? DrillGenStepState.ok
            : (optional ? DrillGenStepState.skipped : DrillGenStepState.failed),
        detail: detail,
      ),
    );
  }

  /// Used by "Learn from cards": words are already chosen, so the natural
  /// content is generated around those deck words using the new content-first
  /// flow (separate translate/tokenize/distractor tools), with the cards'
  /// saved sentences as extra hints.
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
    final contentTopic = cleanTopic.toLowerCase() == 'your cards'
        ? 'daily life'
        : cleanTopic;
    final wordHints = [
      for (final w in words)
        '${w.word} - ${w.meaning}'.trim(),
    ].where((line) => line.trim().isNotEmpty).join('\n');
    final sentenceResult = await _runSentenceStep(
      topic: contentTopic,
      level: level,
      pair: pair,
      contextSentences: contextSentences,
      words: wordHints,
      avoidSentences: const [],
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    final extras = await _runExtrasContent(
      topic: contentTopic,
      level: level,
      pair: pair,
      words: wordHints,
      avoidSentences: [for (final s in sentenceResult.sentences) s.target],
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    final conjResult = await _maybeRunConjugations(
      topic: contentTopic,
      level: level,
      pair: pair,
      words: words,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    final draft = DrillResource(
      topic: cleanTopic,
      level: level,
      targetLang: pair.target,
      nativeLang: pair.native_,
      source: DrillResourceSource.cards,
      words: words,
      sentences: sentenceResult.sentences,
      dialogues: extras.dialogues,
      stories: extras.stories,
      conjugations: conjResult?.items ?? const [],
    );
    final enriched = await _runDistractorStep(
      resource: draft,
      pair: pair,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    return DrillGenerationOutcome(
      resource: enriched.resource,
      steps: [
        DrillGenerationStep(
          id: 'words',
          label: 'Reading cards',
          ok: true,
          detail: '${words.length} words',
        ),
        sentenceResult.step,
        ...extras.steps,
        if (conjResult != null) conjResult.step,
        enriched.step,
      ],
    );
  }

  /// Deepen an existing topic. The lesson keeps about half of the previous
  /// lesson's sentences (so the reviewed words are really used) and generates
  /// fresh natural content for the rest; half the words are reviewed from the
  /// previous lesson and half are newly picked from the fresh content.
  @override
  Future<DrillGenerationOutcome> generateNextRound({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required List<DrillWord> previousWords,
    List<DrillSentence> previousSentences = const [],
    List<String> avoidWords = const [],
    List<String> avoidSentences = const [],
    required int round,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    final cleanTopic = topic.trim();
    final steps = <DrillGenerationStep>[];
    final targetWordCount = _wordCountFor(level);
    final targetSentenceCount = _sentenceCountFor(level);
    final oldCount = min(previousWords.length, targetWordCount ~/ 2);
    final newCount = max(0, targetWordCount - oldCount);

    final reusedSentences = _pickReusedSentences(
      previousSentences,
      max(1, targetSentenceCount ~/ 2),
    );
    final reusedKeys = {
      for (final s in reusedSentences) _normalizeSentenceKey(s.target),
    };
    final freshSentenceCount = max(
      1,
      targetSentenceCount - reusedSentences.length,
    );

    final sentenceResult = await _runSentenceStep(
      topic: cleanTopic,
      level: level,
      pair: pair,
      contextSentences: const [],
      lineCount: freshSentenceCount,
      minLines: min(2, freshSentenceCount),
      avoidSentences: [
        ...avoidSentences,
        for (final s in reusedSentences) s.target,
      ],
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.add(sentenceResult.step);

    final extras = await _runExtrasContent(
      topic: cleanTopic,
      level: level,
      pair: pair,
      avoidSentences: [
        ...avoidSentences,
        for (final s in reusedSentences) s.target,
        for (final s in sentenceResult.sentences) s.target,
      ],
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.addAll(extras.steps);

    final allSentences = [
      ...reusedSentences,
      ...sentenceResult.sentences.where(
        (s) => !reusedKeys.contains(_normalizeSentenceKey(s.target)),
      ),
    ];

    // Review words are preferred from the reused sentences so the learner
    // actually meets them in this lesson.
    final oldPool = [...previousWords]..shuffle(_random);
    final appearing = <DrillWord>[];
    final rest = <DrillWord>[];
    for (final w in oldPool) {
      if (_wordAppearsIn(w, allSentences)) {
        appearing.add(w);
      } else {
        rest.add(w);
      }
    }
    final oldMix = [...appearing, ...rest].take(oldCount).toList();

    final avoid = <String>{
      for (final w in avoidWords) w.trim(),
      for (final w in previousWords) w.word.trim(),
    }..removeWhere((w) => w.isEmpty);

    final freshContentLines = <String>[
      for (final s in sentenceResult.sentences) s.target,
      ...extras.targetLines,
    ];

    var newWords = <DrillWord>[];
    if (newCount > 0) {
      final wordResult = await _runWordStep(
        topic: cleanTopic,
        level: level,
        pair: pair,
        count: newCount,
        minWords: newCount,
        avoidWords: avoid.toList(),
        sourceLines: freshContentLines,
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
    final wordDetail =
        '${oldMix.length} review + ${newWords.length} new'
        '${reusedSentences.isEmpty ? '' : ' · ${reusedSentences.length} reused sentences'}';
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

    final conjResult = await _maybeRunConjugations(
      topic: cleanTopic,
      level: level,
      pair: pair,
      words: mixed,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    if (conjResult != null) steps.add(conjResult.step);

    final draft = DrillResource(
      topic: cleanTopic,
      level: level,
      targetLang: pair.target,
      nativeLang: pair.native_,
      source: DrillResourceSource.generated,
      words: mixed,
      sentences: allSentences,
      dialogues: extras.dialogues,
      stories: extras.stories,
      conjugations: conjResult?.items ?? const [],
      round: round,
    );
    final enriched = await _runDistractorStep(
      resource: draft,
      pair: pair,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.add(enriched.step);
    return DrillGenerationOutcome(resource: enriched.resource, steps: steps);
  }

  List<DrillSentence> _pickReusedSentences(
    List<DrillSentence> previous,
    int limit,
  ) {
    if (previous.isEmpty || limit <= 0) return const [];
    final pool = [...previous]..shuffle(_random);
    final out = <DrillSentence>[];
    final seen = <String>{};
    for (final s in pool) {
      if (s.target.trim().isEmpty) continue;
      final key = _normalizeSentenceKey(s.target);
      if (!seen.add(key)) continue;
      out.add(s);
      if (out.length >= limit) break;
    }
    return out;
  }

  bool _wordAppearsIn(DrillWord word, List<DrillSentence> sentences) {
    final needle = word.word.trim().toLowerCase();
    if (needle.isEmpty) return false;
    for (final s in sentences) {
      if (s.target.toLowerCase().contains(needle)) return true;
      for (final t in s.tokens) {
        if (t.trim().toLowerCase() == needle) return true;
      }
    }
    return false;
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

      final targetWordCount = _wordCountFor(level);
      final targetSentenceCount = _sentenceCountFor(level);
      final previousWords = lessons.isEmpty
          ? <DrillWord>[]
          : lessons.last.words;
      final previousSentences = lessons.isEmpty
          ? const <DrillSentence>[]
          : lessons.last.sentences;
      final reusedSentences = _pickReusedSentences(
        previousSentences,
        max(1, targetSentenceCount ~/ 2),
      );
      final reusedSentenceKeys = {
        for (final s in reusedSentences) _normalizeSentenceKey(s.target),
      };
      final freshSentenceCount = max(
        1,
        targetSentenceCount - reusedSentences.length,
      );
      final oldPool = [...previousWords]..shuffle(_random);
      final appearingWords = <DrillWord>[];
      final restWords = <DrillWord>[];
      for (final w in oldPool) {
        if (_wordAppearsIn(w, reusedSentences)) {
          appearingWords.add(w);
        } else {
          restWords.add(w);
        }
      }
      final reused = [...appearingWords, ...restWords]
          .take(min(previousWords.length, targetWordCount ~/ 2))
          .toList();
      final newCount = targetWordCount - reused.length;
      final avoidLower = {for (final w in allUsedWords) w.trim().toLowerCase()};

      final avoidSentences = <String>[];
      for (final l in lessons) {
        for (final s in l.sentences) {
          avoidSentences.add(s.target);
        }
        for (final d in l.dialogues) {
          for (final line in d.lines) {
            avoidSentences.add(line.target);
          }
        }
        for (final st in l.stories) {
          for (final line in st.lines) {
            avoidSentences.add(line.target);
          }
        }
      }

      final sentenceResult = await _runSentenceStep(
        topic: subtopic,
        level: level,
        pair: pair,
        contextSentences: const [],
        lineCount: freshSentenceCount,
        minLines: min(2, freshSentenceCount),
        avoidSentences: [
          ...avoidSentences,
          for (final s in reusedSentences) s.target,
        ],
        onUpdate: lessonUpdate,
        cancelToken: cancelToken,
      );
      final extras = await _runExtrasContent(
        topic: subtopic,
        level: level,
        pair: pair,
        avoidSentences: [
          ...avoidSentences,
          for (final s in reusedSentences) s.target,
          ...sentenceResult.sentences.map((s) => s.target),
        ],
        onUpdate: lessonUpdate,
        cancelToken: cancelToken,
      );
      final allSentences = [
        ...reusedSentences,
        ...sentenceResult.sentences.where(
          (s) => !reusedSentenceKeys.contains(_normalizeSentenceKey(s.target)),
        ),
      ];
      final contentLines = <String>[
        for (final s in sentenceResult.sentences) s.target,
        ...extras.targetLines,
      ];

      var newWords = <DrillWord>[];
      if (newCount > 0) {
        try {
          final wordResult = await _runWordStep(
            topic: subtopic,
            level: level,
            pair: pair,
            count: newCount,
            minWords: 1,
            avoidWords: allUsedWords.toList(),
            sourceLines: contentLines,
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
          if (reused.length + newWords.length >= targetWordCount) break;
          if (usedKeys.add(w.word.trim().toLowerCase())) reused.add(w);
        }
      }
      final mixed = [...reused, ...newWords];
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
      final conjResult = await _maybeRunConjugations(
        topic: subtopic,
        level: level,
        pair: pair,
        words: mixed,
        onUpdate: lessonUpdate,
        cancelToken: cancelToken,
      );
      final draft = DrillResource(
        topic: subtopic,
        level: level,
        targetLang: pair.target,
        nativeLang: pair.native_,
        source: DrillResourceSource.generated,
        words: mixed,
        sentences: allSentences,
        dialogues: extras.dialogues,
        stories: extras.stories,
        conjugations: conjResult?.items ?? const [],
        courseId: courseId,
        round: lessonNumber,
      );
      final enriched = await _runDistractorStep(
        resource: draft,
        pair: pair,
        onUpdate: lessonUpdate,
        cancelToken: cancelToken,
      );
      lessons.add(enriched.resource);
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
      steps.add(
        DrillGenerationStep(
          id: 'lesson-$lessonNumber-distractors',
          label: 'Lesson $lessonNumber · Creating tricky choices',
          ok: enriched.step.ok,
          detail: enriched.step.detail,
          optional: true,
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

  Future<({List<DrillConjugation> items, DrillGenerationStep step})?>
  _maybeRunConjugations({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required List<DrillWord> words,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    final verbs = words
        .where(
          (w) =>
              w.pos == 'verb' &&
              w.word.trim().isNotEmpty &&
              !w.word.contains(' '),
        )
        .take(4)
        .toList();
    if (verbs.isEmpty) return null;
    return _runConjugationStep(
      topic: topic,
      level: level,
      pair: pair,
      verbs: verbs,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
  }

  String _contentPrompt({
    required PromptId promptId,
    required LanguagePair pair,
    required String topic,
    required DrillLevel level,
    required int count,
    String words = '',
    List<String> contextSentences = const [],
    List<String> avoidSentences = const [],
  }) {
    final native = LanguagePair.nameOf(pair.native_);
    final target = LanguagePair.nameOf(pair.target);
    switch (promptId) {
      case PromptId.customDrillSentence:
        return fillCustomDrillSentencePrompt(
          _compose(promptId, pair),
          nativeLanguage: native,
          targetLanguage: target,
          targetCode: pair.target,
          nativeCode: pair.native_,
          topic: topic,
          level: _levelName(level),
          levelRules: _levelRules(level, pair),
          words: words,
          count: count,
          contextSentences: contextSentences,
          avoidSentences: avoidSentences,
        );
      case PromptId.customDrillDialogue:
        return fillCustomDrillDialoguePrompt(
          _compose(promptId, pair),
          nativeLanguage: native,
          targetLanguage: target,
          targetCode: pair.target,
          nativeCode: pair.native_,
          topic: topic,
          level: _levelName(level),
          levelRules: _levelRules(level, pair),
          words: words,
          count: count,
          avoidSentences: avoidSentences,
        );
      case PromptId.customDrillStory:
        return fillCustomDrillStoryPrompt(
          _compose(promptId, pair),
          nativeLanguage: native,
          targetLanguage: target,
          targetCode: pair.target,
          nativeCode: pair.native_,
          topic: topic,
          level: _levelName(level),
          levelRules: _levelRules(level, pair),
          words: words,
          count: count,
          avoidSentences: avoidSentences,
        );
      default:
        return _compose(promptId, pair);
    }
  }

  Future<List<String>> _generateNaturalLines({
    required PromptId promptId,
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required int count,
    required int minLines,
    required bool dialogue,
    String words = '',
    List<String> contextSentences = const [],
    List<String> avoidSentences = const [],
    CancelToken? cancelToken,
  }) async {
    final avoidKeys = {
      for (final s in avoidSentences)
        if (s.trim().isNotEmpty) _normalizeSentenceKey(s),
    };
    var best = <String>[];
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final system = _contentPrompt(
          promptId: promptId,
          pair: pair,
          topic: topic,
          level: level,
          count: count,
          words: words,
          contextSentences: contextSentences,
          avoidSentences: avoidSentences,
        );
        final baseTemp = promptId == PromptId.customDrillSentence ? 0.3 : 0.4;
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': topic},
          ],
          stream: false,
          temperature: level == DrillLevel.beginner ? 0.25 : baseTemp,
          maxTokens: _contentMaxTokens(level, count),
          cancelToken: cancelToken,
        );
        _logRawReply('DRILL-${promptId.name.toUpperCase()}-RAW', raw);
        final parsed = _parseNaturalTargetLines(
              raw,
              pair: pair,
              dialogue: dialogue,
            )
            .where((line) => !avoidKeys.contains(_normalizeSentenceKey(line)))
            .toList();
        DebugLog.log(
          'DRILL-CONTENT',
          '${promptId.name} attempt=$attempt lines=${parsed.length}',
        );
        if (parsed.length > best.length) best = parsed;
        if (best.length >= minLines) break;
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        DebugLog.log(
          'DRILL-CONTENT',
          '${promptId.name} attempt=$attempt failed: $e',
        );
      }
    }
    return best.take(count).toList();
  }

  List<String> _parseNaturalTargetLines(
    String raw, {
    required LanguagePair pair,
    required bool dialogue,
  }) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      final firstBreak = text.indexOf('\n');
      if (firstBreak > 0) text = text.substring(firstBreak + 1);
      final fence = text.lastIndexOf('```');
      if (fence >= 0) text = text.substring(0, fence);
      text = text.trim();
    }
    final out = <String>[];
    for (final rawLine in text.split('\n')) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;
      line = line.replaceFirst(RegExp(r'^(?:[-*•]|\d+[.)])\s+'), '');
      if (dialogue) {
        line = line.replaceFirst(
          RegExp(r'^[A-Za-zА-Яа-яЁё][A-Za-zА-Яа-яЁё0-9 ]{0,12}\s*[:：]\s*'),
          '',
        );
      } else {
        line = line.replaceFirst(RegExp(r'^[A-Za-z]\s*[:：]\s*'), '');
      }
      line = _stripQuotes(line.trim());
      if (pair.target.trim().toLowerCase() == 'ja') {
        line = line.replaceAll(RegExp(r'\s+'), '');
      }
      if (line.isEmpty) continue;
      if (line.startsWith('(') || line.startsWith('（')) continue;
      if (line.contains('|||') || line.contains('|')) continue;
      if (_hasPlaceholderText(line)) continue;
      if (!_isValidTargetLine(line, pair)) continue;
      if (out.contains(line)) continue;
      out.add(line);
    }
    return out;
  }

  bool _isValidTargetLine(String line, LanguagePair pair) {
    if (line.trim().isEmpty || line.length > 220) return false;
    final tl = pair.target.trim().toLowerCase();
    if (tl == 'ja') {
      if (!containsJapanese(line)) return false;
      if (RegExp(r'[A-Za-z]').hasMatch(line)) return false;
      return true;
    }
    if (containsJapanese(line)) return false;
    if (!_hasScript(line, tl)) return false;
    return true;
  }

  Future<List<String>> _translateLines(
    List<String> lines,
    LanguagePair pair, {
    CancelToken? cancelToken,
  }) async {
    if (lines.isEmpty) return const [];
    final system = _compose(PromptId.customDrillTranslate, pair);
    final user = lines.join('\n');
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': user},
          ],
          stream: false,
          temperature: 0.1,
          maxTokens: 300 + lines.length * 60,
          cancelToken: cancelToken,
        );
        _logRawReply('DRILL-TRANSLATE-RAW', raw);
        final parsed = _parseTranslationLines(
          raw,
          targets: lines,
          pair: pair,
        );
        if (parsed != null) return parsed;
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        DebugLog.log('DRILL-TRANSLATE', 'attempt=$attempt failed: $e');
      }
    }
    // Fallback: translate one line at a time.
    final out = <String>[];
    for (final line in lines) {
      var translated = '';
      for (var attempt = 0; attempt < maxAttempts; attempt++) {
        _throwIfCancelled(cancelToken);
        try {
          final raw = await client.chatCompletion(
            messages: [
              {'role': 'system', 'content': system},
              {'role': 'user', 'content': line},
            ],
            stream: false,
            temperature: 0.1,
            maxTokens: 180,
            cancelToken: cancelToken,
          );
          final parsed = _parseTranslationLines(
            raw,
            targets: [line],
            pair: pair,
          );
          if (parsed != null) {
            translated = parsed.single;
            break;
          }
        } on LlmCancelledException {
          rethrow;
        } catch (e) {
          DebugLog.log('DRILL-TRANSLATE-1', 'attempt=$attempt failed: $e');
        }
      }
      out.add(translated.isEmpty ? line : translated);
    }
    return out;
  }

  List<String>? _parseTranslationLines(
    String raw, {
    required List<String> targets,
    required LanguagePair pair,
  }) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      final firstBreak = text.indexOf('\n');
      if (firstBreak > 0) text = text.substring(firstBreak + 1);
      final fence = text.lastIndexOf('```');
      if (fence >= 0) text = text.substring(0, fence);
      text = text.trim();
    }
    final lines = <String>[];
    for (final rawLine in text.split('\n')) {
      var line = _stripBullet(rawLine.trim());
      if (line.isEmpty) continue;
      line = _stripQuotes(line.trim());
      lines.add(line);
    }
    if (lines.length != targets.length) return null;
    for (var i = 0; i < targets.length; i++) {
      if (lines[i].isEmpty) return null;
      if (!_validPairText(
        targets[i],
        lines[i],
        pair.target,
        pair.native_,
      )) {
        return null;
      }
    }
    return lines;
  }

  Future<List<List<String>>> _tokenizeLines(
    List<String> lines,
    LanguagePair pair, {
    CancelToken? cancelToken,
  }) async {
    if (lines.isEmpty) return const [];
    if (pair.target.trim().toLowerCase() != 'ja') {
      return [for (final line in lines) _splitTargetTokens(line, pair.target)];
    }
    final system = _compose(PromptId.customDrillTokenize, pair);
    final user = lines.join('\n');
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': user},
          ],
          stream: false,
          temperature: 0.1,
          maxTokens: 300 + lines.length * 90,
          cancelToken: cancelToken,
        );
        _logRawReply('DRILL-TOKENIZE-RAW', raw);
        final parsed = _parseTokenizedLines(raw, targets: lines);
        if (parsed != null) return parsed;
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        DebugLog.log('DRILL-TOKENIZE', 'attempt=$attempt failed: $e');
      }
    }
    final out = <List<String>>[];
    for (final line in lines) {
      var tokens = <String>[];
      for (var attempt = 0; attempt < maxAttempts; attempt++) {
        _throwIfCancelled(cancelToken);
        try {
          final raw = await client.chatCompletion(
            messages: [
              {'role': 'system', 'content': system},
              {'role': 'user', 'content': line},
            ],
            stream: false,
            temperature: 0.1,
            maxTokens: 220,
            cancelToken: cancelToken,
          );
          final parsed = _parseTokenizedLines(raw, targets: [line]);
          if (parsed != null) {
            tokens = parsed.single;
            break;
          }
        } on LlmCancelledException {
          rethrow;
        } catch (e) {
          DebugLog.log('DRILL-TOKENIZE-1', 'attempt=$attempt failed: $e');
        }
      }
      if (tokens.isEmpty) tokens = _splitTargetTokens(line, pair.target);
      out.add(tokens);
    }
    return out;
  }

  List<List<String>>? _parseTokenizedLines(
    String raw, {
    required List<String> targets,
  }) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      final firstBreak = text.indexOf('\n');
      if (firstBreak > 0) text = text.substring(firstBreak + 1);
      final fence = text.lastIndexOf('```');
      if (fence >= 0) text = text.substring(0, fence);
      text = text.trim();
    }
    final rawLines = text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (rawLines.length != targets.length) return null;
    final out = <List<String>>[];
    for (var i = 0; i < rawLines.length; i++) {
      var line = rawLines[i].replaceFirst(RegExp(r'^[A-Za-z]\s*[:：]\s*'), '');
      final tokens = line
          .split(RegExp(r'\s*[/／]\s*'))
          .map((t) => t.trim().replaceAll(RegExp(r'\s+'), ''))
          .where((t) => t.isNotEmpty)
          .toList();
      if (tokens.isEmpty || tokens.length < 2) return null;
      final joined = tokens.join();
      final expected = targets[i].replaceAll(RegExp(r'\s+'), '');
      if (joined != expected) return null;
      out.add(tokens);
    }
    return out;
  }

  Future<({List<DrillWord> words})> _runWordStep({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required int count,
    required int minWords,
    required List<String> sourceLines,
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
    final userMessage = sourceLines.isEmpty ? topic : sourceLines.join('\n');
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
          level: _levelName(level),
          levelRules: _levelRules(level, pair),
          count: count + 1,
          avoidWords: avoidWords,
        );
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': userMessage},
          ],
          stream: false,
          temperature: 0.1,
          maxTokens: 800,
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
                      !_meaningIsTopic(w.meaning, topic) &&
                      !(w.pos == 'verb' && w.word.trim().contains(' ')) &&
                      !_isConjugatedJaWord(w, pair.target),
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
    required List<String> contextSentences,
    String words = '',
    int? lineCount,
    int? minLines,
    List<String> avoidSentences = const [],
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    final wanted = (lineCount ?? _sentenceCountFor(level)).clamp(1, 10);
    const id = _sentenceStep;
    const label = 'Writing sentences';
    onUpdate?.call(
      const DrillStepUpdate(
        id: id,
        label: label,
        state: DrillGenStepState.running,
      ),
    );
    var bestSentences = <DrillSentence>[];
    String? sentenceError;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final lines = await _generateNaturalLines(
          promptId: PromptId.customDrillSentence,
          topic: topic,
          level: level,
          pair: pair,
          count: wanted,
          minLines: minLines ?? wanted,
          dialogue: false,
          words: words,
          contextSentences: contextSentences,
          avoidSentences: avoidSentences,
          cancelToken: cancelToken,
        );
        if (lines.isEmpty) {
          sentenceError = 'No usable sentences in the reply';
          continue;
        }
        final translations = await _translateLines(
          lines,
          pair,
          cancelToken: cancelToken,
        );
        final tokens = await _tokenizeLines(
          lines,
          pair,
          cancelToken: cancelToken,
        );
        final built = <DrillSentence>[];
        for (var i = 0; i < lines.length && i < tokens.length; i++) {
          if (tokens[i].length < 2) continue;
          if (i >= translations.length) continue;
          if (!_validPairText(
            lines[i],
            translations[i],
            pair.target,
            pair.native_,
          )) {
            continue;
          }
          built.add(
            DrillSentence(
              target: lines[i],
              native: translations[i],
              tokens: tokens[i],
            ),
          );
        }
        if (built.length > bestSentences.length) bestSentences = built;
        if (bestSentences.length >= min(wanted, minLines ?? min(2, wanted))) {
          break;
        }
        sentenceError = 'Only ${built.length} usable sentence(s)';
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        sentenceError = _shortError(e);
        DebugLog.log('DRILL-SENTENCES', 'attempt=$attempt failed: $e');
      }
    }
    final sentences = bestSentences.take(wanted).toList();
    if (sentences.isEmpty) {
      final detail =
          sentenceError ?? 'The model did not return usable sentences';
      onUpdate?.call(
        DrillStepUpdate(
          id: id,
          label: label,
          state: DrillGenStepState.failed,
          detail: detail,
        ),
      );
      return (
        sentences: sentences,
        step: DrillGenerationStep(
          id: id,
          label: label,
          ok: false,
          detail: detail,
        ),
      );
    }
    onUpdate?.call(
      DrillStepUpdate(
        id: id,
        label: label,
        state: DrillGenStepState.ok,
        detail: '${sentences.length} sentences',
      ),
    );
    return (
      sentences: sentences,
      step: DrillGenerationStep(
        id: id,
        label: label,
        ok: true,
        detail: '${sentences.length} sentences',
      ),
    );
  }

  Future<
    ({
      List<DrillDialogue> dialogues,
      List<DrillStory> stories,
      List<DrillGenerationStep> steps,
      List<String> targetLines,
    })
  >
  _runExtrasContent({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required List<String> avoidSentences,
    String words = '',
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    final extrasTopic = topic.trim().toLowerCase() == 'your cards'
        ? 'daily life'
        : topic;
    final steps = <DrillGenerationStep>[];
    final dialogues = <DrillDialogue>[];
    final stories = <DrillStory>[];
    final targetLines = <String>[];
    final avoid = <String>[];
    // Absolute-beginner dialogue/story stay much more natural without the
    // practice sentences listed as "do not reuse" examples (the small model
    // copies them or writes awkward avoidance lines). Repeating a simple
    // phrase across sections is fine at this level.
    if (level != DrillLevel.beginner) {
      for (final s in avoidSentences) {
        final cleaned = s.trim();
        if (cleaned.isNotEmpty && !avoid.contains(cleaned)) avoid.add(cleaned);
      }
    }
    final dialogueResult = await _runDialogueStep(
      topic: extrasTopic,
      level: level,
      pair: pair,
      avoidSentences: avoid,
      words: words,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    if (dialogueResult.dialogue != null) {
      dialogues.add(dialogueResult.dialogue!);
      for (final l in dialogueResult.dialogue!.lines) {
        targetLines.add(l.target);
      }
    }
    steps.add(dialogueResult.step);
    final storyResult = await _runStoryStep(
      topic: extrasTopic,
      level: level,
      pair: pair,
      avoidSentences: [...avoid, ...targetLines],
      words: words,
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    if (storyResult.story != null) {
      stories.add(storyResult.story!);
      for (final l in storyResult.story!.lines) {
        targetLines.add(l.target);
      }
    }
    steps.add(storyResult.step);
    return (
      dialogues: dialogues,
      stories: stories,
      steps: steps,
      targetLines: targetLines,
    );
  }

  Future<({DrillDialogue? dialogue, DrillGenerationStep step})>
  _runDialogueStep({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required List<String> avoidSentences,
    String words = '',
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
    final wantedLines = level.dialogueLines;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final lines = await _generateNaturalLines(
          promptId: PromptId.customDrillDialogue,
          topic: topic,
          level: level,
          pair: pair,
          count: wantedLines,
          minLines: wantedLines,
          dialogue: true,
          words: words,
          avoidSentences: avoidSentences,
          cancelToken: cancelToken,
        );
        if (lines.isEmpty) {
          error = 'No usable dialogue in the reply';
          continue;
        }
        final translations = await _translateLines(
          lines,
          pair,
          cancelToken: cancelToken,
        );
        final tokens = await _tokenizeLines(
          lines,
          pair,
          cancelToken: cancelToken,
        );
        final built = <DrillSentence>[];
        for (var i = 0; i < lines.length && i < tokens.length; i++) {
          if (tokens[i].isEmpty) continue;
          if (i >= translations.length) continue;
          if (!_validPairText(
            lines[i],
            translations[i],
            pair.target,
            pair.native_,
          )) {
            continue;
          }
          built.add(
            DrillSentence(
              target: lines[i],
              native: translations[i],
              tokens: tokens[i],
              speaker: built.length.isEven ? 'A' : 'B',
            ),
          );
        }
        if (built.length >= 2) {
          best = DrillDialogue(lines: built.take(wantedLines).toList());
          break;
        }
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
    required List<String> avoidSentences,
    String words = '',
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
    final wantedLines = level.storyLines;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _throwIfCancelled(cancelToken);
      try {
        final lines = await _generateNaturalLines(
          promptId: PromptId.customDrillStory,
          topic: topic,
          level: level,
          pair: pair,
          count: wantedLines,
          minLines: wantedLines,
          dialogue: false,
          words: words,
          avoidSentences: avoidSentences,
          cancelToken: cancelToken,
        );
        if (lines.isEmpty) {
          error = 'No usable story in the reply';
          continue;
        }
        final translations = await _translateLines(
          lines,
          pair,
          cancelToken: cancelToken,
        );
        final tokens = await _tokenizeLines(
          lines,
          pair,
          cancelToken: cancelToken,
        );
        final built = <DrillSentence>[];
        for (var i = 0; i < lines.length && i < tokens.length; i++) {
          if (tokens[i].isEmpty) continue;
          if (i >= translations.length) continue;
          if (!_validPairText(
            lines[i],
            translations[i],
            pair.target,
            pair.native_,
          )) {
            continue;
          }
          built.add(
            DrillSentence(
              target: lines[i],
              native: translations[i],
              tokens: tokens[i],
            ),
          );
        }
        if (built.length >= 2) {
          best = DrillStory(lines: built.take(wantedLines).toList());
          break;
        }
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

  Future<({DrillResource resource, DrillGenerationStep step})>
  _runDistractorStep({
    required DrillResource resource,
    required LanguagePair pair,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    const id = 'distractors';
    const label = 'Creating tricky choices';
    onUpdate?.call(
      const DrillStepUpdate(
        id: id,
        label: label,
        state: DrillGenStepState.running,
      ),
    );

    final sentences = <String, DrillSentence>{};
    void addSentence(DrillSentence s) {
      final key = _normalizeSentenceKey(s.target);
      if (key.isEmpty) return;
      sentences.putIfAbsent(key, () => s);
    }

    for (final s in resource.sentences) {
      addSentence(s);
    }
    for (final d in resource.dialogues) {
      for (final l in d.lines) {
        addSentence(l);
      }
    }
    for (final st in resource.stories) {
      for (final l in st.lines) {
        addSentence(l);
      }
    }

    final needSentenceNative = sentences.values
        .where((s) => s.nativeDistractors.isEmpty)
        .toList();
    final needSentenceTarget = sentences.values
        .where((s) => s.targetDistractors.isEmpty)
        .toList();
    final needWordMeanings = resource.words
        .where((w) => w.meaningDistractors.isEmpty)
        .toList();
    final needWordTargets = resource.words
        .where((w) => w.targetDistractors.isEmpty)
        .toList();

    var added = 0;
    if (needSentenceNative.isNotEmpty ||
        needSentenceTarget.isNotEmpty ||
        needWordMeanings.isNotEmpty ||
        needWordTargets.isNotEmpty) {
      try {
        final nativeSentences = needSentenceNative.isEmpty
            ? <String, List<String>>{}
            : await _generateDistractorMap(
                items: [
                  for (final s in needSentenceNative)
                    _DistractorItem(
                      key: _normalizeSentenceKey(s.target),
                      target: s.target,
                      native: s.native,
                    ),
                ],
                promptId: PromptId.customDrillWrongNative,
                pair: pair,
                wrongTargetSide: false,
                batchSize: 4,
                cancelToken: cancelToken,
              );
        final targetSentences = needSentenceTarget.isEmpty
            ? <String, List<String>>{}
            : await _generateDistractorMap(
                items: [
                  for (final s in needSentenceTarget)
                    _DistractorItem(
                      key: _normalizeSentenceKey(s.target),
                      target: s.target,
                      native: s.native,
                    ),
                ],
                promptId: PromptId.customDrillWrongTarget,
                pair: pair,
                wrongTargetSide: true,
                batchSize: 4,
                cancelToken: cancelToken,
              );
        final wordMeanings = needWordMeanings.isEmpty
            ? <String, List<String>>{}
            : await _generateDistractorMap(
                items: [
                  for (final w in needWordMeanings)
                    _DistractorItem(
                      key: w.word.trim().toLowerCase(),
                      target: w.word,
                      native: w.meaning,
                      pos: w.pos,
                    ),
                ],
                promptId: PromptId.customDrillWrongWordMeanings,
                pair: pair,
                wrongTargetSide: false,
                batchSize: 6,
                cancelToken: cancelToken,
              );
        final wordTargets = needWordTargets.isEmpty
            ? <String, List<String>>{}
            : await _generateDistractorMap(
                items: [
                  for (final w in needWordTargets)
                    _DistractorItem(
                      key: w.word.trim().toLowerCase(),
                      target: w.word,
                      native: w.meaning,
                      pos: w.pos,
                    ),
                ],
                promptId: PromptId.customDrillWrongWords,
                pair: pair,
                wrongTargetSide: true,
                batchSize: 6,
                cancelToken: cancelToken,
              );
        added =
            nativeSentences.values.expand((e) => e).length +
            targetSentences.values.expand((e) => e).length +
            wordMeanings.values.expand((e) => e).length +
            wordTargets.values.expand((e) => e).length;
        var merged = _mergeDistractors(
          resource,
          sentenceNative: nativeSentences,
          sentenceTarget: targetSentences,
          wordMeanings: wordMeanings,
          wordTargets: wordTargets,
        );
        final detail = _distractorDetail(merged);
        onUpdate?.call(
          DrillStepUpdate(
            id: id,
            label: label,
            state: DrillGenStepState.ok,
            detail: detail,
          ),
        );
        return (
          resource: merged,
          step: DrillGenerationStep(
            id: id,
            label: label,
            ok: true,
            detail: detail,
            optional: true,
          ),
        );
      } on LlmCancelledException {
        rethrow;
      } catch (e) {
        DebugLog.log('DRILL-DISTRACTORS', 'failed: $e');
      }
    }
    final detail = added > 0
        ? '$added tricky choices'
        : 'using lesson choices';
    onUpdate?.call(
      DrillStepUpdate(
        id: id,
        label: label,
        state: DrillGenStepState.ok,
        detail: detail,
      ),
    );
    return (
      resource: resource,
      step: DrillGenerationStep(
        id: id,
        label: label,
        ok: true,
        detail: detail,
        optional: true,
      ),
    );
  }

  String _distractorDetail(DrillResource resource) {
    var count = 0;
    for (final s in resource.sentences) {
      count += s.nativeDistractors.length + s.targetDistractors.length;
    }
    for (final d in resource.dialogues) {
      for (final l in d.lines) {
        count += l.nativeDistractors.length + l.targetDistractors.length;
      }
    }
    for (final st in resource.stories) {
      for (final l in st.lines) {
        count += l.nativeDistractors.length + l.targetDistractors.length;
      }
    }
    for (final w in resource.words) {
      count += w.meaningDistractors.length + w.targetDistractors.length;
    }
    return count > 0 ? '$count tricky choices' : 'using lesson choices';
  }

  Future<Map<String, List<String>>> _generateDistractorMap({
    required List<_DistractorItem> items,
    required PromptId promptId,
    required LanguagePair pair,
    required bool wrongTargetSide,
    required int batchSize,
    CancelToken? cancelToken,
  }) async {
    final out = <String, List<String>>{};
    if (items.isEmpty) return out;
    final system = _compose(promptId, pair);
    for (var start = 0; start < items.length; start += batchSize) {
      final batch = items.sublist(
        start,
        min(start + batchSize, items.length),
      );
      final user = [
        for (var i = 0; i < batch.length; i++)
          '${i + 1}. ${batch[i].target} ||| ${batch[i].native}'
              '${batch[i].pos.trim().isEmpty ? '' : ' (${batch[i].pos.trim()})'}',
      ].join('\n');
      var best = <int, List<String>>{};
      for (var attempt = 0; attempt < min(maxAttempts, 2); attempt++) {
        _throwIfCancelled(cancelToken);
        try {
          final raw = await client.chatCompletion(
            messages: [
              {'role': 'system', 'content': system},
              {'role': 'user', 'content': user},
            ],
            stream: false,
            temperature: 0.35,
            maxTokens: 160 + batch.length * 120,
            cancelToken: cancelToken,
          );
          _logRawReply(
            wrongTargetSide ? 'DRILL-WRONG-TARGET' : 'DRILL-WRONG-NATIVE',
            raw,
          );
          final parsed = _parseNumberedAlternatives(raw, batch.length);
          final validated = <int, List<String>>{};
          for (var i = 0; i < batch.length; i++) {
            final item = batch[i];
            final seen = <String>{};
            final kept = <String>[];
            for (final rawAlt in parsed[i] ?? const <String>[]) {
              // Models sometimes add "target ||| meaning" or "a || b"
              // explanations; keep only the valid answer piece.
              final pieces = rawAlt
                  .split(RegExp(r'\|\|\||\|\||\|'))
                  .map(_cleanDistractorText)
                  .where((piece) => piece.isNotEmpty)
                  .toList();
              String? accepted;
              for (final alt in pieces) {
                if (alt.length > 240) continue;
                if (_hasPlaceholderText(alt)) continue;
                final lower = alt.toLowerCase();
                if (seen.contains(lower)) continue;
                if (wrongTargetSide) {
                  if (lower == item.target.trim().toLowerCase()) continue;
                  if (!_validPairText(
                    alt,
                    item.native,
                    pair.target,
                    pair.native_,
                  )) {
                    continue;
                  }
                } else {
                  if (lower == item.native.trim().toLowerCase()) continue;
                  if (!_validPairText(
                    item.target,
                    alt,
                    pair.target,
                    pair.native_,
                  )) {
                    continue;
                  }
                }
                accepted = alt;
                break;
              }
              if (accepted == null) continue;
              seen.add(accepted.toLowerCase());
              kept.add(accepted);
              if (kept.length >= 4) break;
            }
            if (kept.isNotEmpty) validated[i] = kept;
          }
          if (validated.values.expand((e) => e).length >
              best.values.expand((e) => e).length) {
            best = validated;
          }
          if (validated.length >= batch.length) break;
        } on LlmCancelledException {
          rethrow;
        } catch (e) {
          DebugLog.log(
            'DRILL-DISTRACTORS',
            '${promptId.name} attempt=$attempt failed: $e',
          );
        }
      }
      for (var i = 0; i < batch.length; i++) {
        final kept = best[i];
        if (kept != null && kept.isNotEmpty) {
          out[batch[i].key] = kept;
        }
      }
    }
    return out;
  }

  Map<int, List<String>> _parseNumberedAlternatives(String raw, int count) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      final firstBreak = text.indexOf('\n');
      if (firstBreak > 0) text = text.substring(firstBreak + 1);
      final fence = text.lastIndexOf('```');
      if (fence >= 0) text = text.substring(0, fence);
      text = text.trim();
    }
    final numbered = RegExp(
      r'^\s*(?:[-*•]\s*)?\(?(\d+)\)?\s*[:.)\-–]\s*(.+)$',
    );
    final byNumber = <int, List<String>>{};
    final unnumbered = <String>[];
    for (final rawLine in text.split('\n')) {
      var line = rawLine.trim();
      if (line.isEmpty || line.startsWith('```')) continue;
      final match = numbered.firstMatch(line);
      if (match != null) {
        final idx = int.tryParse(match.group(1)!) ?? -1;
        final alt = match.group(2)!.trim();
        if (idx >= 1 && idx <= count && alt.isNotEmpty) {
          byNumber.putIfAbsent(idx - 1, () => []).add(alt);
          continue;
        }
      }
      final cleaned = _stripBullet(line);
      if (cleaned.isNotEmpty) unnumbered.add(cleaned);
    }
    if (byNumber.isNotEmpty) return byNumber;
    // Some small models omit the numbering; group two lines per item.
    final out = <int, List<String>>{};
    if (unnumbered.length >= count) {
      final per = max(1, unnumbered.length ~/ count);
      for (var i = 0; i < count; i++) {
        final start = i * per;
        final end = i == count - 1 ? unnumbered.length : start + per;
        if (start >= unnumbered.length) break;
        out[i] = unnumbered.sublist(start, min(end, unnumbered.length));
      }
    }
    return out;
  }

  String _cleanDistractorText(String raw) {
    var text = _stripBullet(raw.trim());
    text = _stripQuotes(text);
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return text;
  }

  DrillResource _mergeDistractors(
    DrillResource resource, {
    required Map<String, List<String>> sentenceNative,
    required Map<String, List<String>> sentenceTarget,
    required Map<String, List<String>> wordMeanings,
    required Map<String, List<String>> wordTargets,
  }) {
    List<String> mergeList(
      List<String> existing,
      List<String>? added,
      String correct,
    ) {
      final out = <String>[];
      final seen = <String>{correct.trim().toLowerCase()};
      void add(String raw) {
        final value = _cleanDistractorText(raw);
        if (value.isEmpty) return;
        final key = value.toLowerCase();
        if (!seen.add(key)) return;
        out.add(value);
      }

      for (final item in existing) {
        add(item);
      }
      if (added != null) {
        for (final item in added) {
          add(item);
        }
      }
      return out.length > 4 ? out.sublist(0, 4) : out;
    }

    DrillSentence applySentence(DrillSentence sentence) {
      final key = _normalizeSentenceKey(sentence.target);
      final native = mergeList(
        sentence.nativeDistractors,
        sentenceNative[key],
        sentence.native,
      );
      final target = mergeList(
        sentence.targetDistractors,
        sentenceTarget[key],
        sentence.target,
      );
      if (native.length == sentence.nativeDistractors.length &&
          target.length == sentence.targetDistractors.length) {
        return sentence;
      }
      return sentence.copyWith(
        nativeDistractors: native,
        targetDistractors: target,
      );
    }

    DrillWord applyWord(DrillWord word) {
      final key = word.word.trim().toLowerCase();
      final meanings = mergeList(
        word.meaningDistractors,
        wordMeanings[key],
        word.meaning,
      );
      final targets = mergeList(
        word.targetDistractors,
        wordTargets[key],
        word.word,
      );
      if (meanings.length == word.meaningDistractors.length &&
          targets.length == word.targetDistractors.length) {
        return word;
      }
      return word.copyWith(
        meaningDistractors: meanings,
        targetDistractors: targets,
      );
    }

    return resource.copyWith(
      words: [for (final w in resource.words) applyWord(w)],
      sentences: [for (final s in resource.sentences) applySentence(s)],
      dialogues: [
        for (final d in resource.dialogues)
          DrillDialogue(
            lines: [for (final l in d.lines) applySentence(l)],
          ),
      ],
      stories: [
        for (final st in resource.stories)
          DrillStory(
            lines: [for (final l in st.lines) applySentence(l)],
          ),
      ],
    );
  }

  bool _isConjugatedJaWord(DrillWord word, String targetLang) {
    if (targetLang.trim().toLowerCase() != 'ja') return false;
    final w = word.word.trim();
    if (w.isEmpty) return true;
    // Reject polite/conjugated forms and question phrases; vocabulary must be
    // dictionary headwords, not forms copied from the lesson lines.
    return RegExp(r'(ですか|ますか|でした|ました|ません|です|ます)$').hasMatch(w);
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

/// Parses the word tool's reply. Tolerant of fences, surrounding prose,
/// object-shaped items, extra reading fields and simple pipe-separated lines;
/// invalid/duplicate entries (including romaji/reading used as the meaning)
/// are dropped.
bool _meaningIsTopic(String meaning, String topic) {
  final m = meaning.trim().toLowerCase();
  final t = topic.trim().toLowerCase();
  if (m.isEmpty || t.isEmpty) return false;
  return m == t || m == '$t (noun)' || m == '$t (verb)';
}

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
        } else if (jaTarget &&
            _isLatinOnlyText(fields[1]) &&
            _isLatinOnlyText(fields[2])) {
          // A model that omitted the POS sometimes writes
          // `word | romaji | translation`; keep the translation as meaning.
          add(fields[0], fields[2], 'other');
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

bool _isLatinOnlyText(String text) {
  final t = text.trim();
  if (t.isEmpty) return false;
  if (containsJapanese(t)) return false;
  return RegExp(r'^[A-Za-z\u00C0-\u024F\s.,/;:!?\-]+$').hasMatch(t);
}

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
