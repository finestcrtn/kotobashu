// Does a USER-CREATED pair work, using only what a user could put in the folder?
//
// Nothing here is specific to en-ru in any way the app knows about. The point is to
// run the real discovery, the real activation and the real lookup against a folder
// the app did not ship, and report what actually resolves rather than what should.
//
// Run:  dart run tool/user_pair_check.dart <refs dir> <pack id>
import 'dart:io';

import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pair_registry.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_initiators.dart';
import 'package:kotoba/src/core/lang/pack_content.dart';
import 'package:kotoba/src/core/lang/pack_resolver.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_locator.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

Future<void> main(List<String> args) async {
  final refs = args.isNotEmpty
      ? args[0]
      : '${Platform.environment['HOME']}'
            '/.local/share/com.kotoba.kotoba/references';
  final packId = args.length > 1 ? args[1] : 'en-ru';
  final support = Directory.systemTemp.createTempSync('kotoba_usrchk');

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
    final skeleton = PairRegistry.isSkeleton(text);
    final isFallback = text == pack.shippedPrompt(f);
    print(
      '  ${f.padRight(10)} ${text.length.toString().padLeft(6)} chars  '
      'skeleton=$skeleton  fallback=$isFallback',
    );
  }
  final levels = await resolver.levels();
  print(
    '  levels: ${levels.length}  first="${levels.isEmpty ? "" : levels.first.name}"',
  );
  final content = PackContent(
    PackStore(refs),
    pack,
    isSkeleton: PairRegistry.isSkeleton,
  );
  await content.load();
  print('  roleplay intro: ${content.introTemplate()}');
  print('  initiator    : ${content.initiatorTemplate().substring(0, 90)}...');
  print('  approve replies: ${content.approveReplies().take(3).toList()}');
  print(
    '  approval prompt: ${content.approvalPrompt(_StubScenario(), '').length} chars',
  );
  print(
    '  create-setting prompt: '
    '${content.createSettingPrompt('').length} chars',
  );
  print(
    '  user voice pools: ${content.userVoicePool().length} / '
    '${content.genericFallbackPool().length}',
  );
  final checks = content.checks();
  print(
    '  checks: target=${checks.target} native=${checks.native}  '
    'approvalWords=${checks.approvalWords.length}  '
    'suggestions=${checks.suggestionPhrases.length}  '
    'blocklist=${checks.hallucinationBlocklist.length}',
  );

  print('\n=== 3. lookup: is the dictionary found and imported? ===');
  final dictDir = databaseDir(support, packId)..createSync(recursive: true);
  final userDir = userDictionaryDir(Directory(refs), packId);
  final zips = userDir.existsSync()
      ? userDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.toLowerCase().endsWith('.zip'))
            .map((f) => f.path)
            .toList()
      : <String>[];
  final plan = planDictionary(
    packId: packId,
    userFiles: zips,
    bundledFiles: const [],
    db: null,
  );
  print('  zips in ${userDir.path.split('/references/').last}: ${zips.length}');
  print('  plan: source=${plan.source} rebuild=${plan.rebuild}');
  if (!plan.hasDictionary) {
    print('  NO DICTIONARY — lookup would be inert. reason: ${plan.reason}');
    await support.delete(recursive: true);
    return;
  }
  print('  using: ${plan.filePath!.split('/').last}');

  final store = DictionaryStore.open('${dictDir.path}/probe.db');
  final sw = Stopwatch()..start();
  final result = importDictionaryZip(plan.filePath!, store);
  sw.stop();
  print(
    '  imported ${result.info.termCount} terms in ${sw.elapsedMilliseconds}ms  '
    '(skipped ${result.skippedRows})',
  );
  print(
    '  alphabet: ${store.readAlphabet().length} chars   '
    'delimited words: ${store.hasDelimitedWords}',
  );

  final engine = LookupEngine(store);
  print(
    '  fuzzyEnabled=${engine.fuzzyEnabled} threshold=${engine.fuzzyThreshold}',
  );
  var ok = 0, bad = 0;
  for (final (t, i, want, note) in const [
    ('Я работаю в банке', 2, 'работа', 'Russian word, English gloss'),
    ('Я читаю книгу', 7, 'книга', 'TAP ON THE SPACE before the word'),
    ('Это интересно', 4, 'интересно', 'mid-sentence'),
    ('работаю', 0, 'работа', 'inflected verb -> noun by fuzzy'),
    ('Я изучаю русский язык', 9, 'русский', 'adjective'),
    ('КНИГА', 0, 'книга', 'all caps'),
    (
      'I want to learn Russian',
      2,
      null,
      'English: not in a Russian dictionary',
    ),
    ('дом', 0, 'дом', 'single word'),
  ]) {
    final r = engine.resolve(t, i);
    final got = r?.primary.expression;
    final good = got == want;
    if (want != null || got != null) {
      good ? ok++ : bad++;
    }
    print(
      '    ${good ? 'ok  ' : 'MISS'} tap@$i "$t" -> '
      '${got ?? "(null)"}   ($note)',
    );
  }
  print('  expected-resolved: $ok ok, $bad wrong');

  store.close();
  await support.delete(recursive: true);
  print('\n=== done ===\n');
}

/// Enough of a scenario for the prompt template to be rendered; the content under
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
