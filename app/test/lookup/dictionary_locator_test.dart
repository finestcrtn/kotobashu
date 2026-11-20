// The dictionary contract for a pair, including a CUSTOM pair.
//
// The promise to the user is: put a zip in your pair's folder and it is used, with
// the same case-insensitive, inflection-aware, fuzzy lookup the shipped pairs get.
// None of that is per-language — the dictionary's own contents decide — so a pair
// nobody has written code for must work by the same path as one that shipped with
// the app.
//
// This was a private method of a widget until now, which meant the promise could
// not be tested. It is `dictionary_locator.dart` now, and these are the tests.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/dictionary_locator.dart';

void main() {
  late Directory tmp;
  late Directory refs;
  late Directory support;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_locator');
    refs = Directory('${tmp.path}/references')..createSync(recursive: true);
    support = Directory('${tmp.path}/support')..createSync(recursive: true);
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// Puts a zip where a learner would put one.
  String dropZip(String packId, String name) {
    final dir = userDictionaryDir(refs, packId)..createSync(recursive: true);
    final f = File('${dir.path}/$name')
      ..writeAsStringSync('PK-not-a-real-zip-but-the-locator-does-not-open-it');
    return f.path;
  }

  group('the folder a user edits is the folder the dictionary goes in', () {
    test('a custom pair resolves to its own references folder', () {
      // A discovered pair IS references/<target>-<native>/, so there is nothing to
      // register: the folder the user already edits for prompts is the one read
      // here.
      final dir = userDictionaryDir(refs, 'de-en');
      expect(
        dir.path.replaceAll(r'\', '/'),
        endsWith('references/de-en/dictionaries'),
      );
    });

    test(
      'a zip dropped there is found, for a pair that shipped with nothing',
      () {
        final zip = dropZip('de-en', 'de-en.zip');
        final plan = planDictionary(
          packId: 'de-en',
          userFiles: [zip],
          bundledFiles: const <String>[],
        );
        expect(plan.hasDictionary, isTrue);
        expect(plan.source, DictionarySource.user);
        expect(plan.filePath, zip);
      },
    );

    test('a custom pair with no dictionary is inert, not broken', () {
      final plan = planDictionary(
        packId: 'xx-yy',
        userFiles: const <String>[],
        bundledFiles: const <String>[],
      );
      expect(plan.hasDictionary, isFalse);
      expect(plan.source, DictionarySource.none);
      expect(plan.reason, contains('lookup disabled'));
    });
  });

  group('precedence', () {
    test("a learner's own dictionary wins over a shipped one", () {
      final mine = dropZip('ru-en', 'mine.zip');
      final plan = planDictionary(
        packId: 'ru-en',
        userFiles: [mine],
        bundledFiles: const <String>['/bundle/shipped.zip'],
      );
      expect(plan.filePath, mine);
      expect(plan.source, DictionarySource.user);
      expect(
        plan.candidates,
        contains('/bundle/shipped.zip'),
        reason: 'the loser is still reported, so a user knows it is ignored',
      );
    });

    test('a shipped one is used when the folder is empty', () {
      final plan = planDictionary(
        packId: 'eng-jp',
        userFiles: const <String>[],
        bundledFiles: const <String>['/bundle/jitendex.zip'],
      );
      expect(plan.filePath, '/bundle/jitendex.zip');
      expect(plan.source, DictionarySource.bundled);
    });

    test('several archives: the first by filename wins, and it is reported', () {
      // Deterministic rather than filesystem-order dependent, and the loser is
      // never silently ignored — otherwise a user who drops two is left wondering.
      dropZip('ru-en', 'b-second.zip');
      final first = dropZip('ru-en', 'a-first.zip');
      final plan = planDictionary(
        packId: 'ru-en',
        userFiles: [first, '${refs.path}/ru-en/dictionaries/b-second.zip'],
        bundledFiles: const <String>[],
      );
      expect(plan.filePath, first);
      expect(plan.candidates, hasLength(2));
      expect(plan.reason, contains('several dictionaries'));
    });

    test('a missing folder is not an error', () {
      final plan = planDictionary(
        packId: 'never-used',
        userFiles: const <String>[],
        bundledFiles: const <String>[],
      );
      expect(plan.hasDictionary, isFalse);
    });
  });

  group('a replaced archive must not keep serving the old database', () {
    // "Drop a zip in the folder" is the whole workflow, so replacing one is what a
    // user does when a dictionary is updated — and the filename almost always
    // stays the same. Without this the new archive is imported once and then
    // ignored forever, silently.
    test('a database older than its archive is rebuilt', () {
      final zip = dropZip('ru-en', 'same-name.zip');
      final dbDir = databaseDir(support, 'ru-en')..createSync(recursive: true);
      final db = File('${dbDir.path}/same-name.db')..writeAsStringSync('old');
      // Make the database clearly older than the archive.
      db.setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 2)));

      final stale = planDictionary(
        packId: 'ru-en',
        userFiles: [zip],
        bundledFiles: const <String>[],
        db: db,
      );
      expect(stale.rebuild, isTrue);

      // A database NEWER than its archive is reused — re-importing 435k rows on
      // every launch would be its own kind of wrong.
      final current = File('${dbDir.path}/current.db')..writeAsStringSync('x');
      current.setLastModifiedSync(
        DateTime.now().add(const Duration(minutes: 1)),
      );
      final fresh = planDictionary(
        packId: 'ru-en',
        userFiles: [zip],
        bundledFiles: const <String>[],
        db: current,
      );
      expect(fresh.rebuild, isFalse);
    });

    test('a missing database is always built', () {
      final zip = dropZip('ru-en', 'new.zip');
      final dbDir = databaseDir(support, 'ru-en')..createSync(recursive: true);
      final plan = planDictionary(
        packId: 'ru-en',
        userFiles: [zip],
        bundledFiles: const <String>[],
        db: File('${dbDir.path}/new.db'),
      );
      expect(plan.rebuild, isTrue);
    });

    test('the database lives under its own pair', () {
      // Two pairs must not share one database — that is the original bug.
      expect(
        databaseDir(support, 'ru-en').path.replaceAll(r'\', '/'),
        endsWith('dictionaries/ru-en'.replaceAll(r'\', '/')),
      );
      expect(
        databaseDir(support, 'eng-jp').path.replaceAll(r'\', '/'),
        endsWith('dictionaries/eng-jp'.replaceAll(r'\', '/')),
      );
    });
  });

  group('the asset folder a shipped pack uses', () {
    test('is per pair, and has to be declared as a leaf', () {
      expect(bundledAssetPrefix('ru-en'), 'assets/packs/ru-en/dictionaries');
      expect(bundledAssetPrefix('eng-jp'), 'assets/packs/eng-jp/dictionaries');
      // Not the pack folder: Flutter does not recurse into a declared asset
      // directory, so `assets/packs/ru-en/` ships master.md and silently drops
      // dictionaries/en-ru.zip. See the build traps.
      expect(bundledAssetPrefix('ru-en'), isNot('assets/packs/ru-en/'));
    });

    test('the shipped archives are actually in the bundle', () {
      for (final pair in ['ru-en', 'eng-jp']) {
        final dir = Directory(
          'build/linux/x64/release/bundle/data/flutter_assets/${bundledAssetPrefix(pair)}',
        );
        if (!dir.existsSync()) continue; // not built yet
        final zips = dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.zip'))
            .toList();
        expect(zips, isNotEmpty, reason: '$pair has no bundled dictionary');
      }
    });
  });
}
