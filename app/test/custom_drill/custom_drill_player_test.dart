import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_engine.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_player.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_resource.dart';

DrillResource _resource() => const DrillResource(
  topic: 'test',
  level: DrillLevel.easy,
  targetLang: 'ja',
  nativeLang: 'en',
  source: DrillResourceSource.premade,
  words: [
    DrillWord(word: '水', meaning: 'water', pos: 'noun'),
    DrillWord(word: '火', meaning: 'fire', pos: 'noun'),
  ],
  sentences: [],
);

Future<void> _pumpPlayer(
  WidgetTester tester,
  List<DrillExercise> exercises, {
  VoidCallback? onExit,
  Random? random,
}) async {
  final session = DrillSession(resource: _resource(), exercises: exercises);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CustomDrillPlayer(
          session: session,
          onExit: onExit ?? () {},
          random: random,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('word order: tap tokens, check, green feedback, finish', (
    tester,
  ) async {
    var exited = 0;
    const exercise = WordOrderExercise(
      tokens: ['私', 'は', '水', 'を', '飲みます', '。'],
      bank: ['水', 'を', '私', '。', '飲みます', 'は'],
      native: 'I drink water.',
      target: '私は水を飲みます。',
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [exercise], onExit: () => exited++);
    expect(find.text('Translate this sentence'), findsOneWidget);
    expect(find.text('I drink water.'), findsOneWidget);

    // Tap bank tokens in the correct order: 私, は, 水, を, 飲みます, 。
    final order = [2, 5, 0, 1, 4, 3];
    for (final bankIndex in order) {
      await tester.tap(find.byKey(ValueKey('word-bank-$bankIndex')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('custom-drill-check')));
    await tester.pumpAndSettle();

    expect(find.text('Correct!'), findsOneWidget);
    expect(find.text('Continue'), findsNothing);
    expect(find.text('Finish'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('custom-drill-continue')));
    await tester.pumpAndSettle();
    expect(find.text('Lesson complete!'), findsOneWidget);
    expect(find.text('1 / 1 correct'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('custom-drill-back')));
    await tester.pump();
    expect(exited, 1);
  });

  testWidgets('word order wrong answer shows red feedback and correction', (
    tester,
  ) async {
    const exercise = WordOrderExercise(
      tokens: ['私', 'は', '水', 'を', '飲みます', '。'],
      bank: ['水', 'を', '私', '。', '飲みます', 'は'],
      native: 'I drink water.',
      target: '私は水を飲みます。',
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [exercise]);
    await tester.tap(find.byKey(const ValueKey('word-bank-2')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('word-bank-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('custom-drill-check')));
    await tester.pumpAndSettle();
    expect(find.text('Not quite'), findsOneWidget);
    expect(find.text('私は水を飲みます。'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('custom-drill-continue')));
    await tester.pumpAndSettle();
    expect(find.text('0 / 1 correct'), findsOneWidget);
  });

  testWidgets('multiple choice correct and wrong paths', (tester) async {
    const exercise = MultipleChoiceExercise(
      prompt: '水',
      options: ['fire', 'water', 'bread'],
      correctIndex: 1,
    );
    await _pumpPlayer(tester, [exercise]);
    expect(find.text('What does this word mean?'), findsOneWidget);
    expect(find.text('水'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('mc-option-0')));
    await tester.pumpAndSettle();
    expect(find.text('Not quite'), findsOneWidget);
    expect(find.text('water'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('custom-drill-continue')));
    await tester.pumpAndSettle();
    expect(find.text('0 / 1 correct'), findsOneWidget);
  });

  testWidgets('multiple choice correct answer gives correct feedback', (
    tester,
  ) async {
    const exercise = MultipleChoiceExercise(
      prompt: '水',
      options: ['fire', 'water', 'bread'],
      correctIndex: 1,
    );
    await _pumpPlayer(tester, [exercise]);
    await tester.tap(find.byKey(const ValueKey('mc-option-1')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
  });

  testWidgets('cloze fills the blank and checks the chosen word', (
    tester,
  ) async {
    const exercise = ClozeExercise(
      tokens: ['私', 'は', '水', 'を', '飲みます', '。'],
      blankIndex: 2,
      answer: '水',
      options: ['パン', '水', '火'],
      correctIndex: 1,
      native: 'I drink water.',
      target: '私は水を飲みます。',
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [exercise]);
    expect(find.text('Fill in the blank'), findsOneWidget);
    expect(find.text('____'), findsOneWidget);
    expect(find.text('I drink water.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('cloze-option-0')));
    await tester.pumpAndSettle();
    expect(find.text('Not quite'), findsOneWidget);
    expect(find.text('Answer: 水'), findsOneWidget);
  });

  testWidgets('cloze correct answer shows correct feedback', (tester) async {
    const exercise = ClozeExercise(
      tokens: ['私', 'は', '水', 'を', '飲みます', '。'],
      blankIndex: 2,
      answer: '水',
      options: ['パン', '水', '火'],
      correctIndex: 1,
      native: 'I drink water.',
      target: '私は水を飲みます。',
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [exercise]);
    await tester.tap(find.byKey(const ValueKey('cloze-option-1')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    expect(find.text('水'), findsWidgets);
  });

  testWidgets('match pairs turns matched tiles green and finishes', (
    tester,
  ) async {
    const exercise = MatchPairsExercise(
      pairs: [
        DrillWord(word: '水', meaning: 'water', pos: 'noun'),
        DrillWord(word: '火', meaning: 'fire', pos: 'noun'),
      ],
    );
    await _pumpPlayer(tester, [exercise], random: Random(1));
    expect(find.text('Match the pairs'), findsOneWidget);
    expect(find.text('水'), findsOneWidget);
    expect(find.text('water'), findsOneWidget);

    await tester.tap(find.text('水'));
    await tester.pump();
    await tester.tap(find.text('water'));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsNothing);

    await tester.tap(find.text('火'));
    await tester.pump();
    await tester.tap(find.text('fire'));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
  });

  testWidgets('match pairs wrong pair flashes red then recovers', (
    tester,
  ) async {
    const exercise = MatchPairsExercise(
      pairs: [
        DrillWord(word: '水', meaning: 'water', pos: 'noun'),
        DrillWord(word: '火', meaning: 'fire', pos: 'noun'),
      ],
    );
    await _pumpPlayer(tester, [exercise], random: Random(1));
    await tester.tap(find.text('水'));
    await tester.pump();
    await tester.tap(find.text('fire'));
    await tester.pump();
    expect(find.text('Not quite'), findsNothing);
    expect(find.text('Correct!'), findsNothing);
    await tester.pump(const Duration(milliseconds: 500));

    // The failed selection cleared, so the correct pair can still be matched.
    await tester.tap(find.text('水'));
    await tester.pump();
    await tester.tap(find.text('water'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('火'));
    await tester.pump();
    await tester.tap(find.text('fire'));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
  });

  testWidgets('practice again resets the finished lesson', (tester) async {
    const exercise = MultipleChoiceExercise(
      prompt: '水',
      options: ['fire', 'water'],
      correctIndex: 1,
    );
    await _pumpPlayer(tester, [exercise]);
    await tester.tap(find.byKey(const ValueKey('mc-option-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('custom-drill-continue')));
    await tester.pumpAndSettle();
    expect(find.text('Lesson complete!'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('custom-drill-again')));
    await tester.pumpAndSettle();
    expect(find.text('What does this word mean?'), findsOneWidget);
    expect(find.text('Lesson complete!'), findsNothing);
  });
}
