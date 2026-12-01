import 'dart:io';

import 'package:path/path.dart' as p;

import '../platform/app_platform.dart';
import '../storage/app_paths.dart';
import 'model_downloader.dart';

/// The TTS weights, pinned.
///
/// **Why these exist as a separate catalogue.** Supertonic's upstream repository
/// cannot supply what the app runs: two of the four sub-models have no upstream
/// equivalent at this size (they are int8-quantised locally), and two do not
/// exist upstream at all — `unicode_indexer.bin` is a build artifact where
/// upstream ships a `.json`, and `voice.bin` is the app's voice bank.
///
/// So there was nothing to point a downloader at until this repository was
/// published. Until then the 139 MB sat inside the installer, which made every
/// install 313 MB for a voice that could have been fetched on demand.
///
/// **Why `duration_predictor` and `text_encoder` are here even though upstream
/// has identical copies.** Self-containment. The original developer tree had a
/// binary from one whisper.cpp build paired with a model from another; a single
/// repository at a single commit makes mixing impossible rather than merely
/// discouraged.
class TtsModelCatalog {
  TtsModelCatalog._();

  static const String repo = 'finestcrtn/supertonic-3-int8';

  /// Pinned, never `main`. A moved branch could replace `voice.bin` — the thing
  /// that decides what the app sounds like — under an unchanged URL, and the app
  /// would then serve a different voice under the name it verified.
  static const String commit = 'ac1c2df2e5567f2641e814de0439ca6477b1ab9f';

  /// Empty: the files live at the repository root, flat.
  ///
  /// A `supertonic/` prefix looked tidier and was wrong — the first live check
  /// 404'd on all seven. The app's local layout is already namespaced by
  /// `AppPaths.ttsDir`, so the remote one gains nothing from a subdirectory and
  /// costs a path segment that has to agree in three places.
  static const String _subdir = '';

  /// Builds one pinned artifact.
  ///
  /// Not `const`: the artifact names below are `static final` because a const
  /// expression cannot call a constructor at all, and a const *list* cannot
  /// contain one built by a function call. The catalogue is immutable for every
  /// purpose that matters — nothing writes to it — and it is where the pins live,
  /// so it is the last thing that should be clever.
  static ModelArtifact _a(String path, int bytes, String sha) => ModelArtifact(
    repo: repo,
    commit: commit,
    // Joined, not concatenated: an empty subdirectory must not leave a
    // leading `/`, and `…/resolve/<sha>//file` 404s on GET while
    // inexplicably answering 200 to HEAD. That is exactly the sort of thing
    // only a live check finds.
    path: _subdir.isEmpty ? path : '$_subdir/$path',
    sizeBytes: bytes,
    sha256: sha,
    licence: 'mit',
  );

  // Names are the app's, not upstream's: `speech_service` and
  // `OfflineTtsSupertonicModelConfig` are written against these exact strings,
  // and renaming them would mean touching the TTS worker for no benefit.
  static final durationPredictor = _a(
    'duration_predictor.int8.onnx',
    3700147,
    'c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db',
  );

  static final textEncoder = _a(
    'text_encoder.int8.onnx',
    36416150,
    'c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff',
  );

  static final vectorEstimator = _a(
    'vector_estimator.int8.onnx',
    78400833,
    '20cd86fa5c6effedfda0e7cffe5b0569ca401c440a0c3a1d72bf39286c0db3fd',
  );

  static final vocoder = _a(
    'vocoder.int8.onnx',
    25991073,
    'e923d60f53f95eb1ce235f1dc33ec56d9c057823c96fa6f8acf98f32b0da6152',
  );

  static final ttsJson = _a(
    'tts.json',
    8253,
    '42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09',
  );

  static final unicodeIndexer = _a(
    'unicode_indexer.bin',
    262144,
    '8402ca48e5189a8950138580b0fff64db6f072f24ac07cd54ba8b2fbb9883b30',
  );

  static final voiceBank = _a(
    'voice.bin',
    517168,
    '67d5209b0ee8ce6c74105ffbe12fe6a7628aea3b4ba2fcb308a4a67938a93ce8',
  );

  // ---------------------------------------------------------------------------
  // Android: ARM-optimized build
  // ---------------------------------------------------------------------------

  /// A re-laid Supertonic 3 graph for phone CPUs. Not used on desktop, where
  /// the int8 pack above is already fast enough.
  ///
  /// The four ONNX files are NOT the desktop int8 ones: the vector estimator's
  /// 1x1 Convs are rewritten as MatMuls with dynamic int8 on those MatMuls,
  /// and the vocoder is fp16 (no int8 metallic noise). See the repo README.
  static const String androidRepo = 'AlexeyNe/supertonic-3-android-onnx';

  /// Pinned, never a branch. The model changes the app's voice.
  static const String androidCommit =
      '49100f077ce142d69cbf72c8800881dbbc106001';

  static ModelArtifact _androidA(
    String path,
    String localName,
    int bytes,
    String sha,
  ) => ModelArtifact(
    repo: androidRepo,
    commit: androidCommit,
    path: path,
    // The worker is written against the desktop int8 filenames. Reusing them
    // here means one synthesis path for both platforms; the downloader still
    // fetches the OPTIMIZED bytes because the URL comes from [path].
    localName: localName,
    sizeBytes: bytes,
    sha256: sha,
    licence: 'openrail',
  );

  static final androidDurationPredictor = _androidA(
    'duration_predictor.onnx',
    'duration_predictor.int8.onnx',
    3700147,
    'c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db',
  );

  static final androidTextEncoder = _androidA(
    'text_encoder.onnx',
    'text_encoder.int8.onnx',
    18474644,
    '16ae0c53f37330120980fd8103e78f0a52cdc38909d75e15148f97093de462d0',
  );

  static final androidVectorEstimator = _androidA(
    'vector_estimator.onnx',
    'vector_estimator.int8.onnx',
    80449124,
    'cf3d5993e3d736a6c53103a3c0b5112581c4a6f370696188854f26080232cca0',
  );

  static final androidVocoder = _androidA(
    'vocoder.onnx',
    'vocoder.int8.onnx',
    50819161,
    '1f42e348929559624fd8c65a7553cc28d87525f79b935d78c86183c701aa293c',
  );

  /// These three files are byte-identical in both repositories, so they are
  /// NOT re-downloaded on Android: the existing copy satisfies the size check.
  static final List<ModelArtifact> androidAll = <ModelArtifact>[
    androidDurationPredictor,
    androidTextEncoder,
    androidVectorEstimator,
    androidVocoder,
    ttsJson,
    unicodeIndexer,
    voiceBank,
  ];

  static List<ModelArtifact> modelsFor({required bool android}) =>
      android ? androidAll : all;

  static int totalBytesFor({required bool android}) =>
      modelsFor(android: android).fold(0, (sum, a) => sum + a.sizeBytes);

  static final List<ModelArtifact> all = <ModelArtifact>[
    durationPredictor,
    textEncoder,
    vectorEstimator,
    vocoder,
    ttsJson,
    unicodeIndexer,
    voiceBank,
  ];

  static int get totalBytes => totalBytesFor(android: false);

  /// One downloader for the whole family, rooted at the app's TTS directory.
  ///
  /// All seven land in one directory rather than one subdirectory each: they are
  /// a single inseparable version-matched set, and a nested layout would make
  /// "is the whole set here" harder to answer than counting files. The downloader
  /// writes `basename(path)`, which is exactly what [localPath] reads back.
  static ModelDownloader downloaderFor(AppPaths paths) =>
      ModelDownloader(destinationDir: Directory(paths.ttsDir));

  /// Present-and-correct check for every artifact.
  static bool isComplete(AppPaths paths) =>
      isCompleteFor(paths, android: false);

  static bool isCompleteFor(AppPaths paths, {required bool android}) {
    for (final a in modelsFor(android: android)) {
      if (!paths.artifactExistsWithSize(localPath(paths, a), a.sizeBytes)) {
        return false;
      }
    }
    return true;
  }

  /// Where an artifact lives once fetched: flat inside the TTS directory.
  ///
  /// Flat, not one subdirectory per family per artifact. These seven files are a
  /// single version-matched set, and a nested layout would make "is the whole set
  /// here" a harder question than counting files.
  ///
  /// [localName] wins over the repository filename: the Android pack downloads
  /// `vector_estimator.onnx` but stores it under the name the worker reads.
  static String localPath(AppPaths paths, ModelArtifact a) =>
      p.join(paths.ttsDir, a.localName ?? p.basename(a.path));

  /// What is missing, by name. Used for a message a user can act on rather than
  /// "voice unavailable".
  static List<String> missing(AppPaths paths) =>
      missingFor(paths, android: false);

  static List<String> missingFor(AppPaths paths, {required bool android}) {
    final out = <String>[];
    for (final a in modelsFor(android: android)) {
      if (!paths.artifactExistsWithSize(localPath(paths, a), a.sizeBytes)) {
        out.add(a.localName ?? p.basename(a.path));
      }
    }
    return out;
  }
}
