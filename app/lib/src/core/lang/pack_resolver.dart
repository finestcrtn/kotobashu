import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../brain/prompts/level_prompt.dart';
import '../debug/debug_log.dart';
import 'language_pack.dart';
import 'pack_store.dart';

/// The one place the app asks "which language pack, and where is it on disk?".
///
/// Everything language-specific that is READ goes through here: the four
/// prompts, the level rules, the topic and scenario seeds. Nothing else in the
/// app should open a file under `references/<pair>/`, because a second call site
/// is how the routing quietly stops being complete — the same mistake the
/// double-clean in Phase 19b made, where two call sites each did the same
/// transformation and the second undid the first.
///
/// A resolver is valid before the folder exists (boot order) and after it fails
/// to be created, and in both cases every read falls back to the pack's shipped
/// text, so the app always starts.
class PackResolver {
  PackResolver(this.refsDir, {LanguagePack? pack})
      : _pack = pack ?? LanguagePack.fallback;

  final String refsDir;
  LanguagePack _pack;
  String? _dir;

  /// The active pack. Switching it before [attach] takes effect on the next read,
  /// which is what Stage 6b needs.
  LanguagePack get pack => _pack;

  /// The pack's folder, or null before [attach] or when it does not exist.
  String? get dir => _dir;

  /// Whether the pack has a folder on disk. A code with no folder is not a
  /// usable pair, which is what the picker filters on.
  bool get isInstalled => _dir != null;

  /// Creates the folder if needed, syncs every seeded file, and records the
  /// directory every later read goes through.
  Future<void> attach({required String? levelSeed}) async {
    final store = PackStore(refsDir);
    final results = await store.ensure(_pack, levelSeed: levelSeed);
    for (final r in results) {
      if (r.outcome != SyncOutcome.unchanged) {
        DebugLog.log('LANGPACK',
            '${_pack.id}/${r.file} ${r.outcome.name}${r.detail.isEmpty ? '' : ' (${r.detail})'}');
      }
    }
    _dir = store.existingDir(_pack.id);
    DebugLog.log('LANGPACK',
        'active pack=${_pack.id} from=${_dir ?? "shipped-only"}');
  }

  /// Points this resolver at [pack] without touching the disk. Used by the
  /// picker, which calls [attach] once the user has chosen.
  void select(LanguagePack pack) {
    if (identical(pack, _pack)) return;
    _pack = pack;
    _dir = null;
  }

  /// The pack folder for [packId], or null when it does not exist.
  String? dirFor(String packId) => PackStore(refsDir).existingDir(packId);

  /// Reads a prompt by ROLE ('master', 'suggest', 'translate', 'correct'), not
  /// by filename. The brain and the UI speak in roles; only the disk knows about
  /// `.md`.
  Future<String> prompt(String role) async {
    final file = LanguagePack.promptFileOf[role];
    if (file == null) {
      DebugLog.log('LANGPACK', 'unknown prompt role "$role"');
      return _pack.shippedPrompt(role);
    }
    return PackStore(refsDir)
        .readOrSeed(_pack.id, file, () => _pack.shippedPrompt(role));
  }

  /// The level rules for this pack, or an empty list when neither the folder nor
  /// the shipped seed could supply a parseable file.
  ///
  /// An empty list is a loud state, not a quiet one: the caller logs it, because
  /// "no level in the prompt" is otherwise indistinguishable from "the level
  /// wording does not matter much".
  Future<List<LevelInfo>> levels() async {
    final dir = _dir;
    if (dir != null) {
      try {
        final f = File(p.join(dir, 'levels.json'));
        if (await f.exists()) {
          final raw = await f.readAsString();
          if (raw.trim().isNotEmpty) {
            final levels = parseLevels(raw);
            DebugLog.log('LEVEL',
                'loaded ${levels.length} from pack: ${levels.join(", ")}');
            return levels;
          }
        }
      } catch (e) {
        DebugLog.log('LEVEL', 'pack levels.json unusable ($e) — trying seed');
      }
    }
    // The bundle holds the seed for a fresh install, and is the fallback when
    // the file is missing or unparseable. Read by the caller, which owns the
    // asset bundle; the resolver only ever deals with files.
    return const [];
  }

  /// The directory topic and scenario seeds are loaded from.
  ///
  /// Falls back to the references root when the pack has no folder, so a
  /// half-installed pack still finds a pre-Phase-21 `topics.jsonl`.
  String get contentDir => _dir ?? refsDir;

  /// JSON for a pack-owned data file, falling back to [seed] as JSON text.
  Future<Map<String, dynamic>> jsonFile(
    String file,
    String Function() seed,
  ) async {
    final raw = await PackStore(refsDir).readOrSeed(_pack.id, file, seed);
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map
          ? decoded.cast<String, dynamic>()
          : <String, dynamic>{'_value': decoded};
    } catch (e) {
      DebugLog.log('LANGPACK', '$file is not valid JSON ($e) — using empty');
      return const {};
    }
  }
}

extension on LanguagePack {
  /// The shipped text for a prompt role, for the per-file fallback.
  String shippedPrompt(String role) => switch (role) {
        'master' => masterPrompt,
        'suggest' => suggestPrompt,
        'translate' => translatePrompt,
        'correct' => correctPrompt,
        _ => '',
      };
}
