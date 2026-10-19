import 'dart:io';

import 'package:path/path.dart' as p;

import '../storage/app_paths.dart';

/// Where the speech-recognition artifacts are.
///
/// STT needs four separate files and they used to be four `const`s pointing at
/// one machine's build tree: the `whisper-cli` binary, a VAD segmenter binary,
/// the Silero VAD **model**, and the Whisper **model**. Two of those are weights
/// that must be downloaded per the "small installer" requirement; two are native
/// binaries that must be shipped per platform. Keeping them in one record stops
/// the four from drifting apart, which is how a working Linux setup ended up
/// with a binary from one build and a model from another.
class SttArtifacts {
  const SttArtifacts({
    required this.whisperBin,
    required this.vadBin,
    required this.sileroModel,
    required this.whisperModel,
  });

  final String whisperBin;
  final String vadBin;
  final String sileroModel;
  final String whisperModel;

  /// What is actually present, for a clear message rather than a `File.exists`
  /// failure deep inside a decode.
  List<String> get missing => [
        if (!File(whisperBin).existsSync()) 'binary: $whisperBin',
        if (!File(vadBin).existsSync()) 'vad binary: $vadBin',
        if (!File(sileroModel).existsSync()) 'vad model: $sileroModel',
        if (!File(whisperModel).existsSync()) 'whisper model: $whisperModel',
      ];

  bool get isComplete => missing.isEmpty;
}

/// Finds the STT artifacts, or explains precisely what is absent.
///
/// Resolution order per file: an explicit override (tests, the STT harness),
/// then the app's own models directory, then a development build tree. The
/// development tree is a **last resort, not a default**: it used to be a
/// hardcoded absolute path, which is why STT worked on exactly one computer.
class SttModelLocator {
  SttModelLocator({
    required this.modelsRoot,
    this.devBinDir,
    this.devModelDir,
  });

  /// `$AppPaths.modelsRoot/stt` in production — where downloads land.
  final String modelsRoot;

  /// Optional build trees, supplied by the dev environment. `null` in the app.
  final String? devBinDir;
  final String? devModelDir;

  /// Directories searched when neither [devBinDir] nor [devModelDir] is given.
  ///
  /// Derived from `$HOME`, never hardcoded. These are **not** machine-specific:
  /// they are the conventional locations a whisper.cpp build and its models are
  /// put in, and they are the same convention `LocalModelCatalog` already uses
  /// to adopt a GGUF the user already has instead of downloading a second copy.
  ///
  /// This matters for more than developer convenience. Without it, moving from
  /// a hardcoded path to a locator would have made STT stop working on any
  /// machine that had the files but had not downloaded them — the app would
  /// reach "no artifacts" and go quiet, which is the exact failure mode Phase
  /// 26 exists to remove. Prefer what is present; download only what is absent.
  static List<String> adoptedBinDirs() {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'];
    if (home == null || home.isEmpty) return const [];
    return [
      p.join(home, '.local', 'share', 'kotoba-llama', 'whisper.cpp', 'build',
          'bin'),
    ];
  }

  /// Directories bundled with the app, relative to the executable.
  ///
  /// **This is how a shipped app finds its STT engine without a download.**
  /// The bundle carries `engines/whisper-bin/` next to the executable. Per-
  /// platform builds ship only their own engines.
  static List<String> bundledBinDirs() {
    final override = Platform.environment['KOTOBA_WHISPER_BIN_DIR'];
    if (override != null && override.trim().isNotEmpty) {
      return override.split(':').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    }
    // AppImage sets APPDIR to its mount point.
    final appDir = Platform.environment['APPDIR'];
    if (appDir != null && appDir.trim().isNotEmpty) {
      return [p.join(appDir.trim(), 'usr', 'bin', 'engines', 'whisper-bin')];
    }
    try {
      final exe = File(Platform.resolvedExecutable);
      final dir = exe.parent.path;
      final dirs = <String>[p.join(dir, 'engines', 'whisper-bin')];
      // Windows CMake (multi-config) places binaries under a Release/ subdir.
      if (Platform.isWindows) {
        dirs.add(p.join(dir, 'engines', 'whisper-bin', 'Release'));
      }
      // macOS: .app bundle nests engines in Contents/MacOS/ or Contents/Resources/
      if (Platform.isMacOS) {
        dirs.add(p.join(dir, '..', 'Resources', 'engines', 'whisper-bin'));
      }
      return dirs;
    } catch (_) {
      return const [];
    }
  }

  static List<String> adoptedModelDirs() {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'];
    if (home == null || home.isEmpty) return const [];
    return [p.join(home, '.local', 'share', 'kotoba-models')];
  }

  static String get _whisperBin =>
      Platform.isWindows ? 'whisper-cli.exe' : 'whisper-cli';
  static String get _vadBin => Platform.isWindows
      ? 'whisper-vad-speech-segments.exe'
      : 'whisper-vad-speech-segments';

  /// Canonical name the downloader writes, then the name already on the build
  /// machine. Same weights, different spelling.
  static const _sileroNames = ['silero_vad.onnx', 'ggml-silero-v6.2.0.bin'];
  static const _whisperNames = [
    'ggml-small-q5_1.bin',
    'ggml-base-q5_1.bin',
    'ggml-tiny-q5_1.bin',
  ];

  /// Candidate paths for an artifact, in priority order.
  ///
  /// [names] holds more than one spelling on purpose: the canonical name the
  /// downloader will write, and the legacy names already on this machine's
  /// build tree. Resolving only the canonical name would have made STT stop
  /// working in development while looking correct everywhere else — the
  /// downloaded file did not exist yet, so the only working path was the one
  /// not searched for.
  List<String> _candidates(List<String> names, {required bool binary}) {
    final extra = binary
        ? [if (devBinDir != null) devBinDir!, ...bundledBinDirs(), ...adoptedBinDirs()]
        : [if (devModelDir != null) devModelDir!, ...adoptedModelDirs()];
    return [
      // Downloaded artifacts win. A file the app put there deliberately beats
      // one it merely found lying around.
      for (final n in names) p.join(modelsRoot, n),
      for (final d in extra) ...[for (final n in names) p.join(d, n)],
    ];
  }

  String? _firstExisting(List<String> candidates) {
    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    return null;
  }

  String? get whisperBin =>
      _firstExisting(_candidates([_whisperBin], binary: true));

  String? get vadBin =>
      _firstExisting(_candidates([_vadBin], binary: true));

  String? get sileroModel =>
      _firstExisting(_candidates(_sileroNames, binary: false));

  String? get whisperModel =>
      _firstExisting(_candidates(_whisperNames, binary: false));

  /// Resolved artifacts, or null when any of the four is missing.
  ///
  /// Partial resolution is deliberately not offered: `WhisperEngine` checks two
  /// of the four itself and would then fail on a VAD call with a null. All four
  /// or none.
  SttArtifacts? resolve() {
    final b = whisperBin, v = vadBin, s = sileroModel, m = whisperModel;
    if (b == null || v == null || s == null || m == null) return null;
    return SttArtifacts(
      whisperBin: b,
      vadBin: v,
      sileroModel: s,
      whisperModel: m,
    );
  }

  /// Why STT cannot start, naming every missing piece and the directory looked
  /// in. "speech recognition unavailable" is not something a user can act on.
  String explain() {
    final probe = SttArtifacts(
      whisperBin: whisperBin ?? p.join(modelsRoot, _whisperBin),
      vadBin: vadBin ?? p.join(modelsRoot, _vadBin),
      sileroModel: sileroModel ?? p.join(modelsRoot, _sileroNames.first),
      whisperModel: whisperModel ?? p.join(modelsRoot, _whisperNames.first),
    );
    final missing = probe.missing;
    if (missing.isEmpty) return 'ready';
    return 'Speech recognition is not set up yet. Missing:\n'
        '${missing.map((e) => '  - $e').join('\n')}\n'
        'Looked in: $modelsRoot';
  }

  /// Convenience for production code holding an [AppPaths].
  factory SttModelLocator.forApp(
    AppPaths paths, {
    String? devBinDir,
    String? devModelDir,
  }) =>
      SttModelLocator(
        modelsRoot: paths.sttDir,
        devBinDir: devBinDir,
        devModelDir: devModelDir,
      );
}