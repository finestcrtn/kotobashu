import 'dart:io';

import 'package:path/path.dart' as p;

import '../llm/local_model.dart';
import '../storage/app_paths.dart';
import 'download_mode.dart';
import 'model_downloader.dart';
import 'stt_model_catalog.dart';
import 'tts_model_catalog.dart';

/// One thing onboarding fetches, with enough context to explain it.
///
/// Every field exists because the screen has to answer "why do I need this, and
/// what happens if I skip it". A manifest that only carried a URL would produce
/// a list of opaque rows, and a user who cannot tell what a 4.87 GB download is
/// for will either refuse it or accept it and cancel an hour later.
class ResourceItem {
  const ResourceItem({
    required this.id,
    required this.family,
    required this.label,
    required this.why,
    required this.artifacts,
    required this.bytes,
    this.required = true,
  });

  final String id;
  final ModelFamily family;
  final String label;

  /// One line, in the user's terms. Not a filename.
  final String why;

  final List<ModelArtifact> artifacts;
  final int bytes;

  /// False means the app runs without it, degraded. True means the app cannot do
  /// this at all.
  final bool required;

  bool isPresent(AppPaths paths) => missing(paths).isEmpty;

  List<ModelArtifact> missing(AppPaths paths) => [
        for (final a in artifacts)
          if (!ResourceItem.present(paths, a, family)) a,
      ];

  /// Whether the app already has this artifact — **anywhere it looks**.
  ///
  /// This checks the download directory AND the directories the family adopts.
  ///
  /// **The third instance of one bug, and the one that actually bit.** The first
  /// version checked only `paths.llmDir/gguf`, which is where a DOWNLOAD lands.
  /// But a machine that has been developed on for months has its GGUF in the
  /// conventional folder, which is where the *catalogue* looks. So the catalogue
  /// said "present", the manifest said "absent", and **onboarding would have
  /// re-downloaded 5.23 GB that was sitting on the disk** — the exact behaviour
  /// the user asked not to happen, caused by two components asking "do you have
  /// this file?" with different directories.
  ///
  /// `present` and the catalogue must now answer from the same list.
  static bool present(AppPaths paths, ModelArtifact a, ModelFamily family) =>
      locate(paths, a, family) != null;

  /// Absolute path of an artifact if the app already has it, else null.
  static String? locate(AppPaths paths, ModelArtifact a, ModelFamily family) {
    // Developer switch: with `KOTOBA_FORCE_DOWNLOAD=1` nothing is considered
    // present. See `download_mode.dart` for why BOTH this and the downloader's
    // own check have to be forced -- forcing only this would offer the download
    // and then short-circuit inside it.
    if (DownloadMode.force) return null;
    final name = _localName(paths, a, family);
    for (final dir in searchDirs(paths, family)) {
      final f = File(p.join(dir, name));
      try {
        // Size, not hash: hashing 4.87 GB on every launch is minutes of I/O. The
        // hash is checked once, by the downloader, as the file is written.
        if (f.existsSync() && f.lengthSync() == a.sizeBytes) return f.path;
      } catch (_) {
        // An unreadable directory must not stop the search.
      }
    }
    return null;
  }

  /// Where this family is looked for, download directory first.
  ///
  /// Order matters and is the whole rule: **adopt what exists, download what is
  /// absent.** A file the app deliberately fetched beats one it merely found, and
  /// a file found in a conventional folder beats an unnecessary download.
  static List<String> searchDirs(AppPaths paths, ModelFamily family) => [
        _dirFor(paths, family),
        // Everything this install adopts, from ONE injected list, so the catalogue
      // and the manifest cannot drift apart again.
      ...paths.adoptedModelDirs,
      // The voice used to be extracted from bundled assets into this folder, so
      // an install that has already run has it here. Adopt it rather than asking
      // a user with a working voice to download it again.
      if (family == ModelFamily.tts) '${paths.modelsRoot}/supertonic',
      ].where((d) => d.isNotEmpty).toList();

  /// Where a fetched artifact lands, per family.
  ///
  /// This is the join between "what gets downloaded" and "what the rest of the
  /// app looks for". When the two disagreed the file would exist and be
  /// invisible, and the only symptom would be a row that still says "not
  /// downloaded".
  static String _pathFor(AppPaths paths, ModelArtifact a, ModelFamily family) {
    switch (family) {
      case ModelFamily.tts:
        return '${paths.ttsDir}/${a.path.split('/').last}';
      case ModelFamily.stt:
        // `SttModelCatalog` decides the name for STT because the locator knows
        // several spellings and a download has to land on the one it tries first.
        return SttModelCatalog.localPath(paths, a);
      case ModelFamily.llm:
        return '${paths.llmDir}/gguf/${a.path.split('/').last}';
    }
  }

  /// The artifacts of THIS item that still have to be fetched.
  ///
  /// Extracted from the fetch loop so the decision is a pure function and can be
  /// tested. It was an `if (present) continue;` inside a private async loop,
  /// which meant **nothing tested it** — deleting that line left all 54 tests
  /// green, and a machine with every model already would have re-downloaded
  /// 190 MB of dictation the first time someone opened setup. That was found by
  /// mutation-testing my own claim rather than by any test failing.
  List<ModelArtifact> remaining(AppPaths paths) => [
        for (final a in localArtifacts(paths))
          if (!present(paths, a, family)) a,
      ];

  ModelDownloader downloaderFor(AppPaths paths) => ModelDownloader(
        destinationDir: Directory(_dirFor(paths, family)),
      );

  /// The artifacts **renamed to the names this app resolves**.
  ///
  /// **This method exists because of a bug that made onboarding unfinishable.**
  /// `ModelDownloader` writes a file called `artifact.path`, and for STT that is
  /// the upstream repository name — `ggml-silero-v6.2.0.bin`. But the resolver
  /// looks for `silero_vad.onnx` first, because it knows several spellings. The
  /// download therefore SUCCEEDED — 162 progress callbacks, correct size,
  /// verified hash — and the screen still said "not downloaded", forever. Nothing
  /// was broken and nothing was wrong; two components disagreed about a filename,
  /// and the only symptom was a bar that finished and a screen that never did.
  ///
  /// Rather than paper over it with a copy-after-download, the artifact is
  /// renamed at the boundary, so the thing that is written is by construction the
  /// thing that is looked for.
  List<ModelArtifact> localArtifacts(AppPaths paths) => [
        for (final a in artifacts)
          ModelArtifact(
            repo: a.repo,
            commit: a.commit,
            // **The path in the repository is unchanged.** It is what the URL
            // is built from, and renaming it here is what produced a 404 on a
            // file that "downloads successfully": `silero_vad.onnx` does not
            // exist at that commit, only `ggml-silero-v6.2.0.bin` does.
            path: a.path,
            // The name on disk is the one the resolver looks for first. Kept
            // separate from [path] so the two can never disagree again.
            localName: _localName(paths, a, family),
            sizeBytes: a.sizeBytes,
            sha256: a.sha256,
            licence: a.licence,
            gated: a.gated,
          ),
      ];

  /// The file name this app uses for [a] on disk.
  ///
  /// Takes [family] rather than reading the field, because `localArtifacts` is
  /// static and cannot see an instance's members.
  static String _localName(
          AppPaths paths, ModelArtifact a, ModelFamily family) =>
      switch (family) {
        ModelFamily.stt =>
          // `SttModelLocator` tries this name first; keep the two in step by
          // asking it rather than restating it here.
          p.basename(SttModelCatalog.localPath(paths, a)),
        ModelFamily.llm || ModelFamily.tts => p.basename(a.path),
      };

  static String _dirFor(AppPaths paths, ModelFamily f) => switch (f) {
        ModelFamily.llm => '${paths.llmDir}/gguf',
        ModelFamily.stt => paths.sttDir,
        ModelFamily.tts => paths.ttsDir,
      };
}

/// Everything a first launch needs, optionally including a local chat model.
///
/// Cloud-provider onboarding omits the local chat model but still includes voice
/// and dictation, which remain local resources in either setup.
class ResourceManifest {
  ResourceManifest({
    required this.paths,
    required this.chatModel,
    this.includeChatModel = true,
  });

  final AppPaths paths;
  final LocalModel chatModel;
  final bool includeChatModel;

  /// The resource families, in the order they should be fetched. Cloud mode
  /// omits the local chat model but keeps voice and dictation.
  ///
  /// Chat model first because it is the biggest and the one the user just chose;
  /// voice second because without it the app is silent, which is worse than a
  /// slow first reply; speech recognition last because it is small (183 MB) and
  /// the app degrades most gracefully without it.
  List<ResourceItem> items() => [
        if (includeChatModel)
          ResourceItem(
            id: 'llm',
            family: ModelFamily.llm,
            label: 'Chat model',
            why: 'The model that writes the replies. Runs on this machine, offline.',
            artifacts: chatModel.artifact == null
                ? const []
                : [chatModel.artifact!],
            bytes: chatModel.artifact?.sizeBytes ?? 0,
            required: chatModel.artifact != null,
          ),
        ResourceItem(
          id: 'tts',
          family: ModelFamily.tts,
          label: 'Voice',
          why: 'Speaks the replies aloud.',
          artifacts: TtsModelCatalog.all,
          bytes: TtsModelCatalog.totalBytes,
        ),
        ResourceItem(
          id: 'stt',
          family: ModelFamily.stt,
          label: 'Dictation',
          why: 'Turns what you say into text.',
          artifacts: SttModelCatalog.all,
          bytes: SttModelCatalog.totalBytes,
        ),
      ];

  /// Size of every REQUIRED resource, present or not.
  ///
  /// This is a hardware figure — it is what the machine has to be able to hold —
  /// and it is deliberately independent of what is already downloaded. For "how
  /// much will be fetched", use [pendingBytes]. Conflating the two is how a
  /// button ends up promising a 5 GB download on a machine that already has it.
  int get totalBytes =>
      items().where((i) => i.required).fold(0, (s, i) => s + i.bytes);

  /// Bytes that will actually be transferred. Zero on a provisioned machine.
  int get pendingBytes => pending.fold(0, (s, i) => s + i.bytes);

  List<ResourceItem> get pending =>
      items().where((i) => i.required && !i.isPresent(paths)).toList();

  List<ResourceItem> get pendingOptional =>
      items().where((i) => !i.required && !i.isPresent(paths)).toList();
}

/// Whether this machine can actually do the download, decided BEFORE the click.
///
/// **Nobody in the surveyed set does this.** Ollama treats `ENOSPC` as fatal
/// mid-write; LM Studio shows a size before you click but never checks free
/// space. With a 4.87 GB default that means the most common real failure is a
/// download that runs for an hour and dies at 99%.
///
/// RAM is checked too, because a model that does not fit is a model that starts
/// and then gets OOM-killed, which reads as "the app is broken" rather than "this
/// machine is too small".
class ResourcePreflight {
  const ResourcePreflight({
    required this.needBytes,
    required this.freeBytes,
    required this.ramRequiredBytes,
    required this.ramTotalBytes,
  });

  final int needBytes;
  final int freeBytes;

  /// Working set the chat model needs, roughly its file size.
  final int ramRequiredBytes;
  final int ramTotalBytes;

  /// Headroom multiplier. A download that exactly fills the disk leaves no room
  /// for the rename, the temp file, or the user's own files.
  static const double _headroom = 1.15;

  /// `freeBytes == 0` means **unknown**, not "full".
  ///
  /// The first version compared unconditionally, so on any machine where the
  /// measurement failed — Windows, macOS, a container, a `df` that is not where
  /// it was expected — the preflight refused every download. A check that blocks
  /// the app when it cannot see is worse than no check: the user is told their
  /// disk is full when nothing is known about their disk.
  bool get hasDisk => freeBytes == 0 || freeBytes >= (needBytes * _headroom).ceil();

  bool get hasRam => ramRequiredBytes == 0 || ramTotalBytes == 0 ||
      ramTotalBytes >= ramRequiredBytes;

  bool get ok => hasDisk && hasRam;

  /// What is wrong, phrased so it can be acted on. Empty when [ok].
  List<String> get problems => [
        if (!hasDisk)
          'Not enough disk space. Needs '
              '${formatBytes((needBytes * _headroom).ceil())} '
              '(including ${_percent(headroom: true)} headroom), '
              'has ${formatBytes(freeBytes)}.',
        if (!hasRam)
          'Not enough memory for the chat model. Needs about '
              '${formatBytes(ramRequiredBytes)}, has ${formatBytes(ramTotalBytes)}.',
      ];

  String _percent({required bool headroom}) => headroom ? '15%' : '0%';

  /// Measures the machine.
  static ResourcePreflight measure({
    required int needBytes,
    required int ramRequiredBytes,
  }) {
    return ResourcePreflight(
      needBytes: needBytes,
      freeBytes: _freeDisk(),
      ramRequiredBytes: ramRequiredBytes,
      ramTotalBytes: _totalRam(),
    );
  }

  /// Free bytes on the volume holding the app's data directory.
  ///
  /// **Via `df -k`, not `/proc/self/mounts`.** The first version parsed
  /// `/proc/self/mounts` field 3, which is the mount *options* string
  /// (`rw,noatime,compress=zstd:1,…`) — free space is not in that file at all.
  /// It therefore always returned 0, which combined with the unconditional
  /// comparison above meant **the preflight refused every download on every
  /// machine**. A test caught it by asserting the measurement is non-zero; that
  /// assertion is now in the suite for exactly this reason.
  ///
  /// `df -k` is used because GNU and BSD agree on both the `-k` flag and the
  /// layout: the fourth column of the last line is available blocks in
  /// kibibytes. Returns 0 when it cannot be determined, which [hasDisk] treats
  /// as unknown.
  static int _freeDisk() {
    // `df` exists on Linux and macOS. On Windows it may come from Git Bash /
    // MSYS and report a misleading number (or none at all). Treating "I cannot
    // see" as "full" is the bug that disabled every download on Windows: a
    // machine with 5 GB free was told it had no space because `df` reported
    // the wrong filesystem.
    if (Platform.isWindows) return 0;
    try {
      final r = Process.runSync('df', ['-k', _dataProbeDir()]);
      if (r.exitCode != 0) return 0;
      final lines = (r.stdout as String)
          .trim()
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();
      if (lines.length < 2) return 0;
      final cols = lines.last.trim().split(RegExp(r'\s+'));
      if (cols.length < 4) return 0;
      final blocks = int.tryParse(cols[3]);
      if (blocks == null || blocks <= 0) return 0;
      return blocks * 1024;
    } catch (_) {
      return 0;
    }
  }

  /// The directory to measure: where the models will actually be written.
  ///
  /// The home directory is the practical stand-in — on Windows models go to
  /// `%LOCALAPPDATA%` and on Linux under a Flatpak to `~/.var/app/$ID`, both of
  /// which are under `$HOME`. A temporary directory would be measured by mistake
  /// and could report a small tmpfs as the available space.
  static String _dataProbeDir() {
    final h = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'];
    return (h != null && h.isNotEmpty) ? h : '.';
  }

  static int _totalRam() {
    try {
      final info = File('/proc/meminfo');
      if (Platform.isLinux && info.existsSync()) {
        for (final line in info.readAsLinesSync()) {
          if (line.startsWith('MemTotal:')) {
            final kb = int.tryParse(
                line.split(RegExp(r'\s+')).firstWhere((e) => int.tryParse(e) != null));
            if (kb != null) return kb * 1024;
          }
        }
      }
    } catch (_) {}
    return 0;
  }
}
