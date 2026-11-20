import 'dart:io';

import '../brain/prompts/level_prompt.dart';
import '../debug/debug_log.dart';
import 'language_pack.dart';
import 'pack_checks.dart';
import 'pack_content.dart';
import 'pack_resolver.dart';
import 'pack_store.dart';
import 'pair_registry.dart';

/// The pack file holding the level rules. Named once, and read through
/// [PackResolver.bundleSeed] so no caller constructs the path.
const String kLevelsFile = 'levels.json';

/// Everything a pair switch has to do to the DISK, in one place.
///
/// Extracted from `_applyPack` because the bug this exists to prevent was
/// invisible to every test that existed: the boot path and the switch path had
/// drifted, and only the boot path was exercised. Selecting `ru-en` from the
/// picker called `attach(levelSeed: null)` with no `seedFromBundle`, so the
/// folder was created and left empty, and every subsequent read fell back to
/// `eng-jp`. The picker showed the pair as selected and the log showed a
/// normal-looking line.
///
/// The rule it enforces, stated once: **whatever a pack needs written to disk is
/// written here, and it is the same set on every path that activates a pack.**
/// The caller does config, STT, the profile and the system prompt; this does
/// files. Splitting them is what let the two drift.
class PackActivation {
  PackActivation({
    required this.resolver,
    required this.refsDir,
    this.seedFromBundle,
  });

  final PackResolver resolver;
  final String refsDir;

  /// Reads a seed file from the bundle. Non-null only for an asset-backed pack.
  Future<String?> Function(String file)? seedFromBundle;

  /// Points the resolver at [pack] and makes its folder complete.
  ///
  /// Returns the loaded content, which the caller assigns. Idempotent: calling it
  /// twice for the same pack touches nothing the second time.
  Future<PackContent> run(LanguagePack pack) async {
    resolver.select(pack);
    resolver.fallbackPackFor(pack);

    // The bundle seeds a pack ONLY when that pack is a SHIPPED one whose content
    // ships as files. It must never seed a DISCOVERED pack: that folder belongs
    // to the user, who filled it in themselves, and writing another pack's
    // prompts into it would replace their work with ours.
    //
    // The seeder is passed in unconditionally, so the guard has to be here rather
    // than at the call site — otherwise the protection depends on every caller
    // remembering, which is the class of bug this whole file exists to catch.
    final seeder = (pack.shipped && pack.assetsDir != null)
        ? seedFromBundle
        : null;
    await resolver.attach(
      // `levels.json` is a pack file like any other, so it comes from the same
      // source as the rest. Null here leaves the new pack with NO levels, so the
      // level system silently keeps the previous pack's — which is how a
      // Japanese level block ends up in a Russian session.
      levelSeed: await resolver.bundleSeed(kLevelsFile, seeder),
      seedFromBundle: seeder,
      // So a file another pack's sync wrote into this folder is corrected
      // instead of protected forever. See `PackMeta.decide`.
      otherPackSeedHashes: LanguagePack.seedHashesExcept(pack.id),
    );

    final content = PackContent(
      PackStore(refsDir),
      pack,
      isSkeleton: pack.shipped ? null : PairRegistry.isSkeleton,
    );
    await content.load();
    return content;
  }

  /// The five prompts, read through the resolver so a hand edit applies.
  Future<Map<String, String>> prompts() async => {
    'master': await resolver.prompt('master'),
    'suggest': await resolver.prompt('suggest'),
    'translate': await resolver.prompt('translate'),
    'explain': await resolver.prompt('explain'),
    'correct': await resolver.prompt('correct'),
  };

  /// The level rules for [pack], or an empty list when neither the folder nor a
  /// bundled seed could supply a parseable file.
  ///
  /// Empty is a loud state, not a quiet one — the caller logs it, because "no
  /// level in the prompt" is otherwise indistinguishable from "the level wording
  /// does not matter much".
  Future<List<LevelInfo>> levels({
    Future<String?> Function(String)? bundleSeed,
  }) async {
    final fromPack = await resolver.levels();
    if (fromPack.isNotEmpty) return fromPack;
    // The bundle read goes through the store too, so the filename stays inside
    // the pack layer where the routing gate can police it. Naming it here is
    // exactly the second call site the Stage 5 gate exists to prevent.
    final seed = bundleSeed == null
        ? null
        : await resolver.bundleSeed(kLevelsFile, bundleSeed);
    if (seed == null || seed.trim().isEmpty) return const [];
    try {
      final levels = parseLevels(seed);
      DebugLog.log(
        'LEVEL',
        'loaded ${levels.length} from asset: '
            '${levels.join(", ")}',
      );
      return levels;
    } catch (e) {
      DebugLog.log(
        'LEVEL',
        'FAILED to load levels: $e — '
            'the {level} slot will be left unfilled',
      );
      return const [];
    }
  }

  /// The pack's behavioural rules, or the shipped floor for its pair.
  PackChecks checksOf(LanguagePack pack, PackContent? content) =>
      content?.checks() ?? PackChecks.forTarget(pack.target, pack.native);

  /// The directory topics and scenarios are loaded from.
  String get contentDir => resolver.contentDir;
}
