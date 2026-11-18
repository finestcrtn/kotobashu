import 'dart:io';

import 'package:path/path.dart' as p;

import '../llm/local_model.dart';

/// Every path the app writes to, in one place.
///
/// This component exists because the app used to answer that question
/// differently in six files, three of which were `const`s pointing at one
/// developer's home directory. Two of the answers were wrong in ways that
/// failed *silently*, which is the only kind worth writing a component for:
///
/// - **Windows.** `getApplicationSupportDirectory()` is `%APPDATA%`, which
///   **roams**. A 4.87 GiB model written there syncs over Active Directory and
///   lands in the user's backups. Models go to `%LOCALAPPDATA%`.
/// - **Linux confinement.** Under Flatpak only `~/.var/app/$ID` and
///   `$XDG_RUNTIME_DIR/app/$ID` are writable; under a strict snap
///   `$XDG_DATA_HOME` is not. Writing to the XDG path there does not throw — it
///   simply fails, and the app comes up with nowhere to save.
///
/// Everything is injectable so it is testable on one machine, which is the only
/// kind of test that ever gets written for path logic.
class AppPaths {
  AppPaths({
    required this.dataRoot,
    required this.modelsRoot,
    required this.cacheRoot,
    this.linuxConfinement = LinuxConfinement.none,
    this.adoptedModelDirs = const [],
    this.artifactPresenceCheck,
  });

  /// Where `config.json`, `references/`, `sessions/` and the databases live.
  final String dataRoot;

  /// Where model weights live. **Always local, never roaming** — see above.
  final String modelsRoot;

  /// Scratch space. Safe to purge; nothing here survives an upgrade.
  final String cacheRoot;

  final LinuxConfinement linuxConfinement;

  /// Directories this install adopts models from instead of downloading.
  ///
  /// **Empty in tests, on purpose.** These are `$HOME`-derived, so leaving them
  /// implicit made every manifest test depend on what happens to be on the
  /// developer's machine: a suite asserting "nothing is present" failed on a
  /// provisioned machine and passed on a clean one. Injecting the list makes
  /// "would onboarding download anything?" a question about this object rather
  /// than about the host.
  final List<String> adoptedModelDirs;

  /// Optional artifact-presence seam for tests.
  ///
  /// Large model fixtures must not create multi-gigabyte files under the
  /// system temp directory just to test manifest decisions. Production leaves
  /// this null and checks the real file and size.
  final bool Function(String path, int expectedBytes)? artifactPresenceCheck;

  bool artifactExistsWithSize(String path, int expectedBytes) {
    final check = artifactPresenceCheck;
    if (check != null) return check(path, expectedBytes);
    try {
      final f = File(path);
      return f.existsSync() && f.lengthSync() == expectedBytes;
    } catch (_) {
      return false;
    }
  }

  /// `$XDG_DATA_HOME/<app-id>` on Linux,
  /// `%APPDATA%\<Company>\<Product>` on Windows,
  /// `~/Library/Application Support/<bundle-id>` on macOS.
  String get referencesRoot => p.join(dataRoot, 'references');

  /// `references/<pair>/` — where a user's editable prompts and dictionaries
  /// live. Kept separate from the model directories because it is the one place
  /// a user is expected to put things by hand.
  String pairRoot(String packId) => p.join(referencesRoot, packId);

  String dictionariesRoot(String packId) =>
      p.join(pairRoot(packId), 'dictionaries');

  String get sessionsRoot => p.join(dataRoot, 'sessions');

  String get configFile => p.join(dataRoot, 'config.json');

  /// Per-pack imported dictionary databases.
  String get dictionariesRoot_ => p.join(dataRoot, 'dictionaries');

  // ---- model families -------------------------------------------------

  /// GGUFs and other large weights, grouped so a "delete downloads" action can
  /// take one family without touching another.
  String modelDir(ModelFamily family) => p.join(modelsRoot, family.dirName);

  String get llmDir => modelDir(ModelFamily.llm);
  String get sttDir => modelDir(ModelFamily.stt);
  String get ttsDir => modelDir(ModelFamily.tts);

  /// Native helper binaries (`llama-server`, `whisper-cli`) — per platform and
  /// architecture, so the directory name has to carry both.
  String get runtimeDir => p.join(modelsRoot, 'runtime');

  // ---- construction ----------------------------------------------------

  /// Builds the platform layout from `path_provider`'s answers.
  ///
  /// Pass `platform` and `environment` explicitly in tests; the defaults are
  /// this machine's, which is the only reason this is a static method with
  /// parameters rather than a constructor reading globals.
  static AppPaths fromProvider({
    required String supportDir,
    required String localAppData,
    required String cacheDir,
    String? osName,
    Map<String, String>? environment,
    String? home,
    List<String> adoptedDirs = const [],
  }) {
    osName ??= Platform.operatingSystem;
    environment ??= Platform.environment;
    final env = environment;
    final os = osName;
    final confinement = LinuxConfinement.detect(env, osName: os);
    final h = (home != null && home.isNotEmpty)
        ? home
        : (env['HOME'] ?? env['USERPROFILE'] ?? '.');

    // Windows: models to LOCALAPPDATA. `localAppData` is
    // getApplicationCacheDirectory(), which is mislabelled but is exactly
    // FOLDERID_LocalAppData — machine-local, not synced, not backed up.
    final models = osName == 'windows'
        ? p.join(localAppData, 'models')
        : os == 'linux'
        // Confinement moves the writable root, so models follow it.
        ? (confinement.writableRoot(env, h) ?? p.join(supportDir, 'models'))
        : p.join(supportDir, 'models');

    return AppPaths(
      adoptedModelDirs: adoptedDirs,
      dataRoot: supportDir,
      modelsRoot: models,
      cacheRoot: cacheDir,
      linuxConfinement: confinement,
    );
  }

  /// Tell the model catalogue where downloads land.
  ///
  /// **Must run before anything looks for a model.** Without it the catalogue
  /// searches only the conventional folder, so a GGUF the app itself downloaded
  /// into `llm/gguf/` was invisible: the settings row still said "not
  /// downloaded", and nothing explained why. Two components disagreed about one
  /// directory — the same class of bug as the STT filename, and the reason this
  /// is a method on `AppPaths` rather than something each caller does, so there
  /// is one call site and it cannot be forgotten by one of them.
  void registerModelLocations() {
    // One list, handed to both askers. The catalogue (does a file exist?) and
    // the manifest (does it need downloading?) MUST see the same directories --
    // when they disagreed, onboarding re-downloaded 5.23 GB that was already on
    // the disk.
    LocalModelCatalog.additionalDirs = ['$llmDir/gguf', ...adoptedModelDirs];
  }

  /// Creates every directory the app writes to.
  ///
  /// Called once at boot. A failure here is reported rather than swallowed: an
  /// app that cannot write its own data directory is not usable, and the only
  /// honest thing is to say so with the paths in the message.
  Future<void> ensureCreated() async {
    final targets = [
      dataRoot,
      referencesRoot,
      sessionsRoot,
      dictionariesRoot_,
      modelsRoot,
      llmDir,
      sttDir,
      ttsDir,
      runtimeDir,
      cacheRoot,
    ];
    final errors = <String>[];
    for (final t in targets) {
      try {
        await Directory(t).create(recursive: true);
      } catch (e) {
        errors.add('  $t\n    $e');
      }
    }
    if (errors.isNotEmpty) {
      throw StateError(
        'Could not create these directories:\n${errors.join('\n')}',
      );
    }
  }

  @override
  String toString() =>
      'AppPaths(data=$dataRoot, models=$modelsRoot, '
      'confinement=$linuxConfinement)';
}

/// Which model family a weight belongs to.
///
/// Grouping by family is what lets the app say "the text-to-speech models take
/// 139 MB" and offer to remove exactly that, rather than making the user reason
/// about a flat directory of files.
enum ModelFamily {
  llm('llm', 'Chat model'),
  stt('stt', 'Speech recognition'),
  tts('tts', 'Voice');

  const ModelFamily(this.dirName, this.label);
  final String dirName;
  final String label;
}

/// How the app is packaged on Linux, which decides where it may write.
///
/// Detected, not configured: a user did not choose their sandbox and should not
/// have to, and getting it wrong means their data goes somewhere the sandbox
/// will not let them read back.
enum LinuxConfinement {
  none,
  flatpak,
  snap;

  static LinuxConfinement detect(Map<String, String> env, {String? osName}) {
    if ((osName ?? Platform.operatingSystem) != 'linux') return none;
    if (env['FLATPAK_ID'] != null && env['FLATPAK_ID']!.isNotEmpty) {
      return flatpak;
    }
    if (env['SNAP'] != null && env['SNAP']!.isNotEmpty) return snap;
    // A second signal: running inside a Flatpak sets FLATPAK_ID, but a build
    // invoked from a flatpak-aware host sometimes only leaves the XDG vars
    // rewritten. Cheap to check and it turns a silent failure into a correct
    // path.
    if ((env['XDG_DATA_HOME'] ?? '').contains('.var/app')) return flatpak;
    return none;
  }

  /// The only directory a confined app may write, or null when unconfined.
  ///
  /// Flatpak grants `~/.var/app/$FLATPAK_ID`; snap grants `$SNAP_USER_DATA`.
  /// Neither is where `path_provider` points, which is the whole trap.
  ///
  /// Takes the environment rather than storing it: an enum is a singleton, so a
  /// mutable field on one would leak the first machine's ids into every later
  /// call — the kind of bug that only shows on someone else's computer.
  String? writableRoot(Map<String, String> env, String home) {
    switch (this) {
      case none:
        return null;
      case flatpak:
        final id = env['FLATPAK_ID'] ?? '';
        // Without an id there is no correct path, and guessing would produce a
        // directory that looks right and is not writable.
        return id.isEmpty ? null : p.join(home, '.var', 'app', id);
      case snap:
        final userData = env['SNAP_USER_DATA'] ?? '';
        return userData.isEmpty ? null : userData;
    }
  }

  /// Human-readable, for an error message. A user who cannot find their data
  /// needs to be told this.
  String get label => switch (this) {
    none => 'system-wide',
    flatpak => 'Flatpak sandbox',
    snap => 'Snap sandbox',
  };
}

/// Conventional model directories, derived from the environment.
///
/// The one place that reads `$HOME`, because it is the one place that runs for a
/// real user. Tests inject [AppPaths.adoptedModelDirs] instead, so they neither
/// depend on nor are affected by what is on the machine.
///
/// Lives here rather than beside the `path_provider` caller so that pure-Dart
/// tools can use it — a helper next to `path_provider` drags in `dart:ui` and
/// every `dart run tool/...` that touches it fails, which has now happened twice.
List<String> adoptedModelDirsFromEnvironment([Map<String, String>? env]) {
  final e = env ?? Platform.environment;
  final home = e['HOME'] ?? e['USERPROFILE'];
  if (home == null || home.isEmpty) return const [];
  final sep = Platform.pathSeparator;
  return [
    // The GGUF convention: one folder, every quantisation.
    [home, '.local', 'share', 'kotoba-models'].join(sep),
    // Where the voice used to be extracted to, so an existing install is adopted.
    [
      home,
      '.local',
      'share',
      'kotoba-llama',
      'whisper.cpp',
      'build',
      'bin',
    ].join(sep),
  ];
}
