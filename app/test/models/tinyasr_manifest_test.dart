// TinyASR manifest audit: all 31 app languages must resolve to a pack, the
// 31 languages must collapse to 17 distinct packs, and every artifact must be
// pinned with a full SHA-256 (from the HF LFS OID) and raw decompressed size.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/models/stt_model_catalog.dart';
import 'package:kotoba/src/core/models/tinyasr_manifest.dart';

const _appLanguages = [
  'ar', 'bg', 'cs', 'da', 'de', 'el', 'en', 'es', 'et', 'fi', 'fr', 'hi',
  'hr', 'hu', 'id', 'it', 'ja', 'ko', 'lt', 'lv', 'nl', 'pl', 'pt', 'ro',
  'ru', 'sk', 'sl', 'sv', 'tr', 'uk', 'vi',
];

void main() {
  test('31 languages map to 17 packs with no gaps', () {
    expect(_appLanguages.length, 31);
    expect(TinyAsrManifest.languages, [..._appLanguages]..sort());
    final packs = <String>{};
    for (final lang in _appLanguages) {
      final pack = TinyAsrManifest.packFor(lang);
      expect(pack, isNotNull, reason: 'no pack for $lang');
      expect(pack!.fileName, endsWith('.tzf.gz'));
      expect(pack.localName, endsWith('.tzf'));
      packs.add(pack.name);
    }
    expect(packs.length, 17);
    expect(TinyAsrManifest.packs.length, 17);
  });

  test('every artifact has a pinned commit, size and 64-hex sha256', () {
    final artifacts = TinyAsrManifest.artifacts;
    expect(artifacts.length, 20);
    final names = <String>{};
    for (final a in artifacts) {
      expect(a.repo, TinyAsrManifest.repo);
      expect(a.commit, TinyAsrManifest.commit);
      expect(a.commit.length, 40);
      expect(a.sha256.length, 64);
      expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(a.sha256), isTrue,
          reason: a.path);
      expect(a.sizeBytes, greaterThan(0));
      expect(a.gunzipRawBytes, isNotNull);
      expect(a.gunzipRawBytes!, greaterThan(a.sizeBytes));
      expect(a.localName, isNot(endsWith('.gz')));
      expect(names.add(a.path), isTrue, reason: 'duplicate ${a.path}');
    }
    expect(TinyAsrManifest.totalBytes,
        artifacts.fold<int>(0, (s, a) => s + a.sizeBytes));
  });

  test('pair lookup uses one pack when shared, two otherwise', () {
    expect(TinyAsrManifest.packsForPair('en', 'ru').map((p) => p.name),
        ['en-ru-uk']);
    expect(TinyAsrManifest.packsForPair('fr', 'de').map((p) => p.name),
        ['fr-de']);
    expect(TinyAsrManifest.packsForPair('ja', 'en').map((p) => p.name),
        ['ja', 'en-ru-uk']);
    expect(TinyAsrManifest.packsForPair('ja', 'ko').map((p) => p.name),
        ['ja', 'ko']);
  });

  test('SttModelCatalog is the TinyASR facade and keeps disk names distinct',
      () {
    expect(SttModelCatalog.all.length, 20);
    expect(SttModelCatalog.packFor('vi')!.name, 'vi');
    expect(SttModelCatalog.packsForPair('en', 'en').single.name, 'en-ru-uk');
    final silero = SttModelCatalog.all
        .firstWhere((a) => a.path == 'models/silero_vad.onnx.gz');
    expect(silero.localName, 'silero_vad.onnx');
    expect(silero.localSizeBytes, 2204103);
  });
}
