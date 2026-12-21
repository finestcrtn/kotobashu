import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_generator.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_page.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_player.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_resource.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_store.dart';

class _FakeClient extends LlmClient {
  _FakeClient() : super(baseUrl: 'http://127.0.0.1:0');
}

class _FakeGenerator implements DrillGenerator {
  _FakeGenerator({this.failWords = false, this.failSentences = false});
  final bool failWords;
  final bool failSentences;
  final List<({String topic, DrillLevel level, LanguagePair pair})> calls = [];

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
}

DrillResource _resource({
  String topic = 'sport',
  DrillLevel level = DrillLevel.easy,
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
    expect(find.text('Premade lessons'), findsOneWidget);
    expect(find.text('Everyday life'), findsOneWidget);
    expect(find.text('12 words · 8 sentences · Easy'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('custom-drill-topic-input')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('custom-drill-generate')), findsOneWidget);
    expect(find.text('Your generated lessons'), findsNothing);
    expect(find.text('Paired with English → Japanese'), findsOneWidget);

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
      await tester.tap(
        find.byKey(const ValueKey('custom-drill-premade-Everyday life')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CustomDrillPlayer), findsOneWidget);
      expect(find.text('1 / 12'), findsOneWidget);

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
    expect(find.text('Premade lessons'), findsNothing);
    expect(find.text('Make a lesson from any topic'), findsOneWidget);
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
      await tester.enterText(
        find.byKey(const ValueKey('custom-drill-topic-input')),
        'sport',
      );
      await tester.tap(find.byKey(const ValueKey('custom-drill-level-normal')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('custom-drill-generate')));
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
      expect(find.text('Your generated lessons'), findsOneWidget);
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
    await tester.enterText(
      find.byKey(const ValueKey('custom-drill-topic-input')),
      'food',
    );
    await tester.tap(find.byKey(const ValueKey('custom-drill-generate')));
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
    await tester.tap(find.byKey(const ValueKey('custom-drill-play-partial')));
    await tester.pumpAndSettle();
    expect(find.byType(CustomDrillPlayer), findsOneWidget);
    // Word-only resource: one match-pairs drill + four word multiple choice.
    expect(find.text('1 / 5'), findsOneWidget);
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
    await tester.enterText(
      find.byKey(const ValueKey('custom-drill-topic-input')),
      'space',
    );
    await tester.tap(find.byKey(const ValueKey('custom-drill-generate')));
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
    expect(find.text('Your generated lessons'), findsOneWidget);
    expect(find.text('anime'), findsOneWidget);
    expect(find.text('4 words · 4 sentences · Easy'), findsOneWidget);
  });
}
