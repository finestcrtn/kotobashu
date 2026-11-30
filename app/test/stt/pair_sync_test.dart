// Regression: switching language pairs at runtime MUST update the engine's
// pair-aware LID languages. Previously SttService rebuilt itself with the new
// pair but reused the engine, whose native/target were final from init — so a
// user who switched from en-ja to ru-en still had LID comparing en vs ja only.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/core/stt/stt_result.dart';
import 'package:kotoba/src/core/stt/stt_service.dart';

class _FakeEngine implements SttEngine {
  String native = 'en';
  String target = 'ja';
  @override
  bool get isLoaded => true;
  @override
  Map<String, double> get lastLanguageScores => {};
  @override
  Future<void> load() async {}
  @override
  Future<void> unload() async {}
  @override
  void updateLanguagePair({required String native, required String target}) {
    this.native = native;
    this.target = target;
  }
  @override
  Future<RawTranscript> decode(Float32List pcm16k, {String? language}) async =>
      const RawTranscript(text: 'ok');
}

void main() {
  test('SttService pushes pair changes into the engine', () {
    final engine = _FakeEngine();
    final service = SttService(
      engine: engine,
      languagePair: const LanguagePair(target: 'ja', native_: 'en'),
    );
    expect(engine.native, 'en');
    expect(engine.target, 'ja');

    service.updateLanguagePair(
        const LanguagePair(target: 'en', native_: 'ru'));
    expect(engine.native, 'ru');
    expect(engine.target, 'en');
    expect(service.languagePair.target, 'en');
  });
}
