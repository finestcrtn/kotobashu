// TinyASR replaces Whisper on every platform. What is pinned here is the
// 31-language -> 17-pack mapping and the shared LID/VAD/paragraph artifacts,
// because onboarding downloads all of them and the runtime resolves packs by
// language code.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/models/stt_model_catalog.dart';
import 'package:kotoba/src/core/models/tinyasr_manifest.dart';

void main() {
  test('all 31 app languages map to a tinyasr pack', () {
    const languages = [
      'ar', 'bg', 'cs', 'da', 'de', 'el', 'en', 'es', 'et', 'fi', 'fr',
      'hi', 'hr', 'hu', 'id', 'it', 'ja', 'ko', 'lt', 'lv', 'nl', 'pl',
      'pt', 'ro', 'ru', 'sk', 'sl', 'sv', 'tr', 'uk', 'vi',
    ];
    expect(TinyAsrManifest.languages.length, 31);
    for (final lang in languages) {
      expect(TinyAsrManifest.packFor(lang), isNotNull, reason: lang);
    }
    // 17 unique packs cover the 31 languages.
    final packs = {
      for (final l in languages) TinyAsrManifest.packFor(l)!.name,
    };
    expect(packs.length, 17);
    expect(TinyAsrManifest.packs.length, 17);
  });

  test('onboarding provisions 17 packs plus shared artifacts', () {
    final artifacts = SttModelCatalog.all.map((a) => a.path).toList();
    expect(artifacts.length, 20);
    expect(artifacts, contains('models/tinylid.bin.gz'));
    expect(artifacts, contains('models/silero_vad.onnx.gz'));
    expect(artifacts, contains('models/tinypar.tpar.gz'));
    expect(artifacts, contains('models/en-ru-uk.tzf.gz'));
    expect(artifacts, contains('models/ja.tzf.gz'));
    expect(artifacts.any((p) => p.contains('whisper') || p.contains('ggml')),
        isFalse);
    expect(
      SttModelCatalog.totalBytes,
      TinyAsrManifest.artifacts.fold<int>(0, (s, a) => s + a.sizeBytes),
    );
  });

  test('shared artifacts and sample packs are pinned', () {
    expect(TinyAsrManifest.tinylid.sizeBytes, 3877996);
    expect(TinyAsrManifest.tinylid.sha256,
        '40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876');
    expect(TinyAsrManifest.sileroVad.sha256,
        '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13');
    final enru = TinyAsrManifest.packFor('ru')!;
    expect(enru.name, 'en-ru-uk');
    expect(enru.sha256,
        '5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53');
    final ja = TinyAsrManifest.packFor('ja')!;
    expect(ja.name, 'ja');
    expect(ja.sha256,
        'a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7');
  });

  test('pair lookup shares one pack when both languages live in it', () {
    expect(TinyAsrManifest.packsForPair('en', 'ru').map((p) => p.name),
        ['en-ru-uk']);
    expect(TinyAsrManifest.packsForPair('ja', 'en').map((p) => p.name),
        ['ja', 'en-ru-uk']);
    expect(TinyAsrManifest.packsForPair('fr', 'de').map((p) => p.name),
        ['fr-de']);
  });
}
