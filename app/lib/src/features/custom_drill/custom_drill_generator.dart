// CustomDrill resource generation tools.
//
// The small local model is deliberately not asked to build the whole resource
// in one shot. Each tool owns one small prompt and one small output shape:
//   1. word list  → JSON array of [target word, native meaning, part of speech]
//   2. sentences  → one line per sentence: token / token / ... ||| native
// The generator validates each part on its own, retries only the failed part,
// and returns clear per-step status so the UI can show which part failed.
library;

import 'dart:async';
import 'dart:convert';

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
}

class LlmDrillGenerator implements DrillGenerator {
  LlmDrillGenerator({
    required this.client,
    this.wordCount = 6,
    this.sentenceCount = 4,
    this.maxAttempts = 3,
  });

  final LlmClient client;
  final int wordCount;
  final int sentenceCount;
  final int maxAttempts;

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
    onUpdate?.call(
      const DrillStepUpdate(
        id: _wordStep,
        label: 'Finding words',
        state: DrillGenStepState.running,
      ),
    );
    var words = <DrillWord>[];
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
          topic: cleanTopic,
          level: level.id,
          count: wordCount,
        );
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': cleanTopic},
          ],
          stream: false,
          temperature: 0.2,
          maxTokens: 600,
          cancelToken: cancelToken,
        );
        final parsed = parseCustomDrillWords(raw, targetLang: pair.target);
        DebugLog.log('DRILL-WORDS', 'attempt=$attempt parsed=${parsed.length}');
        if (parsed.length > words.length) words = parsed;
        if (words.length >= 4) break;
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
    if (words.length < 4) {
      final detail = wordError ?? 'The model did not return usable words';
      onUpdate?.call(
        DrillStepUpdate(
          id: _wordStep,
          label: 'Finding words',
          state: DrillGenStepState.failed,
          detail: detail,
        ),
      );
      throw DrillGenerationException(part: 'words', message: detail);
    }
    final selectedWords = words.take(8).toList();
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
    final sentenceStep = await _runSentenceStep(
      topic: cleanTopic,
      level: level,
      pair: pair,
      words: selectedWords,
      contextSentences: const [],
      onUpdate: onUpdate,
      cancelToken: cancelToken,
    );
    steps.add(sentenceStep);

    final resource = DrillResource(
      topic: cleanTopic,
      level: level,
      targetLang: pair.target,
      nativeLang: pair.native_,
      source: DrillResourceSource.generated,
      words: selectedWords,
      sentences: _lastSentences,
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
    final sentenceStep = await _runSentenceStep(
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
      sentences: _lastSentences,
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
        sentenceStep,
      ],
    );
  }

  /// Result of the most recent [_runSentenceStep] call (avoids returning a
  /// record with a list on an interface). Sequential by design: the app runs
  /// one generation at a time.
  List<DrillSentence> _lastSentences = const [];

  Future<DrillGenerationStep> _runSentenceStep({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    required List<DrillWord> words,
    required List<String> contextSentences,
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
        );
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': topic},
          ],
          stream: false,
          temperature: 0.3,
          maxTokens: 700,
          cancelToken: cancelToken,
        );
        final parsed = parseCustomDrillSentences(raw, targetLang: pair.target);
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
    _lastSentences = sentences;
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
      return DrillGenerationStep(
        id: _sentenceStep,
        label: 'Writing sentences',
        ok: false,
        detail: detail,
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
    return DrillGenerationStep(
      id: _sentenceStep,
      label: 'Writing sentences',
      ok: true,
      detail: '${sentences.length} sentences',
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

/// Parses the word tool's reply. Tolerant of fences, surrounding prose,
/// object-shaped items, extra reading fields and simple pipe-separated lines;
/// invalid/duplicate entries are dropped.
List<DrillWord> parseCustomDrillWords(
  String raw, {
  required String targetLang,
}) {
  final out = <DrillWord>[];
  final seen = <String>{};

  void add(
    Object? rawWord,
    Object? rawMeaning,
    Object? rawPos, [
    Object? rawReading,
  ]) {
    var word = _stripQuotes(_cleanCell(rawWord?.toString()));
    final meaning = _stripQuotes(_cleanCell(rawMeaning?.toString()));
    if (word.isEmpty || meaning.isEmpty) return;
    if (word.length > 60 || meaning.length > 200) return;
    if (word.toLowerCase() == meaning.toLowerCase()) return;
    if (targetLang.trim().toLowerCase() == 'ja') {
      if (!containsJapanese(word)) return;
      if (RegExp(r'[A-Za-z]').hasMatch(word)) return;
    }
    final key = word.toLowerCase();
    if (!seen.add(key)) return;
    out.add(
      DrillWord(
        word: word,
        meaning: meaning,
        pos: normalizeDrillPos(rawPos),
        reading: _stripQuotes(_cleanCell(rawReading?.toString())),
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
        if (item is List && item.length >= 3) {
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
