// Gated integration test for the native TinyASR runtime.
//
// Runs only when KOTOBA_TINYASR_LIB and KOTOBA_TINYASR_MODELS point at a built
// libkotoba_tinyasr.so and a directory with at least en-ru-uk.tzf, ja.tzf,
// tinylid.bin and silero_vad.onnx. Verifies the max-two-packs lifecycle and
// real decoding of the recorded corpus clips.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/stt/tinyasr_native.dart';

Float32List _readWav(String path) {
  final b = File(path).readAsBytesSync();
  final bd = ByteData.sublistView(b);
  final n = (b.length - 44) ~/ 2;
  final out = Float32List(n);
  for (var i = 0; i < n; i++) {
    out[i] = bd.getInt16(44 + i * 2, Endian.little) / 32768.0;
  }
  return out;
}

void main() {
  final lib = Platform.environment['KOTOBA_TINYASR_LIB'];
  final models = Platform.environment['KOTOBA_TINYASR_MODELS'];
  final ready = lib != null &&
      models != null &&
      File(lib).existsSync() &&
      File('$models/tinylid.bin').existsSync() &&
      File('$models/en-ru-uk.tzf').existsSync() &&
      File('$models/ja.tzf').existsSync();

  test('pair switching keeps at most two packs and unloads old ones', () {
    final native = TinyAsrNative(
      libraryPath: lib!,
      modelsDir: models!,
      threads: 2,
      native: 'en',
      target: 'ja',
    );
    native.load();
    expect(native.loadedPacks.toSet(), {'en-ru-uk', 'ja'});

    // en+ru share one pack: ja must be unloaded immediately.
    native.updateLanguagePair(native: 'ru', target: 'en');
    expect(native.loadedPacks, ['en-ru-uk']);

    // Back to a dual-pack pair.
    native.updateLanguagePair(native: 'en', target: 'ja');
    expect(native.loadedPacks.toSet(), {'en-ru-uk', 'ja'});

    native.dispose();
    expect(native.isLoaded, isFalse);
  }, skip: ready ? false : 'no TinyASR native lib/models in environment');

  test('decodes ja/en clips and preserves the learner error', () {
    final native = TinyAsrNative(
      libraryPath: lib!,
      modelsDir: models!,
      threads: 2,
      native: 'en',
      target: 'ja',
    );
    native.load();

    final ja = native.decode(
        _readWav('test/fixtures/stt_corpus/wav/0001.wav'));
    expect(ja.lang, 'ja');
    expect(ja.text, contains('コーヒー'));

    final en = native.decode(
        _readWav('test/fixtures/stt_corpus/wav/0002.wav'));
    expect(en.lang, 'en');
    expect(en.text.toLowerCase(), contains('japanese'));

    final mistake = native.decode(
        _readWav('test/fixtures/stt_corpus/wav/0010.wav'));
    expect(mistake.lang, 'ja');
    expect(mistake.text, contains('するます'));

    // Mixed turn: pause-delimited chunks get separate LID/decode.
    final mixed = native.decode(
        _readWav('test/fixtures/stt_corpus/wav/0005.wav'));
    expect(mixed.text.toLowerCase(), contains('train'));
    expect(mixed.text, contains('電車'));

    // Forced decode bypasses LID.
    final forced = native.decode(
      _readWav('test/fixtures/stt_corpus/wav/0002.wav'),
      language: 'en',
    );
    expect(forced.lang, 'en');
    expect(forced.text.toLowerCase(), contains('japanese'));

    native.dispose();
  }, skip: ready ? false : 'no TinyASR native lib/models in environment');
}
