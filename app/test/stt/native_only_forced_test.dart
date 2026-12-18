// The "How to say that" microphone must consider exactly ONE language: the
// active pair's native language. Forcing a language into decode() already
// bypasses the engines' native-vs-target LID; this test pins that SttService
// also skips the target-first script cascade on that path, while leaving the
// ordinary two-language cascade untouched.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/core/stt/stt_result.dart';
import 'package:kotoba/src/core/stt/stt_service.dart';

class _RecordingEngine implements SttEngine {
  final languages = <String?>[];
  final replies = <String>[];

  @override
  bool get isLoaded => true;

  @override
  Map<String, double> get lastLanguageScores => const {};

  @override
  Future<void> load() async {}

  @override
  Future<void> unload() async {}

  @override
  void updateLanguagePair({required String native, required String target}) {}

  @override
  Future<RawTranscript> decode(Float32List pcm16k, {String? language}) async {
    languages.add(language);
    final i = languages.length - 1;
    return RawTranscript(text: replies[i < replies.length ? i : 0]);
  }
}

void main() {
  // Long enough that the hallucination guard's chars-per-second rule does not
  // reject a normal short phrase before the script check under test runs.
  final pcm = Float32List(1600 * 10);
  final pair = const LanguagePair(target: 'en', native_: 'ru');

  test(
    'forced native decodes once, with only that language considered',
    () async {
      final engine = _RecordingEngine()..replies.add('Привет, как дела?');
      final service = SttService(engine: engine, languagePair: pair);

      final result = await service.transcribe(pcm, forcedLanguage: 'ru');

      expect(result.text, 'Привет, как дела?');
      expect(result.lang, 'ru');
      expect(engine.languages, ['ru'], reason: 'no target/native cascade');
    },
  );

  test('a forced result with the wrong script is dropped, not re-decoded as target', () async {
    final engine = _RecordingEngine()..replies.add('こんにちは');
    final service = SttService(engine: engine, languagePair: pair);

    final result = await service.transcribe(pcm, forcedLanguage: 'ru');

    expect(result.text, isEmpty);
    expect(engine.languages, ['ru'], reason: 'target must never compete');
  });

  test(
    'ordinary transcription still cascades through target then native',
    () async {
      final engine = _RecordingEngine()
        ..replies.addAll(['こんにちは', 'こんにちは', 'Привет']);
      final service = SttService(engine: engine, languagePair: pair);

      final result = await service.transcribe(pcm);

      expect(result.text, 'Привет');
      expect(engine.languages, [null, 'en', 'ru']);
    },
  );
}
