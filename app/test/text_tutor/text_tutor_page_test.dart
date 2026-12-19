// TextTutor base flow: paste text -> chunk -> navigate -> translate / explain ->
// per-chunk tutor chat with chunk only in the initial message -> voice reply.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/speech/speech_service.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_page.dart';

class FakeClient extends LlmClient {
  FakeClient() : super(online: true, streaming: false);
  final List<List<Map<String, dynamic>>> calls = [];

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
    if (system.contains('Translate the')) return 'This is the translation.';
    if (system.contains('teacher explaining'))
      return 'The teacher explains it.';
    return 'Tutor reply.';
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

  Future<void> pumpTextTutor(
    WidgetTester tester, {
    required FakeClient client,
    required FakeSpeech speech,
    LanguagePair pair = const LanguagePair(target: 'ja', native_: 'en'),
  }) async {
    File('${tmp.path}/config.json').writeAsStringSync(
      jsonEncode({
        'targetLang': pair.target,
        'nativeLang': pair.native_,
        'onlineTranslations': false,
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TextTutorPage(
          storageRoot: tmp.path,
          client: client,
          speech: speech,
          pair: pair,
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
    await pumpTextTutor(tester, client: client, speech: speech);

    expect(find.text('What do you want to read?'), findsOneWidget);

    final firstChunk = '${'あ' * 250}。';
    final secondChunk = '${'い' * 250}。';
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-new-text')),
      '$firstChunk$secondChunk',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
    await settle(tester);

    expect(find.text('1 / 2'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('text-tutor-next-chunk')));
    await settle(tester);
    expect(find.text('2 / 2'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('text-tutor-translate')));
    await settle(tester);
    expect(find.text('Translation'), findsOneWidget);
    expect(find.text('This is the translation.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('text-tutor-explain')));
    await settle(tester);
    expect(find.text('The teacher explains it.'), findsOneWidget);

    // Collapsing keeps the header; its chevron expands the bubble again.
    await tester.tap(find.byTooltip('Hide explanation'));
    await settle(tester);
    expect(find.text('The teacher explains it.'), findsNothing);
    expect(find.byTooltip('Show explanation'), findsOneWidget);
    await tester.tap(find.byTooltip('Show explanation'));
    await settle(tester);
    expect(find.text('The teacher explains it.'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-input')),
      'What does this line mean?',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-send')));
    await settle(tester);
    expect(find.text('Tutor reply.'), findsOneWidget);

    final tutorCalls = client.calls.where(
      (m) => (m.first['content'] as String).contains('patient'),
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

    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-new-text')),
      'Hello world. This is a test.',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
    await settle(tester);
    expect(find.text('1 / 1'), findsOneWidget);

    // New session actually leaves the current session and shows the paste form.
    await tester.tap(find.byKey(const ValueKey('text-tutor-new-session')));
    await settle(tester);
    expect(find.text('What do you want to read?'), findsOneWidget);
    expect(
      find.text('Hello world. This is a'),
      findsOneWidget,
      reason: 'the old session stays in the left panel',
    );

    // Reopen the old session, then use the mic: the transcript must land in the
    // input field, not be sent automatically.
    await tester.tap(find.text('Hello world. This is a'));
    await settle(tester);
    expect(find.text('1 / 1'), findsOneWidget);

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

    expect(find.text('What do you want to read?'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('text-tutor-new-text')),
      'Hola mundo. ¿Cómo estás?',
    );
    await tester.tap(find.byKey(const ValueKey('text-tutor-start-session')));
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
}
