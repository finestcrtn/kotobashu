import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/memory/memory_update.dart';
import 'package:kotoba/src/core/brain/memory/user_profile_file.dart';
import 'package:kotoba/src/core/storage/app_storage.dart';

Future<Directory> _tmp(String prefix) async {
  final d = await Directory.systemTemp.createTemp(prefix);
  addTearDown(() => d.delete(recursive: true));
  return d;
}

Future<UserProfileFile> _profile(Directory dir) async {
  final refs = Directory('${dir.path}/references');
  await refs.create(recursive: true);
  final p = UserProfileFile('${refs.path}/user.md');
  await p.load();
  return p;
}

void main() {
  group('UserProfileFile', () {
    test('load returns the template on a missing file', () async {
      final dir = await _tmp('kup_missing');
      final p = await _profile(dir);
      expect(p.content, UserProfileFile.defaultTemplate);
    });

    test('applyUpdate appends bullets under the auto section', () async {
      final dir = await _tmp('kup_apply');
      final p = await _profile(dir);

      await p.applyUpdate(const MemoryUpdate(topics: ['verbs']));

      expect(p.content, contains('## Learning history (auto)'));
      expect(p.content, contains('- topics: verbs'));
      // The user-owned top is untouched.
      expect(p.content, contains('- Level: 1'));
    });

    test('scalar profile facts replace older lines of the same key', () async {
      final dir = await _tmp('kup_scalar');
      final p = await _profile(dir);
      await p.applyUpdate(const MemoryUpdate(user: {'level': 3}));
      expect(p.content, contains('- level: 3'));

      await p.applyUpdate(const MemoryUpdate(user: {'level': 4}));
      expect(p.content, isNot(contains('- level: 3')));
      expect(p.content, contains('- level: 4'));
    });

    test('dedupes identical bullets', () async {
      final dir = await _tmp('kup_dedupe');
      final p = await _profile(dir);
      await p.applyUpdate(const MemoryUpdate(notes: ['essential']));
      await p.applyUpdate(const MemoryUpdate(notes: ['essential', 'extra']));

      expect('- notes: essential'.allMatches(p.content).length, 1);
      expect(p.content, contains('- notes: extra'));
    });

    test('enforceCap trims oldest auto bullets, keeps user parts', () async {
      final dir = await _tmp('kup_cap');
      final p = await _profile(dir);
      final big = '# User profile\n\n- Level: 1\n\n'
          '## Learning history (auto)\n'
          '${List.generate(400, (i) => '- topics: t$i').join('\n')}';
      await p.persist(big);

      final stillOver = await p.enforceCap();

      expect(p.content.length, lessThanOrEqualTo(UserProfileFile.capChars));
      expect(p.content, contains('- Level: 1')); // user-owned kept
      expect(p.content, contains('## Learning history (auto)'));
      expect(stillOver, isFalse);
    });

    test('load injects missing target/native language lines into an old profile',
        () async {
      final dir = await _tmp('kup_lang');
      final refs = Directory('${dir.path}/references');
      await refs.create(recursive: true);
      final f = File('${refs.path}/user.md');
      await f.writeAsString('# User profile\n\n- Level: 2\n- Politeness: formal\n');
      final p = UserProfileFile(f.path);

      await p.load();

      expect(p.content, contains('- Target language: Japanese'));
      expect(p.content, contains('- Native language: English'));
      // Persisted to disk once.
      expect(await f.readAsString(), contains('- Target language: Japanese'));
    });

    test('reset restores the fresh template', () async {
      final dir = await _tmp('kup_reset');
      final p = await _profile(dir);
      await p.applyUpdate(const MemoryUpdate(topics: ['verbs']));
      expect(p.content, contains('- topics: verbs'));

      await p.reset();
      expect(p.content, UserProfileFile.defaultTemplate);
    });

    test('level() reads the profile and setLevel rewrites it atomically',
        () async {
      final dir = await _tmp('kup_level');
      final refs = Directory('${dir.path}/references');
      await refs.create(recursive: true);
      final f = File('${refs.path}/user.md');
      await f.writeAsString(
        '# User profile\n\n- Level: 1\n- Politeness: formal\n',
      );
      final p = UserProfileFile(f.path);
      await p.load();

      expect(p.level(), 1);

      await p.setLevel(3);
      expect(p.level(), 3);
      expect(f.readAsStringSync(), contains('- Level: 3'));

      // Out of range clamps to 0..3.
      await p.setLevel(99);
      expect(p.level(), 3);
    });

    test('migrateLegacy folds old JSON memory into user.md once', () async {
      final dir = await _tmp('kup_migrate');
      final storage = AppStorage(dir.path);
      await storage.init();
      final memDir =
          Directory(File(storage.userMemoryFile().path).parent.path);
      await memDir.create(recursive: true);
      await File(storage.userMemoryFile().path)
          .writeAsString('{"level":2,"goals":["travel"]}');
      await File(storage.brainMemoryFile().path)
          .writeAsString('{"learned":["katakana"]}');

      final refs = Directory('${dir.path}/references');
      await refs.create(recursive: true);
      final p = UserProfileFile('${refs.path}/user.md');
      await p.load();
      await p.migrateLegacy(storage);

      expect(p.content, contains('- level: 2'));
      expect(p.content, contains('- goals: travel'));
      expect(p.content, contains('- learned: katakana'));
      // Legacy files removed.
      expect(await storage.userMemoryFile().exists(), isFalse);
      expect(await memDir.exists(), isFalse);
    });
  });
}