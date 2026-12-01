// The bug the user found by USING the app: selecting ru-en in the settings
// created almost no files, and the app kept speaking English — in fact it kept
// speaking JAPANESE, because `loadTopics` self-seeds from the Japanese const
// when the file is absent.
//
// It passed 40 tests. The reason is the whole point of this file: every one of
// them activated a pack the way BOOT does, and boot passed a bundle seeder that
// the SWITCH path did not. Two code paths, one covered.
//
// So this file activates packs the way the SWITCH does, and asserts the two
// produce the same result. That is the property that was missing.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/topic/topic.dart' show loadTopics;
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_activation.dart';
import 'package:kotoba/src/core/lang/pack_resolver.dart';

const _src = 'assets/packs/ru-en';

/// The seeder the app installs for an asset-backed pack. Reads the real bundled
/// files, so a missing asset fails here rather than passing on a stub.
Future<String?> bundleSeed(String file) async =>
    File('$_src/$file').readAsString();

PackActivation activationFor(String refsDir, {String packId = 'ru-en'}) {
  final pack = LanguagePack.byId(packId)!;
  return PackActivation(
    resolver: PackResolver(
      refsDir,
      pack: pack,
      fallbackPack: pack.shipped ? null : LanguagePack.fallback,
    ),
    refsDir: refsDir,
    seedFromBundle: bundleSeed,
  );
}

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pack_switch');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('switching to the second pack writes its files', () {
    test('all eleven, from the switch path', () async {
      // The user's report, as a test: selecting ru-en created almost nothing.
      final act = activationFor(tmp.path);
      await act.run(LanguagePack.ruEn);
      for (final f in LanguagePack.files) {
        final file = File('${tmp.path}/ru-en/${f.name}');
        expect(
          file.existsSync(),
          isTrue,
          reason: '${f.name} was not created by the switch',
        );
        expect(
          file.readAsStringSync().trim(),
          isNotEmpty,
          reason: '${f.name} is empty after the switch',
        );
      }
    });

    test(
      'and the prompts read back are the RUSSIAN ones, not English',
      () async {
        final act = activationFor(tmp.path);
        final content = await act.run(LanguagePack.ruEn);
        final p = await act.prompts();
        for (final role in [
          'master',
          'suggest',
          'translate',
          'explain',
          'correct',
        ]) {
          expect(p[role], await content.prompt(role));
          expect(
            p[role],
            isNot(LanguagePack.engJp.shippedPrompt(role)),
            reason: '$role fell back to eng-jp instead of being written',
          );
        }
        expect(p['master'], contains('learning English'));
        expect(p['master'], isNot(contains('NEVER add romaji')));
      },
    );

    test('the roleplay and tool texts are the RU ones too', () async {
      final act = activationFor(tmp.path);
      final content = await act.run(LanguagePack.ruEn);
      // The intro the user reads must be Russian, not the English pack's line.
      expect(
        content.introTemplate(),
        isNot(LanguagePack.engJp.roleplayIntroTemplate),
      );
      expect(content.introTemplate(), contains(RegExp(r'[А-Яа-я]')));
      // The chips the user says must be English, not Japanese.
      for (final chip in content.userVoicePool()) {
        expect(
          chip,
          isNot(contains(RegExp(r'[ぁ-んァ-ン]'))),
          reason: 'a Japanese chip in a Russian pack',
        );
      }
      // And the approval words must include Russian.
      expect(content.checks().approvalWords, contains('да'));
    });

    test('the level rules are the pack own CEFR ones', () async {
      final act = activationFor(tmp.path);
      await act.run(LanguagePack.ruEn);
      final levels = await act.levels(bundleSeed: bundleSeed);
      expect(levels, hasLength(5));
      expect(
        levels.last.text,
        contains('C1'),
        reason: 'the CEFR ladder, not the JLPT one',
      );
      expect(levels.last.text, isNot(contains('N3')));
    });

    test('and the topics are Russian, not self-seeded Japanese', () async {
      // The sharpest symptom: `loadTopics` writes the shipped JAPANIC topics when
      // the file is missing, so a switch that did not seed the file produced a
      // pack full of Japanese questions.
      final act = activationFor(tmp.path);
      await act.run(LanguagePack.ruEn);
      final topics = await loadTopics(act.contentDir);
      expect(topics, hasLength(65));
      final first = topics.first;
      expect(
        first.question,
        contains(RegExp(r'[А-Яа-я]')),
        reason: 'the question the user reads must be Russian',
      );
      expect(
        first.target,
        contains(RegExp(r'[A-Za-z]')),
        reason: 'and the target text must be English',
      );
      expect(first.question, isNot(first.target));
    });
  });

  group('boot and switch must agree', () {
    // The property that was missing. If these ever diverge, one of the two paths
    // is wrong, and which one is only discoverable by using the app.
    test('both produce the same files, byte for byte', () async {
      final bootRefs = '${tmp.path}/boot';
      final switchRefs = '${tmp.path}/switch';
      await Directory(bootRefs).create();
      await Directory(switchRefs).create();

      // Boot: attach with the seeder, which is what _initReferences did.
      final boot = PackResolver(bootRefs, pack: LanguagePack.ruEn);
      await boot.attach(
        levelSeed: await bundleSeed('levels.json'),
        seedFromBundle: bundleSeed,
      );

      // Switch: the extracted function.
      await activationFor(switchRefs).run(LanguagePack.ruEn);

      for (final f in LanguagePack.files) {
        final a = File('$bootRefs/ru-en/${f.name}');
        final b = File('$switchRefs/ru-en/${f.name}');
        expect(a.existsSync(), isTrue, reason: 'boot did not write ${f.name}');
        expect(
          b.existsSync(),
          isTrue,
          reason: 'switch did not write ${f.name}',
        );
        expect(
          b.readAsStringSync(),
          a.readAsStringSync(),
          reason: '${f.name} differs between boot and switch',
        );
      }
    });

    test('both give the same prompts and levels', () async {
      final bootRefs = '${tmp.path}/b2';
      final switchRefs = '${tmp.path}/s2';
      await Directory(bootRefs).create();
      await Directory(switchRefs).create();

      final boot = PackResolver(bootRefs, pack: LanguagePack.ruEn);
      await boot.attach(
        levelSeed: await bundleSeed('levels.json'),
        seedFromBundle: bundleSeed,
      );
      final bp = {
        'master': await boot.prompt('master'),
        'suggest': await boot.prompt('suggest'),
        'translate': await boot.prompt('translate'),
        'explain': await boot.prompt('explain'),
        'correct': await boot.prompt('correct'),
      };

      final act = activationFor(switchRefs);
      await act.run(LanguagePack.ruEn);
      final sp = await act.prompts();

      expect(sp, bp, reason: 'the two paths disagree on the prompts');
      final sl = await act.levels(bundleSeed: bundleSeed);
      final bl = await boot.levels();
      expect(
        sl.map((l) => l.text),
        bl.map((l) => l.text),
        reason: 'the two paths disagree on the levels',
      );
    });
  });

  group('switching is idempotent and non-destructive', () {
    test('switching twice touches nothing the second time', () async {
      final act = activationFor(tmp.path);
      await act.run(LanguagePack.ruEn);
      final before = File('${tmp.path}/ru-en/master.md').readAsStringSync();
      await act.run(LanguagePack.ruEn);
      expect(File('${tmp.path}/ru-en/master.md').readAsStringSync(), before);
    });

    test('and a hand edit survives a switch back and forth', () async {
      final act = activationFor(tmp.path);
      await act.run(LanguagePack.ruEn);
      final f = File('${tmp.path}/ru-en/master.md');
      await f.writeAsString('MY OWN RUSSIAN PROMPT');
      await act.run(LanguagePack.engJp);
      await act.run(LanguagePack.ruEn);
      expect(
        f.readAsStringSync(),
        'MY OWN RUSSIAN PROMPT',
        reason: 'the userOwned rule must survive a pair switch',
      );
    });

    test('switching does not touch the other pack', () async {
      // Two shipped packs, two folders. A switch that wrote into eng-jp would
      // damage a working configuration.
      final act = activationFor(tmp.path, packId: 'eng-jp');
      await act.run(LanguagePack.engJp);
      final before = File('${tmp.path}/eng-jp/master.md').readAsStringSync();
      expect(before, LanguagePack.engJp.masterPrompt);

      final other = activationFor(tmp.path);
      await other.run(LanguagePack.ruEn);
      expect(
        File('${tmp.path}/eng-jp/master.md').readAsStringSync(),
        before,
        reason: 'switching to ru-en modified the eng-jp pack',
      );
    });
  });

  group('a discovered pack is unaffected by the bundle seeder', () {
    test('switching to one still seeds nothing from assets', () async {
      // The seeder is only for SHIPPED asset packs. A user pack's folder is
      // theirs; writing bundled content into it would destroy their work.
      final pack = LanguagePack.discovered(target: 'fr', native: 'ru');
      final act = PackActivation(
        resolver: PackResolver(
          tmp.path,
          pack: pack,
          fallbackPack: LanguagePack.fallback,
        ),
        refsDir: tmp.path,
        seedFromBundle: bundleSeed, // deliberately still present
      );
      await act.run(pack);
      // NO bundled content may be written into a user's folder. The seeder is
      // passed in unconditionally so the guard has to live in the function, and
      // this is the test for it: before the guard, 12 files appeared (the 11
      // bundled ones plus meta.json) in a folder the user owns.
      final dir = Directory('${tmp.path}/fr-ru');
      final names = dir.existsSync()
          ? dir.listSync().map((e) => e.uri.pathSegments.last).toSet()
          : <String>{};
      for (final f in LanguagePack.files) {
        expect(
          names,
          isNot(contains(f.name)),
          reason: '${f.name} was written into a user pack from the bundle',
        );
      }
      // And its reads fall back rather than returning the ru-en text.
      final p = await act.prompts();
      expect(p['master'], isNot(contains('learning English')));
    });
  });
}
