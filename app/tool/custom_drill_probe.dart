// Prompt-evaluation probe for the CustomDrill content tools.
//
// Runs the EXACT production generator (two chained tools: word list →
// sentences) against the local model and reports whether both steps parsed
// cleanly, plus the generated counts and timing. Use it before changing the
// prompts in `custom_drill_prompts.dart`, just like the other prompt probes.
//
//   dart run tool/custom_drill_probe.dart --model gemma-4-e2b
//   dart run tool/custom_drill_probe.dart --url http://127.0.0.1:19090/v1
//   dart run tool/custom_drill_probe.dart --topics sport,food,anime --runs 2
library;

import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_generator.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_resource.dart';

Future<void> main(List<String> args) async {
  String? url;
  var modelId = 'gemma-4-e2b';
  var runs = 1;
  var topics = <String>['sport', 'food', 'travel'];
  var level = DrillLevel.normal;
  var targetLang = 'ja';
  var nativeLang = 'en';
  var cardsMode = false;
  var nextRoundMode = false;
  var courseMode = false;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--url':
        if (i + 1 >= args.length) _usage();
        url = args[++i];
      case '--model':
        if (i + 1 >= args.length) _usage();
        modelId = args[++i];
      case '--runs':
        if (i + 1 >= args.length) _usage();
        runs = int.tryParse(args[++i]) ?? 1;
      case '--topics':
        if (i + 1 >= args.length) _usage();
        topics = args[++i]
            .split(',')
            .map((t) => t.trim())
            .where((t) => t.isNotEmpty)
            .toList();
      case '--level':
        if (i + 1 >= args.length) _usage();
        level = DrillLevel.fromId(args[++i]);
      case '--target':
        if (i + 1 >= args.length) _usage();
        targetLang = args[++i];
      case '--native':
        if (i + 1 >= args.length) _usage();
        nativeLang = args[++i];
      case '--cards':
        cardsMode = true;
      case '--next-round':
        nextRoundMode = true;
      case '--course':
        courseMode = true;
      default:
        _usage();
    }
  }

  LocalLlmService? service;
  var baseUrl = url;
  if (baseUrl == null) {
    final model = LocalModelCatalog.byId(modelId);
    if (model == null) {
      stderr.writeln('Unknown model id "$modelId".');
      exit(2);
    }
    final modelPath = LocalModelCatalog.locate(model);
    if (modelPath == null) {
      stderr.writeln('Model not found: ${model.fileName}');
      exit(2);
    }
    service = LocalLlmService(runtime: LlamaRuntimeLocator());
    baseUrl = await service.start(
      modelPath: modelPath,
      gpuLayers: 0,
      contextSize: 4096,
    );
  }
  final client = LlmClient(baseUrl: baseUrl, streaming: false);
  final generator = LlmDrillGenerator(client: client);
  final pair = LanguagePair(target: targetLang, native_: nativeLang);
  var clean = 0;
  var total = 0;
  try {
    if (nextRoundMode) {
      const previous = <DrillWord>[
        DrillWord(word: '主人公', meaning: 'protagonist', pos: 'noun'),
        DrillWord(word: '作画', meaning: 'animation drawing', pos: 'noun'),
        DrillWord(word: '考察', meaning: 'analysis', pos: 'noun'),
        DrillWord(word: '声優', meaning: 'voice actor', pos: 'noun'),
        DrillWord(word: '最新話', meaning: 'latest episode', pos: 'noun'),
        DrillWord(word: '感動する', meaning: 'to be moved', pos: 'verb'),
      ];
      final sw = Stopwatch()..start();
      final outcome = await generator.generateNextRound(
        topic: 'anime',
        level: level,
        pair: pair,
        previousWords: previous,
        avoidWords: const ['主人公', '作画', '考察', '声優', '最新話', '感動する'],
        avoidSentences: const ['最新話の作画が特に綺麗でした。'],
        round: 2,
      );
      final ok = outcome.allOk;
      if (ok) clean++;
      total++;
      stdout.writeln(
        '${ok ? "PASS" : "PARTIAL"} next-round words=${outcome.resource.words.length} '
        'sentences=${outcome.resource.sentences.length} ${sw.elapsedMilliseconds}ms '
        'steps=${outcome.steps.map((s) => "${s.id}:${s.ok ? "ok" : "FAIL"}").join(", ")}',
      );
      stdout.writeln(
        '   words: ${outcome.resource.words.map((w) => "${w.word}=${w.meaning}").join(", ")}',
      );
      for (final s in outcome.resource.sentences) {
        stdout.writeln('   s: ${s.tokens.join(" / ")} ||| ${s.native}');
      }
      _printExtras(outcome.resource);
      await service?.stop();
      stdout.writeln('SUMMARY clean=$clean/$total');
      if (clean < total) exitCode = 1;
      return;
    }
    if (courseMode) {
      for (final topic in topics) {
        final sw = Stopwatch()..start();
        final outcome = await generator.generateCourse(
          topic: topic,
          level: level,
          pair: pair,
          courseId: 'probe_${topic.toLowerCase()}',
        );
        stdout.writeln(
          '${outcome.allOk ? "PASS" : "PARTIAL"} course="$topic" '
          '${sw.elapsedMilliseconds}ms steps=${outcome.steps.map((s) => '${s.id}:${s.ok ? "ok" : "FAIL"}').join(", ")}',
        );
        stdout.writeln(
          '   subtopics: ${outcome.course.lessonTopics.join(" | ")}',
        );
        for (var i = 0; i < outcome.lessons.length; i++) {
          final lesson = outcome.lessons[i];
          final overlap = i == 0
              ? <String>{}
              : lesson.words
                    .map((w) => w.word)
                    .toSet()
                    .intersection(
                      outcome.lessons[i - 1].words.map((w) => w.word).toSet(),
                    );
          stdout.writeln(
            '   L${i + 1} "${lesson.topic}": ${lesson.words.map((w) => w.word).join(", ")} '
            '(from prev: ${overlap.join(", ")})',
          );
        }
      }
      await service?.stop();
      return;
    }
    if (cardsMode) {
      const cardWords = <DrillWord>[
        DrillWord(word: '水', meaning: 'water', pos: 'noun'),
        DrillWord(word: 'パン', meaning: 'bread', pos: 'noun'),
        DrillWord(word: '食べる', meaning: 'to eat', pos: 'verb'),
        DrillWord(word: '飲む', meaning: 'to drink', pos: 'verb'),
        DrillWord(word: '朝', meaning: 'morning', pos: 'noun'),
        DrillWord(word: '家', meaning: 'home', pos: 'noun'),
      ];
      final sw = Stopwatch()..start();
      final outcome = await generator.generateFromWords(
        topic: 'Your cards',
        level: level,
        pair: pair,
        words: cardWords,
        contextSentences: const ['私は水を飲みます。', '朝ごはんはパンです。'],
      );
      final ok = outcome.allOk;
      if (ok) clean++;
      total++;
      stdout.writeln(
        '${ok ? "PASS" : "PARTIAL"} cards words=${outcome.resource.words.length} '
        'sentences=${outcome.resource.sentences.length} ${sw.elapsedMilliseconds}ms '
        'steps=${outcome.steps.map((s) => "${s.id}:${s.ok ? "ok" : "FAIL"}").join(", ")}',
      );
      for (final s in outcome.resource.sentences) {
        stdout.writeln('   s: ${s.tokens.join(" / ")} ||| ${s.native}');
      }
      _printExtras(outcome.resource);
      await service?.stop();
      stdout.writeln('SUMMARY clean=$clean/$total');
      if (clean < total) exitCode = 1;
      return;
    }
    for (final topic in topics) {
      for (var run = 0; run < runs; run++) {
        total++;
        final sw = Stopwatch()..start();
        try {
          final outcome = await generator.generate(
            topic: topic,
            level: level,
            pair: pair,
          );
          final ok = outcome.allOk;
          if (ok) clean++;
          final steps = outcome.steps
              .map((s) => '${s.id}:${s.ok ? "ok" : "FAIL"}(${s.detail ?? ""})')
              .join(', ');
          stdout.writeln(
            '${ok ? "PASS" : "PARTIAL"} topic="$topic" words=${outcome.resource.words.length} '
            'sentences=${outcome.resource.sentences.length} ${sw.elapsedMilliseconds}ms '
            '[$steps]',
          );
          stdout.writeln(
            '   words: ${outcome.resource.words.map((w) => "${w.word}=${w.meaning}").join(", ")}',
          );
          for (final s in outcome.resource.sentences) {
            stdout.writeln('   s: ${s.tokens.join(" / ")} ||| ${s.native}');
          }
          _printExtras(outcome.resource);
        } catch (e) {
          stdout.writeln('FAIL topic="$topic" ${sw.elapsedMilliseconds}ms $e');
        }
      }
    }
  } finally {
    await service?.stop();
  }
  stdout.writeln('SUMMARY clean=$clean/$total');
  if (clean < total) exitCode = 1;
}

void _printExtras(DrillResource r) {
  for (final d in r.dialogues) {
    for (final l in d.lines) {
      stdout.writeln(
        '   d ${l.speaker}: ${l.tokens.join(" / ")} ||| ${l.native}',
      );
    }
  }
  for (final st in r.stories) {
    for (final l in st.lines) {
      stdout.writeln('   story: ${l.tokens.join(" / ")} ||| ${l.native}');
    }
  }
  for (final c in r.conjugations) {
    stdout.writeln('   conj: ${c.word} → ${c.form} (${c.label})');
  }
}

void _usage() {
  stderr.writeln(
    'Usage: dart run tool/custom_drill_probe.dart '
    '[--model gemma-4-e2b] [--url http://127.0.0.1:PORT/v1] '
    '[--topics sport,food,travel] [--runs 1] [--level easy|normal|advanced] '
    '[--target ja --native en] [--cards] [--next-round] [--course]',
  );
  exit(2);
}
