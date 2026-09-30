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

  /// Whether this pack may be selected.
  ///
  /// This is checked in the picker BEFORE the row is tappable, not after a
  /// failure. An incomplete pack that can be selected is a pack that will
  /// silently answer in the wrong language, which is the single worst outcome
  /// this whole phase exists to prevent.
  bool get isComplete => missing.isEmpty;

  /// Short reason, for the disabled row.
  String get blockedReason => isComplete
      ? ''
      : 'Needs ${missing.join(', ')}';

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

  /// The prompts a pack needs and does not have.
  ///
  /// Always empty for a SHIPPED pack. Its prompts are Dart consts, so a missing
  /// folder file is a cache miss that gets re-seeded, not a broken pack.
  /// Blocking a shipped pack for a missing file would make the one pair that
  /// always works the one pair that can be unselectable.
  Future<List<String>> _missingFor(String dir, LanguagePack pack) async {
    if (pack.shipped) return const [];
    final missing = <String>[];
    for (final role in ['master', 'suggest', 'translate', 'correct']) {
      final file = LanguagePack.promptFileOf[role]!;
      if (await _hasContent('$dir/$file')) continue;
      missing.add(file);
    }
    return missing;
  }

  /// Non-empty AND, for a shipped pack, matching what it ships. A shipped pack's
  /// folder can be a stale copy, but a shipped pack is never blocked by that:
  /// its content lives in Dart and the folder is only a cache.
  Future<bool> _hasContent(String path) async {
    try {
      final f = File(path);
      if (!await f.exists()) return false;
      return (await f.readAsString()).trim().isNotEmpty;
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

  /// Creates the folder for a new pack and writes a README explaining exactly
  /// what goes in it.
  ///
  /// The folder is created EMPTY on purpose. Seeding a ru→en pack from the
  /// shipped Japanese prompts would produce a Russian pack whose entire
  /// personality is "You are NOT an AI… NEVER add romaji", which is worse than
  /// no pack: it looks installed and behaves as Japanese.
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
    await File(p.join(dir.path, 'README.md')).writeAsString(_readme(pack));
    DebugLog.log('LANGPACK', 'created empty pack folder ${dir.path}');
    return pack;
  }

  /// The instructions written into a new pack folder.
  ///
  /// Says what each file is FOR, not just what to call it. A user who copies
  /// the Japanese pack and edits the target language name has produced a pack
  /// that instructs the model to roleplay a Japanese person, and the file list
  /// alone would not have warned them.
  static String _readme(LanguagePack pack) => '''
# ${pack.title}

A Kotoba language pack. This folder is the whole pair: prompts, level rules,
topics and scenarios. Editing a file here changes what the model does, with no
rebuild.

Put these four files in this folder:

| File | What it is |
| --- | --- |
| \`master.md\` | The system prompt. The character's personality, the reply format, and every rule about the language. This is the file that matters most. |
| \`suggest.md\` | Used only for the suggested-replies chips. |
| \`translate.md\` | Used only for the translate button on a bubble. |
| \`correct.md\` | The proofreader behind the correction tick. |

Optional:

| File | What it is |
| --- | --- |
| \`levels.json\` | One block per level, injected where \`{level}\` appears in \`master.md\`. |
| \`topics.jsonl\` | One JSON topic per line, for the topic pool. |
| \`scenarios.jsonl\` | One JSON scenario per line, for roleplay. |

Until all four prompt files exist and are non-empty, Kotoba will not let you
select this pack — a half-finished pack would answer in the wrong language with
no error anywhere.

**Do not copy the \`eng-jp\` folder and translate the words.** Those prompts
describe a specific character with specific rules, and most of them are rules
about Japanese. Start from scratch, or adapt one rule at a time and test.
''';

  /// Validates a pack id for storage in config.json.
  ///
  /// An unknown or malformed id resolves to the shipped pair rather than being
  /// stored, because config is read before anything else and a pack id that
  /// names nothing would leave the app with no prompts at all.
  static LanguagePack resolve(String? id) {
    if (id == null || id.isEmpty) return LanguagePack.fallback;
    final byId = LanguagePack.byId(id);
    if (byId != null) return byId;
    final codes = _parseId(id);
    if (codes == null) {
      DebugLog.log('LANGPACK', 'unknown pack id "$id" — using the shipped one');
      return LanguagePack.fallback;
    }
    return LanguagePack.discovered(target: codes.$1, native: codes.$2);
  }
}
