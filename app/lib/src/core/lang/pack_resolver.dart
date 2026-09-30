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
  PackResolver(
    this.refsDir, {
    LanguagePack? pack,
    LanguagePack? fallbackPack,
  })  : _pack = pack ?? LanguagePack.fallback,
        _fallback = fallbackPack;

  final String refsDir;
  LanguagePack _pack;
  String? _dir;

  /// Where a file that this pack does not have comes from.
  ///
  /// Null means "no fallback", and every read then returns EMPTY for a missing
  /// file. That is right for a shipped pack: its own shipped text is already the
  /// fallback, and falling back to eng-jp would hand a Russian session the
  /// Japanese prompts.
  ///
  /// A DISCOVERED pack sets this to the shipped pack, per the plan: a
  /// half-written custom pack should still produce a working conversation while
  /// the user fills it in, rather than a blank character. That is a real trade —
  /// an unfinished pack partly answers as Japanese — so every fallback is
  /// LOGGED, `AvailablePair.blockedReason` names the files, and selecting an
  /// unfinished pack asks for confirmation. An empty prompt would be loud but
  /// useless; a Japanese fallback is useful and quiet, which is why it needs the
  /// other two.
  LanguagePack? _fallback;
  bool Function(String content) _isSkeleton = _neverSkeleton;

  /// Default when the caller supplies none: nothing is a skeleton, so a file
  /// that exists is used. Correct for a shipped pack, whose files are never
  /// stubs. A discovered pack's caller must pass the real predicate.
  static bool _neverSkeleton(String _) => false;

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
  Future<void> attach({
    required String? levelSeed,
    Future<String?> Function(String file)? seedFromBundle,
    Set<String> otherPackSeedHashes = const {},
  }) async {
    final store = PackStore(refsDir);
    final results = await store.ensure(
      _pack,
      levelSeed: levelSeed,
      seedFromBundle: seedFromBundle,
      otherPackSeedHashes: otherPackSeedHashes,
    );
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
    _applyFallbackFor(pack);
  }

  /// Re-points the fallback after a [select], because the fallback depends on
  /// whether the NEW pack is shipped. Separate from [select] only so the two
  /// rules are readable side by side.
  void fallbackPackFor(LanguagePack pack) => _applyFallbackFor(pack);

  void _applyFallbackFor(LanguagePack pack) {
    if (pack.shipped) {
      _fallback = null;
      _isSkeleton = _neverSkeleton;
      return;
    }
    // The shipped pack is the fallback for an unwritten file. It is deliberately
    // NOT "whatever was selected before": falling back to the previously active
    // pack would make switching between two unfinished packs produce a session
    // whose prompts belong to a language the user just navigated away from.
    _fallback ??= LanguagePack.fallback;
    // A pack with no skeleton of its own still has to recognise the SHIPPED
    // pack's stubs, because those are what it falls back to — and the shipped
    // pack is seeded from Dart, so its files are never stubs. Keeping the
    // predicate on for an unwritten pack costs nothing and covers a user who
    // copied a skeleton folder in.
  }

  /// Installs the predicate that recognises an unwritten skeleton file.
  ///
  /// Set once at construction by the app, which is the only place that knows
  /// about the registry (which knows about this module). A shipped pack leaves
  /// it off, and every file that exists is used.
  void useSkeletonPredicate(bool Function(String content) predicate) {
    _isSkeleton = predicate;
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
      return _seedFor(role);
    }
    return PackStore(refsDir)
        .readOrSeed(_pack.id, file, () => _seedFor(role), isSkeleton: _isSkeleton);
  }

  /// The text used when the pack folder does not have [role], with the fallback
  /// named in the log.
  ///
  /// The log line is the whole reason this is a method and not an inline `??`:
  /// a pack that is quietly running on another language's prompts is invisible
  /// from the outside, and the one place that can report it is the place that
  /// decided to use it.
  String _seedFor(String role) {
    final own = _pack.shippedPrompt(role);
    if (own.isNotEmpty) return own;
    final fallback = _fallback;
    if (fallback == null) {
      DebugLog.log('LANGPACK',
          '${_pack.id}/$role FELL BACK to nothing — the prompt will be empty. '
          'The pack is not finished.');
      return '';
    }
    DebugLog.log('LANGPACK',
        '${_pack.id}/$role is not written yet — FELL BACK to '
        '${fallback.id}. This reply will use ${fallback.title} rules.');
    return fallback.shippedPrompt(role);
  }

  /// The prompt roles currently falling back to another pack, for the UI.
  /// Reads a seed file for THIS pack from [bundle], or null.
  ///
  /// The only place a bundled pack filename is turned into a read, so the routing
  /// gate has one call site to police instead of one per caller. Naming the file
  /// in `chat_page` or in `PackActivation` would be exactly the second call site
  /// the Stage 5 gate exists to catch — and it caught this one.
  Future<String?> bundleSeed(
    String file,
    Future<String?> Function(String file)? bundle,
  ) async {
    if (bundle == null || _pack.assetsDir == null) return null;
    try {
      final raw = await bundle(file);
      return (raw == null || raw.trim().isEmpty) ? null : raw;
    } catch (e) {
      DebugLog.log('LANGPACK', 'bundled seed $file unreadable ($e)');
      return null;
    }
  }

  /// The prompt roles currently falling back, for the UI.
  ///
  /// Reads the DISK, not the pack's own fields. A discovered pack's fields are
  /// all empty by construction, so asking them would report "all four" forever
  /// and the warning would become noise the user learns to ignore — which is
  /// worse than no warning.
  Future<List<String>> fallingBackRoles() async {
    final fallback = _fallback;
    if (fallback == null) return const [];
    final dir = _dir;
    if (dir == null) return LanguagePack.promptFileOf.keys.toList();
    final out = <String>[];
    for (final entry in LanguagePack.promptFileOf.entries) {
      try {
        final f = File(p.join(dir, entry.value));
        if (!await f.exists()) {
          out.add(entry.key);
          continue;
        }
        final s = await f.readAsString();
        if (s.trim().isEmpty || _isSkeleton(s)) out.add(entry.key);
      } catch (_) {
        out.add(entry.key);
      }
    }
    return out;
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
          if (raw.trim().isNotEmpty && !_isSkeleton(raw)) {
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
    // A discovered pack falls back to the shipped pack's LEVELS, not to the
    // bundled asset directly: `levels.json` lives in the shipped pack's folder,
    // so that is where the working levels are. Same trade as a prompt, same log.
    final fallback = _fallback;
    if (fallback == null) return const [];
    final f = File(p.join(refsDir, fallback.id, 'levels.json'));
    try {
      if (await f.exists()) {
        final raw = await f.readAsString();
        if (raw.trim().isNotEmpty) {
          final levels = parseLevels(raw);
          DebugLog.log('LEVEL', '${_pack.id} has no levels — FELL BACK to '
              '${fallback.id}');
          return levels;
        }
      }
    } catch (e) {
      DebugLog.log('LEVEL', 'fallback levels unreadable ($e)');
    }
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
