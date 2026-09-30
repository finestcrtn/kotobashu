// The vestigial subdirectories, and the guard that has to be there.
//
// These were recorded as EMPTY during Phase 21 planning and turned out to hold 13
// files of real content, ~9 KB, from an abandoned earlier attempt at a
// per-language-pack layout. A deletion that trusted the plan would have thrown
// them away — and the plan was wrong in a way that looked authoritative.
//
// So the rule is narrow on purpose: delete only when empty, and say so in the log
// when something is kept. A user who wants them gone empties them and relaunches.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('vestigial');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Future<Directory> dir(String name) async {
    final d = Directory('${tmp.path}/$name');
    await d.create(recursive: true);
    return d;
  }

  group('which folders, and why', () {
    test('exactly the four from the abandoned layout', () {
      expect(LanguagePack.kVestigialReferenceDirs,
          ['curriculum', 'modes', 'scenarios', 'skills']);
    });

    test('none of them is a pack folder the app uses', () {
      // The confusion these cause is concrete: `scenarios/` sits next to
      // `scenarios.jsonl`, which IS read, so it looks like a broken pack.
      for (final d in LanguagePack.kVestigialReferenceDirs) {
        expect(LanguagePack.fileOrder, isNot(contains(d)),
            reason: '$d is not a pack file');
      }
      expect(LanguagePack.fileOrder, contains('scenarios.jsonl'));
    });

    test('a pack folder is never on the list', () {
      // eng-jp and any discovered pair must survive, or the deletion would eat
      // the user's prompts — the worst outcome this file guards.
      expect(LanguagePack.kVestigialReferenceDirs,
          isNot(contains(LanguagePack.engJp.id)));
      expect(LanguagePack.kVestigialReferenceDirs,
          isNot(contains('ru-en')));
      // And none of them can be confused with a supported pair's two codes.
      for (final d in LanguagePack.kVestigialReferenceDirs) {
        expect(d.contains('-'), isFalse,
            reason: '$d looks like a <target>-<native> pack id');
      }
    });
  });

  group('the emptiness guard, exercised against the real content', () {
    // The same operation the app performs at boot, on a directory laid out like
    // the real one. `list().isEmpty` is the whole condition, so this is the
    // whole test.

    Future<int> sweep(String root) async {
      var removed = 0;
      for (final name in LanguagePack.kVestigialReferenceDirs) {
        final d = Directory('$root/$name');
        try {
          if (!await d.exists()) continue;
          if (await d.list().isEmpty) {
            await d.delete();
            removed++;
          }
        } catch (_) {
          // Locked or unreadable: leave it. Failing to tidy up is never worth
          // risking data over.
        }
      }
      return removed;
    }

    test('EMPTY dirs are removed', () async {
      for (final d in LanguagePack.kVestigialReferenceDirs) {
        await dir(d);
      }
      expect(await sweep(tmp.path), 4);
      for (final d in LanguagePack.kVestigialReferenceDirs) {
        expect(Directory('${tmp.path}/$d').existsSync(), isFalse,
            reason: '$d should be gone');
      }
    });

    test('the REAL folders — 13 files — are all KEPT', () async {
      // The exact layout found on disk, file counts and all. This is the case the
      // plan got wrong.
      const contents = {
        'curriculum': ['l0.md', 'l1.md', 'l2.md', 'l3.md'],
        'modes': ['free.md', 'learn.md', 'roleplay.md'],
        'scenarios': ['ask_directions.md', 'cafe_barista.md', 'shopping_clothes.md'],
        'skills': ['always_two_examples.md', 'angry.md', 'teasing.md'],
      };
      for (final e in contents.entries) {
        final d = await dir(e.key);
        for (final f in e.value) {
          await File('${d.path}/$f').writeAsString('---\nname: ');
        }
      }
      expect(await sweep(tmp.path), 0,
          reason: 'none of them is empty, so none may be removed');
      for (final e in contents.entries) {
        final d = Directory('${tmp.path}/${e.key}');
        expect(d.existsSync(), isTrue, reason: '${e.key} must survive');
        expect(d.listSync().length, e.value.length,
            reason: '${e.key} lost a file');
      }
    });

    test('a partially emptied dir is kept until it is FULLY empty', () async {
      // The half-cleared case, which is where an `isEmpty`-on-the-dir check and a
      // "does it have any .md" check disagree. A user emptying these by hand will
      // pass through it.
      final d = await dir('curriculum');
      for (final f in ['l0.md', 'l1.md', 'l2.md', 'l3.md']) {
        await File('${d.path}/$f').writeAsString('x');
      }
      for (final f in ['l0.md', 'l1.md', 'l2.md']) {
        await File('${d.path}/$f').delete();
      }
      expect(await sweep(tmp.path), 0,
          reason: 'one file left is not empty');
      await File('${d.path}/l3.md').delete();
      expect(await sweep(tmp.path), 1);
    });

    test('a pack folder is never touched, whatever is in it', () async {
      final pack = await dir('eng-jp');
      await File('${pack.path}/master.md').writeAsString('the prompt');
      await dir('skills'); // empty: this one IS removed
      expect(await sweep(tmp.path), 1);
      expect(File('${pack.path}/master.md').existsSync(), isTrue);
    });

    test('a DISCOVERED pack folder is never touched either', () async {
      // ru-en is not on the list, and a half-written custom pack is exactly the
      // state a user is in when they might have stale folders lying around.
      final pack = await dir('ru-en');
      await File('${pack.path}/README.md').writeAsString('# ru');
      expect(await sweep(tmp.path), 0);
      expect(pack.existsSync(), isTrue);
    });

    test('running twice is harmless', () async {
      await dir('modes');
      await dir('skills');
      expect(await sweep(tmp.path), 2);
      expect(await sweep(tmp.path), 0, reason: 'already gone');
    });

    test('a missing dir is not an error', () async {
      expect(await sweep(tmp.path), 0);
    });
  });
}
