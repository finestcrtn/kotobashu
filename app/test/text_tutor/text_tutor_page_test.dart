// TextTutor base flow: paste text -> chunk -> navigate -> translate / explain ->
// per-chunk tutor chat with chunk only in the initial message -> voice reply.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/speech/speech_service.dart';
import 'package:kotoba/src/core/lang/pair_config.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_chunk.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_local_video.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_file_import.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_page.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_session.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_web_import.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_youtube.dart';

class FakeClient extends LlmClient {
  FakeClient({
    this.translateReply = 'This is the translation.',
    this.explainReply = 'The teacher explains it.',
    this.translateGate,
    this.explainGate,
    this.tutorGate,
  }) : super(online: true, streaming: false);
  final List<List<Map<String, dynamic>>> calls = [];
  final String translateReply;
  final String explainReply;
  final Completer<String>? translateGate;
  final Completer<String>? explainGate;
  final Completer<String>? tutorGate;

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
    String reply;
    if (system.contains('Translate the')) {
      reply = translateGate != null
          ? await translateGate!.future
          : translateReply;
    } else if (system.contains('meaningful building blocks')) {
      reply = explainGate != null ? await explainGate!.future : explainReply;
    } else {
      reply = tutorGate != null ? await tutorGate!.future : 'Tutor reply.';
    }
    if (cancelToken?.isCancelled ?? false) {
      throw const LlmCancelledException();
    }
    return reply;
  }
}

class FakeSpeech extends SpeechService {
  final List<(String, String?)> spoken = [];
  final List<String> streamed = [];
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
  }) async {
    spoken.add((text, lang));
    return null;
  }

  @override
  Future<SpeakResult?> speakStreamed(
    String text, {
    int? speakerId,
    void Function()? onFirstAudio,
  }) async {
    streamed.add(text);
    return null;
  }

  @override
  Future<void> prewarmStt() async {}
  @override
  Future<bool> startRecording() async => true;
  @override
  Future<String> stopRecordingAndTranscribe({String? forcedLanguage}) async =>
      'via voice';
}

void main() {
  late Directory tmp;

  setUp(
    () => tmp = Directory.systemTemp.createTempSync('text_tutor_page_test'),
  );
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

  int? activeReelIndex(WidgetTester tester) {
    for (var i = 0; i < 30; i++) {
      final f = find.byKey(ValueKey('text-tutor-reel-chunk-$i'));
      if (f.evaluate().isEmpty) continue;
      if (tester.widget<Card>(f).color != Colors.transparent) return i;
    }
    return null;
  }

  Future<void> pumpTextTutor(
    WidgetTester tester, {
    required FakeClient client,
    required FakeSpeech speech,
    LanguagePair pair = const LanguagePair(target: 'ja', native_: 'en'),
    Map<String, dynamic> extraConfig = const {},
    TextTutorImportPicker? importPicker,
    Future<TextTutorWebImportResult> Function(Uri)? webFetcher,
    Future<TextTutorYoutubeVideo> Function(String, String)? youtubeFetcher,
    Widget Function(
      String,
      TextTutorChunk,
      int,
      bool,
      bool,
      ValueChanged<int>?,
    )?
    videoPlayerBuilder,
    TextTutorVideoPicker? videoPicker,
    TextTutorSubtitlePicker? subtitlePicker,
    TextTutorVideoProber? videoProber,
    TextTutorCueLoader? cueLoader,
    Future<void> Function()? onOpenGlobalSettings,
    Widget Function(
      TextTutorLocalVideo,
      TextTutorChunk,
      int,
      bool,
      bool,
      ValueChanged<int>?,
    )?
    localVideoPlayerBuilder,
  }) async {
    File('${tmp.path}/config.json').writeAsStringSync(
      jsonEncode({
        'targetLang': pair.target,
        'nativeLang': pair.native_,
        'onlineTranslations': false,
        ...extraConfig,
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TextTutorPage(
          storageRoot: tmp.path,
          client: client,
          speech: speech,
          pair: pair,
          importPicker: importPicker,
          webFetcher: webFetcher,
          youtubeFetcher: youtubeFetcher,
          videoPlayerBuilder: videoPlayerBuilder,
          videoPicker: videoPicker,
          subtitlePicker: subtitlePicker,
          videoProber: videoProber,
          cueLoader: cueLoader,
          onOpenGlobalSettings: onOpenGlobalSettings,
          localVideoPlayerBuilder: localVideoPlayerBuilder,
        ),
      ),
    );
    // Boot reads config/session files: real I/O must be allowed to finish
    // before the widget test pumps frames.
    await settle(tester);
  }

  testWidgets('paste text, navigate chunks, translate, explain and ask tutor', (
    tester,
  ) async {
    final client = FakeClient();
    final speech = FakeSpeech();
    await pumpTextTutor(
      tester,
      client: client,
      speech: speech,
      extraConfig: const {kConfigTextTutorSpeakAnswers: true},
    );

    expect(find.text('What do you want to learn with?'), findsOneWidget);

    final firstChunk = '${'あ' * 250}。';
    final secondChunk = '${'い' * 250}。';
    await tester.tap(find.byKey(const ValueKey('text-tutor-import-paste')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-new-text')),
      '$firstChunk$secondChunk',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
    await settle(tester);

    expect(activeReelIndex(tester), 0);
    // Text sessions have no video, so no hide/show video button.
    expect(find.byKey(const ValueKey('text-tutor-video-toggle')), findsNothing);
    // Translate and Explain are labelled buttons; Speak answers lives in
    // settings now, not on the session page.
    expect(find.text('Translate'), findsOneWidget);
    expect(find.text('Explain'), findsOneWidget);
    expect(find.text('Speak answers'), findsNothing);

    // The default 28pt font makes a long next chunk taller than the test
    // viewport; a swipe advances to the next chunk (the real gesture path).
    await tester.drag(
      find.byKey(const ValueKey('text-tutor-chunk-reel')),
      const Offset(0, -300),
    );
    await settle(tester);
    expect(activeReelIndex(tester), 1);

    await tester.tap(find.byKey(const ValueKey('text-tutor-translate')));
    await settle(tester);
    expect(find.text('This is the translation.'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('This is the translation.'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
      reason: 'translation text must be selectable/copyable',
    );

    await tester.tap(find.byKey(const ValueKey('text-tutor-explain')));
    await settle(tester);
    expect(find.text('The teacher explains it.'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('The teacher explains it.'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
      reason: 'explanation text must be selectable/copyable',
    );

    // Explain again collapses the bubble and returns to the reel; the
    // cached explanation reopens without another model call.
    await tester.tap(find.byKey(const ValueKey('text-tutor-explain')));
    await settle(tester);
    expect(find.byKey(const ValueKey('text-tutor-chunk-reel')), findsOneWidget);
    expect(find.text('The teacher explains it.'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('text-tutor-explain')));
    await settle(tester);
    expect(find.text('The teacher explains it.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('text-tutor-chat')));
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-input')),
      'What does this line mean?',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-send')));
    await settle(tester);
    expect(find.text('Tutor reply.'), findsOneWidget);

    final tutorCalls = client.calls.where(
      (m) =>
          (m.first['content'] as String).contains('MUST write your answer in'),
    );
    final initial = tutorCalls.first;
    expect((initial.first['content'] as String), contains('English'));
    expect((initial.first['content'] as String), contains('Japanese'));
    expect((initial.last['content'] as String), contains(secondChunk));
    expect(
      (initial.last['content'] as String),
      contains('What does this line mean?'),
    );

    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-input')),
      'Tell me more',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-send')));
    await settle(tester);
    final followUp = client.calls.last;
    expect(followUp.last['content'], 'Tell me more');
    // The tutor reply goes through the multi-language streamed TTS pipeline,
    // never a forced single language.
    expect(speech.streamed, contains('Tutor reply.'));
    expect(speech.spoken.any((s) => s.$1 == 'Tutor reply.'), isFalse);

    // Back to chunk 1: its own fresh context, with chunk 1 injected.
    await tester.ensureVisible(
      find.byKey(const ValueKey('text-tutor-prev-chunk')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('text-tutor-prev-chunk')));
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-input')),
      'First chunk question',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-send')));
    await settle(tester);
    final chunkOneCall = client.calls.last;
    expect((chunkOneCall.last['content'] as String), contains(firstChunk));
    expect(
      (chunkOneCall.last['content'] as String),
      contains('First chunk question'),
    );
  });

  testWidgets('New session opens a blank screen and mic only fills the input', (
    tester,
  ) async {
    final client = FakeClient();
    final speech = FakeSpeech();
    await pumpTextTutor(tester, client: client, speech: speech);

    await tester.tap(find.byKey(const ValueKey('text-tutor-import-paste')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-new-text')),
      'Hello world this is a test sentence',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
    await settle(tester);
    expect(activeReelIndex(tester), 0);

    // On a narrow window the sessions panel is an overlay opened by the menu
    // button; New session actually leaves the current session.
    await tester.tap(find.byKey(const ValueKey('text-tutor-sessions-button')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('text-tutor-new-session')));
    await settle(tester);
    expect(find.text('What do you want to learn with?'), findsOneWidget);

    // Reopen the old session from the panel, then use the mic: the transcript
    // must land in the input field, not be sent automatically.
    await tester.tap(find.byKey(const ValueKey('text-tutor-sessions-button')));
    await settle(tester);
    expect(
      find.text('Hello world this is a'),
      findsOneWidget,
      reason: 'the old session stays in the sessions panel',
    );
    await tester.tap(find.text('Hello world this is a'));
    await settle(tester);
    expect(activeReelIndex(tester), 0);

    // Chat is a focused panel now; open it to reach the mic/input row.
    await tester.tap(find.byKey(const ValueKey('text-tutor-chat')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('text-tutor-mic')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('text-tutor-mic')));
    await settle(tester);

    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('text-tutor-input')),
    );
    expect(field.controller!.text, 'via voice');
    expect(client.calls, isEmpty, reason: 'mic must not send by itself');

    await tester.tap(find.byKey(const ValueKey('text-tutor-send')));
    await settle(tester);
    expect(client.calls, isNotEmpty);
  });

  testWidgets(
    'gear opens settings with Speak answers, Auto translate and Auto explain',
    (tester) async {
      final client = FakeClient();
      final speech = FakeSpeech();
      await pumpTextTutor(tester, client: client, speech: speech);

      await tester.tap(find.byKey(const ValueKey('text-tutor-settings')));
      await settle(tester);

      expect(
        find.byKey(const ValueKey('text-tutor-setting-speak')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('text-tutor-setting-auto-translate')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('text-tutor-setting-auto-explain')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('text-tutor-setting-speak')));
      await settle(tester);
      await tester.tap(
        find.byKey(const ValueKey('text-tutor-setting-auto-translate')),
      );
      await settle(tester);
      await tester.tap(
        find.byKey(const ValueKey('text-tutor-setting-auto-explain')),
      );
      await settle(tester);

      final cfg = jsonDecode(
        File('${tmp.path}/config.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(cfg[kConfigTextTutorSpeakAnswers], isTrue);
      expect(cfg[kConfigTextTutorAutoTranslate], isTrue);
      expect(cfg[kConfigTextTutorAutoExplain], isTrue);
    },
  );

  testWidgets('font-size sliders resize chunk and tool text and persist',
      (tester) async {
    await pumpTextTutor(tester, client: FakeClient(), speech: FakeSpeech());
    // Paste a chunk so the reel is visible.
    await tester.tap(find.byKey(const ValueKey('text-tutor-import-paste')));
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-new-text')),
      '今日はいい天気ですね。',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('text-tutor-settings')));
    await settle(tester);
    final mainSlider = tester.widget<Slider>(
      find.byKey(const ValueKey('text-tutor-main-font-slider')),
    );
    final toolSlider = tester.widget<Slider>(
      find.byKey(const ValueKey('text-tutor-tool-font-slider')),
    );
    expect(mainSlider.value, 28);
    expect(toolSlider.value, 20);
    mainSlider.onChanged!(28);
    toolSlider.onChanged!(18);
    await settle(tester);

    final cfg = jsonDecode(
      File('${tmp.path}/config.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    expect(cfg[kConfigTextTutorMainFontSize], 28);
    expect(cfg[kConfigTextTutorToolFontSize], 18);
    final text = tester.widget<Text>(
      find.text('今日はいい天気ですね。').first,
    );
    expect(text.style?.fontSize, 28);
  });

  testWidgets('subtitle timing slider shifts and saves the video session', (
    tester,
  ) async {
    final store = TextTutorStore(tmp.path);
    await store.save([
      store.create(
        '最初の文',
        localVideo: TextTutorLocalVideo(
          filePath: '/videos/episode.mkv',
          title: 'Episode',
          cues: const [
            TextTutorCue(text: '最初の文', startMs: 1000, endMs: 3000),
          ],
        ),
      ),
    ]);
    await pumpTextTutor(
      tester,
      client: FakeClient(),
      speech: FakeSpeech(),
      localVideoPlayerBuilder: (
        video,
        chunk,
        nonce,
        viewMode,
        autoPlay,
        onPositionMs,
      ) => const SizedBox.shrink(),
    );

    await tester.tap(find.byKey(const ValueKey('text-tutor-settings')));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('text-tutor-subtitle-offset-slider')),
      findsOneWidget,
    );
    await tester.tap(find.text('+0.1 s'));
    await settle(tester);
    await tester.tap(find.text('+0.1 s'));
    await settle(tester);

    final loaded = (await TextTutorStore(tmp.path).load()).single;
    expect(loaded.subtitleOffsetMs, 200);
    expect(loaded.chunks.single.startMs, 1200);
    expect(loaded.chunks.single.endMs, 3200);

    await tester.tap(find.byKey(const ValueKey('text-tutor-settings')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('text-tutor-subtitle-offset-reset')));
    await settle(tester);
    final reset = (await TextTutorStore(tmp.path).load()).single;
    expect(reset.subtitleOffsetMs, 0);
    expect(reset.chunks.single.startMs, 1000);
  });

  testWidgets('Speak answers is off by default', (tester) async {
    final client = FakeClient();
    final speech = FakeSpeech();
    await pumpTextTutor(tester, client: client, speech: speech);
    await tester.tap(find.byKey(const ValueKey('text-tutor-import-paste')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-new-text')),
      'これは一つの文です。',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('text-tutor-chat')));
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-input')),
      'Question',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-send')));
    await settle(tester);
    expect(find.text('Tutor reply.'), findsOneWidget);
    expect(speech.streamed, isEmpty);
  });

  testWidgets('auto translate + auto explain run when a chunk opens', (
    tester,
  ) async {
    final client = FakeClient();
    final speech = FakeSpeech();
    await pumpTextTutor(
      tester,
      client: client,
      speech: speech,
      extraConfig: {
        kConfigTextTutorAutoTranslate: true,
        kConfigTextTutorAutoExplain: true,
        kConfigTextTutorSpeakAnswers: false,
      },
    );

    await tester.tap(find.byKey(const ValueKey('text-tutor-import-paste')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-new-text')),
      '${'あ' * 59}。\n${'い' * 59}。',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
    await settle(tester);

    // Auto explain opens the legacy explain panel.
    expect(find.byKey(const ValueKey('text-tutor-chunk-reel')), findsNothing);
    expect(find.text('This is the translation.'), findsOneWidget);
    expect(find.text('The teacher explains it.'), findsOneWidget);
    final afterFirst = client.calls.length;
    expect(
      client.calls.any(
        (m) => (m.first['content'] as String).contains('Translate the'),
      ),
      isTrue,
    );
    expect(
      client.calls.any(
        (m) => (m.first['content'] as String).contains(
          'meaningful building blocks',
        ),
      ),
      isTrue,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('text-tutor-next-chunk')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('text-tutor-next-chunk')));
    await settle(tester);
    expect(find.text('${'い' * 59}。'), findsOneWidget);
    expect(client.calls.length, greaterThanOrEqualTo(afterFirst + 2));
    expect(find.text('This is the translation.'), findsOneWidget);
    // The next chunk's explain bubble is visible (only the current chunk).
    expect(find.text('The teacher explains it.'), findsOneWidget);
    expect(find.text('${'あ' * 59}。'), findsNothing);

    // Speak answers is off in config: asking does not synthesise speech.
    await tester.tap(find.byKey(const ValueKey('text-tutor-chat')));
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-input')),
      'A question',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-send')));
    await settle(tester);
    expect(speech.streamed, isEmpty);
  });

  testWidgets('auto explain alone runs without auto translate', (tester) async {
    final client = FakeClient();
    final speech = FakeSpeech();
    await pumpTextTutor(
      tester,
      client: client,
      speech: speech,
      extraConfig: {
        kConfigTextTutorAutoTranslate: false,
        kConfigTextTutorAutoExplain: true,
      },
    );

    await tester.tap(find.byKey(const ValueKey('text-tutor-import-paste')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-new-text')),
      'これは一つの文です。',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
    await settle(tester);

    expect(find.text('The teacher explains it.'), findsOneWidget);
    expect(find.text('Translation'), findsNothing);
    expect(
      client.calls.any(
        (m) => (m.first['content'] as String).contains('Translate the'),
      ),
      isFalse,
    );
  });

  testWidgets('wide layout centres content in the window under the switcher', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = FakeClient();
    final speech = FakeSpeech();
    await pumpTextTutor(tester, client: client, speech: speech);

    final cardCenter = tester.getCenter(find.byType(Card).first);
    expect(cardCenter.dx, closeTo(640, 1.0));
  });

  testWidgets(
    'long explanation is shown in full (not truncated at 700) and scrolls',
    (tester) async {
      final longExplain = List.generate(
        40,
        (i) => 'Line ${i + 1}: これは説明の行です。 This line explains part $i.',
      ).join('\n');
      expect(longExplain.length, greaterThan(700));
      final client = FakeClient(explainReply: longExplain);
      final speech = FakeSpeech();
      await pumpTextTutor(tester, client: client, speech: speech);

      await tester.tap(find.byKey(const ValueKey('text-tutor-import-paste')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('text-tutor-new-text')),
        'これは説明が必要な文です。',
      );
      await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('text-tutor-explain')));
      await settle(tester);

      expect(
        find.text(longExplain),
        findsOneWidget,
        reason: 'the full explanation must reach the bubble, no ellipsis cut',
      );
      expect(
        find.ancestor(
          of: find.text(longExplain),
          matching: find.byWidgetPredicate(
            (w) => w is Scrollbar && w.thumbVisibility == true,
          ),
        ),
        findsOneWidget,
        reason: 'long explanation must live in a visible scrollbar',
      );
    },
  );

  testWidgets('new-session chunk size selector applies and is remembered', (
    tester,
  ) async {
    final client = FakeClient();
    final speech = FakeSpeech();
    await pumpTextTutor(tester, client: client, speech: speech);

    for (final id in ['small', 'normal', 'big', 'huge']) {
      expect(find.byKey(ValueKey('text-tutor-size-$id')), findsOneWidget);
    }
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('text-tutor-size-small')),
          )
          .selected,
      isTrue,
    );

    await tester.tap(find.byKey(const ValueKey('text-tutor-size-big')));
    await settle(tester);
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('text-tutor-size-big')))
          .selected,
      isTrue,
    );
    final cfg1 = jsonDecode(
      File('${tmp.path}/config.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    expect(cfg1[kConfigTextTutorChunkSize], 'big');

    final sentences = [
      for (final c in ['あ', 'い', 'う', 'え']) '${c * 59}。',
    ];
    await tester.tap(find.byKey(const ValueKey('text-tutor-import-paste')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-new-text')),
      sentences.join(),
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
    await settle(tester);
    expect(activeReelIndex(tester), 0);
    expect(
      find.byKey(const ValueKey('text-tutor-reel-chunk-1')),
      findsOneWidget,
      reason: 'Big (200 chars) fits three 60-char sentences, Normal only one',
    );

    // Opening a brand-new session still has the remembered size selected.
    await tester.tap(find.byKey(const ValueKey('text-tutor-sessions-button')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('text-tutor-new-session')));
    await settle(tester);
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('text-tutor-size-big')))
          .selected,
      isTrue,
    );
  });

  testWidgets('changing chunk size warns and recreates the session wiped', (
    tester,
  ) async {
    final client = FakeClient();
    final speech = FakeSpeech();
    await pumpTextTutor(tester, client: client, speech: speech);

    final sentences = [
      for (final c in ['あ', 'い', 'う', 'え']) '${c * 59}。',
    ];
    await tester.tap(find.byKey(const ValueKey('text-tutor-import-paste')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-new-text')),
      sentences.join(),
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
    await settle(tester);
    expect(activeReelIndex(tester), 0);

    await tester.tap(find.byKey(const ValueKey('text-tutor-translate')));
    await settle(tester);
    expect(find.text('This is the translation.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('text-tutor-explain')));
    await settle(tester);
    expect(find.text('The teacher explains it.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('text-tutor-chat')));
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-input')),
      'A question',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-send')));
    await settle(tester);
    expect(find.text('This is the translation.'), findsOneWidget);
    expect(find.text('Tutor reply.'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('text-tutor-chunk-size-button')),
    );
    await settle(tester);
    expect(
      find.byKey(const ValueKey('text-tutor-chunk-size-warning')),
      findsOneWidget,
    );
    expect(find.textContaining('deletes all translations'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('text-tutor-size-big')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('text-tutor-chunk-size-apply')));
    await settle(tester);

    expect(activeReelIndex(tester), 0);
    expect(find.text('This is the translation.'), findsNothing);
    expect(find.text('The teacher explains it.'), findsNothing);
    expect(find.text('Tutor reply.'), findsNothing);

    final saved = jsonDecode(
      File('${tmp.path}/text_tutor_sessions.json').readAsStringSync(),
    ) as List;
    expect(saved, hasLength(1));
    final session = saved.single as Map<String, dynamic>;
    expect(session['chunkSize'], 'big');
    expect((session['translations'] as Map).isEmpty, isTrue);
    expect((session['explanations'] as Map).isEmpty, isTrue);
    expect((session['conversations'] as Map).isEmpty, isTrue);
  });

  testWidgets('works for any language pair through {native}/{target} prompts', (
    tester,
  ) async {
    final client = FakeClient();
    final speech = FakeSpeech();
    await pumpTextTutor(
      tester,
      client: client,
      speech: speech,
      pair: const LanguagePair(target: 'es', native_: 'de'),
    );

    expect(find.text('What do you want to learn with?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('text-tutor-import-paste')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-new-text')),
      'Hola mundo. ¿Cómo estás?',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('text-tutor-chat')));
    await settle(tester);

    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-input')),
      'Was heißt das?',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-send')));
    await settle(tester);

    final tutorCall = client.calls.last;
    expect((tutorCall.first['content'] as String), contains('German'));
    expect((tutorCall.first['content'] as String), contains('Spanish'));
    expect((tutorCall.first['content'] as String), isNot(contains('{native}')));
    expect((tutorCall.last['content'] as String), contains('Hola mundo.'));
  });

  testWidgets('imported file text is prefilled and starts a normal session', (
    tester,
  ) async {
    final client = FakeClient();
    final speech = FakeSpeech();
    var picks = 0;
    await pumpTextTutor(
      tester,
      client: client,
      speech: speech,
      importPicker: () async {
        picks++;
        return const TextTutorImportResult(
          text: '吾輩は猫である。\n名前はまだ無い。',
          name: 'book.txt',
        );
      },
    );

    expect(
      find.byKey(const ValueKey('text-tutor-import-file')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-import-file')));
    await settle(tester);

    expect(picks, 1);
    expect(find.textContaining('Imported book.txt'), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('text-tutor-new-text')),
    );
    expect(field.controller!.text, contains('吾輩は猫である。'));

    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
    await settle(tester);
    expect(activeReelIndex(tester), 0);
    expect(find.textContaining('吾輩は猫である。'), findsWidgets);
  });

  testWidgets(
    'import failures are shown without leaving the new-session form',
    (tester) async {
      await pumpTextTutor(
        tester,
        client: FakeClient(),
        speech: FakeSpeech(),
        importPicker: () async => throw const TextTutorImportException(
          TextTutorImportFailure.noTextLayer,
        ),
      );

      await tester.tap(find.byKey(const ValueKey('text-tutor-import-file')));
      await settle(tester);

      expect(find.textContaining('no text layer'), findsOneWidget);
      expect(find.text('What do you want to learn with?'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('text-tutor-import-paste')),
        findsOneWidget,
      );
    },
  );

  testWidgets('web page link is fetched and prefilled like pasted text', (
    tester,
  ) async {
    Uri? fetched;
    await pumpTextTutor(
      tester,
      client: FakeClient(),
      speech: FakeSpeech(),
      webFetcher: (url) async {
        fetched = url;
        return TextTutorWebImportResult(
          text: '今日はいい天気です。\n散歩に行きましょう。',
          title: '天気',
          url: url.toString(),
        );
      },
    );

    await tester.tap(find.byKey(const ValueKey('text-tutor-import-web')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, 'example.com/weather');
    await tester.tap(find.text('Load'));
    await settle(tester);

    expect(fetched.toString(), 'https://example.com/weather');
    expect(find.textContaining('Imported web page'), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('text-tutor-new-text')),
    );
    expect(field.controller!.text, contains('今日はいい天気です。'));
  });

  testWidgets('bad web address stays in the dialog with a message', (
    tester,
  ) async {
    await pumpTextTutor(
      tester,
      client: FakeClient(),
      speech: FakeSpeech(),
      webFetcher: (_) async => throw StateError('should not be called'),
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-import-web')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'ftp://example.com');
    await tester.tap(find.text('Load'));
    await tester.pumpAndSettle();

    expect(find.textContaining('http:// or https://'), findsOneWidget);
    expect(find.text('Import from a web page'), findsOneWidget);
  });

  testWidgets('a restored video session does not autoplay on app start', (
    tester,
  ) async {
    final store = TextTutorStore(tmp.path);
    final video = TextTutorYoutubeVideo(
      videoId: 'SRSmd2sXpVQ',
      title: 'Restored clip',
      languageCode: 'ja',
      isAutoGenerated: false,
      cues: const [TextTutorCue(text: '最初の文です。', startMs: 0, endMs: 2000)],
    );
    await store.save([store.createVideo(video)]);

    final autoPlayValues = <bool>[];
    await pumpTextTutor(
      tester,
      client: FakeClient(),
      speech: FakeSpeech(),
      videoPlayerBuilder: (id, chunk, nonce, viewMode, autoPlay, onPos) {
        autoPlayValues.add(autoPlay);
        return const SizedBox(key: ValueKey('fake-player'));
      },
    );

    expect(autoPlayValues, isNotEmpty);
    expect(autoPlayValues.first, isFalse, reason: 'no autoplay on boot');

    await tester.tap(find.byKey(const ValueKey('text-tutor-video-view-mode')));
    await settle(tester);
    expect(
      autoPlayValues.last,
      isTrue,
      reason: 'user interaction enables playback',
    );
  });

  testWidgets('reopens session on its last chunk and persists navigation', (
    tester,
  ) async {
    final store = TextTutorStore(tmp.path);
    final created = store.create(
      'あああああ。いいいいい。ううううう。',
      chunkSize: TextTutorChunkSize.small,
    );
    await store.save([created.copyWithLastChunk(2)]);

    await pumpTextTutor(tester, client: FakeClient(), speech: FakeSpeech());
    expect(activeReelIndex(tester), 2);
    expect(find.text('ううううう。'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('text-tutor-reel-chunk-1')));
    await settle(tester);
    expect(activeReelIndex(tester), 1);
    final saved = jsonDecode(
      File('${tmp.path}/text_tutor_sessions.json').readAsStringSync(),
    ) as List;
    expect((saved.first as Map)['lastChunk'], 1);
  });

  testWidgets('TextTutor panel opens the shared Cards page', (tester) async {
    await pumpTextTutor(tester, client: FakeClient(), speech: FakeSpeech());
    await tester.tap(find.byKey(const ValueKey('text-tutor-sessions-button')));
    await tester.pumpAndSettle();
    final cardsButton = find.byKey(const ValueKey('text-tutor-study-cards'));
    expect(cardsButton, findsOneWidget);
    await tester.tap(cardsButton);
    await tester.pumpAndSettle();
    expect(find.text('Spaced Repetition'), findsOneWidget);
    expect(find.byKey(const ValueKey('study-all-button')), findsOneWidget);
  });

  testWidgets('TextTutor settings menu opens global settings', (tester) async {
    var opened = 0;
    await pumpTextTutor(
      tester,
      client: FakeClient(),
      speech: FakeSpeech(),
      onOpenGlobalSettings: () async => opened++,
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-settings')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('text-tutor-setting-speak')),
      findsOneWidget,
    );
    final global = find.byKey(const ValueKey('text-tutor-global-settings'));
    expect(global, findsOneWidget);
    await tester.tap(global);
    await tester.pumpAndSettle();
    expect(opened, 1);
  });

  testWidgets(
    'local video import lists tracks, accepts an external subtitle file and '
    'opens a timed session with the same toggles as YouTube',
    (tester) async {
      final client = FakeClient();
      final speech = FakeSpeech();
      final cues = [
        const TextTutorCue(text: '最初の文です。', startMs: 1000, endMs: 4000),
        const TextTutorCue(text: '次の文です。', startMs: 5000, endMs: 9000),
      ];
      await pumpTextTutor(
        tester,
        client: client,
        speech: speech,
        videoPicker: () async => const TextTutorPickedFile(
          path: '/videos/episode.mkv',
          name: 'episode.mkv',
        ),
        videoProber: (path) async => TextTutorMediaTracks(
          audio: [
            const TextTutorMediaTrack(
              index: 0,
              kind: TextTutorMediaTrackKind.audio,
              language: 'rus',
            ),
            const TextTutorMediaTrack(
              index: 1,
              kind: TextTutorMediaTrackKind.audio,
              language: 'jpn',
            ),
          ],
          subtitle: [
            const TextTutorMediaTrack(
              index: 0,
              kind: TextTutorMediaTrackKind.subtitle,
              language: 'rus',
            ),
            const TextTutorMediaTrack(
              index: 1,
              kind: TextTutorMediaTrackKind.subtitle,
              language: 'jpn',
            ),
          ],
          durationMs: 60000,
        ),
        subtitlePicker: () async => const TextTutorPickedFile(
          path: '/subs/episode.srt',
          name: 'episode.srt',
        ),
        cueLoader: (path, subtitleIndex, externalPath, workDir) async {
          expect(externalPath, '/subs/episode.srt');
          return cues;
        },
        localVideoPlayerBuilder: (
          video,
          chunk,
          nonce,
          viewMode,
          autoPlay,
          onPosition,
        ) => const SizedBox(key: ValueKey('fake-local-player')),
      );

      await tester.tap(
        find.byKey(const ValueKey('text-tutor-import-video-file')),
      );
      await settle(tester);

      expect(find.text('Video subtitles & audio'), findsOneWidget);
      expect(find.textContaining('episode.mkv'), findsWidgets);
      expect(
        find.byKey(const ValueKey('text-tutor-subtitle-track-0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('text-tutor-subtitle-track-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('text-tutor-audio-track-1')),
        findsOneWidget,
      );
      // Both lists default to their first track.
      expect(
        tester
            .widget<RadioListTile<int>>(
              find.byKey(const ValueKey('text-tutor-subtitle-track-0')),
            )
            .groupValue,
        0,
      );
      expect(
        tester
            .widget<RadioListTile<int>>(
              find.byKey(const ValueKey('text-tutor-audio-track-1')),
            )
            .groupValue,
        0,
      );

      await tester.tap(find.byKey(const ValueKey('text-tutor-pick-subtitle')));
      await settle(tester);
      expect(find.textContaining('Using episode.srt'), findsOneWidget);
      expect(find.textContaining('2 subtitle lines ready'), findsOneWidget);
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.byKey(const ValueKey('text-tutor-local-start')),
            )
            .enabled,
        isTrue,
      );

      await tester.tap(find.byKey(const ValueKey('text-tutor-local-start')));
      await settle(tester);

      expect(activeReelIndex(tester), 0);
      expect(find.byKey(const ValueKey('fake-local-player')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('text-tutor-video-toggle')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('text-tutor-video-view-mode')),
        findsOneWidget,
      );

      final saved = jsonDecode(
        File('${tmp.path}/text_tutor_sessions.json').readAsStringSync(),
      ) as List;
      expect(saved.length, 1);
      final storedVideo = (saved.first as Map)['localVideo'] as Map;
      expect(storedVideo['filePath'], '/videos/episode.mkv');
      expect(storedVideo['subtitleFilePath'], '/subs/episode.srt');
      expect((storedVideo['cues'] as List).length, 2);
      expect((storedVideo['audioTracks'] as List).length, 2);
      expect(storedVideo['selectedAudioIndex'], 0);
    },
  );

  testWidgets('local video with a single subtitle track auto-selects it', (
    tester,
  ) async {
    final client = FakeClient();
    final speech = FakeSpeech();
    await pumpTextTutor(
      tester,
      client: client,
      speech: speech,
      videoPicker: () async =>
          const TextTutorPickedFile(path: '/videos/one.mkv', name: 'one.mkv'),
      videoProber: (path) async => TextTutorMediaTracks(
        audio: const [
          TextTutorMediaTrack(
            index: 0,
            kind: TextTutorMediaTrackKind.audio,
            language: 'jpn',
          ),
        ],
        subtitle: const [
          TextTutorMediaTrack(
            index: 0,
            kind: TextTutorMediaTrackKind.subtitle,
            language: 'jpn',
          ),
        ],
        durationMs: 10000,
      ),
      cueLoader: (path, subtitleIndex, externalPath, workDir) async {
        expect(subtitleIndex, 0);
        expect(externalPath, '');
        return const [TextTutorCue(text: '一つだけ。', startMs: 0, endMs: 2000)];
      },
      localVideoPlayerBuilder: (
        video,
        chunk,
        nonce,
        viewMode,
        autoPlay,
        onPosition,
      ) => const SizedBox(key: ValueKey('fake-local-player')),
    );

    await tester.tap(
      find.byKey(const ValueKey('text-tutor-import-video-file')),
    );
    await settle(tester);

    expect(
      find.byKey(const ValueKey('text-tutor-subtitle-track-1')),
      findsNothing,
    );
    expect(
      tester
          .widget<RadioListTile<int>>(
            find.byKey(const ValueKey('text-tutor-subtitle-track-0')),
          )
          .groupValue,
      0,
    );
    expect(find.textContaining('1 subtitle lines ready'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('text-tutor-local-start')));
    await settle(tester);
    expect(find.byKey(const ValueKey('fake-local-player')), findsOneWidget);
    expect(activeReelIndex(tester), 0);
  });

  testWidgets(
    'YouTube import opens a video session: player on top, timed chunks, '
    'replay button and next-chunk auto start',
    (tester) async {
      final calls = <String>[];
      final playerCalls = <({String videoId, int chunkIndex, int playNonce})>[];
      ValueChanged<int>? lastPositionCallback;
      var lastViewMode = false;
      final video = TextTutorYoutubeVideo(
        videoId: 'SRSmd2sXpVQ',
        title: '日本語の動画',
        languageCode: 'ja',
        isAutoGenerated: true,
        cues: const [
          TextTutorYoutubeCue(text: '最初の文です。', startMs: 0, endMs: 2000),
          TextTutorYoutubeCue(text: '次の文です。', startMs: 2000, endMs: 4000),
        ],
      );
      await pumpTextTutor(
        tester,
        client: FakeClient(),
        speech: FakeSpeech(),
        youtubeFetcher: (id, target) async {
          calls.add('$id:$target');
          return video;
        },
        videoPlayerBuilder:
            (videoId, chunk, playNonce, viewMode, autoPlay, onPosition) {
              lastPositionCallback = onPosition;
              lastViewMode = viewMode;
              playerCalls.add((
                videoId: videoId,
                chunkIndex: chunk.index,
                playNonce: playNonce,
              ));
              return SizedBox(
                key: const ValueKey('test-video-player'),
                child: Text(
                  '$videoId@${chunk.startMs}-${chunk.endMs}#$playNonce',
                ),
              );
            },
      );

      await tester.tap(find.byKey(const ValueKey('text-tutor-import-youtube')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'https://www.youtube.com/watch?v=SRSmd2sXpVQ',
      );
      await tester.tap(find.text('Load'));
      await settle(tester);

      expect(calls, ['SRSmd2sXpVQ:ja']);
      expect(activeReelIndex(tester), 0);
      expect(find.text('最初の文です。'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('text-tutor-replay-chunk')),
        findsOneWidget,
      );
      expect(playerCalls.last.videoId, 'SRSmd2sXpVQ');
      expect(playerCalls.last.chunkIndex, 0);
      expect(playerCalls.last.playNonce, 0);

      // Video section spans full width; the player keeps 16:9 and sits above
      // the chunk text.
      final sectionFinder = find.byKey(
        const ValueKey('text-tutor-video-section'),
      );
      final playerFinder = find.byKey(const ValueKey('test-video-player'));
      final chunkFinder = find.text('最初の文です。');
      expect(tester.getSize(sectionFinder).width, 800);
      final playerSize = tester.getSize(playerFinder);
      expect(playerSize.width / playerSize.height, closeTo(16 / 9, 0.01));
      expect(
        tester.getTopLeft(playerFinder).dy,
        lessThan(tester.getTopLeft(chunkFinder).dy),
      );

      // Hide/show video button exists only for video sessions and collapses
      // the player without losing the session.
      final toggleFinder = find.byKey(
        const ValueKey('text-tutor-video-toggle'),
      );
      expect(toggleFinder, findsOneWidget);
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('test-video-player')), findsNothing);
      expect(toggleFinder, findsOneWidget);
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('test-video-player')), findsOneWidget);

      // Next chunk: the player receives the new timed chunk (auto start);
      // the replay nonce only changes when Replay chunk is pressed.
      await tester.tap(find.byKey(const ValueKey('text-tutor-reel-chunk-1')));
      await settle(tester);
      expect(activeReelIndex(tester), 1);
      expect(playerCalls.last.chunkIndex, 1);
      expect(playerCalls.last.playNonce, 0);

      await tester.ensureVisible(
        find.byKey(const ValueKey('text-tutor-replay-chunk')),
      );
      await tester.tap(find.byKey(const ValueKey('text-tutor-replay-chunk')));
      await settle(tester);
      expect(playerCalls.last.chunkIndex, 1);
      expect(playerCalls.last.playNonce, 1);

      // View mode toggle exists in video sessions, is off by default, and
      // lets the player position drive the active chunk without seeking.
      expect(
        find.byKey(const ValueKey('text-tutor-video-view-mode')),
        findsOneWidget,
      );
      expect(lastViewMode, isFalse);
      expect(lastPositionCallback, isNotNull);
      await tester.tap(
        find.byKey(const ValueKey('text-tutor-video-view-mode')),
      );
      await tester.pumpAndSettle();
      expect(lastViewMode, isTrue);
      lastPositionCallback!(0); // back to chunk 1 by video position
      await settle(tester);
      expect(activeReelIndex(tester), 0);
      expect(playerCalls.last.playNonce, 1); // no extra seek from position sync

      // Manual chunk arrow in view mode explicitly requests playback. Arrows
      // live in the legacy focus view, so open it first.
      await tester.tap(find.byKey(const ValueKey('text-tutor-chat')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('text-tutor-next-chunk')));
      await settle(tester);
      expect(find.text('次の文です。'), findsOneWidget);
      expect(playerCalls.last.playNonce, 2);
    },
  );

  testWidgets(
    'view mode suppresses auto translate/explain without disabling them',
    (tester) async {
      final client = FakeClient();
      ValueChanged<int>? onPosition;
      final video = TextTutorYoutubeVideo(
        videoId: 'SRSmd2sXpVQ',
        title: '日本語の動画',
        languageCode: 'ja',
        isAutoGenerated: true,
        cues: const [
          TextTutorYoutubeCue(text: '最初の文です。', startMs: 0, endMs: 2000),
          TextTutorYoutubeCue(text: '次の文です。', startMs: 2000, endMs: 4000),
        ],
      );
      await pumpTextTutor(
        tester,
        client: client,
        speech: FakeSpeech(),
        extraConfig: const {'textTutorAutoTranslate': true},
        youtubeFetcher: (_, _) async => video,
        videoPlayerBuilder:
            (videoId, chunk, playNonce, viewMode, autoPlay, onPos) {
              onPosition = onPos;
              return const SizedBox(key: ValueKey('test-video-player'));
            },
      );
      await tester.tap(find.byKey(const ValueKey('text-tutor-import-youtube')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'https://youtu.be/abcdefghijk',
      );
      await tester.tap(find.text('Load'));
      await settle(tester);
      // Chunk 1 auto-translated normally.
      final afterChunk1 = client.calls.length;
      expect(afterChunk1, greaterThan(0));

      await tester.tap(
        find.byKey(const ValueKey('text-tutor-video-view-mode')),
      );
      await tester.pumpAndSettle();
      onPosition!(2500); // video head moves into chunk 2
      await settle(tester);
      expect(activeReelIndex(tester), 1);
      // Auto actions did not fire while view mode is active.
      expect(client.calls.length, afterChunk1);
    },
  );

  testWidgets(
    'switching chunk aborts pending translate, explain and tutor work',
    (tester) async {
      final translateGate = Completer<String>();
      final explainGate = Completer<String>();
      final tutorGate = Completer<String>();
      final client = FakeClient(
        translateGate: translateGate,
        explainGate: explainGate,
        tutorGate: tutorGate,
      );
      await pumpTextTutor(tester, client: client, speech: FakeSpeech());
      await tester.tap(find.byKey(const ValueKey('text-tutor-import-paste')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('text-tutor-new-text')),
        '最初の文です。\n次の文です。',
      );
      await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
      await settle(tester);
      expect(activeReelIndex(tester), 0);

      // Start translate, explain and tutor question on chunk 1, all still pending.
      await tester.tap(find.byKey(const ValueKey('text-tutor-translate')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('text-tutor-explain')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('text-tutor-chat')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('text-tutor-input')),
        'Explain this',
      );
      await tester.tap(find.byKey(const ValueKey('text-tutor-send')));
      await tester.pump();

      // Switch to chunk 2 before any of them finish (fixed arrow in chat view).
      await tester.tap(find.byKey(const ValueKey('text-tutor-next-chunk')));
      await tester.pump();
      expect(find.text('次の文です。'), findsOneWidget);
      expect(find.text('最初の文です。'), findsNothing);
      // Loading flags were reset: chunk 2's buttons are usable.
      final translateButton = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('text-tutor-translate')),
      );
      expect(translateButton.onPressed, isNotNull);

      // Late results from chunk 1 arrive now — they must not leak into chunk 2
      // nor be stored under chunk 1.
      translateGate.complete('STALE TRANSLATION');
      explainGate.complete('STALE EXPLANATION');
      tutorGate.complete('STALE TUTOR');
      await settle(tester);
      expect(find.text('STALE TRANSLATION'), findsNothing);
      expect(find.text('STALE EXPLANATION'), findsNothing);
      expect(find.text('STALE TUTOR'), findsNothing);
      expect(find.textContaining('Explain this'), findsNothing);

      // Back to chunk 1: nothing stale was saved there either.
      await tester.tap(find.byKey(const ValueKey('text-tutor-prev-chunk')));
      await settle(tester);
      expect(find.text('最初の文です。'), findsOneWidget);
      expect(find.text('STALE TRANSLATION'), findsNothing);
      expect(find.text('STALE EXPLANATION'), findsNothing);
      expect(find.text('STALE TUTOR'), findsNothing);
    },
  );

  testWidgets('invalid YouTube link stays in the dialog with a message', (
    tester,
  ) async {
    await pumpTextTutor(
      tester,
      client: FakeClient(),
      speech: FakeSpeech(),
      youtubeFetcher: (_, _) async => throw StateError('should not be called'),
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-import-youtube')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'https://vimeo.com/1');
    await tester.tap(find.text('Load'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Enter a YouTube link'), findsOneWidget);
    expect(find.text('Import YouTube video'), findsOneWidget);
  });

  testWidgets('deleting the active session opens the new-session page', (
    tester,
  ) async {
    final store = TextTutorStore(tmp.path);
    await store.save([
      store.create('最初の文。次の文。'),
      store.create('別のセッションです。'),
    ]);
    await pumpTextTutor(
      tester,
      client: FakeClient(),
      speech: FakeSpeech(),
    );
    expect(activeReelIndex(tester), 0);
    await tester.tap(find.byKey(const ValueKey('text-tutor-sessions-button')));
    await settle(tester);
    final deleteButtons = find.byIcon(Icons.delete_outline_rounded);
    expect(deleteButtons, findsNWidgets(2));
    await tester.tap(deleteButtons.first);
    await settle(tester);
    // New-session page, not the other session; the other session stays in list.
    expect(find.text('What do you want to learn with?'), findsOneWidget);
    expect(find.byKey(const ValueKey('text-tutor-reel-chunk-0')), findsNothing);
    final remaining = await TextTutorStore(tmp.path).load();
    expect(remaining.length, 1);
    expect(remaining.single.text, contains('別のセッション'));
    await tester.tap(find.byKey(const ValueKey('text-tutor-sessions-button')));
    await settle(tester);
    expect(find.text('別のセッションです。'), findsOneWidget);
  });

  testWidgets('new session page stops/removes an active video session', (
    tester,
  ) async {
    final video = TextTutorYoutubeVideo(
      videoId: 'SRSmd2sXpVQ',
      title: '日本語の動画',
      languageCode: 'ja',
      isAutoGenerated: true,
      cues: const [
        TextTutorYoutubeCue(text: '最初の文です。', startMs: 0, endMs: 2000),
        TextTutorYoutubeCue(text: '次の文です。', startMs: 2000, endMs: 4000),
      ],
    );
    await pumpTextTutor(
      tester,
      client: FakeClient(),
      speech: FakeSpeech(),
      youtubeFetcher: (_, _) async => video,
      videoPlayerBuilder: (videoId, chunk, playNonce, viewMode, autoPlay, pos) =>
          const SizedBox(key: ValueKey('test-video-player')),
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-import-youtube')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).last,
      'https://www.youtube.com/watch?v=SRSmd2sXpVQ',
    );
    await tester.tap(find.text('Load'));
    await settle(tester);
    expect(find.byKey(const ValueKey('test-video-player')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('text-tutor-sessions-button')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('text-tutor-new-session')));
    await settle(tester);
    expect(find.text('What do you want to learn with?'), findsOneWidget);
    expect(find.byKey(const ValueKey('test-video-player')), findsNothing);
    expect(find.byKey(const ValueKey('text-tutor-video-section')), findsNothing);
  });

  testWidgets(
    'hide-other-languages toggle is Japanese-only and regenerates YouTube cues',
    (tester) async {
      final video = TextTutorYoutubeVideo(
        videoId: 'SRSmd2sXpVQ',
        title: '日本語の動画',
        languageCode: 'ja',
        isAutoGenerated: false,
        cues: const [
          TextTutorYoutubeCue(
            text: 'こんにちは Hello there!',
            startMs: 0,
            endMs: 1000,
          ),
          TextTutorYoutubeCue(
            text: 'English translation line',
            startMs: 1000,
            endMs: 2000,
          ),
          TextTutorYoutubeCue(text: 'さようなら', startMs: 2000, endMs: 3000),
        ],
      );
      await pumpTextTutor(
        tester,
        client: FakeClient(),
        speech: FakeSpeech(),
        youtubeFetcher: (_, _) async => video,
        videoPlayerBuilder: (videoId, chunk, playNonce, viewMode, autoPlay, pos) =>
            const SizedBox(key: ValueKey('test-video-player')),
      );
      await tester.tap(find.byKey(const ValueKey('text-tutor-import-youtube')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'https://www.youtube.com/watch?v=SRSmd2sXpVQ',
      );
      await tester.tap(find.text('Load'));
      await settle(tester);
      expect(find.text('こんにちは Hello there!'), findsOneWidget);
      expect(find.text('English translation line'), findsOneWidget);
      expect(find.text('さようなら'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('text-tutor-settings')));
      await settle(tester);
      final hideSwitch = find.byKey(
        const ValueKey('text-tutor-setting-hide-other-languages'),
      );
      expect(hideSwitch, findsOneWidget);
      await tester.tap(hideSwitch);
      await settle(tester);
      // Hide the popup by tapping outside if needed.
      await tester.tapAt(const Offset(5, 5));
      await settle(tester);

      final cfgOn = jsonDecode(
        File('${tmp.path}/config.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(cfgOn[kConfigTextTutorHideOtherLanguages], isTrue);
      expect(find.text('こんにちは Hello there!'), findsNothing);
      expect(find.text('English translation line'), findsNothing);
      expect(find.text('こんにちは'), findsOneWidget);
      expect(find.text('さようなら'), findsOneWidget);

      // Turning it off restores the complete original cues.
      await tester.tap(find.byKey(const ValueKey('text-tutor-settings')));
      await settle(tester);
      await tester.tap(
        find.byKey(const ValueKey('text-tutor-setting-hide-other-languages')),
      );
      await settle(tester);
      await tester.tapAt(const Offset(5, 5));
      await settle(tester);
      expect(find.text('こんにちは Hello there!'), findsOneWidget);
      expect(find.text('English translation line'), findsOneWidget);
      final cfgOff = jsonDecode(
        File('${tmp.path}/config.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(cfgOff[kConfigTextTutorHideOtherLanguages], isFalse);
    },
  );

  testWidgets('hide-other-languages setting is hidden for non-Japanese target', (
    tester,
  ) async {
    await pumpTextTutor(
      tester,
      client: FakeClient(),
      speech: FakeSpeech(),
      pair: const LanguagePair(target: 'de', native_: 'en'),
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-settings')));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('text-tutor-setting-hide-other-languages')),
      findsNothing,
    );
  });
}
