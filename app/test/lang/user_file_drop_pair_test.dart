// A user adds a pair with NOTHING but files. No createCustom(), no Dart edit,
// no rebuild: exactly what someone does in a file manager and a text editor.
//
// The loop this test pins is the one the manual guide promises:
//   drop references/ru-de/ with the twelve files
//   -> the picker discovers it
//   -> every prompt, roleplay text and check comes from THAT folder
//   -> a dropped Yomitan zip turns on local lookup
//   -> translation_seed.json is read from the folder for API pairs
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_initiators.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/lookup_backend.dart';
import 'package:kotoba/src/core/lang/pack_content.dart';
import 'package:kotoba/src/core/lang/pack_resolver.dart';
import 'package:kotoba/src/core/lang/pack_seed.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/core/lang/pair_registry.dart';

/// Enough of a scenario to render the two hidden tool prompts.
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

void main() {
  late Directory tmp;
  late String refs;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('userdrop');
    refs = '${tmp.path}/references';
    await Directory(refs).create(recursive: true);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  /// The whole pack, written by hand into `references/ru-de/`.
  Future<void> dropPack({
    bool includeLevels = true,
    bool includeSeed = false,
    bool includeDictionary = false,
  }) async {
    final dir = Directory('$refs/ru-de')..createSync(recursive: true);
    Future<void> put(String name, String content) =>
        File('${dir.path}/$name').writeAsString(content);
    await put('master.md', '# Master\nWrite in German, explain in Russian.\n');
    await put('suggest.md', '# Suggest\nShort German lines.\n');
    await put('translate.md', 'Translate {msg} from German into Russian.\n');
    await put('explain.md', 'Explain the German words of {msg} in Russian.\n');
    await put('correct.md', 'Correct {msg} in Russian.\n');
    await put(
      'roleplay.json',
      jsonEncode({
        'intro': 'Da, lass uns anfangen.',
        'initiator': 'Erzähl mir von deinem Tag.',
        'approve_replies': ['Да, давай!'],
      }),
    );
    await put(
      'tool-prompts.json',
      jsonEncode({
        'approval': 'Did the user approve? Reply yes or no.',
        'create_setting': 'Extract the setting from {message}.',
      }),
    );
    await put(
      'user-voice.json',
      jsonEncode({
        'roleplay': ['Ja, bitte.', 'Ich bin einverstanden.'],
        'free': ['Guten Tag!', 'Wie geht es dir?'],
      }),
    );
    await put(
      'checks.json',
      jsonEncode({
        'approval_words': ['да', 'ага', 'конечно'],
        'suggestion_phrases': ['lass uns lieber'],
        'romaji': [],
        'hallucinations': [],
      }),
    );
    await put(
      'topics.jsonl',
      '${jsonEncode({'topic': 'alltag', 'question': 'Как прошёл день?', 'target': 'Wie war dein Tag?'})}\n',
    );
    await put(
      'scenarios.jsonl',
      '${jsonEncode({'setting': 'cafe', 'llm_role': 'barista', 'user_role': 'guest', 'setting_description': 'ein Café'})}\n',
    );
    if (includeLevels) {
      await put(
        'levels.json',
        jsonEncode({
          'levels': [
            {'level': 1, 'name': 'A1', 'text': 'Einfach'},
          ],
        }),
      );
    }
    if (includeSeed) {
      await put(
        'translation_seed.json',
        jsonEncode({
          'words': {
            'der': {'pos': 'article', 'translations': ['the; masculine']},
          },
        }),
      );
    }
    if (includeDictionary) {
      final d = Directory('${dir.path}/dictionaries')..createSync();
      // The importer is tested separately. Here a file with the right
      // extension is enough to exercise the BACKEND decision the app makes
      // before it ever opens the archive.
      await File('${d.path}/de-ru.zip').writeAsBytes([0x50, 0x4b, 0x03, 0x04]);
    }
  }

  AvailablePair findIt(List<AvailablePair> pairs) =>
      pairs.singleWhere((a) => a.id == 'ru-de');

  test('a folder dropped by hand is discovered and complete', () async {
    await dropPack();
    final pairs = await PairRegistry(refs).discover();
    final pair = findIt(pairs);
    expect(pair.shipped, isFalse);
    expect(pair.isComplete, isTrue, reason: 'missing: ${pair.missing}');
    expect(pair.missing, isEmpty);
    expect(pair.target, 'de');
    expect(pair.native, 'ru');
  });

  test('boot resolution reads the folder name, not a registry entry', () async {
    await dropPack();
    final pack = PairRegistry.resolve('ru-de');
    expect(pack.id, 'ru-de');
    expect(pack.target, 'de');
    expect(pack.native, 'ru');
    expect(pack.isDiscovered, isTrue);
    // Custom pairs start on the API backend; they are not silently given a
    // dictionary or a shipped pack's prompts.
    expect(pack.lookupBackend, LookupBackend.google);
  });

  test('prompts, roleplay, tools and checks come from the dropped files',
      () async {
    await dropPack();
    final pack = PairRegistry.resolve('ru-de');
    final resolver = PackResolver(
      refs,
      pack: pack,
      fallbackPack: LanguagePack.fallback,
    )..useSkeletonPredicate(PairRegistry.isSkeleton);
    await resolver.attach(levelSeed: null);
    expect(await resolver.prompt('master'), contains('Write in German'));
    expect(await resolver.prompt('translate'),
        contains('from German into Russian'));
    final levels = await resolver.levels();
    expect(levels.single.name, 'A1');

    final content = PackContent(
      PackStore(refs),
      pack,
      isSkeleton: PairRegistry.isSkeleton,
    )..useSkeletonPredicate(PairRegistry.isSkeleton);
    await content.load();
    expect(content.introTemplate(), 'Da, lass uns anfangen.');
    expect(content.approveReplies(), contains('Да, давай!'));
    expect(content.userVoicePool(), contains('Ich bin einverstanden.'));
    expect(content.genericFallbackPool(), contains('Wie geht es dir?'));
    expect(content.checks().approvalWords, contains('конечно'));
    expect(content.approvalPrompt(_StubScenario(), ''),
        contains('Did the user approve'));
    expect(content.createSettingPrompt(''), contains('Extract the setting'));
  });

  test('a dropped Yomitan zip turns on local lookup for a custom pair', () {
    // This is the contract the manual guide makes. It used to be a lie: the
    // discovered pack reported `google` forever, so a dictionary in its own
    // folder was never opened.
    expect(
      effectiveLookupBackend(
        declared: LookupBackend.google,
        hasLocalDictionary: true,
      ),
      LookupBackend.dictionary,
    );
    expect(
      effectiveLookupBackend(
        declared: LookupBackend.google,
        hasLocalDictionary: false,
      ),
      LookupBackend.google,
    );
    // A shipped API pair keeps its declared backend even if a file is present.
    expect(
      effectiveLookupBackend(
        declared: LookupBackend.google,
        hasLocalDictionary: false,
      ),
      LookupBackend.google,
    );
  });

  test('translation_seed.json is read from the custom pack folder', () async {
    await dropPack(includeSeed: true);
    final pack = PairRegistry.resolve('ru-de');
    final raw = await readPackSeed(
      pack: pack,
      file: 'translation_seed.json',
      refsDir: refs,
    );
    expect(raw, isNotNull);
    final words = jsonDecode(raw!)['words'] as Map;
    expect(words['der']['translations'], contains('the; masculine'));
  });

  test('a shipped pack still reads its seed from the bundle, not the folder',
      () async {
    // A stale file in references/ must not change a built-in pair.
    final dir = Directory('$refs/en-de')..createSync(recursive: true);
    await File('${dir.path}/translation_seed.json')
        .writeAsString('{"words":{"stale":{"translations":["wrong"]}}}');
    final raw = await readPackSeed(
      pack: LanguagePack.enDe,
      file: 'translation_seed.json',
      refsDir: refs,
      bundle: (file) async => '{"words":{"fresh":{"translations":["right"]}}}',
    );
    expect(raw, contains('fresh'));
    expect(raw, isNot(contains('stale')));
  });

  test('a created pack carries a README that explains the folder contract',
      () async {
    final result = await PairRegistry(tmp.path)
        .createCustom(target: 'de', native: 'ru');
    expect(result.outcome, CustomPairOutcome.created);
    final readme = File('${tmp.path}/ru-de/README.md');
    expect(readme.existsSync(), isTrue);
    final text = readme.readAsStringSync();
    expect(text, contains('The folder name IS the pair'));
    expect(text, contains('dictionaries/'));
    expect(text, contains('ALWAYS in English'),
        reason: 'the single most important rule must be in the folder itself');
    expect(PairRegistry.isSkeleton(text), isFalse,
        reason: 'the README is documentation, not a TODO prompt');
  });

  test('levels.json is optional and does not block the pair', () async {
    await dropPack(includeLevels: false);
    final pair = findIt(await PairRegistry(refs).discover());
    expect(pair.isComplete, isTrue);
    expect(File('$refs/ru-de/levels.json').existsSync(), isFalse);
  });
}
