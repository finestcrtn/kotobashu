import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/tinyasr_manifest.dart';
import '../platform/app_platform.dart';
import '../storage/app_paths.dart';

/// What the TinyASR runtime actually needs to start: the shared library and a
/// model directory holding `tinylid.bin`, `silero_vad.onnx` and the packs.
class SttArtifacts {
  const SttArtifacts({
    required this.libraryPath,
    required this.modelsDir,
    required this.sileroVad,
  });

  final String libraryPath;
  final String modelsDir;
  final String sileroVad;

  /// Path of a pack's decompressed `.tzf` in [modelsDir].
  String packPath(String packLocalName) => p.join(modelsDir, packLocalName);

  /// Packs needed for [native]/[target] that are missing on disk.
  List<String> missingPacks(String native, String target) => [
        for (final pack in TinyAsrManifest.packsForPair(native, target))
          if (!File(packPath(pack.localName)).existsSync()) pack.localName,
      ];

  bool get isComplete => true;
}

/// Finds the TinyASR native library and the model directory.
///
/// Resolution order: explicit test/dev override, app's own models directory,
/// then bundled engines next to the executable (or AppImage / macOS bundle),
/// then development build trees. No machine-specific paths.
class SttModelLocator {
  SttModelLocator({
    required this.modelsRoot,
    this.devLibDir,
    this.devModelDir,
  });

  /// `$AppPaths.modelsRoot/stt` in production — where downloads land.
  final String modelsRoot;

  final String? devLibDir;
  final String? devModelDir;

  static String get _libName {
    if (Platform.isMacOS) return 'libkotoba_tinyasr.dylib';
    if (Platform.isWindows) return 'libkotoba_tinyasr.dll';
    return 'libkotoba_tinyasr.so';
  }

  static List<String> _libCandidates(
      SttModelLocator self, List<String> extraDirs) {
    final out = <String>[];
    void addDir(String? dir) {
      if (dir == null || dir.trim().isEmpty) return;
      out.add(p.join(dir, _libName));
    }

    final env = Platform.environment['KOTOBA_TINYASR_LIB'];
    if (env != null && env.trim().isNotEmpty) out.add(env.trim());

    addDir(self.devLibDir);
    addDir(self.modelsRoot);

    final appDir = Platform.environment['APPDIR'];
    if (appDir != null && appDir.trim().isNotEmpty) {
      addDir(p.join(appDir.trim(), 'usr', 'bin', 'engines', 'tinyasr'));
    }
    try {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      addDir(p.join(exeDir, 'engines', 'tinyasr'));
      addDir(p.join(exeDir, 'lib'));
      if (Platform.isMacOS) {
        addDir(p.join(exeDir, '..', 'Resources', 'engines', 'tinyasr'));
      }
      // Walk up from the executable so `flutter run` finds the repo's
      // engines/tinyasr/<platform> build output without copying files.
      var dir = Directory(exeDir);
      for (var i = 0; i < 8; i++) {
        addDir(p.join(dir.path, 'engines', 'tinyasr', _hostTarget));
        addDir(p.join(dir.path, 'engines', 'tinyasr'));
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    } catch (_) {}
    for (final d in extraDirs) {
      addDir(d);
    }
    return out;
  }

  static String get _hostTarget {
    if (Platform.isLinux) return 'linux-x64';
    if (Platform.isAndroid) return 'android-arm64';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isWindows) return 'windows-x64';
    return '';
  }

  static List<String> adoptedModelDirs() {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'];
    if (home == null || home.isEmpty) return const [];
    return [
      p.join(home, '.local', 'share', 'kotoba-models'),
      p.join(home, '.local', 'share', 'com.kotoba.kotoba', 'models', 'stt'),
    ];
  }

  String? get libraryPath {
    if (AppPlatform.isAndroid) {
      // Packaged in jniLibs/arm64-v8a; DynamicLibrary.open resolves bare names
      // from the APK's native library directory.
      return 'libkotoba_tinyasr.so';
    }
    for (final c in _libCandidates(this, const [])) {
      if (File(c).existsSync()) return c;
    }
    return null;
  }

  List<String> _modelDirs() => [
        modelsRoot,
        if (devModelDir != null) devModelDir!,
        ...adoptedModelDirs(),
      ];

  String? _findModelsDir() {
    for (final d in _modelDirs()) {
      if (File(p.join(d, TinyAsrManifest.tinylid.localName)).existsSync() &&
          File(p.join(d, TinyAsrManifest.sileroVad.localName)).existsSync()) {
        return d;
      }
    }
    return null;
  }

  String? get sileroModel {
    for (final d in _modelDirs()) {
      final f = p.join(d, TinyAsrManifest.sileroVad.localName);
      if (File(f).existsSync()) return f;
    }
    return null;
  }

  /// Resolved artifacts, or null when the library or shared models are absent.
  SttArtifacts? resolve() {
    final lib = libraryPath;
    if (lib == null) return null;
    final dir = _findModelsDir();
    if (dir == null) return null;
    return SttArtifacts(
      libraryPath: lib,
      modelsDir: dir,
      sileroVad: p.join(dir, TinyAsrManifest.sileroVad.localName),
    );
  }

  /// Why STT cannot start, naming every missing piece.
  String explain() {
    final missing = <String>[];
    if (libraryPath == null) {
      missing.add('native library: $_libName');
    }
    final dir = _findModelsDir();
    if (dir == null) {
      missing.add('${TinyAsrManifest.tinylid.localName} / '
          '${TinyAsrManifest.sileroVad.localName}');
    }
    if (missing.isEmpty) return 'ready';
    return 'Speech recognition is not set up yet. Missing:\n'
        '${missing.map((e) => '  - $e').join('\n')}\n'
        'Looked in: $modelsRoot';
  }

  factory SttModelLocator.forApp(
    AppPaths paths, {
    String? devBinDir,
    String? devModelDir,
  }) =>
      SttModelLocator(
        modelsRoot: paths.sttDir,
        devLibDir: devBinDir,
        devModelDir: devModelDir,
      );
}
