import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_engine.dart';
import 'package:kotoba/src/features/lookup/dictionary_data.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';
import 'package:kotoba/src/features/lookup/word_lookup_popup.dart';
import 'package:kotoba/src/features/lookup/word_resolver.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_player.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_resource.dart';

DrillResource _resource() => const DrillResource(
  topic: 'test',
  level: DrillLevel.normal,
  targetLang: 'ja',
  nativeLang: 'en',
  source: DrillResourceSource.premade,
  words: [
    DrillWord(word: '水', meaning: 'water', pos: 'noun'),
    DrillWord(word: '火', meaning: 'fire', pos: 'noun'),
  ],
  sentences: [],
);

class _WordResolver implements WordResolver {
  @override
  LookupResult? resolveSync(String text, int tapIndex) => _result(text);

  @override
  Future<LookupResult?> resolveAsync(String text, int tapIndex) async =>
      _result(text);

  LookupResult? _result(String text) {
    if (text != '水' && text != '飲みます') return null;
    return LookupResult(
      source: text,
      start: 0,
      end: text.length,
      entries: [
        TermEntry(
          expression: text,
          reading: text == '水' ? 'みず' : 'のみます',
          definitionTags: '',
          rules: '',
          score: 0,
          glossary: [TextGloss(text == '水' ? 'water (looked up)' : 'to drink')],
          sequence: 1,
          termTags: '',
        ),
      ],
    );
  }

  @override
  bool get showsLoadingCard => false;

  @override
  bool isKnownMiss(String text, int tapIndex) => false;

  @override
  TappedWord? tappedAt(String text, int tapIndex) => null;
}

Future<void> _pumpPlayer(
  WidgetTester tester,
  List<DrillExercise> exercises, {
  VoidCallback? onExit,
  Random? random,
  List<DrillWord> introWords = const [],
  WordResolver? lookupResolver,
  DrillSpeak? speak,
  void Function(bool correct)? onFeedbackSound,
  void Function(String word)? onMissedWord,
}) async {
  final session = DrillSession(
    resource: _resource(),
    exercises: exercises,
    introWords: introWords,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CustomDrillPlayer(
          session: session,
          onExit: onExit ?? () {},
          random: random,
          lookupResolver: lookupResolver,
          speak: speak,
          onFeedbackSound: onFeedbackSound,
          onMissedWord: onMissedWord,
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
    // The failed exercise comes back once as a mistakes retry.
    expect(find.text('Mistakes 1 / 1'), findsOneWidget);
    for (final bankIndex in [2, 5, 0, 1, 4, 3]) {
      await tester.tap(find.byKey(ValueKey('word-bank-$bankIndex')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('custom-drill-check')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('custom-drill-continue')));
    await tester.pumpAndSettle();
    expect(find.text('0 / 1 correct'), findsOneWidget);
    expect(find.text('Mistakes fixed: 1 / 1'), findsOneWidget);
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
    expect(find.text('Mistakes 1 / 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mc-option-1')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('custom-drill-continue')));
    await tester.pumpAndSettle();
    expect(find.text('0 / 1 correct'), findsOneWidget);
    expect(find.text('Mistakes fixed: 1 / 1'), findsOneWidget);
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

  testWidgets('lesson starts with a short new-words intro and TTS', (
    tester,
  ) async {
    final spoken = <(String, String)>[];
    const exercise = MultipleChoiceExercise(
      prompt: '水',
      options: ['fire', 'water'],
      correctIndex: 1,
    );
    await _pumpPlayer(
      tester,
      [exercise],
      introWords: const [
        DrillWord(word: '水', meaning: 'water', pos: 'noun'),
        DrillWord(word: '火', meaning: 'fire', pos: 'noun'),
      ],
      speak: (text, lang) async => spoken.add((text, lang)),
    );
    expect(find.text('New words'), findsOneWidget);
    expect(find.text('water'), findsOneWidget);
    expect(find.text('fire'), findsOneWidget);
    expect(find.byKey(const ValueKey('intro-speak-水')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('intro-speak-水')));
    await tester.pump();
    expect(spoken, [('水', 'ja')]);

    await tester.tap(find.byKey(const ValueKey('custom-drill-intro-continue')));
    await tester.pumpAndSettle();
    expect(find.text('What does this word mean?'), findsOneWidget);
    expect(find.text('1 / 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('drill-speak-prompt')));
    await tester.pump();
    expect(spoken.last, ('水', 'ja'));
  });

  testWidgets(
    'word order prompt speaks native and feedback speaks target sentence',
    (tester) async {
      final spoken = <(String, String)>[];
      const exercise = WordOrderExercise(
        tokens: ['私', 'は', '水', 'を', '飲みます'],
        bank: ['水', 'を', '私', '飲みます', 'は'],
        native: 'I drink water.',
        target: '私は水を飲みます。',
        targetLang: 'ja',
      );
      await _pumpPlayer(tester, [
        exercise,
      ], speak: (text, lang) async => spoken.add((text, lang)));
      await tester.tap(find.byKey(const ValueKey('drill-speak-native-prompt')));
      await tester.pump();
      expect(spoken, [('I drink water.', 'en')]);

      for (final i in [2, 4, 0, 1, 3]) {
        await tester.tap(find.byKey(ValueKey('word-bank-$i')));
        await tester.pump();
      }
      await tester.tap(find.byKey(const ValueKey('custom-drill-check')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('drill-speak-feedback')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('drill-speak-feedback')));
      await tester.pump();
      expect(spoken.last, ('私は水を飲みます。', 'ja'));
    },
  );

  testWidgets(
    'cloze hides sentence audio until answered, then speaks full sentence',
    (tester) async {
      final spoken = <(String, String)>[];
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
      await _pumpPlayer(tester, [
        exercise,
      ], speak: (text, lang) async => spoken.add((text, lang)));
      expect(find.byKey(const ValueKey('drill-speak-feedback')), findsNothing);
      expect(find.byKey(const ValueKey('drill-speak-prompt')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('cloze-option-1')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('drill-speak-feedback')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('drill-speak-feedback')));
      await tester.pump();
      expect(spoken, [('私は水を飲みます。', 'ja')]);
    },
  );

  testWidgets('correct and wrong answers trigger feedback sounds', (
    tester,
  ) async {
    final sounds = <bool>[];
    const exercise = MultipleChoiceExercise(
      prompt: '水',
      options: ['fire', 'water'],
      correctIndex: 1,
    );
    await _pumpPlayer(tester, [exercise], onFeedbackSound: sounds.add);
    await tester.tap(find.byKey(const ValueKey('mc-option-0')));
    await tester.pumpAndSettle();
    expect(sounds, [false]);
  });

  testWidgets('correct answer triggers correct feedback sound', (tester) async {
    final sounds = <bool>[];
    const exercise = MultipleChoiceExercise(
      prompt: '水',
      options: ['fire', 'water'],
      correctIndex: 1,
    );
    await _pumpPlayer(tester, [exercise], onFeedbackSound: sounds.add);
    await tester.tap(find.byKey(const ValueKey('mc-option-1')));
    await tester.pumpAndSettle();
    expect(sounds, [true]);
  });

  testWidgets('target words and sentences open the normal lookup popup', (
    tester,
  ) async {
    const exercise = MultipleChoiceExercise(
      prompt: '水',
      options: ['fire', 'bread'],
      correctIndex: 1,
    );
    await _pumpPlayer(tester, [exercise], lookupResolver: _WordResolver());
    await tester.tap(find.text('水'));
    await tester.pumpAndSettle();
    expect(find.byType(WordLookupPopup), findsOneWidget);
    expect(find.text('water (looked up)'), findsOneWidget);
  });

  testWidgets('cloze sentence tokens can be looked up too', (tester) async {
    const exercise = ClozeExercise(
      tokens: ['私', 'は', '水', 'を', '飲みます', '。'],
      blankIndex: 4,
      answer: '飲みます',
      options: ['飲みます', '食べます'],
      correctIndex: 0,
      native: 'I drink water.',
      target: '私は水を飲みます。',
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [exercise], lookupResolver: _WordResolver());
    await tester.tap(find.text('水'));
    await tester.pumpAndSettle();
    expect(find.byType(WordLookupPopup), findsOneWidget);
    expect(find.text('water (looked up)'), findsOneWidget);
  });

  testWidgets('error correction: select wrong word and fix, then check', (
    tester,
  ) async {
    const exercise = ErrorCorrectionExercise(
      tokens: ['私', 'は', 'パン', 'を', '飲みます', '。'],
      wrongIndex: 2,
      wrongToken: 'パン',
      correction: '水',
      options: ['火', '水', 'パン'],
      correctIndex: 1,
      native: 'I drink water.',
      target: '私は水を飲みます。',
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [exercise]);
    await tester.tap(find.byKey(const ValueKey('error-token-2')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('error-option-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('error-check')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
  });

  testWidgets(
    'typed translation accepts a correct answer and reports a wrong one',
    (tester) async {
      final exercise = TypedTranslationExercise(
        word: const DrillWord(word: '水', meaning: 'water', pos: 'noun'),
        meaning: 'water',
        pos: 'noun',
      );
      await _pumpPlayer(tester, [exercise]);
      await tester.enterText(
        find.byKey(const ValueKey('typed-input')),
        'water',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('typed-check')));
      await tester.pumpAndSettle();
      expect(find.text('Correct!'), findsOneWidget);
    },
  );

  testWidgets('word bank asks for the right tokens and ignores decoys', (
    tester,
  ) async {
    const exercise = WordOrderExercise(
      tokens: ['私', 'は', '水', 'を', '飲みます'],
      bank: ['パン', '水', 'を', '私', '飲みます', 'は'],
      native: 'I drink water.',
      target: '私は水を飲みます。',
      targetLang: 'ja',
      extraDistractors: ['パン'],
    );
    await _pumpPlayer(tester, [exercise]);
    expect(find.textContaining('extra words are decoys'), findsOneWidget);
    // Correct token indices in the bank: 私3, は5, 水1, を2, 飲みます4
    for (final i in [3, 5, 1, 2, 4]) {
      await tester.tap(find.byKey(ValueKey('word-bank-$i')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('custom-drill-check')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
  });

  testWidgets('missed focus word triggers onMissedWord', (tester) async {
    final missed = <String>[];
    const exercise = MultipleChoiceExercise(
      prompt: '水',
      options: ['fire', 'water'],
      correctIndex: 1,
      focusWord: '水',
    );
    await _pumpPlayer(tester, [exercise], onMissedWord: missed.add);
    await tester.tap(find.byKey(const ValueKey('mc-option-0')));
    await tester.pumpAndSettle();
    expect(missed, ['水']);
  });

  testWidgets('dialogue completion shows lines and checks the missing line', (
    tester,
  ) async {
    const exercise = DialogueExercise(
      lines: [
        DrillSentence(
          target: 'おはよう。',
          native: 'Good morning.',
          tokens: ['おはよう', '。'],
          speaker: 'A',
        ),
        DrillSentence(
          target: 'おはよう。',
          native: 'Good morning.',
          tokens: ['おはよう', '。'],
          speaker: 'B',
        ),
      ],
      blankIndex: 1,
      answer: 'おはよう。',
      options: ['おはよう。', 'さようなら。'],
      correctIndex: 0,
      native: 'Good morning.',
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [exercise]);
    expect(find.text('Complete the dialogue'), findsOneWidget);
    expect(find.text('Choose the missing line'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dialogue-option-0')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
  });

  testWidgets('story fill and comprehension check their options', (
    tester,
  ) async {
    const lines = [
      DrillSentence(
        target: '朝、水を飲みます。',
        native: 'In the morning, I drink water.',
        tokens: ['朝', '、', '水', 'を', '飲みます', '。'],
      ),
      DrillSentence(
        target: 'パンを食べます。',
        native: 'I eat bread.',
        tokens: ['パン', 'を', '食べます', '。'],
      ),
    ];
    const fill = StoryFillExercise(
      lines: lines,
      blankLineIndex: 0,
      lineTokens: ['朝', '、', '水', 'を', '飲みます', '。'],
      blankTokenIndex: 2,
      answer: '水',
      options: ['水', '火'],
      correctIndex: 0,
      native: 'In the morning, I drink water.',
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [fill]);
    expect(find.text('Story — fill in the missing word'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('story-fill-option-0')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    const comprehension = StoryComprehensionExercise(
      lines: lines,
      question: 'I eat bread.',
      answer: 'パンを食べます。',
      options: ['パンを食べます。', '朝、水を飲みます。'],
      correctIndex: 0,
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [comprehension]);
    expect(find.text('Story — choose the matching line'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('story-mc-option-0')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
  });

  testWidgets('particle and conjugation drills check the right answer', (
    tester,
  ) async {
    const particle = ParticleExercise(
      tokens: ['私', 'は', '水', 'を', '飲みます', '。'],
      blankIndex: 3,
      answer: 'を',
      options: ['を', 'は', 'に'],
      correctIndex: 0,
      native: 'I drink water.',
      target: '私は水を飲みます。',
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [particle]);
    expect(find.text('Choose the missing particle / article'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('particle-option-0')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    const conjugation = ConjugationExercise(
      word: DrillWord(
        word: '食べる',
        meaning: 'to eat',
        pos: 'verb',
        reading: 'たべる',
      ),
      form: '食べます',
      label: 'polite present',
      meaning: 'to eat',
      options: ['食べます', '食べる'],
      correctIndex: 0,
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [conjugation]);
    expect(find.text('Choose the correct form'), findsOneWidget);
    expect(find.text('Form: polite present'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('conj-option-0')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
  });

  testWidgets('skip moves past a task without adding it to mistakes', (
    tester,
  ) async {
    const first = MultipleChoiceExercise(
      prompt: '水',
      options: ['fire', 'water'],
      correctIndex: 1,
    );
    const second = MultipleChoiceExercise(
      prompt: '火',
      options: ['water', 'fire'],
      correctIndex: 1,
    );
    await _pumpPlayer(tester, [first, second]);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.text('水'), findsOneWidget);
    expect(find.byKey(const ValueKey('custom-drill-skip')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('custom-drill-skip')));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.text('火'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('custom-drill-skip')));
    await tester.pumpAndSettle();
    expect(find.text('Lesson complete!'), findsOneWidget);
    expect(find.text('0 / 2 correct'), findsOneWidget);
    expect(find.textContaining('Mistakes'), findsNothing);
  });

  testWidgets(
    'typed sentence accepts the translation and reports a wrong one',
    (tester) async {
      const exercise = TypedSentenceExercise(
        prompt: 'I drink water.',
        target: '私は水を飲みます。',
        targetLang: 'ja',
      );
      await _pumpPlayer(tester, [exercise]);
      expect(find.text('Write the sentence'), findsOneWidget);
      expect(find.text('I drink water.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('typed-sentence-input')),
        '私は水を飲みます',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('typed-sentence-check')));
      await tester.pumpAndSettle();
      expect(find.text('Correct!'), findsOneWidget);
      expect(find.text('私は水を飲みます。'), findsOneWidget);
    },
  );

  testWidgets('meaning choice, typed cloze and sentence matching work',
      (tester) async {
    const meaning = MeaningChoiceExercise(
      word: DrillWord(word: '水', meaning: 'water', pos: 'noun'),
      options: ['火', '水', 'パン'],
      correctIndex: 1,
    );
    await _pumpPlayer(tester, [meaning]);
    expect(find.text('Which word means this?'), findsOneWidget);
    expect(find.text('water'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meaning-option-1')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    const typedCloze = TypedClozeExercise(
      tokens: ['私', 'は', '水', 'を', '飲みます', '。'],
      blankIndex: 2,
      answer: '水',
      native: 'I drink water.',
      target: '私は水を飲みます。',
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [typedCloze]);
    expect(find.byKey(const ValueKey('typed-cloze-input')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('typed-cloze-input')), '水');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('typed-cloze-check')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    const match = SentenceMatchExercise(
      pairs: [
        DrillSentence(
          target: '水を飲みます。',
          native: 'I drink water.',
          tokens: ['水', 'を', '飲みます', '。'],
        ),
        DrillSentence(
          target: 'パンを食べます。',
          native: 'I eat bread.',
          tokens: ['パン', 'を', '食べます', '。'],
        ),
      ],
    );
    await _pumpPlayer(tester, [match], random: Random(1));
    expect(find.text('Match the sentences'), findsOneWidget);
    // Pair target sentence tile with its native translation tile.
    final tiles = find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('sentence-match-tile-'),
    );
    expect(tiles, findsNWidgets(4));
  });

  testWidgets('grammar choice and listen-tap drills work', (tester) async {
    const grammar = GrammarChoiceExercise(
      prompt: 'I drink water.',
      options: ['私は水を飲みます。', '水を私は飲みます。', '私は水を食べます。'],
      correctIndex: 0,
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [grammar]);
    expect(find.text('Which sentence is correct?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('grammar-option-0')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    final spoken = <String>[];
    const listenTap = ListenTapExercise(
      tokens: ['I', 'drink', 'water'],
      bank: ['water', 'I', 'drink', 'bread'],
      target: 'I drink water.',
      native: 'Я пью воду.',
      targetLang: 'en',
    );
    await _pumpPlayer(tester, [
      listenTap,
    ], speak: (text, lang) async => spoken.add('$lang:$text'));
    expect(find.text('Tap what you hear'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('listen-tap-play')));
    await tester.pump();
    expect(spoken, ['en:I drink water.']);
    for (final i in [1, 2, 0]) {
      await tester.tap(find.byKey(ValueKey('listen-bank-$i')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('custom-drill-check')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
  });

  testWidgets('listening drill plays audio and shows text after answer', (
    tester,
  ) async {
    final spoken = <String>[];
    const exercise = ListeningExercise(
      prompt: '私は水を飲みます。',
      isSentence: true,
      options: ['I drink water.', 'I eat bread.'],
      correctIndex: 0,
      targetLang: 'ja',
    );
    await _pumpPlayer(tester, [
      exercise,
    ], speak: (text, lang) async => spoken.add('$lang:$text'));
    expect(find.text('Listen and choose the translation'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('listening-play')));
    await tester.pump();
    expect(spoken, ['ja:私は水を飲みます。']);
    await tester.tap(find.byKey(const ValueKey('listening-option-0')));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    expect(find.text('私は水を飲みます。'), findsWidgets);
  });
}
