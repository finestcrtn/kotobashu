// TextTutor chunk reel + explain/chat panel behaviour:
//  * past/current/next chunks visible, first chunk at top (no empty slot above),
//  * scrolling/tapping select a chunk like the legacy arrows,
//  * translations inline under each chunk,
//  * active chunk supports word lookup, inactive chunks select on tap,
//  * Explain and Chat buttons toggle the legacy single-chunk view and return.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/speech/speech_service.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';
import 'package:kotoba/src/features/lookup/word_resolver.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_chunk.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_page.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_session.dart';

class _FakeClient extends LlmClient {
  _FakeClient() : super(online: true, streaming: false);

  final List<List<Map<String, dynamic>>> calls = [];
  int explainCalls = 0;
  int translateCalls = 0;

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    calls.add(messages);
    final system = messages.first['content'] as String;
    if (system.contains('Translate the')) {
      translateCalls++;
      return 'This is the translation.';
    }
    if (system.contains('meaningful building blocks')) {
      explainCalls++;
      return 'The teacher explains it.';
    }
    return 'Tutor reply.';
  }
}

class _FakeSpeech extends SpeechService {
  @override
  bool get initialized => true;
  @override
  Future<bool> init() async => true;
  @override
  Future<void> stopPlayback() async {}
  @override
  Future<SpeakResult?> speak(
    String text, {
    int? speakerId,
    String? lang,
  }) async => null;
  @override
  Future<SpeakResult?> speakStreamed(
    String text, {
    int? speakerId,
    void Function()? onFirstAudio,
  }) async => null;
  @override
  Future<void> prewarmStt() async {}
  @override
  Future<bool> startRecording() async => true;
  @override
  Future<String> stopRecordingAndTranscribe({String? forcedLanguage}) async =>
      'via voice';
}

const _fourSentences =
    'これは一番目です。これは二番目です。これは三番目です。これは四番目です。';

void main() {
  late Directory tmp;
  late _FakeClient client;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('text_tutor_reel_test');
    client = _FakeClient();
  });
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pumpAndSettle();
  }

  bool isActive(WidgetTester tester, int i) {
    final card = tester.widget<Card>(
      find.byKey(ValueKey('text-tutor-reel-chunk-$i')),
    );
    return card.color != Colors.transparent;
  }

  RenderParagraph _paraOf(WidgetTester tester, Finder finder) {
    final ro = tester.element(finder).renderObject;
    if (ro is RenderParagraph) return ro;
    RenderParagraph? walk(RenderObject? root) {
      if (root is RenderParagraph) return root;
      RenderParagraph? found;
      root?.visitChildren((child) {
        found ??= walk(child);
      });
      return found;
    }
    return walk(ro)!;
  }

  int? activeReelIndex(WidgetTester tester) {
    for (var i = 0; i < 20; i++) {
      final finder = find.byKey(ValueKey('text-tutor-reel-chunk-$i'));
      if (finder.evaluate().isEmpty) continue;
      if (isActive(tester, i)) return i;
    }
    return null;
  }

  Future<void> seedSession(
    WidgetTester tester, {
    Map<String, String> translations = const {},
    Map<String, String> explanations = const {},
    Map<String, List<TextTutorTurn>> conversations = const {},
    String text = _fourSentences,
    Size size = const Size(800, 1000),
    Map<String, dynamic> extraConfig = const {},
    bool withDictionary = true,
    WordResolver? lookupResolver,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    File('${tmp.path}/config.json').writeAsStringSync(
      jsonEncode({
        'targetLang': 'ja',
        'nativeLang': 'en',
        'onlineTranslations': false,
        ...extraConfig,
      }),
    );
    if (withDictionary) {
      final dictDir = Directory('${tmp.path}/dictionaries/en-ja')
        ..createSync(recursive: true);
      final index = jsonEncode({
        'title': 'T',
        'format': 3,
        'revision': 't.1',
      });
      const rows = <List<dynamic>>[
        ['東京タワー', 'とうきょうタワー', 'place', '', 0, ['Tokyo Tower'], 1, ''],
      ];
      final zip = Archive()
        ..addFile(ArchiveFile.string('index.json', index))
        ..addFile(ArchiveFile.string('term_bank_1.json', jsonEncode(rows)));
      File('${dictDir.path}/t.zip').writeAsBytesSync(ZipEncoder().encode(zip));
      final dictStore = DictionaryStore.open('${dictDir.path}/t.db');
      importDictionaryZip('${dictDir.path}/t.zip', dictStore);
      dictStore.close();
    }

    final store = TextTutorStore(tmp.path);
    final created = store.create(text, chunkSize: TextTutorChunkSize.small);
    final session = TextTutorSession(
      id: created.id,
      title: created.title,
      text: created.text,
      createdAt: created.createdAt,
      chunkSize: created.chunkSize,
      translations: Map<String, String>.from(translations),
      explanations: Map<String, String>.from(explanations),
      conversations: Map<String, List<TextTutorTurn>>.from(conversations),
    );
    await store.save([session]);
    await tester.pumpWidget(
      MaterialApp(
        home: TextTutorPage(
          storageRoot: tmp.path,
          client: client,
          speech: _FakeSpeech(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          lookupResolver: lookupResolver,
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('first chunk sits at top; neighbours are visible and dimmed', (
    tester,
  ) async {
    await seedSession(tester);
    final reel = find.byKey(const ValueKey('text-tutor-chunk-reel'));
    expect(reel, findsOneWidget);
    expect(activeReelIndex(tester), 0);
    final chunk0 =
        tester.getRect(find.byKey(const ValueKey('text-tutor-reel-chunk-0')));
    final reelRect = tester.getRect(reel);
    expect(
      chunk0.top - reelRect.top,
      lessThan(30),
      reason: 'first chunk has nothing above it, so it starts at the top',
    );
    expect(find.byKey(const ValueKey('text-tutor-reel-chunk-1')), findsOneWidget);
    expect(find.text('これは一番目です。'), findsWidgets);
    expect(find.text('これは二番目です。'), findsWidgets);
    expect(isActive(tester, 1), isFalse);
    // Tool bar exists, but no arrow buttons or chunk counter in the new view.
    expect(find.byKey(const ValueKey('text-tutor-chat')), findsOneWidget);
    expect(find.byKey(const ValueKey('text-tutor-prev-chunk')), findsNothing);
    expect(find.byKey(const ValueKey('text-tutor-next-chunk')), findsNothing);
    expect(find.textContaining('/ 4'), findsNothing);
  });

  testWidgets('cached translations render under each chunk', (tester) async {
    await seedSession(
      tester,
      translations: const {
        '0': 'First translation',
        '1': 'Second translation',
      },
    );
    expect(find.text('First translation'), findsOneWidget);
    final chunk0 =
        tester.getRect(find.byKey(const ValueKey('text-tutor-reel-chunk-0')));
    final trans0 = tester.getRect(
      find.byKey(const ValueKey('text-tutor-reel-translation-0')),
    );
    expect(trans0.top, greaterThan(chunk0.top));
    expect(trans0.bottom, lessThanOrEqualTo(chunk0.bottom));
    expect(
      find.byKey(const ValueKey('text-tutor-reel-translation-1')),
      findsOneWidget,
    );
  });

  testWidgets('one swipe or wheel burst moves exactly one chunk', (
    tester,
  ) async {
    final longText = [
      for (var i = 1; i <= 10; i++) 'これは第$i番目の文です。',
    ].join();
    await seedSession(tester, text: longText, size: const Size(430, 700));
    expect(activeReelIndex(tester), 0);
    final reel = find.byKey(const ValueKey('text-tutor-chunk-reel'));
    // A big swipe still moves only one chunk (no skipping).
    await tester.drag(reel, const Offset(0, -420));
    await settle(tester);
    expect(activeReelIndex(tester), 1);
    // Swipe down goes back one.
    await tester.drag(reel, const Offset(0, 420));
    await settle(tester);
    expect(activeReelIndex(tester), 0);

    // Mouse wheel (one burst of multiple events) also moves exactly one.
    final center = tester.getCenter(reel);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
    await settle(tester);
    expect(activeReelIndex(tester), 1);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
    await settle(tester);
    expect(activeReelIndex(tester), 2);
  });

  testWidgets('tapping a neighbouring chunk selects it (no arrows needed)', (
    tester,
  ) async {
    await seedSession(tester);
    await tester.tap(find.byKey(const ValueKey('text-tutor-reel-chunk-1')));
    await settle(tester);
    expect(activeReelIndex(tester), 1);
    expect(find.textContaining('/ 4'), findsNothing);
  });

  testWidgets('tapping a word in the active chunk opens lookup', (
    tester,
  ) async {
    await seedSession(tester, text: '東京タワー。二番目。三番目。四番目。');
    final para = _paraOf(tester, find.text('東京タワー。'));
    final box = para
        .getBoxesForSelection(
          const TextSelection(baseOffset: 1, extentOffset: 2),
        )
        .first
        .toRect();
    await tester.tapAt(para.localToGlobal(box.center));
    await settle(tester);
    expect(find.textContaining('Tokyo Tower'), findsWidgets);
  });

  testWidgets('local dictionary wins even when llm lookup is selected', (
    tester,
  ) async {
    await seedSession(
      tester,
      text: '東京タワー。二番目。三番目。四番目。',
      extraConfig: const {'wordLookupSource': 'llm'},
    );
    final para = _paraOf(tester, find.text('東京タワー。'));
    final box = para
        .getBoxesForSelection(
          const TextSelection(baseOffset: 1, extentOffset: 2),
        )
        .first
        .toRect();
    await tester.tapAt(para.localToGlobal(box.center));
    await settle(tester);
    expect(find.textContaining('Tokyo Tower'), findsWidgets);
    expect(client.calls, isEmpty);
  });

  testWidgets('late shared dictionary resolver replaces the llm fallback', (
    tester,
  ) async {
    await seedSession(
      tester,
      text: '東京タワー。二番目。三番目。四番目。',
      extraConfig: const {'wordLookupSource': 'llm'},
      withDictionary: false,
    );
    // Simulate Android's first dictionary import finishing after TextTutor
    // booted: the main app publishes a shared dictionary resolver.
    final dictDir = Directory('${tmp.path}/shared-dict')..createSync(recursive: true);
    final index = jsonEncode({'title': 'T', 'format': 3, 'revision': 't.1'});
    const rows = <List<dynamic>>[
      ['東京タワー', 'とうきょうタワー', 'place', '', 0, ['Tokyo Tower'], 1, ''],
    ];
    final zip = Archive()
      ..addFile(ArchiveFile.string('index.json', index))
      ..addFile(ArchiveFile.string('term_bank_1.json', jsonEncode(rows)));
    final zipPath = '${dictDir.path}/shared.zip';
    File(zipPath).writeAsBytesSync(ZipEncoder().encode(zip));
    final store = DictionaryStore.open('${dictDir.path}/shared.db');
    importDictionaryZip(zipPath, store);
    addTearDown(store.close);
    await tester.pumpWidget(
      MaterialApp(
        home: TextTutorPage(
          storageRoot: tmp.path,
          client: client,
          speech: _FakeSpeech(),
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          lookupResolver: LookupEngine(store),
        ),
      ),
    );
    await settle(tester);
    final para = _paraOf(tester, find.text('東京タワー。'));
    final box = para
        .getBoxesForSelection(
          const TextSelection(baseOffset: 1, extentOffset: 2),
        )
        .first
        .toRect();
    await tester.tapAt(para.localToGlobal(box.center));
    await settle(tester);
    expect(find.textContaining('Tokyo Tower'), findsWidgets);
    expect(client.calls, isEmpty);
  });

  testWidgets('translate still writes inline under the current chunk', (
    tester,
  ) async {
    await seedSession(tester);
    final textBefore = tester.getRect(find.text('これは一番目です。'));
    await tester.tap(find.byKey(const ValueKey('text-tutor-translate')));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('text-tutor-reel-translation-0')),
      findsOneWidget,
    );
    expect(find.text('This is the translation.'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('This is the translation.'),
        matching: find.byType(SelectionArea),
      ),
      findsWidgets,
    );
    final textAfter = tester.getRect(find.text('これは一番目です。'));
    expect(
      textAfter.left,
      closeTo(textBefore.left, 0.5),
      reason: 'adding a translation must not shift the chunk text alignment',
    );
    expect(textAfter.top, closeTo(textBefore.top, 0.5));
  });

  testWidgets(
    'Explain toggles the legacy view with fixed arrows and hides again',
    (tester) async {
      await seedSession(tester);
      expect(find.byKey(const ValueKey('text-tutor-chunk-reel')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('text-tutor-explain')));
      await settle(tester);
      // Legacy single-chunk view.
      expect(find.text('The teacher explains it.'), findsOneWidget);
      expect(find.byKey(const ValueKey('text-tutor-chunk-reel')), findsNothing);
      expect(find.text('これは一番目です。'), findsOneWidget);
      expect(find.text('これは二番目です。'), findsNothing);
      // Fixed circular arrows are back, no separate block or counter.
      expect(
        find.byKey(const ValueKey('text-tutor-prev-chunk')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('text-tutor-next-chunk')),
        findsOneWidget,
      );
      expect(find.textContaining('/ 4'), findsNothing);
      // Explicit close button also lives in the legacy tool row.
      expect(
        find.byKey(const ValueKey('text-tutor-close-panel')),
        findsOneWidget,
      );
      // Explain again collapses the bubble and returns to the reel (cached).
      final callsBefore = client.explainCalls;
      await tester.tap(find.byKey(const ValueKey('text-tutor-explain')));
      await settle(tester);
      expect(find.byKey(const ValueKey('text-tutor-chunk-reel')), findsOneWidget);
      expect(find.text('The teacher explains it.'), findsNothing);
      expect(client.explainCalls, callsBefore);
      // Reopening shows cached explanation without another LLM call.
      await tester.tap(find.byKey(const ValueKey('text-tutor-explain')));
      await settle(tester);
      expect(find.text('The teacher explains it.'), findsOneWidget);
      expect(client.explainCalls, callsBefore);
      // Cross closes the legacy view and returns to the reel.
      await tester.tap(find.byKey(const ValueKey('text-tutor-close-panel')));
      await settle(tester);
      expect(find.byKey(const ValueKey('text-tutor-chunk-reel')), findsOneWidget);
      expect(find.text('The teacher explains it.'), findsNothing);
    },
  );

  testWidgets('closing Explain restores the same chunk centred in the reel', (
    tester,
  ) async {
    final longText = [
      for (var i = 1; i <= 10; i++) 'これは第$i番目の文です。',
    ].join();
    await seedSession(tester, text: longText, size: const Size(430, 700));
    final reel = find.byKey(const ValueKey('text-tutor-chunk-reel'));
    for (var i = 0; i < 4; i++) {
      await tester.drag(reel, const Offset(0, -200));
      await settle(tester);
    }
    expect(activeReelIndex(tester), 4);
    await tester.tap(find.byKey(const ValueKey('text-tutor-explain')));
    await settle(tester);
    expect(find.byKey(const ValueKey('text-tutor-chunk-reel')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('text-tutor-close-panel')));
    await settle(tester);
    expect(activeReelIndex(tester), 4);
    final activeCard =
        tester.getRect(find.byKey(const ValueKey('text-tutor-reel-chunk-4')));
    final reelRect = tester.getRect(reel);
    expect(
      activeCard.center.dy,
      closeTo(reelRect.center.dy, 90),
      reason: 'closing the panel returns to the same focused chunk',
    );
  });

  testWidgets('Chat toggles the legacy view with input and returns to reel', (
    tester,
  ) async {
    await seedSession(tester);
    // Input is only part of the chat focus view.
    expect(find.byKey(const ValueKey('text-tutor-input')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('text-tutor-chat')));
    await settle(tester);
    expect(find.byKey(const ValueKey('text-tutor-chunk-reel')), findsNothing);
    expect(find.byKey(const ValueKey('text-tutor-input')), findsOneWidget);
    expect(find.text('これは一番目です。'), findsOneWidget);
    expect(find.text('これは二番目です。'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-input')),
      'What does this mean?',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-send')));
    await settle(tester);
    expect(find.text('Tutor reply.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('text-tutor-chat')));
    await settle(tester);
    expect(find.byKey(const ValueKey('text-tutor-chunk-reel')), findsOneWidget);
    expect(find.byKey(const ValueKey('text-tutor-input')), findsNothing);
    expect(find.text('Tutor reply.'), findsNothing);
  });
}
