/// The TinyASR model set, pinned to one upstream commit.
///
/// TinyASR ships 38 grouped `.tzf.gz` language packs covering 75 languages;
/// this app uses 31 languages, which resolve to **17 packs** (several packs
/// carry several languages, e.g. `en-ru-uk.tzf.gz` serves en, ru and uk).
/// Together with `tinylid.bin.gz` (78-language spoken LID), `silero_vad.onnx.gz`
/// and `tinypar.tpar.gz`, onboarding fetches 20 files (~597 MB compressed).
///
/// All SHA-256 values are the Hugging Face LFS OIDs at [commit], cross-checked
/// against real downloads. `sizeBytes` is the `.gz` byte count; `rawBytes` is
/// the uncompressed file length (read from the gzip ISIZE trailer), used to
/// verify the on-device gunzip before the `.gz` is deleted.
library;

import 'model_downloader.dart';

/// One grouped TinyASR ASR pack.
class TinyAsrPack {
  const TinyAsrPack({
    required this.name,
    required this.languages,
    required this.sizeBytes,
    required this.rawBytes,
    required this.sha256,
  });

  /// Pack stem, e.g. `en-ru-uk`.
  final String name;

  /// App language codes carried by this pack (ISO 639-1).
  final List<String> languages;

  final int sizeBytes;
  final int rawBytes;
  final String sha256;

  String get fileName => '$name.tzf.gz';
  String get localName => '$name.tzf';

  ModelArtifact artifact(TinyAsrManifest manifest) => ModelArtifact(
        repo: TinyAsrManifest.repo,
        commit: TinyAsrManifest.commit,
        path: 'models/$fileName',
        localName: localName,
        sizeBytes: sizeBytes,
        sha256: sha256,
        licence: 'Apache-2.0',
        gunzipRawBytes: rawBytes,
      );
}

/// One shared (non-ASR) gzipped TinyASR artifact.
class TinyAsrSharedArtifact {
  const TinyAsrSharedArtifact({
    required this.fileName,
    required this.localName,
    required this.sizeBytes,
    required this.rawBytes,
    required this.sha256,
    this.licence = 'Apache-2.0',
  });

  final String fileName;
  final String localName;
  final int sizeBytes;
  final int rawBytes;
  final String sha256;
  final String licence;

  ModelArtifact artifact(TinyAsrManifest manifest) => ModelArtifact(
        repo: TinyAsrManifest.repo,
        commit: TinyAsrManifest.commit,
        path: 'models/$fileName',
        localName: localName,
        sizeBytes: sizeBytes,
        sha256: sha256,
        licence: licence,
        gunzipRawBytes: rawBytes,
      );
}

/// Static 31-language -> 17-pack mapping and pinned artifact list.
class TinyAsrManifest {
  const TinyAsrManifest();

  static const String repo = 'TelegramMessenger/TinyASR';
  static const String commit =
      '0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239';
  static const String licence = 'Apache-2.0';

  static const List<TinyAsrPack> packs = [
    TinyAsrPack(name: 'ar', languages: const ['ar'], sizeBytes: 31288180, rawBytes: 47732701, sha256: 'ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3'),
    TinyAsrPack(name: 'bg-sr-hr-bs-sl-mk', languages: const ['bg', 'hr', 'sl'], sizeBytes: 36792910, rawBytes: 41178617, sha256: '5a0818f88129b4ca15a6e5684901329a056661d9b8b8025d69ac8bb242d9d189'),
    TinyAsrPack(name: 'el', languages: const ['el'], sizeBytes: 35845004, rawBytes: 40113843, sha256: 'd3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361'),
    TinyAsrPack(name: 'en-es-it-pt', languages: const ['en', 'es', 'it', 'pt'], sizeBytes: 32201841, rawBytes: 36923569, sha256: '7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20'),
    TinyAsrPack(name: 'en-ru-uk', languages: const ['en', 'ru', 'uk'], sizeBytes: 33400935, rawBytes: 38257705, sha256: '5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53'),
    TinyAsrPack(name: 'fr-de', languages: const ['fr', 'de'], sizeBytes: 32274593, rawBytes: 37013290, sha256: 'bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226'),
    TinyAsrPack(name: 'hi-mr-ur', languages: const ['hi'], sizeBytes: 31845582, rawBytes: 42916681, sha256: 'e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed'),
    TinyAsrPack(name: 'hu-fi-et', languages: const ['hu', 'fi', 'et'], sizeBytes: 37774766, rawBytes: 42240304, sha256: '1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353'),
    TinyAsrPack(name: 'id-ms', languages: const ['id'], sizeBytes: 31307736, rawBytes: 37020915, sha256: '5f4dc3a9a59b4ffbac3dfcef3cbd487c1859cb3967f38c1400e7a85230ae7eac'),
    TinyAsrPack(name: 'ja', languages: const ['ja'], sizeBytes: 38764152, rawBytes: 43302166, sha256: 'a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7'),
    TinyAsrPack(name: 'ko', languages: const ['ko'], sizeBytes: 37771646, rawBytes: 42241406, sha256: '90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0'),
    TinyAsrPack(name: 'lt-lv', languages: const ['lt', 'lv'], sizeBytes: 36807639, rawBytes: 41175992, sha256: '908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991'),
    TinyAsrPack(name: 'nl-sv-no-da-is-af', languages: const ['nl', 'sv', 'da'], sizeBytes: 38278216, rawBytes: 42774575, sha256: 'f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234'),
    TinyAsrPack(name: 'pl-cs-sk', languages: const ['pl', 'cs', 'sk'], sizeBytes: 31813763, rawBytes: 39697123, sha256: '66ecf9a7b787e9dc77e8b1eb56357e38f309101ea8c531825b34961f8da891fd'),
    TinyAsrPack(name: 'ro-sq', languages: const ['ro'], sizeBytes: 36809390, rawBytes: 41175750, sha256: '3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91'),
    TinyAsrPack(name: 'tr-az', languages: const ['tr'], sizeBytes: 31313496, rawBytes: 37020527, sha256: '8c24de3262e4615cb0734a32be7ebf9e48eaddf60d9a9bfd4f95d16bb0691a78'),
    TinyAsrPack(name: 'vi', languages: const ['vi'], sizeBytes: 36794068, rawBytes: 41179177, sha256: '57435cb0ccc03aabd571b15fe550dcb5474f7abc75d4e7f541aaa7d5cf6d25fe'),
  ];

  static const TinyAsrSharedArtifact tinylid = TinyAsrSharedArtifact(
    fileName: 'tinylid.bin.gz',
    localName: 'tinylid.bin',
    sizeBytes: 3877996,
    rawBytes: 4443098,
    sha256: '40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876',
  );

  /// Silero VAD ONNX v6, MIT. Shared by tinylid_speech and tinyasr_models.
  static const TinyAsrSharedArtifact sileroVad = TinyAsrSharedArtifact(
    fileName: 'silero_vad.onnx.gz',
    localName: 'silero_vad.onnx',
    sizeBytes: 1936861,
    rawBytes: 2204103,
    sha256: '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13',
    licence: 'MIT',
  );

  static const TinyAsrSharedArtifact tinyPar = TinyAsrSharedArtifact(
    fileName: 'tinypar.tpar.gz',
    localName: 'tinypar.tpar',
    sizeBytes: 714826,
    rawBytes: 809036,
    sha256: 'cc84c450dd4e4fd84932e09f1e4154cced22ce2026a2e949d26ceeca072a4d50',
  );

  static const List<TinyAsrSharedArtifact> shared = [
    tinylid,
    sileroVad,
    tinyPar,
  ];

  static final Map<String, TinyAsrPack> _byLanguage = {
    for (final pack in packs)
      for (final lang in pack.languages) lang: pack,
  };

  /// The 31 language codes supported by this manifest.
  static List<String> get languages => _byLanguage.keys.toList()..sort();

  /// Pack carrying [lang], or null when the language is unsupported.
  static TinyAsrPack? packFor(String lang) => _byLanguage[lang.toLowerCase()];

  /// Distinct packs required for an active language pair (1 or 2).
  static List<TinyAsrPack> packsForPair(String native, String target) {
    final a = packFor(native);
    final b = packFor(target);
    if (a == null || b == null) return const [];
    return a.name == b.name ? [a] : [a, b];
  }

  /// Every artifact onboarding downloads.
  static List<ModelArtifact> get artifacts => [
        ...shared.map((s) => s.artifact(const TinyAsrManifest())),
        ...packs.map((p) => p.artifact(const TinyAsrManifest())),
      ];

  /// Sum of compressed download sizes.
  static int get totalBytes =>
      artifacts.fold(0, (sum, a) => sum + a.sizeBytes);
}
