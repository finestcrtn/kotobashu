import 'dart:io';

import 'package:path/path.dart' as p;

import '../debug/debug_log.dart';
import '../stt/language_pair.dart';
import 'language_pack.dart';
import 'pack_store.dart';

/// One pair the app could run, and whether it is actually runnable.
class AvailablePair {
  const AvailablePair({
    required this.pack,
    required this.dir,
    required this.missing,
    required this.shipped,
  });

  final LanguagePack pack;

  /// The pack folder. Always present: a pack is only listed once it has one.
  final String dir;

  /// Required files that are missing, empty, or unreadable.
  ///
  /// The four PROMPTS are required and nothing else is. A pack without
  /// `master.md` has no system prompt, and the app would then answer in
  /// whatever the model defaults to -- not an error, just a companion who
  /// ignores the entire personality and format that 15 000 characters of QC'd
  /// prose exist to establish. `levels.json` is optional because a missing level
  /// costs one sentence of context; the prompts cost the whole behaviour.
  final List<String> missing;

  /// True for a pack the app ships, false for one found in the references
  /// folder.
  final bool shipped;

  /// Whether every required file has been written.
  ///
  /// NOT "may be selected" — an unfinished pack IS selectable, because the app
  /// falls back to the shipped pack per file and therefore still produces a
  /// working conversation, which is the point of the skeleton. What the flag
  /// drives is the WARNING, and the confirmation before switching.
  bool get isComplete => missing.isEmpty;

  /// What the row shows under the title, and what the confirmation names.
  String get blockedReason =>
      isComplete ? '' : 'Still TODO: ${missing.join(', ')}';

  String get id => pack.id;
  String get title => pack.title;
  String get target => pack.target;
  String get native => pack.native;
}

/// Finds the language pairs this install can run.
class PairRegistry {
  PairRegistry(this.refsDir);

  final String refsDir;

  static PackStore _store(String refsDir) => PackStore(refsDir);

  /// Every pair offered by the picker: the shipped ones, plus any folder under
  /// `references/` that looks like a pack.
  ///
  /// A folder counts as a pack when its name is `<target>-<native>` with both
  /// halves codes the app knows. That rules out an unrelated directory someone
  /// left there, and it is why a pack's id is derived from its folder name
  /// rather than stored in a file that could disagree with it.
  Future<List<AvailablePair>> discover() async {
    final out = <AvailablePair>[];

    for (final pack in LanguagePack.all) {
      final dir = _store(refsDir).dirFor(pack.id);
      out.add(AvailablePair(
        pack: pack,
        dir: dir,
        // A shipped pack always has its content in Dart, so nothing is missing
        // even before its folder has been written.
        missing: await _missingFor(dir, pack),
        shipped: true,
      ));
    }

    final root = Directory(refsDir);
    if (await root.exists()) {
      final seen = out.map((a) => a.id).toSet();
      for (final e in root.listSync()) {
        if (e is! Directory) continue;
        final name = p.basename(e.path);
        if (seen.contains(name)) continue;
        final codes = _parseId(name);
        if (codes == null) continue;
        final pack = LanguagePack.discovered(
          target: codes.$1,
          native: codes.$2,
        );
        out.add(AvailablePair(
          pack: pack,
          dir: e.path,
          missing: await _missingFor(e.path, pack),
          shipped: false,
        ));
        seen.add(name);
      }
    }

    DebugLog.log('LANGPACK', 'discovered ${out.length} pair(s): '
        '${out.map((a) => a.id).join(", ")}');
    return out;
  }

  /// The files a pack has not had written yet.
  ///
  /// Reads the SAME list that decides what is seeded and what gets a placeholder,
  /// so the three cannot disagree. They did, once: the seeding list grew to
  /// eleven files when the roleplay and tool prompts moved in, and this one kept
  /// checking only the four prompts — so a freshly created custom pair was
  /// reported COMPLETE with no roleplay.json, no tool-prompts.json, no
  /// user-voice.json and no checks.json, and selecting it silently ran all four
  /// in English. The user found this by creating a pair and noticing the
  /// placeholders were missing; the completeness gate had the same hole and
  /// nobody could see it, because a pack that is wrongly "complete" looks
  /// exactly like one that is finished.
  ///
  /// A shipped pack is never blocked: its content is in Dart and the folder is a
  /// cache, so a stale file there is a cache miss, not a broken pack.
  Future<List<String>> _missingFor(String dir, LanguagePack pack) async {
    if (pack.shipped) return const [];
    final missing = <String>[];
    for (final f in LanguagePack.files) {
      if (!f.required) continue;
      if (await _isWritten('$dir/${f.name}')) continue;
      missing.add(f.name);
    }
    return missing;
  }

  /// Whether [path] holds something the user actually wrote.
  ///
  /// Empty counts as unwritten. The skeleton predicate alone would say an empty
  /// file is fine, because it has no sentinel in it — which is exactly backwards:
  /// a pack is finished when its files have content, and `isSkeleton` is only
  /// there to catch the one case where a file HAS content and is still a stub.
  Future<bool> _isWritten(String path) async {
    try {
      final f = File(path);
      if (!await f.exists()) return false;
      final s = await f.readAsString();
      if (s.trim().isEmpty) return false;
      return !isSkeleton(s);
    } catch (e) {
      DebugLog.log('LANGPACK', 'could not read $path: $e');
      return false;
    }
  }

  /// Splits `<target>-<native>`, or null when the name is not a pair this app
  /// knows how to run.
  static (String, String)? _parseId(String name) {
    final i = name.indexOf('-');
    if (i <= 0 || i == name.length - 1) return null;
    final t = name.substring(0, i).toLowerCase();
    final n = name.substring(i + 1).toLowerCase();
    if (!LanguagePair.supportedLanguages.contains(t)) return null;
    if (!LanguagePair.supportedLanguages.contains(n)) return null;
    if (t == n) return null; // nothing to learn from yourself
    return (t, n);
  }

  /// The languages a new custom pack may use, given what is already installed.
  ///
  /// Ordered as the app's own list, not alphabetically, so the shipped pair
  /// appears where the user expects it. The second axis (native) is not
  /// filtered: a ru→en pack and an en→ru pack are both legitimate, and
  /// restricting the native language would be restricting the user's own.
  static List<String> candidateTargets({Set<String> used = const {}}) =>
      LanguagePair.supportedLanguages
          .where((c) => !used.contains(c))
          .toList(growable: false);

  static List<String> candidateNatives() =>
      LanguagePair.supportedLanguages.toList(growable: false);

  /// Creates the folder for a new pack: a TODO placeholder for EVERY file the
  /// pack owns, plus `meta.json` with `ready: false`.
  ///
  /// Derived from [LanguagePack.files] rather than listing the names here, so a
  /// new pack gets a placeholder for any file added to a pack later. The user
  /// reported this working but with the roleplay and tool-prompt placeholders
  /// missing — the seeding list had grown and this one had not.
  ///
  /// The folder is created with placeholders rather than empty, and deliberately
  /// WITHOUT the shipped Japanese prompts: copying those in produces a pack that
  /// is installed, complete by every check, and behaves as Japanese.
  ///
  /// Never overwrites an existing file: "Add a custom pair…" is a button a user
  /// may press twice, and a pack is somewhere they come back to.
  Future<LanguagePack?> createCustom({
    required String target,
    required String native,
  }) async {
    if (_parseId('$target-$native') == null) {
      DebugLog.log('LANGPACK', 'refusing to create $target-$native: not a pair');
      return null;
    }
    final pack = LanguagePack.discovered(target: target, native: native);
    final dir = Directory(_store(refsDir).dirFor(pack.id));
    await dir.create(recursive: true);

    var written = 0;
    for (final f in LanguagePack.files) {
      final file = File(p.join(dir.path, f.name));
      if (await file.exists()) continue;
      await file.writeAsString(f.placeholder);
      written++;
    }
    final meta = File(p.join(dir.path, PackMeta.metaFileName));
    if (!await meta.exists()) {
      await meta.writeAsString('{\n  "ready": false\n}\n');
    }
    DebugLog.log('LANGPACK',
        'created pack ${pack.id} with $written/${LanguagePack.files.length} '
        'placeholders in ${dir.path}');
    return pack;
  }

  /// Whether [content] is still an unwritten placeholder.
  ///
  /// Sentinel-based, and that is the whole design. An earlier version tried to
  /// tell by "does this look like a stub" and got it wrong in both directions: it
  /// read the stub's own explanation as user writing, and it would have flagged a
  /// finished prompt that mentioned TODO in a comment.
  ///
  /// One consequence worth stating: a user who APPENDS real text below the
  /// marker still has a stub, and the app keeps falling back for that file. That
  /// is the safe direction -- half a system prompt is not a system prompt.
  static bool isSkeleton(String content) =>
      content.contains(PackFile.todoSentinel);

  /// Validates a pack id for storage in config.json.
  ///
  /// Order matters here, and getting it wrong is what booting the real app
  /// caught. A config written before the pair setting existed has no pair in it
  /// at all, so the default is derived as `ja-en` — which is a valid PAIR id but
  /// NOT a valid PACK id, because the shipped pack is `eng-jp`. Resolving it
  /// straight to a discovered pack made the app create an empty
  /// `references/ja-en/`, seed nothing into it, and fall back for all four
  /// prompts. It ran, it sounded right, and it was loading a different pack from
  /// the one the user was on.
  ///
  /// So: a shipped pack always wins for its own pair, whatever spelling of the
  /// id arrives, and only a pair with no shipped pack becomes a discovered one.
  /// An unknown or malformed id falls back entirely, because config is read
  /// before anything else and a pack id naming nothing leaves no prompts at all.
  static LanguagePack resolve(String? id) {
    if (id == null || id.isEmpty) return LanguagePack.fallback;
    final byId = LanguagePack.byId(id);
    if (byId != null) return byId;
    final codes = _parseId(id);
    if (codes == null) {
      DebugLog.log('LANGPACK', 'unknown pack id "$id" — using the shipped one');
      return LanguagePack.fallback;
    }
    final shipped = LanguagePack.shippedFor(codes.$1, codes.$2);
    if (shipped != null) {
      DebugLog.log('LANGPACK', '"$id" is a pair id, not a pack id — using the '
          'shipped pack ${shipped.id}');
      return shipped;
    }
    return LanguagePack.discovered(target: codes.$1, native: codes.$2);
  }
}
