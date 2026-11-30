import 'dart:io';

import '../platform/app_platform.dart';
import '../storage/app_paths.dart';
import 'model_downloader.dart';

/// The speech-recognition weights, pinned.
///
/// Two files, from two repositories, because that is what upstream publishes:
/// the Whisper model lives with whisper.cpp and the VAD model with whisper-vad.
///
/// **Both hashes were verified by downloading and hashing, not assumed.** That
/// matters because neither repository ships a `SHA256SUMS` — the value recorded
/// here came from the repository's own `lfs.oid` cross-checked against the file
/// already on this machine, and in whisper.cpp's case the file was fetched to
/// confirm rather than trusted. A pin nobody checked is a comment.
///
/// The native `whisper-cli` binary is **not** here: it is per-platform and comes
/// from the project's build output, not from a model host. See [SttRuntime].
class SttModelCatalog {
  SttModelCatalog._();

  /// Whisper small, q5_1. ~182 MB.
  static final whisperSmall = ModelArtifact(
    repo: 'ggerganov/whisper.cpp',
    commit: '5359861c739e955e79d9a303bcbc70fb988958b1',
    path: 'ggml-small-q5_1.bin',
    sizeBytes: 190085487,
    // Verified two ways: the repo's `lfs.oid`, and a real download of that file
    // at that commit.
    sha256: 'ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb',
    licence: 'MIT',
  );

  /// Whisper base, q5_1. 57 MB — the mobile default. Same pinned commit and
  /// the same GGML format as [whisperSmall], so the native engine, locator and
  /// decoding path are unchanged; only the weights are smaller. SHA-256 came
  /// from the repo's `lfs.oid`, cross-checked with a real download.
  static final whisperBase = ModelArtifact(
    repo: 'ggerganov/whisper.cpp',
    commit: '5359861c739e955e79d9a303bcbc70fb988958b1',
    path: 'ggml-base-q5_1.bin',
    sizeBytes: 59707625,
    sha256: '422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898',
    licence: 'MIT',
  );

  /// Silero VAD. 885 KB, and it is what makes long recordings usable: without
  /// segmentation the whole file is decoded as one utterance.
  static final sileroVad = ModelArtifact(
    repo: 'ggml-org/whisper-vad',
    commit: '9ffd54a1e1ee413ddf265af9913beaf518d1639b',
    path: 'ggml-silero-v6.2.0.bin',
    sizeBytes: 885098,
    // Byte-identical to the copy already on this machine.
    sha256: '2aa269b785eeb53a82983a20501ddf7c1d9c48e33ab63a41391ac6c9f7fb6987',
    licence: 'MIT',
  );

  /// The Whisper model used on the current platform. Android uses the smaller
  /// base weights; desktop keeps small for accuracy (unchanged behaviour).
  static ModelArtifact get whisperForPlatform =>
      AppPlatform.isAndroid ? whisperBase : whisperSmall;

  static List<ModelArtifact> get all => [whisperForPlatform, sileroVad];

  static int get totalBytes => all.fold(0, (s, a) => s + a.sizeBytes);

  static ModelDownloader downloaderFor(AppPaths paths) =>
      ModelDownloader(destinationDir: Directory(paths.sttDir));

  /// The names `SttModelLocator` looks for, so a downloaded file and a resolved
  /// one are the same file rather than two conventions that have to agree.
  static List<String> localNames(AppPaths paths) =>
      all.map((a) => localPath(paths, a)).toList();

  static String localPath(AppPaths paths, ModelArtifact a) {
    // The locator knows several spellings (legacy names from the build tree).
    // A download must land on the name the locator tries FIRST, or it would be
    // found only by luck.
    final name = a.path == sileroVad.path ? 'silero_vad.onnx' : a.path;
    return '${paths.sttDir}/$name';
  }

  static List<String> missing(AppPaths paths) => [
    for (final a in all)
      if (!paths.artifactExistsWithSize(localPath(paths, a), a.sizeBytes))
        a.path,
  ];

  static bool isComplete(AppPaths paths) => missing(paths).isEmpty;
}

/// The per-platform native binaries.
///
/// **Not pinned here, and deliberately not invented.** `llama-server` and
/// `whisper-cli` are build artifacts published as llama.cpp / whisper.cpp
/// release assets, whose names carry the platform, the architecture and the
/// build id — `llama-b6xxx-bin-linux-x64.zip`, and so on. Guessing those names
/// would produce a catalogue that looks complete and 404s on every install.
///
/// Until those are pinned per platform, a fresh machine gets the voice and the
/// chat model but not the local LLM: onboarding says so explicitly rather than
/// failing at the first reply. Cloud AI is unaffected.
class SttRuntime {
  SttRuntime._();

  /// Why the native side is unavailable, for the onboarding screen.
  static const String unavailableReason =
      'The local inference engine (llama-server) is not available for this '
      'platform yet. Speech output and dictation work; running the language '
      'model on this machine does not. Use a cloud provider, or see '
      'PLAN.md Phase 26g.';
}
