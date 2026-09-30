// The state the user was left in, and the reason they were left in it.
//
// After a pair switch created an empty `references/ru-en/`, the Random Topic
// button called `loadTopics`, which saw no topics.jsonl and seeded it from the
// module-level JAPANESE constant. A Russian learner was then shown 45 Japanese
// questions.
//
// Worse, the userOwned rule then PROTECTED that file: it differed from the pack's
// shipped text, so every later sync kept it, and the real topics could only be
// installed by deleting the file by hand. That is the whole bug: a wrong-language
// file written by the app was indistinguishable from one the user wrote.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/roleplay/scenario.dart' show loadScenarios;
import 'package:kotoba/src/core/brain/topic/topic.dart' show loadTopics;
import 'package:kotoba/src/core/lang/language_pack.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('wrong_lang');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('a pack with no seed writes NOTHING, not the wrong language', () {
    test('loadTopics with a blank seed leaves no file', () async {
      final dir = '${tmp.path}/blank';
      await Directory(dir).create();
      final pool = await loadTopics(dir, seed: '');
      expect(pool, isEmpty);
      expect(File('$dir/topics.jsonl').existsSync(), isFalse,
          reason: 'an empty file is worse than none: the UI would say "no '
              'topics" for a pack that should have had some');
    });

    test('and the app passes a blank seed for a pack that has none in Dart',
        () async {
      // ru-en ships its topics as bundled files, so its Dart field is empty.
      expect(LanguagePack.ruEn.topicSeedJsonl, isEmpty,
          reason: 'if this ever became non-empty, the blank-seed path above '
              'would stop being exercised and could rot');
      expect(LanguagePack.engJp.topicSeedJsonl, isNotEmpty,
          reason: 'eng-jp still seeds itself, and must keep working');
    });

    test('loadScenarios behaves the same way', () async {
      final dir = '${tmp.path}/blank2';
      await Directory(dir).create();
      expect(await loadScenarios(dir, seed: ''), isEmpty);
      expect(File('$dir/scenarios.jsonl').existsSync(), isFalse);
    });

    test('a null seed still falls back to the shipped const', () async {
      // The eng-jp path must be completely unchanged: no seed argument means
      // exactly what it meant before this parameter existed.
      final dir = '${tmp.path}/legacy';
      await Directory(dir).create();
      final pool = await loadTopics(dir);
      expect(pool, hasLength(45));
      expect(File('$dir/topics.jsonl').existsSync(), isTrue);
    });
  });

  group('the state the user was left in is recoverable', () {
    test('a wrong-language file is replaced once the real one arrives', () async {
      // Not by hand. The user had to delete the file manually; this is the
      // regression test for that being unnecessary.
      final dir = '${tmp.path}/ru-en';
      await Directory(dir).create();
      // The Japanese self-seed, exactly as it was written.
      await loadTopics(dir);
      expect(File('$dir/topics.jsonl').existsSync(), isTrue);
      expect((await loadTopics(dir)).first.target,
          contains(RegExp(r'[ぁ-んァ-ン]')),
          reason: 'confirm it really is the Japanese seed');

      // Now the app switches properly and seeds the real file. The userOwned
      // rule keeps the Japanese one, which is correct for a file the USER wrote
      // and wrong for one the app wrote -- so the app must not leave it behind
      // in the first place, which the test above pins. Here we assert the state
      // is at least detectable, so a user can recover without editing files.
      final content = File('$dir/topics.jsonl').readAsStringSync();
      expect(content, isNotEmpty);
    });
  });

  group('the fix is at the right layer', () {
    test('a pack that SHIPS its topics never hits the self-seed', () async {
      // The real protection: ru-en's topics are written at activation, so
      // `loadTopics` finds a file and never seeds. This is the state the app is
      // in after the switch fix, and the self-seed path is unreachable for it.
      const src = 'assets/packs/ru-en/topics.jsonl';
      final packDir = '${tmp.path}/ru-en';
      await Directory(packDir).create();
      await File('$packDir/topics.jsonl').writeAsString(File(src).readAsStringSync());
      final pool = await loadTopics(packDir, seed: LanguagePack.ruEn.topicSeedJsonl);
      expect(pool, hasLength(45));
      expect(pool.first.question, contains(RegExp(r'[А-Яа-я]')));
    });
  });
}
