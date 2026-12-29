import 'dart:io';

import 'package:path/path.dart' as p;

import '../storage/app_paths.dart';
import 'model_downloader.dart';
import 'tinyasr_manifest.dart';

/// The speech-recognition weights, pinned.
///
/// TinyASR replaces the single Whisper file with 17 grouped `.tzf.gz` language
/// packs plus `tinylid.bin.gz`, `silero_vad.onnx.gz` and `tinypar.tpar.gz`.
/// The mapping and hashes live in [TinyAsrManifest]; this class is the facade
/// the rest of the app (onboarding, [ResourceManifest], tests) already uses.
class SttModelCatalog {
  SttModelCatalog._();

  /// Every STT artifact onboarding fetches (20 gzipped files).
  static List<ModelArtifact> get all => TinyAsrManifest.artifacts;

  static int get totalBytes => TinyAsrManifest.totalBytes;

  /// Pack carrying [lang] (ISO 639-1), or null when unsupported.
  static TinyAsrPack? packFor(String lang) => TinyAsrManifest.packFor(lang);

  /// Distinct packs the active pair needs (1 when shared, else 2).
  static List<TinyAsrPack> packsForPair(String native, String target) =>
      TinyAsrManifest.packsForPair(native, target);

  static ModelDownloader downloaderFor(AppPaths paths) =>
      ModelDownloader(destinationDir: Directory(paths.sttDir));

  /// The names the runtime looks for, so a downloaded file and a resolved one
  /// are the same file rather than two conventions that have to agree.
  static List<String> localNames(AppPaths paths) =>
      all.map((a) => localPath(paths, a)).toList();

  /// Final path on disk: the decompressed `.tzf` / `.bin` / `.onnx` / `.tpar`.
  static String localPath(AppPaths paths, ModelArtifact a) {
    final name = a.localName ?? p.basename(a.path);
    return '${paths.sttDir}/$name';
  }

  static List<String> missing(AppPaths paths) => [
        for (final a in all)
          if (!paths.artifactExistsWithSize(
              localPath(paths, a), a.gunzipRawBytes ?? a.sizeBytes))
            a.path,
      ];

  static bool isComplete(AppPaths paths) => missing(paths).isEmpty;
}

/// Why the native engine is unavailable, for onboarding / diagnostics.
class SttRuntime {
  SttRuntime._();

  static const String unavailableReason =
      'The local inference engine (llama-server) is not available for this '
      'platform yet. Speech output and dictation work; running the language '
      'model on this machine does not. Use a cloud provider, or see '
      'PLAN.md Phase 26g.';
}
