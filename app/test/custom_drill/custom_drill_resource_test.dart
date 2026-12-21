import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_engine.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_resource.dart';

void main() {
  test('premade sheet parses and its tokens match its sentences', () {
    final raw = File('assets/custom_drill/premade/daily_life.json')
        .readAsStringSync();
    final resource = DrillResource.tryParse(jsonDecode(raw));
    expect(resource, isNotNull);
    expect(resource!.topic, 'Everyday life');
    expect(resource.source, DrillResourceSource.premade);
    expect(resource.targetLang, 'ja');
    expect(resource.nativeLang, 'en');
    expect(resource.words.length, 12);
    expect(resource.sentences.length, 8);
    for (final sentence in resource.sentences) {
      expect(
        joinDrillTokens(sentence.tokens, 'ja'),
        sentence.target,
        reason: 'tokens should join to the target sentence',
      );
      expect(sentence.native, isNotEmpty);
    }
    expect(resource.topicWordsFor(resource.sentences.first), isNotEmpty);
  });

  test('resource JSON round-trips and keeps optional fields', () {
    const resource = DrillResource(
      topic: 'sport',
      level: DrillLevel.normal,
      targetLang: 'ja',
      nativeLang: 'en',
      source: DrillResourceSource.generated,
      words: [
        DrillWord(word: '水', meaning: 'water', pos: 'noun', reading: 'みず'),
        DrillWord(word: '走る', meaning: 'to run', pos: 'verb'),
      ],
      sentences: [
        DrillSentence(
          target: '水を飲みます。',
          native: 'I drink water.',
          tokens: ['水', 'を', '飲みます', '。'],
        ),
      ],
    );
    final parsed = DrillResource.tryParse(
      jsonDecode(jsonEncode(resource.toJson())),
    );
    expect(parsed, isNotNull);
    expect(parsed!.topic, 'sport');
    expect(parsed.level, DrillLevel.normal);
    expect(parsed.source, DrillResourceSource.generated);
    expect(parsed.words.length, 2);
    expect(parsed.words.first.reading, 'みず');
    expect(parsed.sentences.single.native, 'I drink water.');
  });

  test('malformed resources are rejected cleanly', () {
    expect(DrillResource.tryParse(null), isNull);
    expect(DrillResource.tryParse(<String, dynamic>{}), isNull);
    expect(
      DrillResource.tryParse({
        'topic': 'x',
        'targetLang': 'ja',
        'nativeLang': 'en',
        'words': [],
      }),
      isNull,
    );
  });

  test('joinDrillTokens handles Japanese and spaced languages', () {
    expect(joinDrillTokens(['私', 'は', '水', '。'], 'ja'), '私は水。');
    expect(
      joinDrillTokens(['I', 'drink', 'water', '.'], 'en'),
      'I drink water.',
    );
    expect(
      joinDrillTokens(['Hello', ',', 'world', '!'], 'es'),
      'Hello, world!',
    );
  });

  test('normalizeDrillPos maps loose labels', () {
    expect(normalizeDrillPos('noun phrase'), 'noun');
    expect(normalizeDrillPos('adverb'), 'adverb');
    expect(normalizeDrillPos('adjective (keiyoushi)'), 'adjective');
    expect(normalizeDrillPos('ichidan verb'), 'verb');
    expect(normalizeDrillPos('expression'), 'expression');
    expect(normalizeDrillPos(''), 'other');
  });

  test(
    'buildDrillSession builds all core exercise kinds from the premade sheet',
    () {
      final resource = DrillResource.tryParse(
        jsonDecode(
          File('assets/custom_drill/premade/daily_life.json')
              .readAsStringSync(),
        ),
      )!;
      final session = buildDrillSession(resource, random: Random(7));
      expect(session.exercises.length, 12);
      final kinds = session.exercises.map((e) => e.kind).toList();
      expect(kinds.where((k) => k == DrillKind.matchPairs).length, 2);
      expect(kinds.where((k) => k == DrillKind.multipleChoice).length, 4);
      expect(kinds.where((k) => k == DrillKind.wordOrder).length, 3);
      expect(kinds.where((k) => k == DrillKind.cloze).length, 3);

      for (final exercise in session.exercises) {
        switch (exercise) {
          case MatchPairsExercise e:
            expect(e.pairs.length, inInclusiveRange(2, 4));
          case WordOrderExercise e:
            expect(e.tokens, isNotEmpty);
            expect(e.bank.toList()..sort(), e.tokens.toList()..sort());
            expect(e.bank, isNot(equals(e.tokens)));
            expect(e.target, joinDrillTokens(e.tokens, 'ja'));
            expect(e.native, isNotEmpty);
          case MultipleChoiceExercise e:
            expect(e.options.length, inInclusiveRange(2, 4));
            expect(e.options.toSet().length, e.options.length);
            expect(e.correctIndex, inInclusiveRange(0, e.options.length - 1));
            expect(e.prompt, isNotEmpty);
          case ClozeExercise e:
            expect(e.tokens[e.blankIndex], e.answer);
            expect(e.options[e.correctIndex], e.answer);
            expect(e.options.length, inInclusiveRange(2, 4));
            expect(e.options.toSet().length, e.options.length);
            expect(e.target, joinDrillTokens(e.tokens, 'ja'));
            expect(e.native, isNotEmpty);
        }
      }
    },
  );

  test('word-only resource still yields word drills', () {
    const resource = DrillResource(
      topic: 'numbers',
      level: DrillLevel.easy,
      targetLang: 'ja',
      nativeLang: 'en',
      source: DrillResourceSource.generated,
      words: [
        DrillWord(word: '一', meaning: 'one', pos: 'noun'),
        DrillWord(word: '二', meaning: 'two', pos: 'noun'),
        DrillWord(word: '三', meaning: 'three', pos: 'noun'),
        DrillWord(word: '四', meaning: 'four', pos: 'noun'),
      ],
      sentences: [],
    );
    final session = buildDrillSession(resource, random: Random(3));
    expect(session.exercises, isNotEmpty);
    expect(
      session.exercises.every(
        (e) =>
            e.kind == DrillKind.matchPairs ||
            e.kind == DrillKind.multipleChoice,
      ),
      isTrue,
    );
    expect(
      session.exercises.where((e) => e.kind == DrillKind.wordOrder),
      isEmpty,
    );
  });
}
