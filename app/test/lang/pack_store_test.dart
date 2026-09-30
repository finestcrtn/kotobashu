// The per-file sync rule, tested on a real temp directory.
//
// This is the rule that decides whether a user's edited or adapted prompt
// survives a rebuild, and the old scheme (one hash of all four prompts) wiped
// hand edits by design. Getting this wrong is silent: the file is simply
// replaced, and the user finds out weeks later.
//
// Each test drives real files, because the interesting cases are all about what
// is actually on disk — a decision function that never touches the disk can
// pass while the write path does the opposite.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('packstore_test');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Future<PackStore> store() async => PackStore(tmp.path);

  String fileIn(String name) => '${tmp.path}/$name';

  Future<void> writeFile(String name, String content) async {
    final f = File(fileIn(name));
    await f.parent.create(recursive: true);
    await f.writeAsString(content);
  }

  Future<String> readFile(String name) => File(fileIn(name)).readAsString();

  /// The real bundled ru-en files, as the app's seeder supplies them.
  ///
  /// Reading the actual assets rather than a stub: the point of these tests is
  /// that the RUSSIAN text lands on disk, and a stub would not notice if the
  /// bundled file went missing or changed shape.
  String ruBundleText(String name) =>
      File('assets/packs/ru-en/$name').readAsStringSync();

  Future<String?> ruBundle(String name) async => ruBundleText(name);

  group('a fresh install', () {
    test('creates the folder and every seeded file', () async {
      final results = await (await store()).ensure(
        LanguagePack.engJp,
        levelSeed: '{"levels":[]}',
      );
      expect(await Directory(tmp.path).exists(), isTrue);
      for (final name in LanguagePack.fileOrder) {
        expect(await File(fileIn('eng-jp/$name')).exists(), isTrue,
            reason: '$name was not seeded');
      }
      expect(results.every((r) => r.outcome == SyncOutcome.created), isTrue,
          reason: results.join('\n'));
    });

    test('the seeded prompts are the pack prompts, byte for byte', () async {
      await (await store())
          .ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      expect(await readFile('eng-jp/master.md'),
          LanguagePack.engJp.masterPrompt);
      expect(await readFile('eng-jp/suggest.md'),
          LanguagePack.engJp.suggestPrompt);
      expect(await readFile('eng-jp/topics.jsonl'),
          LanguagePack.engJp.topicSeedJsonl);
    });

    test('writes a meta.json recording the baseline', () async {
      await (await store())
          .ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      final meta = File(fileIn('eng-jp/${PackMeta.metaFileName}'));
      expect(await meta.exists(), isTrue);
      final text = await meta.readAsString();
      expect(text, contains('master.md'));
      expect(text, contains('shipped'));
      expect(text, contains('current'));
    });
  });

  group('a second launch must change nothing', () {
    test('every file reports unchanged', () async {
      final s = await store();
      await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      final again = await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      expect(again.every((r) => r.outcome == SyncOutcome.unchanged), isTrue,
          reason: again.join('\n'));
    });

    test('and the content is still identical', () async {
      final s = await store();
      await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      final before = await readFile('eng-jp/master.md');
      await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      expect(await readFile('eng-jp/master.md'), before);
    });
  });

  group('a user edit survives', () {
    test('an edited prompt is kept, and reported as such', () async {
      final s = await store();
      await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      await writeFile('eng-jp/master.md', 'MY OWN PROMPT');

      final again = await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      expect(await readFile('eng-jp/master.md'), 'MY OWN PROMPT',
          reason: 'a hand edit must never be overwritten');
      final master = again.firstWhere((r) => r.file == 'master.md');
      expect(master.outcome, SyncOutcome.keptUserEdit);
    });

    test('it survives THREE more launches', () async {
      final s = await store();
      await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      await writeFile('eng-jp/master.md', 'MY OWN PROMPT');
      for (var i = 0; i < 3; i++) {
        await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      }
      expect(await readFile('eng-jp/master.md'), 'MY OWN PROMPT');
    });

    test('one edited file does not affect the others', () async {
      final s = await store();
      await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      await writeFile('eng-jp/suggest.md', 'MY SUGGEST PROMPT');
      await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      expect(await readFile('eng-jp/suggest.md'), 'MY SUGGEST PROMPT');
      expect(await readFile('eng-jp/master.md'),
          LanguagePack.engJp.masterPrompt,
          reason: 'master was not edited and must still track the build');
    });
  });

  group('migration of an UNEDITED file must not claim ownership', () {
    // The bug this guards: the live references dir was last written by the old
    // hash mechanism, so its files are byte-identical to the consts. Reporting
    // them as user edits made every migrated prompt permanently user-owned, and
    // no future prompt improvement could ever reach anyone who upgraded.
    test('a file identical to the pack text is adopted, not claimed', () async {
      await writeFile('master.md', LanguagePack.engJp.masterPrompt);
      await migrateLegacyFiles(
        refsDir: tmp.path,
        packId: 'eng-jp',
        files: LanguagePack.fileOrder,
      );
      final results = await (await store())
          .ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      final master = results.firstWhere((r) => r.file == 'master.md');
      expect(master.outcome, SyncOutcome.unchanged,
          reason: 'it matches the shipped text, so the build keeps owning it');
    });

    test('and a later build DOES update it', () async {
      // The consequence of getting the above wrong, asserted end to end: claim
      // the file and the build can never change it again.
      await writeFile('master.md', LanguagePack.engJp.masterPrompt);
      await migrateLegacyFiles(
        refsDir: tmp.path,
        packId: 'eng-jp',
        files: LanguagePack.fileOrder,
      );
      final s = await store();
      await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');

      // Rewind the shipped hash, standing in for a build that ships new text.
      final metaFile = File(fileIn('eng-jp/${PackMeta.metaFileName}'));
      final meta = await metaFile.readAsString();
      await metaFile.writeAsString(meta.replaceAll(
        '"shipped": "${PackMeta.hashOf(LanguagePack.engJp.masterPrompt)}"',
        '"shipped": "00000000deadbeef"',
      ));

      final results = await s.ensure(
          LanguagePack.engJp, levelSeed: '{"levels":[]}');
      expect(results.firstWhere((r) => r.file == 'master.md').outcome,
          SyncOutcome.updated);
      expect(await readFile('eng-jp/master.md'),
          LanguagePack.engJp.masterPrompt,
          reason: 'an unowned file must follow the new shipped text');
    });

    test('a genuinely edited migrated file IS claimed', () async {
      await writeFile('master.md', 'MY EDITED MASTER');
      await migrateLegacyFiles(
        refsDir: tmp.path,
        packId: 'eng-jp',
        files: LanguagePack.fileOrder,
      );
      final results = await (await store())
          .ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      expect(results.firstWhere((r) => r.file == 'master.md').outcome,
          SyncOutcome.keptUserEdit);
      expect(await readFile('eng-jp/master.md'), 'MY EDITED MASTER');
    });
  });

  group('migration from the pre-Phase-21 layout', () {
    test('moves the top-level files into the pack folder', () async {
      // The state on disk right now: prompts at the top level, no folder.
      await writeFile('master.md', 'MY EDITED MASTER');
      await writeFile('suggest.md', 'MY EDITED SUGGEST');
      await writeFile('topics.jsonl', 'MY TOPICS');

      final moved = await migrateLegacyFiles(
        refsDir: tmp.path,
        packId: 'eng-jp',
        files: LanguagePack.fileOrder,
      );
      expect(moved, containsAll(['master.md', 'suggest.md', 'topics.jsonl']));
      expect(await readFile('eng-jp/master.md'), 'MY EDITED MASTER');
      expect(await readFile('eng-jp/suggest.md'), 'MY EDITED SUGGEST');
      expect(await readFile('eng-jp/topics.jsonl'), 'MY TOPICS');
      expect(await File(fileIn('master.md')).exists(), isFalse,
          reason: 'the original must be MOVED, not copied');
    });

    test('a file with no top-level original is simply seeded', () async {
      await writeFile('master.md', 'MY EDITED MASTER');
      await migrateLegacyFiles(
        refsDir: tmp.path,
        packId: 'eng-jp',
        files: LanguagePack.fileOrder,
      );
      await (await store()).ensure(
          LanguagePack.engJp, levelSeed: '{"levels":[]}');
      expect(await readFile('eng-jp/master.md'), 'MY EDITED MASTER');
      expect(await readFile('eng-jp/translate.md'),
          LanguagePack.engJp.translatePrompt);
    });

    test('running it twice is harmless', () async {
      await writeFile('master.md', 'MY EDITED MASTER');
      for (var i = 0; i < 2; i++) {
        await migrateLegacyFiles(
          refsDir: tmp.path,
          packId: 'eng-jp',
          files: LanguagePack.fileOrder,
        );
      }
      expect(await readFile('eng-jp/master.md'), 'MY EDITED MASTER');
    });

    test('it never clobbers a folder that already has the file', () async {
      await writeFile('master.md', 'OLD TOP LEVEL');
      await writeFile('eng-jp/master.md', 'ALREADY MIGRATED');
      await migrateLegacyFiles(
        refsDir: tmp.path,
        packId: 'eng-jp',
        files: LanguagePack.fileOrder,
      );
      expect(await readFile('eng-jp/master.md'), 'ALREADY MIGRATED');
    });

    test('MIGRATE-THEN-SEED keeps the user file; the reverse would not',
        () async {
      // The ordering hazard the plan called out, asserted rather than trusted.
      await writeFile('master.md', 'MY EDITED MASTER');

      await migrateLegacyFiles(
        refsDir: tmp.path,
        packId: 'eng-jp',
        files: LanguagePack.fileOrder,
      );
      await (await store())
          .ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      expect(await readFile('eng-jp/master.md'), 'MY EDITED MASTER');
    });
  });

  group('a build that ships different text', () {
    test('an unedited file follows the build', () async {
      // A pack whose master prompt changed. Nothing was edited, so the app
      // should pick up the new text — that is the "restore the shipped prompts"
      // behaviour, kept for files the user has not claimed.
      final s = await store();
      await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      expect(await readFile('eng-jp/master.md'),
          LanguagePack.engJp.masterPrompt);

      // Simulate the new build by rewinding meta to the OLD shipped hash, so
      // the current file looks like an unedited file from a previous build.
      final metaFile = File(fileIn('eng-jp/${PackMeta.metaFileName}'));
      final meta = await metaFile.readAsString();
      await metaFile.writeAsString(
        meta.replaceAll(
          PackMeta.hashOf(LanguagePack.engJp.masterPrompt),
          '00000000deadbeef',
        ),
      );

      await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      final results = await s.ensure(
          LanguagePack.engJp, levelSeed: '{"levels":[]}');
      final master = results.firstWhere((r) => r.file == 'master.md');
      expect(master.outcome, SyncOutcome.unchanged,
          reason: 'the file already has the current shipped text');
    });

    test('an edited file is NOT taken by a build that ships new text', () async {
      final s = await store();
      await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      await writeFile('eng-jp/master.md', 'MY OWN PROMPT');

      // Rewind the recorded shipped hash, as a new build with different text
      // would leave it: current != shipped means the user owns the file.
      final metaFile = File(fileIn('eng-jp/${PackMeta.metaFileName}'));
      final meta = await metaFile.readAsString();
      await metaFile.writeAsString(meta.replaceAll(
        '"shipped": "${PackMeta.hashOf(LanguagePack.engJp.masterPrompt)}"',
        '"shipped": "00000000deadbeef"',
      ));

      final results = await s.ensure(
          LanguagePack.engJp, levelSeed: '{"levels":[]}');
      expect(await readFile('eng-jp/master.md'), 'MY OWN PROMPT');
      expect(results.firstWhere((r) => r.file == 'master.md').outcome,
          SyncOutcome.keptUserEdit);
    });
  });

  group('a file that is ANOTHER pack seed is corrected, not protected', () {
    // The state the user was left in. `loadTopics` found no topics.jsonl in a
    // freshly activated ru-en and seeded the module-level JAPANESE constant
    // there. The userOwned rule then protected it, so a Russian learner got 45
    // Japanese questions with no recovery short of deleting the file by hand.
    //
    // The distinction this draws: byte-identical to ANOTHER pack's shipped seed
    // is not a user edit, it is the wrong pack's seed in the wrong folder.
    test('is replaced when its hash is in the foreign set', () async {
      final s = await store();
      // The Japanese topics, sitting in the ru-en folder — written there by
      // `loadTopics` self-seeding from the module-level constant.
      await writeFile('ru-en/topics.jsonl', LanguagePack.engJp.topicSeedJsonl);

      final foreign = LanguagePack.seedHashesExcept('ru-en');
      expect(foreign, isNotEmpty,
          reason: 'eng-jp ships in Dart, so it has hashes to recognise');

      final results = await s.ensure(
        LanguagePack.ruEn,
        levelSeed: null,
        seedFromBundle: ruBundle,
        otherPackSeedHashes: foreign,
      );
      expect(results.firstWhere((r) => r.file == 'topics.jsonl').outcome,
          SyncOutcome.updated,
          reason: 'a wrong pair seed must be corrected, not protected');
      // And the file is now the RUSSIAN one, which is the whole point.
      expect(await readFile('ru-en/topics.jsonl'), ruBundleText('topics.jsonl'));
      expect(await readFile('ru-en/topics.jsonl'),
          isNot(LanguagePack.engJp.topicSeedJsonl));
    });

    test('but a user edit that merely resembles it is still protected', () async {
      final s = await store();
      // The Japanese topics with ONE line changed: now it really is the user's,
      // so the foreign-seed exception must not swallow it.
      final edited =
          LanguagePack.engJp.topicSeedJsonl.replaceFirst('movies', 'films');
      await writeFile('ru-en/topics.jsonl', edited);
      final results = await s.ensure(
        LanguagePack.ruEn,
        levelSeed: null,
        seedFromBundle: ruBundle,
        otherPackSeedHashes: LanguagePack.seedHashesExcept('ru-en'),
      );
      expect(results.firstWhere((r) => r.file == 'topics.jsonl').outcome,
          SyncOutcome.keptUserEdit);
      expect(await readFile('ru-en/topics.jsonl'), edited);
    });

    test('and with no foreign set supplied, nothing changes', () async {
      // The default is the OLD behaviour, so a caller that has not opted in
      // protects everything -- the safe direction.
      final s = await store();
      await writeFile('ru-en/topics.jsonl', LanguagePack.engJp.topicSeedJsonl);
      final results = await s.ensure(
        LanguagePack.ruEn,
        levelSeed: null,
        seedFromBundle: ruBundle,
      );
      expect(results.firstWhere((r) => r.file == 'topics.jsonl').outcome,
          SyncOutcome.keptUserEdit);
      expect(await readFile('ru-en/topics.jsonl'),
          LanguagePack.engJp.topicSeedJsonl);
    });
  });

  group('a deleted file is restored', () {
    test('removing a file re-seeds it', () async {
      final s = await store();
      await s.ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      await File(fileIn('eng-jp/master.md')).delete();
      final results = await s.ensure(
          LanguagePack.engJp, levelSeed: '{"levels":[]}');
      expect(results.firstWhere((r) => r.file == 'master.md').outcome,
          SyncOutcome.created);
      expect(await readFile('eng-jp/master.md'),
          LanguagePack.engJp.masterPrompt);
    });
  });

  group('readOrSeed falls back per file', () {
    test('reads the folder when it has the file', () async {
      await (await store())
          .ensure(LanguagePack.engJp, levelSeed: '{"levels":[]}');
      await writeFile('eng-jp/master.md', 'FROM FOLDER');
      final v = await (await store())
          .readOrSeed('eng-jp', 'master.md', () => 'FROM PACK');
      expect(v, 'FROM FOLDER');
    });

    test('falls back when the file is missing', () async {
      await Directory(tmp.path).create(recursive: true);
      final v = await (await store())
          .readOrSeed('eng-jp', 'master.md', () => 'FROM PACK');
      expect(v, 'FROM PACK',
          reason: 'a half-written community pack must still run');
    });

    test('falls back when the file is empty', () async {
      await writeFile('eng-jp/master.md', '   ');
      final v = await (await store())
          .readOrSeed('eng-jp', 'master.md', () => 'FROM PACK');
      expect(v, 'FROM PACK');
    });
  });

  group('the hash', () {
    test('is stable for the same content', () {
      expect(PackMeta.hashOf('hello'), PackMeta.hashOf('hello'));
    });

    test('differs for different content', () {
      expect(PackMeta.hashOf('hello'), isNot(PackMeta.hashOf('hellp')));
    });

    test('is 16 hex characters', () {
      expect(PackMeta.hashOf('anything'), matches(RegExp(r'^[0-9a-f]{16}$')));
    });
  });
}
