import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../debug/debug_log.dart';
import 'language_pack.dart';

/// What happened to one file during a sync. Reported rather than logged inline so
/// the caller decides how loudly to complain.
enum SyncOutcome {
  /// Written from the pack because the file did not exist.
  created,

  /// Rewritten from the pack because the file matched the previous shipped text
  /// and the pack's text changed in this build.
  updated,

  /// Left alone because it differs from the shipped text — the user edited it.
  keptUserEdit,

  /// Left alone because it is byte-identical to what is already there.
  unchanged,

  /// Could not be read or written; the previous content was kept.
  failed,
}

/// One file's sync, with the reason in words.
class SyncResult {
  const SyncResult(this.file, this.outcome, {this.detail = ''});

  final String file;
  final SyncOutcome outcome;
  final String detail;

  @override
  String toString() =>
      '$file: ${outcome.name}${detail.isEmpty ? '' : ' ($detail)'}';
}

/// Per-file bookkeeping for one pack folder.
///
/// ## Why this file exists at all
///
/// The app used to keep ONE hash of all four shipped prompts in `config.json`.
/// When the Dart consts changed, it rewrote all four files from those consts —
/// which silently **discarded every hand edit**. That was the intended
/// behaviour then ("a rebuild restores the perfect shipped prompts"), and it is
/// actively harmful now: a language pack is a folder the user is meant to edit
/// and adapt, so a rebuild wiping it would destroy the adaptation.
///
/// So the unit is the FILE, not the build, and the rule is:
///
///   * a file whose content matches the shipped text follows the build
///   * a file whose content does NOT match is the user's, and is never touched
///   * a file that is missing, or that matches neither hash, is restored
///
/// `shipped` is the hash of the pack text at seed time. `current` is the hash of
/// the file as last seen. A user edit moves `current` away from `shipped` and
/// nothing then ever overwrites the file — not by the next build, not by a
/// prompt change, not by a language switch. Restoring it is an explicit act.
class PackMeta {
  PackMeta(this.path);

  /// `<packDir>/meta.json`.
  final String path;

  /// file -> {'shipped': hash, 'current': hash}
  final Map<String, Map<String, String>> _files = {};

  static String hashOf(String content) {
    // FNV-1a over UTF-16 units, matching the existing `shippedPromptsHash`
    // scheme. Deliberately NOT Dart's String.hashCode, which is not stable
    // across runs and must never be used for persisted revision tracking.
    var h = BigInt.parse('cbf29ce484222325', radix: 16);
    final prime = BigInt.parse('100000001b3', radix: 16);
    final mask = BigInt.parse('ffffffffffffffff', radix: 16);
    for (final c in content.codeUnits) {
      h = ((h ^ BigInt.from(c)) * prime) & mask;
    }
    return h.toRadixString(16).padLeft(16, '0');
  }

  /// Reads meta.json. A missing or unparseable file is not an error: it means
  /// "nothing is known yet", and every file then re-establishes its baseline.
  Future<void> load() async {
    _files.clear();
    final f = File(path);
    if (!await f.exists()) return;
    try {
      final raw = jsonDecode(await f.readAsString());
      if (raw is! Map) return;
      for (final entry in raw.entries) {
        if (entry.key is String && entry.value is Map) {
          final v = entry.value as Map;
          final shipped = v['shipped'];
          final current = v['current'];
          if (shipped is String && current is String) {
            _files[entry.key as String] = {
              'shipped': shipped,
              'current': current,
            };
          }
        }
      }
    } catch (e) {
      DebugLog.log('LANGPACK', 'meta.json unreadable ($e) — re-establishing');
      _files.clear();
    }
  }

  Future<void> save() async {
    final f = File(path);
    await f.parent.create(recursive: true);
    await f.writeAsString(
        const JsonEncoder.withIndent('  ').convert(_files));
  }

  String? _shipped(String file) => _files[file]?['shipped'];
  String? _current(String file) => _files[file]?['current'];

  void _record(String file, String shipped, String current) {
    _files[file] = {'shipped': shipped, 'current': current};
  }

  /// Decides what to do with [file] given the pack's [seed] and what is
  /// currently on disk, and returns the action WITHOUT touching the disk.
  ///
  /// Split from [sync] so the rule can be tested directly — this is the logic
  /// that decides whether a user's adapted prompt survives, and it is exactly
  /// the kind of thing that gets "simplified" into a bug later.
  SyncOutcome decide({
    required String file,
    required String seed,
    required bool existsOnDisk,
    required String? diskHash,
    Set<String>? foreignSeedHashes,
  }) {
    final shippedHash = _shipped(file);
    final currentHash = _current(file);

    if (!existsOnDisk) return SyncOutcome.created;

    // A file that is byte-identical to ANOTHER pack's shipped seed is not a user
    // edit — it is another pack's seed that landed in the wrong folder, and it is
    // replaced. This is checked BEFORE either branch that can report
    // `keptUserEdit`, because which branch applies depends on whether a baseline
    // happens to exist, and the answer must not depend on that.
    //
    // The exception exists because the APP can write into a pack folder: when
    // `loadTopics` found no topics.jsonl in a freshly activated `ru-en`, it
    // seeded the module-level JAPANESE constant there. The userOwned rule then
    // correctly protected that file forever, and a Russian learner was served 45
    // Japanese questions with no way to recover short of deleting it by hand.
    //
    // Anything that is not an exact match is still the user's, untouched.
    if (foreignSeedHashes != null && foreignSeedHashes.contains(diskHash)) {
      DebugLog.log('LANGPACK',
          '$file was another pair\'s shipped seed — replacing it');
      return SyncOutcome.updated;
    }

    // No baseline yet. Either this is a migration (a file the user already has,
    // at the top level or from an older layout) or a folder someone copied.
    if (shippedHash == null || currentHash == null) {
      // Adopt the file as the baseline — but only treat it as the user's when it
      // actually DIFFERS from the pack's text. Calling every migrated file a user
      // edit would make it permanently user-owned, and then no future prompt
      // improvement could ever reach anyone who upgraded.
      //
      // This is not hypothetical: the live references dir was last written by
      // the old hash mechanism, so its files are byte-identical to the consts
      // and every one of them reported `keptUserEdit (differs from shipped)`.
      return diskHash == hashOf(seed)
          ? SyncOutcome.unchanged
          : SyncOutcome.keptUserEdit;
    }
    if (diskHash == currentHash) {
      // Unchanged since we last saw it. Does the pack ship different text now?
      return shippedHash == hashOf(seed)
          ? SyncOutcome.unchanged
          : SyncOutcome.updated;
    }
    // The file changed since we last saw it. The user edited it; never touch it.
    return SyncOutcome.keptUserEdit;
  }

  /// Applies [seed] to [file] according to [decide], and updates the bookkeeping.
  Future<SyncResult> sync(String file, String seed,
      {Set<String>? foreignSeedHashes}) async {
    final f = File(path.replaceFirst(metaFileName, file));
    var exists = false;
    String? diskHash;
    String disk = '';
    try {
      if (await f.exists()) {
        disk = await f.readAsString();
        exists = true;
        diskHash = hashOf(disk);
      }
    } catch (e) {
      return SyncResult(file, SyncOutcome.failed, detail: '$e');
    }

    final outcome = decide(
      file: file,
      seed: seed,
      existsOnDisk: exists,
      diskHash: diskHash,
      foreignSeedHashes: foreignSeedHashes,
    );

    try {
      switch (outcome) {
        case SyncOutcome.created:
        case SyncOutcome.updated:
          await f.writeAsString(seed);
          _record(file, hashOf(seed), hashOf(seed));
          return SyncResult(file, outcome);
        case SyncOutcome.unchanged:
          // Baseline is already right; record it in case meta was lost.
          _record(file, hashOf(seed), diskHash!);
          return SyncResult(file, outcome);
        case SyncOutcome.keptUserEdit:
          // The file stays; the baseline is the pack's text and the current
          // hash is the file's, so the difference stays visible and the file is
          // never rewritten again.
          if (exists) _record(file, hashOf(seed), diskHash!);
          return SyncResult(file, outcome,
              detail: exists ? 'differs from shipped text' : 'absent');
        case SyncOutcome.failed:
          return SyncResult(file, outcome);
      }
    } catch (e) {
      return SyncResult(file, SyncOutcome.failed, detail: '$e');
    }
  }

  /// The basename of the meta file, so [sync] can build a sibling path without
  /// this class knowing the pack directory.
  static const String metaFileName = 'meta.json';
}

/// Creates and maintains `<refsDir>/<packId>/`.
///
/// The pack folder is the unit of everything from Stage 3 on: prompts, levels,
/// topics and scenarios are all read from it, so switching language means
/// reading a different folder rather than behaving differently in code.
class PackStore {
  PackStore(this.refsDir);

  final String refsDir;

  String dirFor(String packId) => p.join(refsDir, packId);

  bool folderExists(String packId) => Directory(dirFor(packId)).existsSync();

  /// Creates the folder if needed and syncs every file the pack seeds.
  ///
  /// [levelSeed] is the content for `levels.json`. It is passed in rather than
  /// read from the bundle here, because by Stage 3 that file is a user-editable
  /// file in the folder and the asset is only the seed for a fresh install.
  Future<List<SyncResult>> ensure(
    LanguagePack pack, {
    required String? levelSeed,
    Future<String?> Function(String file)? seedFromBundle,
    Set<String> otherPackSeedHashes = const {},
  }) async {
    final dir = Directory(dirFor(pack.id));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
      DebugLog.log('LANGPACK', 'created folder ${dir.path} for ${pack.id}');
    }

    final meta = PackMeta(p.join(dir.path, PackMeta.metaFileName));
    await meta.load();

    final results = <SyncResult>[];
    for (final name in LanguagePack.fileOrder) {
      var seed = name == 'levels.json' ? levelSeed : pack.seedFor(name);
      // A pack whose content ships as BUNDLED FILES rather than Dart consts
      // (see `LanguagePack.assetsDir`) is seeded from the bundle. One copy of
      // the text, not two: duplicating 16 KB of prompts into a Dart const as
      // well would guarantee they drift, and the folder copy is what the user
      // edits, so the Dart copy would only ever be a stale fallback.
      if (seed == null && seedFromBundle != null) {
        seed = await seedFromBundle(name);
      }
      if (seed == null) {
        DebugLog.log('LANGPACK', 'no seed for $name in ${pack.id} — skipped');
        continue;
      }
      results.add(await meta.sync(name, seed,
          foreignSeedHashes: otherPackSeedHashes));
    }
    await meta.save();
    return results;
  }

  /// Reads one file from a pack folder, or null when it is absent or empty.
  ///
  /// Distinct from [readOrSeed] because the five content files added after
  /// stages 1-7 need to distinguish "absent" from "present but stale": the
  /// caller owns the fallback text and the log line, and those differ per file.
  /// A single `readOrSeed` would hide that distinction behind one silent path.
  Future<String?> tryRead(String packId, String file) async {
    try {
      final f = File(p.join(dirFor(packId), file));
      if (!await f.exists()) return null;
      final s = await f.readAsString();
      return s.trim().isEmpty ? null : s;
    } catch (e) {
      DebugLog.log('LANGPACK', '$packId/$file unreadable ($e)');
      return null;
    }
  }

  /// The pack folder for [packId], or null when it does not exist.
  String? existingDir(String packId) =>
      folderExists(packId) ? dirFor(packId) : null;

  /// Reads one file from a pack folder, falling back to [seed] when the folder
  /// or the file is missing — or when the file is still the `TODO` skeleton.
  ///
  /// The skeleton check is what stops a freshly created custom pack from
  /// sending "TODO — this file has not been written yet" to the model as a
  /// system prompt. A skeleton file is PRESENT, so a presence check alone would
  /// happily use it, and the result would be a model that has been told its
  /// entire personality is a placeholder.
  ///
  /// [isSkeleton] is injected rather than imported so this class does not depend
  /// on the registry that also depends on it.
  Future<String> readOrSeed(
    String packId,
    String file,
    String Function() seed, {
    bool Function(String content)? isSkeleton,
  }) async {
    final f = File(p.join(dirFor(packId), file));
    try {
      if (await f.exists()) {
        final s = await f.readAsString();
        if (s.trim().isNotEmpty) {
          if (isSkeleton == null || !isSkeleton(s)) return s;
          DebugLog.log('LANGPACK', '$packId/$file is still a TODO skeleton — '
              'not using it');
        } else {
          DebugLog.log('LANGPACK', '$packId/$file is empty — using shipped');
        }
        return seed();
      }
    } catch (e) {
      DebugLog.log('LANGPACK', '$packId/$file unreadable ($e) — using shipped');
    }
    DebugLog.log('LANGPACK', '$packId/$file missing — FELL BACK to shipped');
    return seed();
  }
}

/// Moves the pre-Phase-21 top-level reference files into `references/eng-jp/`.
///
/// **Runs before seeding, always.** Seed first and the pack writes a fresh
/// `master.md`, then the move overwrites it with the user's old one; move first
/// and the seed fills only what is still missing. Either order loses
/// information, which is why it is written down rather than left to chance.
///
/// Only files that actually exist are moved, and only when the destination does
/// not already exist — so running this twice cannot clobber anything, and a
/// folder that was already populated is left alone.
Future<List<String>> migrateLegacyFiles({
  required String refsDir,
  required String packId,
  required List<String> files,
}) async {
  final moved = <String>[];
  final destDir = Directory(p.join(refsDir, packId));
  for (final name in files) {
    final from = File(p.join(refsDir, name));
    final to = File(p.join(destDir.path, name));
    try {
      if (!await from.exists()) continue;
      if (await to.exists()) continue;
      await destDir.create(recursive: true);
      await from.rename(to.path);
      moved.add(name);
    } catch (e) {
      DebugLog.log('LANGPACK', 'could not move $name: $e');
    }
  }
  if (moved.isNotEmpty) {
    DebugLog.log('LANGPACK', 'migrated ${moved.join(", ")} into $packId/');
  }
  return moved;
}
