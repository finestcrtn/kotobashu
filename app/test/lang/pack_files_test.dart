// The bug the user found by using the app: creating a custom pair produced
// placeholders for SEVEN files when the app seeds ELEVEN.
//
// It was not one bug but three that shared a cause — the files a pack owns were
// listed in three separate places, and when the roleplay and tool prompts moved
// into the folder only one of the three was updated:
//
//   fileOrder       grew to 11 files (what gets seeded)
//   skeletonFiles   stayed at 7        (what placeholders are written)
//   _missingFor     checked only the 4 prompts (what makes a pack complete)
//
// So a newly created pair had no placeholders for roleplay.json,
// tool-prompts.json, user-voice.json or checks.json — and was reported COMPLETE
// without them, meaning selecting it silently ran its roleplay, its two hidden
// tool calls, its chips and its approval words in English.
//
// The completeness half is the dangerous one. A pack that is wrongly "complete"
// looks exactly like one that is finished, so nothing in the UI could show it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_initiators.dart'
    show RpScenarioLike;
import 'package:kotoba/src/core/brain/topic/topic.dart' show loadTopics;
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_content.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/core/lang/pair_registry.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pack_files');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  PairRegistry reg() => PairRegistry(tmp.path);

  group('the file list is defined ONCE', () {
    test('fileOrder and the placeholder set are the same list', () {
      // If these two ever disagree again, a pack can be missing a placeholder
      // for a file the app seeds — which is exactly what happened.
      final order = LanguagePack.fileOrder.toSet();
      final placeholders = LanguagePack.files.map((f) => f.name).toSet();
      expect(placeholders, order);
      expect(order, hasLength(LanguagePack.files.length));
    });

    test('and the required set is a subset of it', () {
      final order = LanguagePack.fileOrder.toSet();
      final required = LanguagePack.requiredFiles;
      expect(
        order.containsAll(required),
        isTrue,
        reason: 'a file cannot be required if it is not seeded',
      );
      // The two agree on WHICH are required, derived rather than restated, so
      // they cannot drift the way the three original lists did.
      final derived = LanguagePack.files
          .where((f) => f.required)
          .map((f) => f.name)
          .toList();
      expect(required, derived);
    });

    test('meta.json is not a pack file', () {
      // It is bookkeeping, written by PackMeta, and must never be seeded or
      // asked for as a placeholder.
      expect(LanguagePack.fileOrder, isNot(contains(PackMeta.metaFileName)));
    });

    test('every file has a placeholder that says what it is for', () {
      for (final f in LanguagePack.files) {
        expect(
          f.placeholder,
          contains(PackFile.todoSentinel),
          reason: '${f.name} placeholder must carry the sentinel',
        );
        // The stub must be substantial. A bare TODO tells a user nothing about
        // what goes in `tool-prompts.json`, which is the whole reason creating a
        // pack in the app is better than making the folder by hand.
        expect(
          f.stub.length,
          greaterThan(60),
          reason: '${f.name} needs a real description',
        );
      }
    });
  });

  group('which files are required, and why', () {
    test('all of them except levels.json', () {
      // The test states the exact answer so a change is a deliberate edit here
      // rather than a silent widening of the gate.
      expect(LanguagePack.requiredFiles, [
        'master.md',
        'suggest.md',
        'translate.md',
        'explain.md',
        'correct.md',
        'roleplay.json',
        'tool-prompts.json',
        'user-voice.json',
        'checks.json',
        'topics.jsonl',
        'scenarios.jsonl',
      ]);
      expect(LanguagePack.requiredFiles, isNot(contains('levels.json')));
    });

    test('levels.json is the only optional one, and says so', () {
      final levels = LanguagePack.files.firstWhere(
        (f) => f.name == 'levels.json',
      );
      expect(levels.required, isFalse);
      expect(
        levels.stub.toLowerCase(),
        contains('one optional file'),
        reason:
            'the user should be told it is safe to skip, not left to '
            'wonder whether an empty levels.json is a bug',
      );
    });

    test('the four content files added later are all required', () {
      // These are the ones that were missed. Each one's absence means the app
      // uses another language's text, which is the failure this phase exists to
      // prevent.
      for (final n in [
        'roleplay.json',
        'tool-prompts.json',
        'user-voice.json',
        'checks.json',
      ]) {
        expect(
          LanguagePack.requiredFiles,
          contains(n),
          reason: '$n missing means the app speaks the wrong language',
        );
      }
    });

    test('topics and scenarios are required because they self-seed in Japanese', () async {
      // The sharpest case. `loadTopics` writes the shipped JAPANIC topics when
      // the file is absent, so a pack missing topics.jsonl is not empty — it is
      // full of 45 Japanese questions offered to a Russian learner.
      final dir = Directory('${tmp.path}/fr-ru');
      await dir.create(recursive: true);
      // Verify the claim against the real loader rather than asserting it.
      final loaded = await loadTopics(dir.path);
      expect(
        loaded,
        isNotEmpty,
        reason: 'confirm loadTopics self-seeds rather than returning empty',
      );
      expect(
        loaded.first.target,
        isNotEmpty,
        reason: 'confirm what it self-seeds carries target-language text',
      );
      expect(
        loaded.first.target,
        isNot(equals(loaded.first.question)),
        reason: 'and that the seeded pair really is two languages',
      );
      expect(LanguagePack.requiredFiles, contains('topics.jsonl'));
      expect(LanguagePack.requiredFiles, contains('scenarios.jsonl'));
    });
  });

  group('creating a custom pair writes a placeholder for EVERY file', () {
    // The user's report, as a test.
    test('all eleven, not seven', () async {
      final pack = await reg().createCustom(target: 'ru', native: 'fr');
      expect(pack, isNotNull);
      final dir = Directory('${tmp.path}/fr-ru');
      final present = dir
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .toSet();
      for (final f in LanguagePack.files) {
        expect(
          present,
          contains(f.name),
          reason: '${f.name} has no placeholder in a newly created pack',
        );
      }
      expect(
        present,
        containsAll([
          ...LanguagePack.files.map((f) => f.name),
          PackMeta.metaFileName,
        ]),
      );
    });

    test('each placeholder is recognised as unwritten', () async {
      await reg().createCustom(target: 'ru', native: 'fr');
      final dir = Directory('${tmp.path}/fr-ru');
      for (final f in LanguagePack.files) {
        final content = File('${dir.path}/${f.name}').readAsStringSync();
        expect(
          PairRegistry.isSkeleton(content),
          isTrue,
          reason: '${f.name} placeholder must read as unwritten',
        );
        expect(
          content,
          contains(f.stub.substring(0, 40)),
          reason: '${f.name} must describe what goes in it',
        );
      }
    });

    test('no Japanese prompt text leaks into a new pack', () async {
      await reg().createCustom(target: 'ru', native: 'fr');
      for (final e in Directory('${tmp.path}/fr-ru').listSync()) {
        if (e is! File) continue;
        final s = e.readAsStringSync();
        expect(s, isNot(contains('NEVER add romaji')), reason: e.path);
        expect(s, isNot(contains('bilingual friend')), reason: e.path);
        expect(s, isNot(contains("Let's role-play in a")), reason: e.path);
      }
    });

    test('creating twice does not reset work in progress', () async {
      await reg().createCustom(target: 'ru', native: 'fr');
      final f = File('${tmp.path}/fr-ru/master.md');
      await f.writeAsString('МОЙ ТЕКСТ');
      await reg().createCustom(target: 'ru', native: 'fr');
      expect(f.readAsStringSync(), 'МОЙ ТЕКСТ');
    });
  });

  group('a new pack is NOT complete — and says which files are left', () {
    // The other half of the user's bug, and the one that was invisible.
    test('a fresh pack lists every required file as missing', () async {
      await reg().createCustom(target: 'ru', native: 'fr');
      final entry = (await reg().discover()).firstWhere((a) => a.id == 'fr-ru');
      expect(entry.isComplete, isFalse);
      expect(
        entry.missing,
        LanguagePack.requiredFiles,
        reason: 'all ten required files are placeholders',
      );
      expect(entry.blockedReason, contains('roleplay.json'));
      expect(entry.blockedReason, contains('checks.json'));
    });

    test('and stays incomplete while ANY of them is a placeholder', () async {
      await reg().createCustom(target: 'ru', native: 'fr');
      final dir = Directory('${tmp.path}/fr-ru');
      for (final f in LanguagePack.files) {
        await File('${dir.path}/${f.name}').writeAsString('written: ${f.name}');
      }
      var entry = (await reg().discover()).firstWhere((a) => a.id == 'fr-ru');
      expect(
        entry.isComplete,
        isTrue,
        reason: 'every required file has real content now',
      );

      // Re-blank ONE of the four that were missed, and it must go back to
      // incomplete. With the old gate the pack stayed COMPLETE through this loop
      // and the app silently ran that file in English.
      for (final n in [
        'roleplay.json',
        'tool-prompts.json',
        'user-voice.json',
        'checks.json',
      ]) {
        final f = File('${dir.path}/$n');
        final good = f.readAsStringSync();
        await f.writeAsString('   '); // emptied, not deleted
        entry = (await reg().discover()).firstWhere((a) => a.id == 'fr-ru');
        expect(
          entry.isComplete,
          isFalse,
          reason: 'an emptied $n must block selection',
        );
        expect(entry.missing, contains(n));
        await f.writeAsString(good);
        entry = (await reg().discover()).firstWhere((a) => a.id == 'fr-ru');
        expect(
          entry.isComplete,
          isTrue,
          reason: 'restoring it completes the pack',
        );
      }
    });

    test('a placeholder counts as missing even though the file EXISTS', () async {
      // The subtle one: presence is not completion. Every one of these files is
      // on disk and non-empty.
      await reg().createCustom(target: 'ru', native: 'fr');
      final dir = Directory('${tmp.path}/fr-ru');
      for (final f in LanguagePack.files) {
        expect(File('${dir.path}/${f.name}').existsSync(), isTrue);
        expect(
          File('${dir.path}/${f.name}').readAsStringSync().trim(),
          isNotEmpty,
        );
      }
      final entry = (await reg().discover()).firstWhere((a) => a.id == 'fr-ru');
      expect(
        entry.isComplete,
        isFalse,
        reason: 'present but unwritten is still unwritten',
      );
    });

    test('levels.json being a placeholder does NOT block selection', () async {
      await reg().createCustom(target: 'ru', native: 'fr');
      final dir = Directory('${tmp.path}/fr-ru');
      for (final f in LanguagePack.files) {
        if (f.name == 'levels.json') continue;
        await File('${dir.path}/${f.name}').writeAsString('written');
      }
      final entry = (await reg().discover()).firstWhere((a) => a.id == 'fr-ru');
      expect(
        entry.isComplete,
        isTrue,
        reason: 'the one optional file must not gate the pack',
      );
    });
  });

  group('a placeholder is NEVER sent to the model', () {
    // The worst version of this bug, found while fixing it. The four prompts go
    // through the resolver's `readOrSeed`, which takes the skeleton predicate; the
    // five files added later are read by `PackContent._read`, which did NOT — so a
    // custom pair created in the app had its "TODO: this file has not been
    // written yet" text used as a real prompt.
    test(
      'every file falls back rather than returning the placeholder',
      () async {
        await reg().createCustom(target: 'ru', native: 'fr');
        final c = PackContent(
          PackStore(tmp.path),
          LanguagePack.discovered(target: 'ru', native: 'fr'),
          isSkeleton: PairRegistry.isSkeleton,
        );
        await c.load();

        final s = _FakeScenario();
        final checked = <String, String>{
          'roleplay intro': c.introTemplate(),
          'initiator': c.initiatorTemplate(),
          'approval': c.approvalPrompt(s, 'да'),
          'create_setting': c.createSettingPrompt('давай в кафе'),
        };
        checked.forEach((what, value) {
          expect(
            value,
            isNot(contains(PackFile.todoSentinel)),
            reason: '$what handed a placeholder to the model',
          );
          expect(value.trim(), isNotEmpty, reason: '$what is empty');
        });
        for (final pool in [c.userVoicePool(), c.genericFallbackPool()]) {
          expect(pool, isNotEmpty);
          for (final line in pool) {
            expect(line, isNot(contains(PackFile.todoSentinel)));
          }
        }
        expect(c.checks().approvalWords, isNotEmpty);
      },
    );

    test('and a WRITTEN file in the same folder is used', () async {
      await reg().createCustom(target: 'ru', native: 'fr');
      await File('${tmp.path}/fr-ru/roleplay.json').writeAsString(
        '{"intro":"Давай в {setting}","initiator":"Сыграй в {setting}"}',
      );
      final c = PackContent(
        PackStore(tmp.path),
        LanguagePack.discovered(target: 'ru', native: 'fr'),
        isSkeleton: PairRegistry.isSkeleton,
      );
      await c.load();
      expect(c.introTemplate(), 'Давай в {setting}');
      expect(c.initiatorTemplate(), 'Сыграй в {setting}');
    });

    test('a shipped pack has no predicate and uses its own files', () async {
      // Its files are never placeholders, so presence is enough — and treating a
      // shipped file as a stub would break the whole app.
      await PackStore(tmp.path)
          .ensure(LanguagePack.engJp, levelSeed: '{"levels": []}');
      final c = PackContent(PackStore(tmp.path), LanguagePack.engJp);
      await c.load();
      expect(c.introTemplate(), LanguagePack.engJp.roleplayIntroTemplate);
      expect(c.introTemplate(), isNot(contains(PackFile.todoSentinel)));
    });
  });
}

class _FakeScenario implements RpScenarioLike {
  @override
  String get setting => 'кафе';
  @override
  String get llmRole => 'бариста';
  @override
  String get userRole => 'гость';
  @override
  String get settingDescription => 'x';
}
