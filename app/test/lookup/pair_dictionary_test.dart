// Per-pair dictionaries: what the dictionary says about itself decides what
// lookup can do.
//
// Every test here defends a specific way this went wrong before, because each
// of those failures is silent -- the app runs, the tap gesture appears, and
// nothing comes up:
//
//  * The alphabet was built from EXPRESSIONS only, so the kana in a reading
//    (鈴木 → すずき) was not in it and a tap on ず was rejected as "not a word
//    character" by the entry that defines it.
//  * The scan expanded a run one character at a time from the run's start, so
//    with a space-separated script a phrase in the middle of a sentence was
//    unreachable rather than missing.
//  * Shrinking was replaced instead of added to, which silently stopped Japanese
//    compounds resolving.
//  * A store with no alphabet resolved nothing while reporting itself ready.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/dictionary_data.dart';
import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/japanese_deinflector.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

/// Writes a Yomitan v3 zip. [rows] are 8-positional term entries.
String writeZip(Directory dir, String name, List<List<dynamic>> rows,
    {String title = 'Test'}) {
  final zip = Archive()
    ..addFile(ArchiveFile.string(
        'index.json',
        jsonEncode(
            {'title': title, 'format': 3, 'revision': 't1', 'sequenced': true})))
    ..addFile(ArchiveFile.string('term_bank_1.json', jsonEncode(rows)));
  final path = '${dir.path}/$name';
  File(path).writeAsBytesSync(ZipEncoder().encode(zip)!);
  return path;
}

TermEntry term(String expression, String reading, String gloss,
        {int sequence = 0}) =>
    TermEntry(
      dictionary: 'test',
      expression: expression,
      reading: reading,
      definitionTags: '',
      rules: '',
      score: 0,
      glossary: [TextGloss(gloss)],
      sequence: sequence,
      termTags: '',
    );

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('kotoba_pair'));
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('the alphabet comes from the dictionary, not from a script test', () {
    test('a kana READING is scannable even though its expression is kanji', () {
      // The bug this exists for: 鈴木 is two kanji, so an expression-only
      // alphabet had no ず in it, and the run guard refused the tap.
      final store = DictionaryStore.open('${tmp.path}/a.db');
      store.insertTerms([term('鈴木', 'すずき', 'Suzuki')]);
      final engine = LookupEngine(store);

      expect(store.isWordChar('ず'.codeUnitAt(0)), isTrue,
          reason: 'the reading is part of the headword');
      expect(store.isWordChar('鈴'.codeUnitAt(0)), isTrue);

      const text = 'すずきです。';
      for (final i in [0, 1, 2]) {
        expect(engine.resolve(text, i)?.primary.expression, '鈴木',
            reason: 'tap @$i must reach the entry whose reading spells it');
      }
      store.close();
    });

    test('deinflection is a no-op on a non-Japanese dictionary', () {
      // There is no language branch anywhere in the engine any more, so the
      // deinflector runs for every dictionary. Measured over all 50,481 headwords
      // of the real English dictionary it produced zero non-identity candidates,
      // because its rules match Japanese inflection and nothing in Latin script.
      //
      // What matters is not that it is harmless but WHY it is harmless: a rule that
      // mapped one English word onto another ("makes" -> "make") would return a
      // real entry from the dictionary and be confidently wrong. This pins that
      // the common cases still do not collide.
      for (final w in ['really', 'makes', 'liked', 'study', 'adding machine', 'ad hoc']) {
        expect(deinflect(w), [w], reason: '"\$w" must gain no variants');
      }
    });

    test('a plain English entry resolves with no language test in the way', () {
      final store = DictionaryStore.open('${tmp.path}/b.db');
      store.insertTerms([term('really', 'really', 'pXFvwno')]);
      expect(LookupEngine(store).resolve('I really liked it', 2), isNotNull);
      store.close();
    });
  });

  group('a space-separated language resolves whole words and phrases', () {
    late DictionaryStore store;
    late LookupEngine engine;

    setUp(() {
      store = DictionaryStore.open('${tmp.path}/d.db');
      store.insertTerms([
        term('adding', 'adding', 'qcef'),
        term('adding machine', 'adding machine', 'qcef zwkpe'),
        term('really', 'really', 'pgbwno'),
        term('ad hoc', 'ad hoc', 'pmc joc'),
        term('film', 'film', 'zwkpe'),
      ]);
      engine = LookupEngine(store);
    });
    tearDown(() => store.close());

    test('a tap inside a word resolves the whole word, not a fragment', () {
      // Tapping the "d" of "adding" used to answer «ding»: the scan grew a
      // suffix from the tap, so whatever started there won.
      for (final i in [11, 12, 13, 14, 15, 16]) {
        final r = engine.resolve('We use an adding machine here.', i);
        expect(r, isNotNull, reason: 'tap @$i must resolve');
        expect(r!.primary.expression, 'adding machine',
            reason: 'the longest phrase covering the tap wins');
      }
    });

    test('a phrase in the MIDDLE of a sentence resolves', () {
      // The failure this pins: a run of Latin-plus-spaces is the whole sentence,
      // so growing a prefix from its start could only ever match a term at the
      // front of it.
      final r = engine.resolve('Could you say it ad hoc?', 18);
      expect(r, isNotNull);
      expect(r!.primary.expression, 'ad hoc');
    });

    test('tapping the space inside a phrase still reaches the phrase', () {
      // 'Could you say it ad hoc?' — index 19 is the gap between the words.
      final r = engine.resolve('Could you say it ad hoc?', 19);
      expect(r?.primary.expression, 'ad hoc');
    });

    test('a single word still resolves when no longer entry covers the tap',
        () {
      expect(engine.resolve('I really liked that film.', 2)?.primary.expression,
          'really');
    });

    test('scripts this dictionary has no headwords for do not resolve', () {
      // The point of a per-pair dictionary: Cyrillic is the learner's native
      // language here and is not something they look up.
      expect(engine.resolve('привет как дела', 0), isNull);
      expect(engine.resolve('東京に行きます', 0), isNull);
      expect(engine.resolve('hello world', 2), isNull,
          reason: 'not in this fixture');
    });
  });

  group('no dictionary means no lookup', () {
    test('a store with no terms resolves nothing and throws nothing', () {
      final store = DictionaryStore.open('${tmp.path}/e.db');
      expect(store.hasAlphabet, isFalse);
      final engine = LookupEngine(store);
      expect(engine.resolve('really liked that film', 2), isNull);
      expect(engine.resolve('すずき', 1), isNull);
      store.close();
    });

    test('a tap outside the text is not an error', () {
      final store = DictionaryStore.open('${tmp.path}/f.db');
      final engine = LookupEngine(store);
      expect(engine.resolve('abc', -1), isNull);
      expect(engine.resolve('abc', 3), isNull);
      expect(engine.resolve('', 0), isNull);
      store.close();
    });
  });

  group('databases built before the alphabet existed', () {
    test('the alphabet survives close and reopen', () {
      final path = '${tmp.path}/g.db';
      final first = DictionaryStore.open(path);
      first.insertTerms([term('really', 'really', 'pgbwno')]);
      first.writeAlphabet();
      first.close();

      // A real launch reopens the database, so an alphabet that only existed in
      // memory would leave lookup dead for the whole session.
      final second = DictionaryStore.open(path);
      expect(second.hasAlphabet, isTrue);
      expect(LookupEngine(second).resolve('I really liked it', 2), isNotNull);
      second.close();
    });

    test('repairAlphabet rebuilds it from the stored rows', () {
      // Models the installed Jitendex database, imported before this existed: 435k
      // rows, no alphabet, and a scan that made every tap resolve nothing.
      final path = '${tmp.path}/h.db';
      final first = DictionaryStore.open(path);
      first.insertTerms([term('really', 'really', 'pgbwno')]);
      first.close(); // no writeAlphabet — exactly the legacy shape

      final second = DictionaryStore.open(path);
      expect(second.hasAlphabet, isFalse);
      // Resolution no longer DEPENDS on the alphabet: the scan is bounded by
      // Unicode letters now, not by the characters this dictionary happens to
      // use. What the alphabet still decides is whether the dictionary's words
      // are delimited, and an empty one leaves that unknown — which is why the
      // repair is still required and still asserted below.
      expect(second.hasDelimitedWords, isFalse);

      expect(second.repairAlphabet(), greaterThan(0));
      expect(LookupEngine(second).resolve('I really liked it', 2), isNotNull);

      // And the repair is persisted, so it is paid once rather than every launch.
      second.close();
      final third = DictionaryStore.open(path);
      expect(third.hasAlphabet, isTrue);
      third.close();
    });

    test('the repair reads readings, not just expressions', () {
      final path = '${tmp.path}/i.db';
      final first = DictionaryStore.open(path);
      first.insertTerms([term('鈴木', 'すずき', 'Suzuki')]);
      first.close();

      final second = DictionaryStore.open(path);
      second.repairAlphabet();
      expect(second.isWordChar('ず'.codeUnitAt(0)), isTrue);
      second.close();
    });
  });

  group('a real Yomitan v3 archive imports and serves its own language', () {
    test('the shipped ru-en dictionary', () {
      final zip = 'assets/packs/ru-en/dictionaries/en-ru.zip';
      if (!File(zip).existsSync()) {
        markTestSkipped('bundled ru-en dictionary not present');
        return;
      }
      final store = DictionaryStore.open('${tmp.path}/ru.db');
      final result = importDictionaryZip(zip, store);
      expect(result.info.termCount, greaterThan(1000));

      // Headwords are English, so the scanner must accept Latin and nothing else.
      expect(store.isWordChar('a'.codeUnitAt(0)), isTrue);
      expect(store.isWordChar('я'.codeUnitAt(0)), isFalse);

      final engine = LookupEngine(store);
      expect(engine.resolve('I really liked that film.', 2), isNotNull);
      expect(engine.resolve('東京に行きます', 0), isNull);
      expect(engine.resolve('привет', 0), isNull);
      store.close();
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
