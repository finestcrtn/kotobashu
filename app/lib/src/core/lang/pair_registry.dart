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

  /// The prompts a pack has not had written yet.
  ///
  /// A file counts as missing when it is ABSENT, EMPTY, or still the skeleton
  /// `TODO` stub. Presence alone would say a freshly created pack is finished,
  /// which it emphatically is not — the stub exists precisely so the user can
  /// see what to write.
  ///
  /// Always empty for a SHIPPED pack. Its prompts are Dart consts, so a stale
  /// folder file is a cache miss that gets re-seeded, not a broken pack.
  Future<List<String>> _missingFor(String dir, LanguagePack pack) async {
    if (pack.shipped) return const [];
    final missing = <String>[];
    for (final role in ['master', 'suggest', 'translate', 'correct']) {
      final file = LanguagePack.promptFileOf[role]!;
      if (await _isWritten('$dir/$file')) continue;
      missing.add(file);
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

  /// Creates the folder for a new pack: every file present but marked `TODO`,
  /// plus a `meta.json` with `ready: false`.
  ///
  /// Every file PRESENT and marked TODO, rather than an empty folder, is the
  /// plan's design and it is the better one: the user gets a skeleton that names
  /// what each file is FOR, so they are not staring at a blank folder wondering
  /// what `suggest.md` wants, and the list of what is still unfinished is
  /// derivable from the files themselves rather than from absence.
  ///
  /// What is deliberately NOT done is copying the `eng-jp` prompts in. That is
  /// the obvious shortcut and it produces a pack that is installed, complete by
  /// every check, and behaving as Japanese — the worst outcome in this whole
  /// phase, because nothing anywhere reports a problem.
  ///
  /// Returns the created pack, or null when the pair is not one the app can run.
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

    // Never overwrite a file the user has already written: creating a second
    // pair is how people come back to a half-finished one, and silently
    // resetting it would be the single most annoying thing this feature could
    // do. `createCustom` is called on "Add a custom pair…", which a user may
    // well press twice.
    for (final e in skeletonFiles(pack).entries) {
      final f = File(p.join(dir.path, e.key));
      if (await f.exists()) continue;
      await f.writeAsString(e.value);
    }
    final meta = File(p.join(dir.path, PackMeta.metaFileName));
    if (!await meta.exists()) {
      await meta.writeAsString('{\n  "ready": false\n}\n');
    }
    DebugLog.log('LANGPACK', 'created skeleton pack at ${dir.path}');
    return pack;
  }

  /// The sentinel that marks a file as unwritten.
  ///
  /// Deliberately a WHOLE LINE and deliberately verbose. A bare "TODO" cannot be
  /// told apart from a user's own note, and the whole job of this marker is to
  /// stop "not written yet" being sent to the model as a system prompt — so it
  /// has to be something a user replacing the file will certainly delete, and
  /// something a user writing a real prompt will certainly not type.
  static const String todoSentinel =
      'TODO: this file has not been written yet.';

  /// The skeleton a new pack starts from, keyed by filename.
  ///
  /// Each file states what it is FOR, so the folder is self-describing: someone
  /// who opens it months later, or shares it with someone else, can tell what is
  /// still unwritten without consulting the app.
  static Map<String, String> skeletonFiles(LanguagePack pack) {
    String stub(String what) => '$todoSentinel\n'
        '\n'
        'The app falls back to the built-in English -> Japanese text for this\n'
        'file until this marker is gone, so anything written above it is\n'
        'ignored. Replace the whole file.\n'
        '\n'
        'What goes here:\n'
        '$what\n';
    return {
      'master.md': stub(
          '\n'
          '  The system prompt: who the character is, the reply format, and\n'
          '  every rule about the language. This file matters more than the\n'
          '  other three -- without it the model is nobody in particular, and\n'
          '  no reply will have a shape.'),
      'suggest.md': stub(
          '\n'
          '  Used only for the suggested-replies chips. Never sent in a normal\n'
          '  reply, so it matters much less than master.md.'),
      'translate.md': stub(
          '\n'
          '  Used only for the translate button on a bubble. Must contain {msg},\n'
          '  which is replaced by the message being translated.'),
      'correct.md': stub(
          '\n'
          '  The proofreader behind the correction tick. Explains EVERY mistake,\n'
          '  adds no transliteration, and never "corrects" punctuation. Must\n'
          '  contain {msg}.'),
      'levels.json': stub(
          '\n'
          '  JSON: {"levels":[{"level":1,"name":"...","text":"..."}, ...]}. The\n'
          '  text is injected wherever {level} appears in master.md, so without\n'
          '  this file no level is ever applied.'),
      'topics.jsonl': stub('\n  One JSON topic per line, for the topic pool.'),
      'scenarios.jsonl': stub(
          '\n  One JSON scenario per line, for roleplay.'),
    };
  }

  /// Whether [content] is still an unwritten skeleton file.
  ///
  /// Sentinel-based, and that is the whole design. An earlier version tried to
  /// tell by "does this look like a stub" and got it wrong in both directions:
  /// it read the stub's own explanation as user writing, and it would have
  /// flagged a finished prompt that happened to mention TODO in a comment.
  ///
  /// One consequence worth stating: a user who APPENDS real text below the
  /// marker still has a stub, and the app keeps falling back for that file.
  /// That is the safe direction -- half a system prompt is not a system prompt.
  static bool isSkeleton(String content) => content.contains(todoSentinel);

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
