import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_course.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_engine.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_generator.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_page.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_player.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_resource.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_share.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_store.dart';
import 'package:kotoba/src/features/srs/deck_page.dart';
import 'package:kotoba/src/features/srs/srs_card.dart';
import 'package:kotoba/src/features/srs/srs_store.dart';

class _FakeClient extends LlmClient {
  _FakeClient() : super(baseUrl: 'http://127.0.0.1:0');
}

class _FakeGenerator implements DrillGenerator {
  _FakeGenerator({this.failWords = false, this.failSentences = false});
  final bool failWords;
  final bool failSentences;
  final List<({String topic, DrillLevel level, LanguagePair pair})> calls = [];
  final List<List<String>> wordCalls = [];
  final List<List<String>> contextCalls = [];
  final List<({String topic, DrillLevel level, LanguagePair pair})> topicCalls =
      [];
  final List<String> grammarCalls = [];

  @override
  Future<DrillGenerationOutcome> generate({
    required String topic,
    required DrillLevel level,
    required LanguagePair pair,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    calls.add((topic: topic, level: level, pair: pair));
    onUpdate?.call(
      const DrillStepUpdate(
        id: 'words',
        label: 'Finding words',
        state: DrillGenStepState.running,
      ),
    );
    if (failWords) {
      onUpdate?.call(
        const DrillStepUpdate(
          id: 'words',
          label: 'Finding words',
          state: DrillGenStepState.failed,
          detail: 'No usable words in the reply',
        ),
      );
      throw const DrillGenerationException(
        part: 'words',
        message: 'No usable words in the reply',
      );
    }
    onUpdate?.call(
      const DrillStepUpdate(
        id: 'words',
        label: 'Finding words',
        state: DrillGenStepState.ok,
        detail: '4 words',
      ),
    );
    onUpdate?.call(
      const DrillStepUpdate(
        id: 'sentences',
        label: 'Writing sentences',
        state: DrillGenStepState.running,
      ),
    );
    final steps = <DrillGenerationStep>[
      const DrillGenerationStep(
        id: 'words',
        label: 'Finding words',
        ok: true,
        detail: '4 words',
      ),
    ];
    final base = _resource(topic: topic, level: level, pair: pair);
    if (failSentences) {
      onUpdate?.call(
        const DrillStepUpdate(
          id: 'sentences',
          label: 'Writing sentences',
          state: DrillGenStepState.failed,
          detail: 'No usable sentences in the reply',
        ),
      );
      steps.add(
        const DrillGenerationStep(
          id: 'sentences',
          label: 'Writing sentences',
          ok: false,
          detail: 'No usable sentences in the reply',
        ),
      );
      return DrillGenerationOutcome(
        resource: DrillResource(
          topic: base.topic,
          level: base.level,
          targetLang: base.targetLang,
          nativeLang: base.nativeLang,
          source: DrillResourceSource.generated,
          words: base.words,
          sentences: const [],
        ),
        steps: steps,
      );
    }
    onUpdate?.call(
      const DrillStepUpdate(
        id: 'sentences',
        label: 'Writing sentences',
        state: DrillGenStepState.ok,
        detail: '4 sentences',
      ),
    );
    steps.add(
      const DrillGenerationStep(
        id: 'sentences',
        label: 'Writing sentences',
        ok: true,
        detail: '4 sentences',
      ),
    );
    return DrillGenerationOutcome(resource: base, steps: steps);
  }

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
    calls.add((topic: topic, level: level, pair: pair));
    topicCalls.add((topic: topic, level: level, pair: pair));
    wordCalls.add([for (final w in words) w.word]);
    contextCalls.add([...contextSentences]);
    onUpdate?.call(
      const DrillStepUpdate(
        id: 'sentences',
        label: 'Writing sentences',
        state: DrillGenStepState.running,
      ),
    );
    final sentences = failSentences
        ? const <DrillSentence>[]
        : _resource(topic: topic, level: level, pair: pair).sentences;
    if (failSentences) {
      const detail = 'No usable sentences in the reply';
      onUpdate?.call(
        const DrillStepUpdate(
          id: 'sentences',
          label: 'Writing sentences',
          state: DrillGenStepState.failed,
          detail: detail,
        ),
      );
      return DrillGenerationOutcome(
        resource: DrillResource(
          topic: topic,
          level: level,
          targetLang: pair.target,
          nativeLang: pair.native_,
          source: DrillResourceSource.cards,
          words: words,
          sentences: const [],
        ),
        steps: [
          DrillGenerationStep(
            id: 'words',
            label: 'Reading cards',
            ok: true,
            detail: '${words.length} words',
          ),
          const DrillGenerationStep(
            id: 'sentences',
            label: 'Writing sentences',
            ok: false,
            detail: detail,
          ),
        ],
      );
    }
    onUpdate?.call(
      const DrillStepUpdate(
        id: 'sentences',
        label: 'Writing sentences',
        state: DrillGenStepState.ok,
        detail: '4 sentences',
      ),
    );
    return DrillGenerationOutcome(
      resource: DrillResource(
        topic: topic,
        level: level,
        targetLang: pair.target,
        nativeLang: pair.native_,
        source: DrillResourceSource.cards,
        words: words,
        sentences: sentences,
      ),
      steps: [
        DrillGenerationStep(
          id: 'words',
          label: 'Reading cards',
          ok: true,
          detail: '${words.length} words',
        ),
        const DrillGenerationStep(
          id: 'sentences',
          label: 'Writing sentences',
          ok: true,
          detail: '4 sentences',
        ),
      ],
    );
  }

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
    calls.add((topic: topic, level: level, pair: pair));
    topicCalls.add((topic: topic, level: level, pair: pair));
    onUpdate?.call(
      const DrillStepUpdate(
        id: 'words',
        label: 'Finding new words',
        state: DrillGenStepState.running,
      ),
    );
    final oldCount = previousWords.length ~/ 2;
    final oldMix = previousWords.take(oldCount).toList();
    final newCount = previousWords.length - oldCount;
    final newWords = [
      for (var i = 0; i < newCount; i++)
        DrillWord(word: '新${i + 1}', meaning: 'new ${i + 1}', pos: 'noun'),
    ];
    wordCalls.add([
      for (final w in [...oldMix, ...newWords]) w.word,
    ]);
    onUpdate?.call(
      DrillStepUpdate(
        id: 'words',
        label: 'Finding new words',
        state: DrillGenStepState.ok,
        detail: '${oldMix.length} review + $newCount new',
      ),
    );
    onUpdate?.call(
      const DrillStepUpdate(
        id: 'sentences',
        label: 'Writing sentences',
        state: DrillGenStepState.running,
      ),
    );
    final sentences = [
      for (var i = 0; i < 4; i++)
        DrillSentence(
          target: '新${(i % newCount) + 1}を見ます。',
          tokens: ['新${(i % newCount) + 1}', 'を', '見ます', '。'],
          native: 'I watch new ${(i % newCount) + 1}.',
        ),
    ];
    contextCalls.add([...avoidSentences]);
    onUpdate?.call(
      const DrillStepUpdate(
        id: 'sentences',
        label: 'Writing sentences',
        state: DrillGenStepState.ok,
        detail: '4 sentences',
      ),
    );
    return DrillGenerationOutcome(
      resource: DrillResource(
        topic: topic,
        level: level,
        targetLang: pair.target,
        nativeLang: pair.native_,
        source: DrillResourceSource.generated,
        words: [...oldMix, ...newWords],
        sentences: sentences,
        round: round,
      ),
      steps: [
        DrillGenerationStep(
          id: 'words',
          label: 'Finding new words',
          ok: true,
          detail: '${oldMix.length} review + $newCount new',
        ),
        const DrillGenerationStep(
          id: 'sentences',
          label: 'Writing sentences',
          ok: true,
          detail: '4 sentences',
        ),
      ],
    );
  }

  @override
  Future<DrillGenerationOutcome> generateGrammar({
    required String topic,
    required LanguagePair pair,
    List<String> avoidSentences = const [],
    required int round,
    void Function(DrillStepUpdate update)? onUpdate,
    CancelToken? cancelToken,
  }) async {
    grammarCalls.add(topic);
    onUpdate?.call(
      const DrillStepUpdate(
        id: 'grammar-intro',
        label: 'Explaining grammar',
        state: DrillGenStepState.ok,
      ),
    );
    final sentences = [
      DrillSentence(
        target: 'The house is big.',
        native: 'Дом большой.',
        tokens: ['The', 'house', 'is', 'big', '.'],
        targetDistractors: ['The house are big.', 'The house be big.'],
      ),
      DrillSentence(
        target: 'She is at home.',
        native: 'Она дома.',
        tokens: ['She', 'is', 'at', 'home', '.'],
        targetDistractors: ['She are at home.'],
      ),
    ];
    final resource = DrillResource(
      mode: DrillMode.grammar,
      topic: topic,
      level: DrillLevel.normal,
      targetLang: pair.target,
      nativeLang: pair.native_,
      source: DrillResourceSource.generated,
      words: const [],
      sentences: sentences,
      grammarIntro: DrillGrammarIntro(
        overview: 'Use is with he, she and it.',
        rules: ['he / she / it - is'],
        examples: [sentences.first],
      ),
      round: round,
    );
    return DrillGenerationOutcome(
      resource: resource,
      steps: [
        const DrillGenerationStep(
          id: 'grammar-intro',
          label: 'Explaining grammar',
          ok: true,
        ),
      ],
    );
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
    calls.add((topic: topic, level: level, pair: pair));
    final topics = ['$topic basics', '$topic practice'];
    final course = DrillCourse(
      id: courseId,
      topic: topic,
      level: level,
      targetLang: pair.target,
      nativeLang: pair.native_,
      lessonTopics: topics,
      createdAt: 1000,
    );
    onUpdate?.call(
      const DrillStepUpdate(
        id: 'course-plan',
        label: 'Planning lessons',
        state: DrillGenStepState.ok,
        detail: '2 subtopics',
      ),
    );
    final lessons = [
      for (var i = 0; i < topics.length; i++)
        DrillResource(
          topic: topics[i],
          level: level,
          targetLang: pair.target,
          nativeLang: pair.native_,
          source: DrillResourceSource.generated,
          words: const [
            DrillWord(word: '水', meaning: 'water', pos: 'noun'),
            DrillWord(word: '火', meaning: 'fire', pos: 'noun'),
          ],
          sentences: const [],
          courseId: courseId,
          round: i + 1,
        ),
    ];
    return DrillCourseOutcome(
      course: course,
      lessons: lessons,
      steps: [
        const DrillGenerationStep(
          id: 'course-plan',
          label: 'Planning lessons',
          ok: true,
          detail: '2 subtopics',
        ),
        for (var i = 0; i < lessons.length; i++)
          DrillGenerationStep(
            id: 'lesson-${i + 1}',
            label: 'Lesson ${i + 1}',
            ok: true,
          ),
      ],
    );
  }
}

DrillResource _resource({
  String topic = 'sport',
  DrillLevel level = DrillLevel.normal,
  LanguagePair pair = const LanguagePair(target: 'ja', native_: 'en'),
}) => DrillResource(
  topic: topic,
  level: level,
  targetLang: pair.target,
  nativeLang: pair.native_,
  source: DrillResourceSource.generated,
  words: const [
    DrillWord(word: '水', meaning: 'water', pos: 'noun'),
    DrillWord(word: '火', meaning: 'fire', pos: 'noun'),
    DrillWord(word: 'パン', meaning: 'bread', pos: 'noun'),
    DrillWord(word: '走る', meaning: 'to run', pos: 'verb'),
  ],
  sentences: const [
    DrillSentence(
      target: '私は水を飲みます。',
      tokens: ['私', 'は', '水', 'を', '飲みます', '。'],
      native: 'I drink water.',
    ),
    DrillSentence(
      target: '私はパンを食べます。',
      tokens: ['私', 'は', 'パン', 'を', '食べます', '。'],
      native: 'I eat bread.',
    ),
    DrillSentence(
      target: '火は熱いです。',
      tokens: ['火', 'は', '熱い', 'です', '。'],
      native: 'Fire is hot.',
    ),
    DrillSentence(
      target: '走るのが好きです。',
      tokens: ['走る', 'の', 'が', '好き', 'です', '。'],
      native: 'I like running.',
    ),
  ],
);

DrillResource _premade() => DrillResource.tryParse(
  jsonDecode(
    File('assets/custom_drill/premade/daily_life.json').readAsStringSync(),
  ),
)!;

Widget _app(Widget child) => MaterialApp(home: child);

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapNow(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _openCreateSheet(WidgetTester tester) async {
  await _tapVisible(
    tester,
    find.byKey(const ValueKey('custom-drill-create-lesson')),
  );
}

void _seedCards(
  String root,
  List<({String word, String meaning, String? context, SrsRating? rating})>
  cards,
) {
  final srs = SrsStore.open('$root/srs.db');
  var now = 1000;
  for (final c in cards) {
    srs.insertCard(
      expression: c.word,
      reading: c.word,
      glossesJson: c.meaning,
      contextSentence: c.context ?? '',
      nowMs: now++,
      languageCode: 'ja',
    );
    if (c.rating != null) {
      final stored = srs.findByExpression(c.word)!;
      srs.updateCard(stored.copyWith(lastRating: c.rating));
    }
  }
  srs.close();
}

void main() {
  late Directory tmp;
  late CustomDrillStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('custom_drill_page_test');
    store = CustomDrillStore(tmp.path);
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('start screen lists premade lessons, settings and generator', (
    tester,
  ) async {
    var settings = 0;
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => [_premade()],
          store: store,
          onOpenGlobalSettings: () async => settings++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('CustomDrill'), findsOneWidget);
    expect(find.text('Lessons (1)'), findsOneWidget);
    expect(find.text('Everyday life'), findsOneWidget);
    expect(find.text('12 words · 8 sentences · Normal'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('custom-drill-cards-button')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('custom-drill-create-lesson')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('custom-drill-topic-input')),
      findsNothing,
    );
    expect(find.textContaining('Courses (0)'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('custom-drill-share-button')),
      findsOneWidget,
    );
    expect(find.text('Paired with English → Japanese'), findsOneWidget);

    await _openCreateSheet(tester);
    expect(
      find.byKey(const ValueKey('custom-drill-topic-input')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('custom-drill-generate')), findsOneWidget);
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-create-close')),
    );

    await tester.tap(find.byKey(const ValueKey('custom-drill-settings')));
    await tester.pump();
    expect(settings, 1);
  });

  testWidgets(
    'tapping a premade lesson starts the drill player and closes back',
    (tester) async {
      await tester.pumpWidget(
        _app(
          CustomDrillPage(
            storageRoot: tmp.path,
            client: _FakeClient(),
            pair: const LanguagePair(target: 'ja', native_: 'en'),
            premadeLoader: () async => [_premade()],
            store: store,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('custom-drill-premade-Everyday life')),
      );
      expect(find.byType(CustomDrillPlayer), findsOneWidget);
      expect(find.text('New words'), findsOneWidget);
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('custom-drill-intro-continue')),
      );
      expect(find.text('1 / 25'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('custom-drill-close')));
      await tester.pumpAndSettle();
      expect(find.byType(CustomDrillPlayer), findsNothing);
      expect(find.text('Everyday life'), findsOneWidget);
    },
  );

  testWidgets('premade lessons are filtered by the active pair', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'es', native_: 'en'),
          premadeLoader: () async => [_premade()],
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Everyday life'), findsNothing);
    expect(find.textContaining('Premade lessons'), findsNothing);
    expect(find.text('Create a lesson'), findsOneWidget);
    expect(find.text('Paired with English → Spanish'), findsOneWidget);
  });

  testWidgets(
    'generating a topic runs the generator, caches and opens drills',
    (tester) async {
      final generator = _FakeGenerator();
      await tester.pumpWidget(
        _app(
          CustomDrillPage(
            storageRoot: tmp.path,
            client: _FakeClient(),
            pair: const LanguagePair(target: 'ja', native_: 'en'),
            premadeLoader: () async => const [],
            generator: generator,
            store: store,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _openCreateSheet(tester);
      await tester.enterText(
        find.byKey(const ValueKey('custom-drill-topic-input')),
        'sport',
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('custom-drill-level-normal')),
      );
      await _tapNow(
        tester,
        find.byKey(const ValueKey('custom-drill-generate')),
      );
      await tester.pumpAndSettle();

      expect(generator.calls.length, 1);
      expect(generator.calls.single.topic, 'sport');
      expect(generator.calls.single.level, DrillLevel.normal);
      expect(generator.calls.single.pair.target, 'ja');
      expect(find.byType(CustomDrillPlayer), findsOneWidget);
      expect((await store.loadGenerated()).single.topic, 'sport');
      expect((await store.loadGenerated()).single.level, DrillLevel.normal);

      await tester.tap(find.byKey(const ValueKey('custom-drill-close')));
      await tester.pumpAndSettle();
      expect(find.text('Lessons (1)'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('custom-drill-generated-sport-normal')),
        findsOneWidget,
      );
      expect(find.text('4 words · 4 sentences · Normal'), findsOneWidget);
    },
  );

  testWidgets('sentences failure keeps word drills and shows the failed step', (
    tester,
  ) async {
    final generator = _FakeGenerator(failSentences: true);
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          generator: generator,
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openCreateSheet(tester);
    await tester.enterText(
      find.byKey(const ValueKey('custom-drill-topic-input')),
      'food',
    );
    await _tapNow(tester, find.byKey(const ValueKey('custom-drill-generate')));
    await tester.pumpAndSettle();

    expect(find.byType(CustomDrillPlayer), findsNothing);
    expect(find.text('Finding words'), findsOneWidget);
    expect(find.text('Writing sentences'), findsOneWidget);
    expect(find.text('No usable sentences in the reply'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('custom-drill-play-partial')),
      findsOneWidget,
    );
    expect((await store.loadGenerated()).single.sentences, isEmpty);

    await tester.ensureVisible(
      find.byKey(const ValueKey('custom-drill-play-partial')),
    );
    await tester.pumpAndSettle();
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-play-partial')),
    );
    expect(find.byType(CustomDrillPlayer), findsOneWidget);
    expect(find.text('New words'), findsOneWidget);
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-intro-continue')),
    );
    // Word-only resource: match-pairs + word MC + typed translation + listening.
    expect(find.text('1 / 6'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('word failure shows the failed step and keeps the start screen', (
    tester,
  ) async {
    final generator = _FakeGenerator(failWords: true);
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          generator: generator,
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openCreateSheet(tester);
    await tester.enterText(
      find.byKey(const ValueKey('custom-drill-topic-input')),
      'space',
    );
    await _tapNow(tester, find.byKey(const ValueKey('custom-drill-generate')));
    await tester.pumpAndSettle();

    expect(find.byType(CustomDrillPlayer), findsNothing);
    expect(find.text('Finding words'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('custom-drill-generation-error')),
      findsOneWidget,
    );
    expect(find.textContaining('Words failed:'), findsOneWidget);
    expect(await store.loadGenerated(), isEmpty);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('cached generated lessons are shown on boot', (tester) async {
    await store.saveGenerated(_resource(topic: 'anime'));
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Lessons (1)'), findsOneWidget);
    expect(find.text('anime'), findsOneWidget);
    expect(find.text('4 words · 4 sentences · Normal'), findsOneWidget);
  });

  testWidgets('drill menu defaults to all and filters the started lesson', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => [_premade()],
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('custom-drill-choose-drills')));
    await tester.pumpAndSettle();
    for (final kind in kAllDrillKinds) {
      final tile = tester.widget<CheckboxListTile>(
        find.byKey(ValueKey('drill-kind-${kind.id}')),
      );
      expect(tile.value, isTrue, reason: '${kind.id} is on by default');
    }
    await tester.tap(find.byKey(const ValueKey('drill-kind-matchPairs')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drill-menu-done')));
    await tester.pumpAndSettle();

    final cfg = jsonDecode(
      File('${tmp.path}/config.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final saved = (cfg[kCustomDrillKindsConfigKey] as List).cast<String>();
    expect(saved, isNot(contains(DrillKind.matchPairs.id)));
    expect(saved, contains(DrillKind.multipleChoice.id));

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-premade-Everyday life')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-intro-continue')),
    );
    final player = tester.widget<CustomDrillPlayer>(
      find.byType(CustomDrillPlayer),
    );
    expect(player.session.exercises, isNotEmpty);
    expect(
      player.session.exercises.any((e) => e.kind == DrillKind.matchPairs),
      isFalse,
    );
    expect(
      player.session.exercises.any((e) => e.kind == DrillKind.multipleChoice),
      isTrue,
    );
  });

  testWidgets('saved drill selection is reused on boot', (tester) async {
    File('${tmp.path}/config.json').writeAsStringSync(
      jsonEncode({
        kCustomDrillKindsConfigKey: [DrillKind.cloze.id],
      }),
    );
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => [_premade()],
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-premade-Everyday life')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-intro-continue')),
    );
    final player = tester.widget<CustomDrillPlayer>(
      find.byType(CustomDrillPlayer),
    );
    expect(player.session.exercises, isNotEmpty);
    expect(
      player.session.exercises.every((e) => e.kind == DrillKind.cloze),
      isTrue,
    );
  });

  testWidgets('learn from cards opens a picker with filters and min limit', (
    tester,
  ) async {
    _seedCards(tmp.path, [
      (word: '水', meaning: 'water', context: '水を飲みます。', rating: SrsRating.good),
      (word: '火', meaning: 'fire', context: null, rating: SrsRating.again),
      (word: 'パン', meaning: 'bread', context: null, rating: null),
      (word: '走る', meaning: 'to run', context: null, rating: SrsRating.easy),
      (word: '食べる', meaning: 'to eat', context: null, rating: SrsRating.hard),
    ]);
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('custom-drill-from-cards')),
      findsOneWidget,
    );
    expect(
      find.text('5 words in your deck · pick some or a review group'),
      findsOneWidget,
    );

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-from-cards')),
    );
    expect(find.text('Learn from cards'), findsWidgets);
    expect(find.text('5 selected'), findsOneWidget);
    for (final filter in ['all', 'newCards', 'again', 'hard', 'good', 'easy']) {
      expect(find.byKey(ValueKey('cards-filter-$filter')), findsOneWidget);
    }
    // Filter to Good leaves only the card whose last rating was Good.
    await tester.tap(find.byKey(const ValueKey('cards-filter-good')));
    await tester.pumpAndSettle();
    expect(find.text('水'), findsOneWidget);
    expect(find.text('火'), findsNothing);
    expect(find.text('Good'), findsWidgets);

    // Clear all, then 0 selected -> below minimum, Start disabled.
    await tester.tap(find.byKey(const ValueKey('cards-filter-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cards-clear')));
    await tester.pumpAndSettle();
    expect(find.text('Pick at least 4 words'), findsOneWidget);
    final start = tester.widget<FilledButton>(
      find.byKey(const ValueKey('cards-start-button')),
    );
    expect(start.onPressed, isNull);
  });

  testWidgets('too few cards cannot be started', (tester) async {
    _seedCards(tmp.path, [
      (word: '水', meaning: 'water', context: null, rating: null),
      (word: '火', meaning: 'fire', context: null, rating: null),
    ]);
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-from-cards')),
    );
    expect(find.text('Pick at least 4 words'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('cards-start-button')),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets(
    'learn from cards generates from selected words + contexts and rotates',
    (tester) async {
      _seedCards(tmp.path, [
        for (var i = 0; i < 10; i++)
          (
            word: ['一', '二', '三', '四', '五', '六', '七', '八', '九', '十'][i],
            meaning: [
              'one',
              'two',
              'three',
              'four',
              'five',
              'six',
              'seven',
              'eight',
              'nine',
              'ten',
            ][i],
            context: i == 9 ? '十を飲みます。' : null,
            rating: null,
          ),
      ]);
      final generator = _FakeGenerator();
      await tester.pumpWidget(
        _app(
          CustomDrillPage(
            storageRoot: tmp.path,
            client: _FakeClient(),
            pair: const LanguagePair(target: 'ja', native_: 'en'),
            premadeLoader: () async => const [],
            generator: generator,
            store: store,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('custom-drill-from-cards')),
      );
      // Keep only four specific cards selected via Clear + tapping four rows.
      await tester.tap(find.byKey(const ValueKey('cards-clear')));
      await tester.pumpAndSettle();
      // Select the four newest cards (ids 10..7; they are at the top of the list).
      for (final id in [10, 9, 8, 7]) {
        await tester.ensureVisible(find.byKey(ValueKey('cards-pick-$id')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('cards-pick-$id')));
        await tester.pump();
      }
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('cards-start-button')),
      );
      await tester.pumpAndSettle();
      expect(generator.calls.length, 1);
      expect(generator.topicCalls.first.topic, 'Your cards');
      expect(generator.wordCalls.single.length, 4);
      expect(generator.contextCalls.single, ['十を飲みます。']);
      final player = tester.widget<CustomDrillPlayer>(
        find.byType(CustomDrillPlayer),
      );
      expect(player.session.resource.source, DrillResourceSource.cards);
      expect(player.session.resource.words.length, 4);
      final stats = await store.loadCardStats();
      expect(stats.values.where((s) => s.used == 1).length, 4);

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('custom-drill-close')),
      );
      // Reopening with all ten selected uses at most 8 and prefers the unused ones.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('custom-drill-from-cards')),
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('cards-start-button')),
      );
      await tester.pumpAndSettle();
      expect(generator.wordCalls.length, 2);
      final second = generator.wordCalls[1];
      expect(second.length, kCardLessonMaxWords);
      final firstUsed = generator.wordCalls[0].toSet();
      final unused = {'一', '二', '三', '四', '五', '六'}.difference(firstUsed);
      expect(second.toSet().containsAll(unused), isTrue);
    },
  );

  Future<void> completeMatchPairsLesson(WidgetTester tester) async {
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-intro-continue')),
    );
    expect(find.text('Match the pairs'), findsOneWidget);
    // Mini lessons use the two pairs 水/water and 火/fire.
    await tester.tap(find.text('水'));
    await tester.pump();
    await tester.tap(find.text('water'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('火'));
    await tester.pump();
    await tester.tap(find.text('fire'));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('custom-drill-continue')));
    await tester.pumpAndSettle();
    expect(find.text('Lesson complete!'), findsOneWidget);
  }

  testWidgets(
    'completing a lesson adds its words to the CustomDrill card category',
    (tester) async {
      File('${tmp.path}/config.json').writeAsStringSync(
        jsonEncode({
          kCustomDrillKindsConfigKey: [DrillKind.matchPairs.id],
        }),
      );
      const mini = DrillResource(
        topic: 'Mini',
        level: DrillLevel.normal,
        targetLang: 'ja',
        nativeLang: 'en',
        source: DrillResourceSource.premade,
        words: [
          DrillWord(word: '水', reading: 'みず', meaning: 'water', pos: 'noun'),
          DrillWord(word: '火', reading: 'ひ', meaning: 'fire', pos: 'noun'),
        ],
        sentences: [],
      );
      await tester.pumpWidget(
        _app(
          CustomDrillPage(
            storageRoot: tmp.path,
            client: _FakeClient(),
            pair: const LanguagePair(target: 'ja', native_: 'en'),
            premadeLoader: () async => [mini],
            store: store,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Nothing added before completion.
      var srs = SrsStore.open('${tmp.path}/srs.db');
      expect(srs.totalCount, 0);
      srs.close();

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('custom-drill-premade-Mini')),
      );
      await completeMatchPairsLesson(tester);

      srs = SrsStore.open('${tmp.path}/srs.db');
      final cards = srs.allCards();
      expect(cards.length, 2);
      expect(
        cards.every((c) => c.category == SrsCardCategory.customDrill),
        isTrue,
      );
      expect(cards.every((c) => c.languageCode == 'ja'), isTrue);
      final water = srs.findByExpression('水')!;
      expect(water.glossesJson, 'water');
      expect(water.reading, 'みず');
      srs.close();
      await tester.pump(const Duration(seconds: 4));
    },
  );

  testWidgets(
    'completed generated topic shows drill rounds and can create round 2',
    (tester) async {
      File('${tmp.path}/config.json').writeAsStringSync(
        jsonEncode({
          kCustomDrillKindsConfigKey: [DrillKind.matchPairs.id],
        }),
      );
      final round1 = DrillResource(
        topic: 'anime',
        level: DrillLevel.normal,
        targetLang: 'ja',
        nativeLang: 'en',
        source: DrillResourceSource.generated,
        words: const [
          DrillWord(word: '水', reading: 'みず', meaning: 'water', pos: 'noun'),
          DrillWord(word: '火', reading: 'ひ', meaning: 'fire', pos: 'noun'),
        ],
        sentences: const [],
        round: 1,
        completed: false,
      );
      await store.saveGenerated(round1);
      final generator = _FakeGenerator();
      await tester.pumpWidget(
        _app(
          CustomDrillPage(
            storageRoot: tmp.path,
            client: _FakeClient(),
            pair: const LanguagePair(target: 'ja', native_: 'en'),
            premadeLoader: () async => const [],
            generator: generator,
            store: store,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('custom-drill-generated-anime-normal')),
        findsOneWidget,
      );
      // New topic: clicking starts directly, no round selector yet.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('custom-drill-generated-anime-normal')),
      );
      expect(find.text('New words'), findsOneWidget);
      await completeMatchPairsLesson(tester);
      expect((await store.loadGenerated()).single.completed, isTrue);
      await tester.pump(const Duration(seconds: 4));

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('custom-drill-back')),
      );
      // Completed topic now opens the drill-round selector.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('custom-drill-generated-anime-normal')),
      );
      expect(find.byKey(const ValueKey('topic-learn-again')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic-round-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic-learn-more')), findsOneWidget);
      expect(find.text('Learn deeper'), findsOneWidget);
      expect(find.text('create new tasks for this topic'), findsOneWidget);

      await _tapVisible(tester, find.byKey(const ValueKey('topic-learn-more')));
      await tester.pumpAndSettle();
      expect(generator.calls.length, 1);
      expect(generator.calls.single.topic, 'anime');
      expect(generator.wordCalls.single.length, 2);
      // Auto-starts the new round; close and inspect the stored rounds.
      expect(find.byType(CustomDrillPlayer), findsOneWidget);
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('custom-drill-close')),
      );
      final stored = await store.loadGenerated();
      expect(stored.length, 2);
      expect(stored.map((r) => r.topic).toSet(), {'anime'});
      expect(stored.map((r) => r.round).toSet(), {1, 2});
      // Still a single topic card in the list (no "anime2").
      expect(
        find.byKey(const ValueKey('custom-drill-generated-anime-normal')),
        findsOneWidget,
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('custom-drill-generated-anime-normal')),
      );
      expect(find.byKey(const ValueKey('topic-round-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic-round-2')), findsOneWidget);
    },
  );

  testWidgets('cards button opens the shared deck page', (tester) async {
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('custom-drill-cards-button')));
    await tester.pumpAndSettle();
    expect(find.byType(DeckPage), findsOneWidget);
  });

  testWidgets('Learn from cards excludes CustomDrill auto-added cards', (
    tester,
  ) async {
    _seedCards(tmp.path, [
      (word: '水', meaning: 'water', context: null, rating: null),
      (word: '火', meaning: 'fire', context: null, rating: null),
      (word: 'パン', meaning: 'bread', context: null, rating: null),
      (word: '朝', meaning: 'morning', context: null, rating: null),
    ]);
    final srs = SrsStore.open('${tmp.path}/srs.db');
    for (final entry in {
      '祖母': 'grandmother',
      '弟': 'younger brother',
      '夕食': 'dinner',
    }.entries) {
      srs.insertCard(
        expression: entry.key,
        reading: entry.key,
        glossesJson: entry.value,
        contextSentence: '',
        nowMs: 2000,
        languageCode: 'ja',
        category: SrsCardCategory.customDrill,
      );
    }
    srs.close();

    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('4 words in your deck · pick some or a review group'),
      findsOneWidget,
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-from-cards')),
    );
    // Newest vocabulary card is at the top; the newer customDrill cards would
    // sort above it if they were not excluded.
    expect(find.text('朝'), findsOneWidget);
    expect(find.byKey(const ValueKey('cards-pick-5')), findsNothing);
    expect(find.text('祖母'), findsNothing);
    expect(find.text('弟'), findsNothing);
    expect(find.text('夕食'), findsNothing);
  });

  testWidgets('finish screen offers Learn deeper to continue right away', (
    tester,
  ) async {
    File('${tmp.path}/config.json').writeAsStringSync(
      jsonEncode({
        kCustomDrillKindsConfigKey: [DrillKind.matchPairs.id],
      }),
    );
    const round1 = DrillResource(
      topic: 'anime',
      level: DrillLevel.normal,
      targetLang: 'ja',
      nativeLang: 'en',
      source: DrillResourceSource.generated,
      words: [
        DrillWord(word: '水', meaning: 'water', pos: 'noun'),
        DrillWord(word: '火', meaning: 'fire', pos: 'noun'),
      ],
      sentences: [],
      round: 1,
    );
    await store.saveGenerated(round1);
    final generator = _FakeGenerator();
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          generator: generator,
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-generated-anime-normal')),
    );
    await completeMatchPairsLesson(tester);
    expect(
      find.byKey(const ValueKey('custom-drill-learn-deeper')),
      findsOneWidget,
    );
    expect(find.text('Learn deeper'), findsOneWidget);

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-learn-deeper')),
    );
    expect(generator.topicCalls.single.topic, 'anime');
    final player = tester.widget<CustomDrillPlayer>(
      find.byType(CustomDrillPlayer),
    );
    expect(player.session.resource.round, 2);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('quitting mid-way resumes only the latest unfinished run', (
    tester,
  ) async {
    File('${tmp.path}/config.json').writeAsStringSync(
      jsonEncode({
        kCustomDrillKindsConfigKey: [DrillKind.multipleChoice.id],
      }),
    );
    await store.saveGenerated(_resource(topic: 'anime'));
    await store.saveGenerated(_resource(topic: 'sport'));
    Widget buildPage() => _app(
      CustomDrillPage(
        storageRoot: tmp.path,
        client: _FakeClient(),
        pair: const LanguagePair(target: 'ja', native_: 'en'),
        premadeLoader: () async => const [],
        store: store,
      ),
    );
    Future<void> openLesson(String topic) async {
      await _tapVisible(
        tester,
        find.byKey(ValueKey('custom-drill-generated-$topic-normal')),
      );
      final intro = find.byKey(const ValueKey('custom-drill-intro-continue'));
      if (intro.evaluate().isNotEmpty) {
        await _tapVisible(tester, intro);
      }
    }

    Future<void> answerFirstCorrectly() async {
      final player = tester.widget<CustomDrillPlayer>(
        find.byType(CustomDrillPlayer),
      );
      final exercise = player.session.exercises.first as MultipleChoiceExercise;
      await tester.tap(find.text(exercise.options[exercise.correctIndex]));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('custom-drill-continue')));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();
    await openLesson('anime');
    final total = tester
        .widget<CustomDrillPlayer>(find.byType(CustomDrillPlayer))
        .session
        .exercises
        .length;
    expect(find.text('1 / $total'), findsOneWidget);
    await answerFirstCorrectly();
    expect(find.text('2 / $total'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('custom-drill-close')));
    await tester.pumpAndSettle();

    // Restarting the page (app restart) still resumes the latest run.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();
    await openLesson('anime');
    expect(find.text('2 / $total'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('custom-drill-close')));
    await tester.pumpAndSettle();

    // Starting a different lesson overwrites the single resume snapshot.
    await openLesson('sport');
    expect(find.text('1 / $total'), findsOneWidget);
    await answerFirstCorrectly();
    expect(find.text('2 / $total'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('custom-drill-close')));
    await tester.pumpAndSettle();

    await openLesson('anime');
    expect(find.text('1 / $total'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('courses unlock lessons sequentially and persist progress', (
    tester,
  ) async {
    File('${tmp.path}/config.json').writeAsStringSync(
      jsonEncode({
        kCustomDrillKindsConfigKey: [DrillKind.matchPairs.id],
      }),
    );
    final generator = _FakeGenerator();
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          generator: generator,
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openCreateSheet(tester);
    await tester.tap(find.text('Course'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('custom-drill-topic-input')),
      'family',
    );
    await _tapNow(tester, find.byKey(const ValueKey('custom-drill-generate')));
    await tester.pumpAndSettle();

    expect(generator.calls.single.topic, 'family');
    // Lesson 1 of the course starts immediately.
    expect(find.byType(CustomDrillPlayer), findsOneWidget);
    await completeMatchPairsLesson(tester);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('custom-drill-learn-deeper')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('custom-drill-next-lesson')),
      findsOneWidget,
    );
    expect(find.text('Next lesson'), findsOneWidget);
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-next-lesson')),
    );
    final nextPlayer = tester.widget<CustomDrillPlayer>(
      find.byType(CustomDrillPlayer),
    );
    expect(nextPlayer.session.resource.round, 2);
    expect(nextPlayer.session.resource.topic, 'family practice');
    await tester.tap(find.byKey(const ValueKey('custom-drill-close')));
    await tester.pumpAndSettle();
    expect(find.text('Lessons (0)'), findsOneWidget);
    expect(find.text('Courses (1)'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('custom-drill-course-family-normal')),
      findsOneWidget,
    );
    expect(find.text('1 / 2 lessons completed · Normal'), findsOneWidget);

    // Course progress survives a fresh page/app start.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          generator: generator,
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 / 2 lessons completed · Normal'), findsOneWidget);
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-course-family-normal')),
    );
    expect(find.text('2. family practice'), findsOneWidget);
    expect(find.text('2 words · 0 sentences'), findsOneWidget);
    await tester.tap(find.text('2. family practice'));
    await tester.pumpAndSettle();
    expect(find.byType(CustomDrillPlayer), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('export picks one lesson or one course, not the whole pair', (
    tester,
  ) async {
    final course = DrillCourse(
      id: 'shared1',
      topic: 'family',
      level: DrillLevel.normal,
      targetLang: 'ja',
      nativeLang: 'en',
      lessonTopics: const ['Relatives', 'Holidays'],
      completedLessons: const [1],
      createdAt: 1000,
    );
    await store.saveCourse(course);
    await store.saveGenerated(
      _resource(topic: 'Relatives')
          .copyWith(courseId: 'shared1', round: 1, completed: true),
    );
    await store.saveGenerated(
      _resource(topic: 'Holidays').copyWith(courseId: 'shared1', round: 2),
    );
    await store.saveGenerated(_resource(topic: 'anime'));

    final exportedFiles = <String, Uint8List>{};
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          store: store,
          exportFile: (name, bytes) async {
            exportedFiles[name] = bytes;
            return Uri.file('/tmp/$name');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Export one lesson: only that lesson, no course, no other lessons.
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-share-button')),
    );
    expect(find.text('Share lessons & courses'), findsOneWidget);
    expect(find.byKey(const ValueKey('custom-drill-export')), findsNothing);
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('share-export-lesson-0')),
    );
    expect(exportedFiles.length, 1);
    final lessonName = exportedFiles.keys.single;
    expect(lessonName, contains('lesson'));
    final lessonBundle = DrillShareBundle.decode(
      utf8.decode(exportedFiles[lessonName]!),
    );
    expect(lessonBundle, isNotNull);
    expect(lessonBundle!.lessons.length, 1);
    expect(lessonBundle.lessons.single.topic, 'anime');
    expect(lessonBundle.courses, isEmpty);
    await tester.pump(const Duration(seconds: 4));

    // Export one course: the course plus all its lessons only.
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-share-button')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('share-export-course-0')),
    );
    expect(exportedFiles.length, 2);
    final courseName = exportedFiles.keys.firstWhere((k) => k != lessonName);
    expect(courseName, contains('course'));
    final courseBundle = DrillShareBundle.decode(
      utf8.decode(exportedFiles[courseName]!),
    );
    expect(courseBundle, isNotNull);
    expect(courseBundle!.courses.single.completedLessons, [1]);
    expect(courseBundle.lessons.length, 2);
    expect(courseBundle.lessons.every((l) => l.courseId == 'shared1'), isTrue);
    await tester.pump(const Duration(seconds: 4));

    // A fresh install imports the course file, then the lesson file.
    final freshRoot = Directory('${tmp.path}/fresh')..createSync();
    final freshStore = CustomDrillStore(freshRoot.path);
    var importBytes = exportedFiles[courseName]!;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: freshRoot.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          store: freshStore,
          importFile: () async => importBytes,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-share-button')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-import')),
    );
    expect(find.text('Lessons (0)'), findsOneWidget);
    expect(find.text('Courses (1)'), findsOneWidget);
    expect(find.text('1 / 2 lessons completed · Normal'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    importBytes = exportedFiles[lessonName]!;
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-share-button')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('custom-drill-import')),
    );
    expect(find.text('Lessons (1)'), findsOneWidget);
    expect(find.text('anime'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('pair switch epoch reloads the active pair', (tester) async {
    final epoch = ValueNotifier<int>(0);
    addTearDown(epoch.dispose);
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          settingsEpoch: epoch,
          client: _FakeClient(),
          premadeLoader: () async => const [],
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Paired with English → Japanese'), findsOneWidget);
    // Simulate the chat pair switch writing config + bumping the epoch.
    File(
      '${tmp.path}/config.json',
    ).writeAsStringSync(jsonEncode({'targetLang': 'de', 'nativeLang': 'en'}));
    epoch.value++;
    await tester.pumpAndSettle();
    expect(find.text('Paired with English → German'), findsOneWidget);
  });

  testWidgets('create sheet defaults to Normal level with four levels', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openCreateSheet(tester);
    for (final id in ['beginner', 'normal', 'intermediate', 'advanced']) {
      expect(
        find.byKey(ValueKey('custom-drill-level-$id')),
        findsOneWidget,
      );
    }
    final normalChip = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('custom-drill-level-normal')),
    );
    final beginnerChip = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('custom-drill-level-beginner')),
    );
    expect(normalChip.selected, isTrue);
    expect(beginnerChip.selected, isFalse);
  });

  testWidgets('create sheet has Vocabulary, Grammar and Course tabs', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openCreateSheet(tester);
    expect(find.text('Vocabulary'), findsOneWidget);
    expect(find.text('Grammar'), findsOneWidget);
    expect(find.text('Course'), findsOneWidget);
    expect(find.byKey(const ValueKey('custom-drill-level-normal')), findsOneWidget);

    await _tapVisible(tester, find.text('Grammar'));
    expect(
      find.byKey(const ValueKey('custom-drill-level-normal')),
      findsNothing,
    );
    expect(find.text('Grammar topic'), findsOneWidget);
    expect(
      find.textContaining('modal verbs, potential form'),
      findsOneWidget,
    );
  });

  testWidgets('grammar mode generates a grammar lesson with an intro page', (
    tester,
  ) async {
    final generator = _FakeGenerator();
    await tester.pumpWidget(
      _app(
        CustomDrillPage(
          storageRoot: tmp.path,
          client: _FakeClient(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          premadeLoader: () async => const [],
          generator: generator,
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openCreateSheet(tester);
    await _tapVisible(tester, find.text('Grammar'));
    await tester.enterText(
      find.byKey(const ValueKey('custom-drill-topic-input')),
      'modal verbs',
    );
    await _tapNow(tester, find.byKey(const ValueKey('custom-drill-generate')));
    await tester.pumpAndSettle();

    expect(generator.grammarCalls, ['modal verbs']);
    expect(generator.calls, isEmpty);
    expect(find.byType(CustomDrillPlayer), findsOneWidget);
    expect(find.text('Use is with he, she and it.'), findsOneWidget);
    expect(find.text('Key patterns'), findsOneWidget);
    expect(find.text('Examples'), findsOneWidget);
    expect(find.text('Start practice'), findsOneWidget);
    await _tapVisible(tester, find.byKey(const ValueKey('custom-drill-intro-continue')));
    expect(find.text('Start practice'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('custom-drill-close')));
    await tester.pumpAndSettle();
    expect(find.text('Grammar (1)'), findsOneWidget);
    expect(find.text('modal verbs'), findsWidgets);
  });

}
