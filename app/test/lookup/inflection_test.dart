// Inflection: tapping "jobs" must find "job".
//
// The report was that plurals fail while the singular works — "jobs" gives nothing,
// "job" gives an answer. A learner meets that on the second word of almost every
// sentence, so it is the difference between a dictionary that is usable and one
// that is not.
//
// Three properties are pinned here, and the third is the one that makes the first
// two safe:
//
//  * the surface form is never degraded into a different word;
//  * a candidate is only ever accepted if it exists in the dictionary, so a wrong
//    guess is silence and never a wrong translation;
//  * nothing in the engine is language-specific — a dictionary is added by
//    dropping a zip into a folder.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/dictionary_data.dart';
import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/inflection.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

TermEntry _t(String expression) => TermEntry(
      dictionary: 'test',
      expression: expression,
      reading: expression,
      definitionTags: '',
      rules: '',
      score: 0,
      glossary: [TextGloss('g')],
      sequence: 0,
      termTags: '',
    );

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('kotoba_infl'));
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('an inflected form finds its base', () {
    late DictionaryStore store;
    late LookupEngine engine;

    setUp(() {
      store = DictionaryStore.open('${tmp.path}/i.db');
      store.insertTerms([
        _t('job'), _t('car'), _t('study'), _t('try'), _t('watch'),
        _t('happy'), _t('quickly'), _t('big'), _t('this'), _t('is'),
        _t('hat'), _t('at'), _t('i'), _t('glass'), _t('box'),
        // One multi-word entry. Its presence is what tells the engine this
        // dictionary's language separates its words with spaces, which is what
        // stops "athelete" answering "at". Real word-boundary evidence, not a
        // flag about the language.
        _t('adding machine'),
      ]);
      engine = LookupEngine(store);
    });
    tearDown(() => store.close());

    test('the reported case: jobs finds job', () {
      expect(store.findBySurface('jobs'), isEmpty,
          reason: 'the dictionary stores base forms only');
      expect(engine.resolve('jobs', 0)?.primary.expression, 'job');
    });

    test('case still does not matter on the way in', () {
      for (final w in ['jobs', 'Jobs', 'JOBS', 'jObS']) {
        expect(engine.resolve(w, 0)?.primary.expression, 'job', reason: w);
      }
    });

    test('the regular English endings', () {
      final cases = {
        'cars': 'car',
        'studies': 'study',
        'studied': 'study',
        'tries': 'try',
        'watched': 'watch',
        'boxes': 'box',
      };
      cases.forEach((inflected, base) {
        expect(engine.resolve(inflected, 0)?.primary.expression, base,
            reason: '$inflected → $base');
      });
    });

    test('a word the dictionary HAS is never degraded into another one', () {
      // "is" minus "s" is "i", and "i" is a real entry here. If the surface form
      // were not tried first, the verb would answer with the letter.
      expect(engine.resolve('is', 0)?.primary.expression, 'is');
      expect(engine.resolve('this', 0)?.primary.expression, 'this');
      expect(engine.resolve('at', 0)?.primary.expression, 'at');
      expect(engine.resolve('hat', 0)?.primary.expression, 'hat');
    });

    test('a word that is neither form resolves to nothing', () {
      // Not to a fragment, and not to a shorter real word found by accident.
      for (final w in ['Zorblax', 'athelete', 'qqqq']) {
        expect(engine.resolve(w, 0), isNull, reason: w);
      }
    });

    test('a double plural resolves to nothing, and that is deliberate', () {
      // "glassess" could be read as "glass", but reaching it requires letting a
      // run shrink to a shorter word inside the tapped one — the exact move that
      // answers "at" for "athelete" and "hat" for "What". Fragment suppression
      // wins: the two rules cannot both hold, and a fragment is the worse answer
      // because it looks right.
      expect(engine.resolve('glassess', 0), isNull);
    });

    test('fragment suppression needs evidence that words are delimited', () {
      // Stated rather than hidden: with no phrase in the dictionary and a
      // single tapped word carrying no space, there is nothing to say the script
      // separates its words, so the run may shrink to "at". Every real case has
      // the evidence — a phrase in the dictionary, or a sentence around the tap.
      final bare = DictionaryStore.open('${tmp.path}/bare.db');
      bare.insertTerms(['at', 'athelete'.substring(0, 2)].map((e) => _t(e)).toList());
      expect(bare.hasDelimitedWords, isFalse);
      bare.close();
    });

    test('a stem is never stripped below two characters', () {
      // Without the floor, "is" minus "s" is "i".
      expect(baseForms('is'), isNot(contains('i')));
      expect(baseForms('us'), isNot(contains('u')));
      expect(baseForms('ats'), contains('at'));
    });

    test('the most specific rule wins, not the first that matches', () {
      // "studies" ends in both "ies" and "s". Stripping "s" leaves "studie",
      // which is in no dictionary, so the wrong rule produces nothing rather than
      // a wrong answer — but "study" must still be reached.
      // The rule set DOES yield 'studie' from the -s rule. That is fine and
      // invisible: a candidate is only accepted if the dictionary has it, and
      // 'studie' is in no dictionary. What matters is that 'study' is produced
      // first, so it is the one that gets accepted.
      final forms = baseForms('studies');
      expect(forms.first, 'study');
      expect(engine.resolve('studies', 0)?.primary.expression, 'study');
    });
  });

  group('no language is named anywhere in the engine', () {
    test('the source of the engine and inflection mentions no language gate', () {
      // A cheap structural guard, but it is the one that matters here: the whole
      // reason a dictionary can be added by dropping a zip in a folder is that
      // nothing branches on what the language is.
      for (final f in ['lookup_engine.dart', 'inflection.dart']) {
        // Comments are stripped first. These files DISCUSS the Japanese gate they
        // used to have, and a grep that cannot tell prose from code either fails
        // on its own documentation or gets loosened until it proves nothing.
        final src = File('lib/src/features/lookup/$f')
            .readAsStringSync()
            .split('\n')
            .where((l) => !l.trimLeft().startsWith('//'))
            .join('\n');
        for (final banned in ['target ==', 'nativeLang', "== 'ja'", 'isJapanese']) {
          expect(src.contains(banned), isFalse,
              reason: '$f must not decide anything by language ($banned)');
        }
      }
    });
  });

  group('a dictionary that declares its own rules is governed by them', () {
    test('transforms.json is read and applied', () {
      // Built by hand in the Yomitan shape. This is the path that lets a language
      // outside the universal table bring its own morphology with no code change.
      final transforms = {
        'transforms': {'plural': ['plural-s']},
        'transformRules': {
          'plural-s': [
            {'side': 'suffix', 'pattern': 'n', 'replace': ''},
          ],
        },
      };
      final zip = Archive()
        ..addFile(ArchiveFile.string('index.json', jsonEncode({
              'title': 'Declared',
              'format': 3,
              'revision': '1',
              'sequenced': true,
            })))
        ..addFile(ArchiveFile.string(
            'transforms.json', jsonEncode(transforms)))
        ..addFile(ArchiveFile.string('term_bank_1.json', jsonEncode([
              ['hund', 'hund', '', '', 0, ['dog'], 1, ''],
              ['katze', 'katze', '', '', 0, ['cat'], 2, ''],
            ])));
      final path = '${tmp.path}/declared.zip';
      File(path).writeAsBytesSync(ZipEncoder().encode(zip)!);

      final store = DictionaryStore.open('${tmp.path}/d.db');
      importDictionaryZip(path, store);
      expect(store.declaredTransforms, isNotEmpty,
          reason: 'the dictionary shipped rules and they must be recorded');

      // "katzen" is not an entry; the declared rule strips the n.
      expect(LookupEngine(store).resolve('katzen', 0)?.primary.expression,
          'katze');
      store.close();
    });

    test('a dictionary with no rules still gets the universal table', () {
      final zip = Archive()
        ..addFile(ArchiveFile.string('index.json', jsonEncode({
              'title': 'Plain',
              'format': 3,
              'revision': '1',
              'sequenced': true,
            })))
        ..addFile(ArchiveFile.string('term_bank_1.json', jsonEncode([
              ['dog', 'dog', '', '', 0, ['x'], 1, ''],
            ])));
      final path = '${tmp.path}/plain.zip';
      File(path).writeAsBytesSync(ZipEncoder().encode(zip)!);

      final store = DictionaryStore.open('${tmp.path}/p.db');
      importDictionaryZip(path, store);
      expect(store.declaredTransforms, isEmpty);
      // No rule for the German plural here, and the universal table does not
      // invent one — but the dictionary still imports and still looks up.
      expect(LookupEngine(store).resolve('dog', 0)?.primary.expression, 'dog');
      store.close();
    });

    test('a malformed transforms.json does not fail the import', () {
      // The dictionary is still perfectly usable through the universal table, so
      // a broken rules file must cost the rules and nothing else.
      final zip = Archive()
        ..addFile(ArchiveFile.string('index.json', jsonEncode({
              'title': 'Broken',
              'format': 3,
              'revision': '1',
              'sequenced': true,
            })))
        ..addFile(ArchiveFile.string('transforms.json', '{not json'))
        ..addFile(ArchiveFile.string('term_bank_1.json', jsonEncode([
              ['dog', 'dog', '', '', 0, ['x'], 1, ''],
              ['dogs', 'dogs', '', '', 0, ['y'], 2, ''],
            ])));
      final path = '${tmp.path}/broken.zip';
      File(path).writeAsBytesSync(ZipEncoder().encode(zip)!);

      final store = DictionaryStore.open('${tmp.path}/b.db');
      importDictionaryZip(path, store);
      expect(store.declaredTransforms, isEmpty);
      expect(LookupEngine(store).resolve('dogs', 0)?.primary.expression, 'dogs');
      store.close();
    });
  });

  group('the real dictionary', () {
    test('plurals and inflections resolve against the shipped ru-en zip', () {
      final zip = 'assets/packs/ru-en/dictionaries/en-ru.zip';
      if (!File(zip).existsSync()) {
        markTestSkipped('bundled ru-en dictionary not present');
        return;
      }
      final store = DictionaryStore.open('${tmp.path}/ru.db');
      importDictionaryZip(zip, store);
      final e = LookupEngine(store);
      // The dictionary stores no plurals at all — "jobs", "cars" and "books" are
      // all absent while "job", "car" and "book" are present — so these four can
      // only resolve if inflection works at all.
      expect(store.findBySurface('jobs'), isEmpty);
      expect(e.resolve('jobs', 0)?.primary.expression, 'job');
      expect(e.resolve('JOBS', 0)?.primary.expression, 'job');
      expect(e.resolve('studies', 0)?.primary.expression, 'study');
      // And a word that is neither must stay silent.
      expect(e.resolve('Zorblax', 0), isNull);
      store.close();
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}