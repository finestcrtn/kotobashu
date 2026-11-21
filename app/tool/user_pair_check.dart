// Does a USER-CREATED pair work, using only what a user could put in the folder?
//
// Nothing here is specific to any language. The point is to run the real
// discovery, the real activation and the real lookup against a folder the app
// did not ship, and report what actually resolves rather than what should.
//
// Run:  dart run tool/user_pair_check.dart <refs dir> <pack id>
//
// For an API pair the lookup section verifies the resolver the app builds
// (language direction, curated seed from the folder, cached answers) without
// needing the network. For a dictionary-backed pair it imports the real zip
// and taps headwords read from that dictionary itself, so the check works for
// any language the user adds.
import 'dart:convert';
import 'dart:io';

import 'package:kotoba/src/core/brain/roleplay/roleplay_initiators.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/core/lang/lookup_backend.dart';
import 'package:kotoba/src/core/lang/pack_content.dart';
import 'package:kotoba/src/core/lang/pack_resolver.dart';
import 'package:kotoba/src/core/lang/pack_seed.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/core/lang/pair_registry.dart';
import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_locator.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/google_lookup.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

Future<void> main(List<String> args) async {
  final refs = args.isNotEmpty
      ? args[0]
      : '${Platform.environment['HOME']}'
            '/.local/share/com.kotoba.kotoba/references';
  final packId = args.length > 1 ? args[1] : 'ru-de';
  final support = Directory.systemTemp.createTempSync('kotoba_usrchk');
  var failures = 0;

  void check(bool ok, String what) {
    print('  ${ok ? 'ok  ' : 'FAIL'} $what');
    if (!ok) failures++;
  }

  print('\n=== 1. discovery: does the app SEE the folder? ===');
  final registry = PairRegistry(refs);
  final found = await registry.discover();
  final mine = found.where((a) => a.id == packId).toList();
  if (mine.isEmpty) {
    print('  NOT DISCOVERED. ids seen: ${found.map((a) => a.id).toList()}');
    return;
  }
  final pair = mine.first;
  print(
    '  id=${pair.pack.id}  native=${pair.pack.native}  '
    'target=${pair.pack.target}  title="${pair.pack.title}"',
  );
  print('  complete=${pair.isComplete}  missing=${pair.missing}');
  print('  dir=${pair.dir}');
  check(pair.pack.id == packId, 'folder name resolves to the right pair id');
  check(pair.isComplete, 'all required files are written');

  print('\n=== 2. activation: do the prompts resolve? ===');
  final pack = pair.pack;
  final resolver = PackResolver(
    refs,
    pack: pack,
    fallbackPack: LanguagePack.fallback,
  )..useSkeletonPredicate(PairRegistry.isSkeleton);
  await resolver.attach(levelSeed: null);
  for (final f in ['master', 'suggest', 'translate', 'correct']) {
    final text = await resolver.prompt(f);
    print(
      '  ${f.padRight(10)} ${text.length.toString().padLeft(6)} chars  '
      'skeleton=${PairRegistry.isSkeleton(text)}',
    );
    check(
      text.isNotEmpty && !PairRegistry.isSkeleton(text),
      '$f came from the pack, not a TODO stub',
    );
  }
  final levels = await resolver.levels();
  print('  levels: ${levels.length}');

  final content = PackContent(
    PackStore(refs),
    pack,
    isSkeleton: PairRegistry.isSkeleton,
  )..useSkeletonPredicate(PairRegistry.isSkeleton);
  await content.load();
  print('  roleplay intro: ${content.introTemplate()}');
  print('  approval replies: ${content.approveReplies().take(3).toList()}');
  print('  checks: approvalWords=${content.checks().approvalWords.length}');
  check(content.introTemplate().isNotEmpty, 'roleplay intro is written');
  check(content.approveReplies().isNotEmpty, 'approval phrases are written');
  check(content.checks().approvalWords.isNotEmpty, 'approval words are written');
  final approval = content.approvalPrompt(_StubScenario(), '');
  final setting = content.createSettingPrompt('');
  print('  hidden tool prompts: ${approval.length} / ${setting.length} chars');
  check(approval.isNotEmpty && setting.isNotEmpty,
      'both hidden tool prompts came from the pack');

  print('\n=== 3. lookup: which backend does this pair actually use? ===');
  final userDir = userDictionaryDir(Directory(refs), packId);
  final zips = userDir.existsSync()
      ? userDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.toLowerCase().endsWith('.zip'))
            .map((f) => f.path)
            .toList()
      : <String>[];
  final backend = effectiveLookupBackend(
    declared: pack.lookupBackend,
    hasLocalDictionary: !pack.shipped && zips.isNotEmpty,
  );
  print('  user zips: ${zips.map((z) => z.split(RegExp(r'[/\\]')).last).toList()}');
  print('  effective backend: ${backend.label}');

  if (backend == LookupBackend.dictionary) {
    final plan = planDictionary(
      packId: packId,
      userFiles: zips,
      bundledFiles: const [],
      db: null,
    );
    print('  using: ${plan.filePath?.split(RegExp(r'[/\\]')).last}');
    if (!plan.hasDictionary) {
      print('  FAIL no dictionary file after backend said dictionary');
      failures++;
    } else {
      final dictDir = databaseDir(support, packId)..createSync(recursive: true);
      final store = DictionaryStore.open('${dictDir.path}/probe.db');
      final sw = Stopwatch()..start();
      final result = importDictionaryZip(plan.filePath!, store);
      sw.stop();
      print(
        '  imported ${result.info.termCount} terms in ${sw.elapsedMilliseconds}ms',
      );
      check(result.info.termCount > 0, 'the zip really imported terms');
      final engine = LookupEngine(store);
      final samples = store.sampleExpressions(limit: 5);
      print('  alphabet: ${store.readAlphabet().length} chars');
      for (final word in samples) {
        final r = engine.resolve(word, 0);
        print('    tap "$word" -> ${r?.source ?? "(null)"}');
        check(r != null, 'a real headword resolves: $word');
      }
      store.close();
    }
  } else {
    // The same construction chat_page uses for an API-backed pair.
    final cache = File('${support.path}/translation_cache.json');
    final resolver = GoogleLookupResolver(
      langPair: pack.translationLangPair,
      languageName: LanguagePair.nameOf(pack.target),
      cacheFile: cache,
    );
    await resolver.loadCache();
    print('  language direction: ${resolver.langPair}');
    check(
      resolver.langPair == '${pack.target}|${pack.native}',
      'direction is target|native',
    );
    final raw = await readPackSeed(
      pack: pack,
      file: 'translation_seed.json',
      refsDir: refs,
    );
    final seeds = raw == null ? const <String, TranslationSeed>{} : parseTranslationSeed(_decode(raw));
    print('  curated seed words from the folder: ${seeds.length}');
    if (seeds.isNotEmpty) {
      final added = await resolver.seedTranslations(seeds);
      print('  merged into the cache: $added');
      check(added > 0, 'curated answers were merged');
      final first = seeds.keys.first;
      final hit = resolver.resolveSync(first, 0);
      print('    cached tap "$first" -> ${hit?.primary.expression ?? "(null)"}');
      check(hit != null, 'a seeded word resolves without the network');
    } else {
      print('  no translation_seed.json — new words will use the online API');
    }
  }

  await support.delete(recursive: true);
  print(
      failures == 0 ? '\n=== all checks passed ===\n' : '\n=== $failures FAILED ===\n');
  if (failures > 0) exitCode = 1;
}

/// Enough of a scenario to render the two hidden prompts; the content under
/// test is which file the text came from, not what was substituted into it.
class _StubScenario implements RpScenarioLike {
  @override
  String get setting => 'test';
  @override
  String get llmRole => 'tester';
  @override
  String get userRole => 'tester';
  @override
  String get settingDescription => 'a test';
}

Object? _decode(String raw) {
  try {
    return const JsonDecoder().convert(raw);
  } catch (_) {
    return null;
  }
}
