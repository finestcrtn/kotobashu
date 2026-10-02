// Two reported bugs, both of which looked like "the dictionary is missing".
//
// 1) CASE. Tapping "What" answered "hat"; ALL CAPS were ignored; "I" never
//    resolved. Three symptoms, and only the first was obvious.
//
//    The dictionary stores headwords in one case — all 50,481 of the ru-en
//    dictionary are lowercase — while the learner's text is not. So this is a
//    matching failure, not a data failure.
//
// 2) FRAGMENTS. A tap that finds no whole word must find NOTHING. Answering with
//    a different word nested inside the tapped one is worse than being silent,
//    because it is confidently wrong and the learner has no way to tell.
//
// Both bugs have the same shape and both were silent, so both are pinned here
// rather than left to the probe tools.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/dictionary_data.dart';
import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

void main() {
  late Directory tmp;
  late DictionaryStore store;
  late LookupEngine engine;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_case');
    store = DictionaryStore.open('${tmp.path}/d.db');
    store.insertTerms([
      _t('what', 'xaj'),
      _t('hat', 'pqs'),
      _t('at', 'zns'),
      _t('hello', 'nzs'),
      _t('i', 'c'),
      _t('this', 'ejz'),
      _t('test', 'jns'),
      _t('english', 'aemzy'),
      _t('adding machine', 'nzs xpsme'),
      _t('ad hoc', 'zq lqf'),
    ]);
    engine = LookupEngine(store);
  });

  tearDown(() {
    try {
      store.close();
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('case does not matter', () {
    test('a capitalised word resolves to its lowercase entry', () {
      expect(engine.resolve('What', 0)?.primary.expression, 'what');
      expect(engine.resolve('WHAT', 2)?.primary.expression, 'what');
      expect(engine.resolve('wHaT', 1)?.primary.expression, 'what');
      expect(engine.resolve('Hello', 0)?.primary.expression, 'hello');
      expect(engine.resolve('HELLO', 4)?.primary.expression, 'hello');
    });

    test('a single capital letter resolves — "I" used to be invisible', () {
      expect(engine.resolve('I am here', 0)?.primary.expression, 'i');
    });

    test('an ALL CAPS sentence resolves from every word in it', () {
      expect(engine.resolve('THIS IS A TEST', 0)?.primary.expression, 'this');
      expect(engine.resolve('THIS IS A TEST', 10)?.primary.expression, 'test');
    });

    test('the scanner accepts capitals at all', () {
      // The half-fix this guards: matching was made case-insensitive while the
      // alphabet still knew only lowercase letters, so a capital was rejected as
      // "not a word character" BEFORE any query ran. Lookup then worked on
      // lowercase text and silently failed on a sentence — the most misleading
      // possible outcome, since it looks like a data problem.
      expect(store.isWordChar('W'.codeUnitAt(0)), isTrue);
      expect(store.isWordChar('H'.codeUnitAt(0)), isTrue);
      expect(store.isWordChar('I'.codeUnitAt(0)), isTrue);
      expect(store.isWordChar('Я'.codeUnitAt(0)), isFalse,
          reason: 'a script with no headwords stays out');
    });

    test('the alphabet records case variants of what is stored', () {
      final fresh = DictionaryStore.open('${tmp.path}/x.db');
      fresh.insertTerms([_t('London', 'pqs')]);
      expect(fresh.isWordChar('L'.codeUnitAt(0)), isTrue);
      expect(fresh.isWordChar('l'.codeUnitAt(0)), isTrue);
      fresh.close();
    });

    test('display keeps the dictionary\'s own casing', () {
      // Matching folds; the entry the learner sees is the one stored, not the
      // folded query — otherwise "English" would be shown back as "english".
      final fresh = DictionaryStore.open('${tmp.path}/y.db');
      fresh.insertTerms([_t('London', 'pqs')]);
      expect(LookupEngine(fresh).resolve('LONDON', 0)?.primary.expression,
          'London');
      fresh.close();
    });
  });

  group('a tap never answers with a fragment', () {
    test('"What" does not answer "hat"', () {
      // The reported bug verbatim. Case-insensitive matching makes this resolve
      // correctly on its own, but the fragment rule is what makes it impossible
      // to regress: even if matching broke again, nothing nested inside "What"
      // can be returned.
      final r = engine.resolve('What', 1);
      expect(r?.primary.expression, 'what');
    });

    test('a word that is not in the dictionary resolves to nothing', () {
      expect(engine.resolve('athelete', 0), isNull);
      expect(engine.resolve('Zorblax', 3), isNull);
      expect(engine.resolve('zz athelete zz', 5), isNull);
    });

    test('a nested shorter word is never the answer', () {
      // "at" is a real entry inside "athelete". Both candidate families could
      // reach it: shrinking the run from its start, and the forward scan from the
      // tap. Each had to be stopped separately — narrowing one left the other.
      expect(store.findBySurface('at'), hasLength(1),
          reason: 'the nested word is genuinely in the dictionary');
      expect(engine.resolve('athelete', 0), isNull);
      expect(engine.resolve('athelete', 8), isNull);
      expect(engine.resolve('at', 0)?.primary.expression, 'at',
          reason: 'the word itself still resolves');
    });

    test('phrases still win over the word inside them', () {
      expect(engine.resolve('We use an adding machine here.', 12)
          ?.primary.expression, 'adding machine');
      expect(engine.resolve('Could you say it ad hoc?', 18)
          ?.primary.expression, 'ad hoc');
    });
  });

  group('the dictionary says whether its words are delimited', () {
    test('a dictionary with phrases delimits its words', () {
      expect(store.hasDelimitedWords, isTrue);
    });

    test('a dictionary without spaces does not', () {
      // Japanese has no spaces in its headwords, which is what keeps the forward
      // scan alive for へ and です and lets a run shrink to the headword inside
      // it. This is read off the dictionary, never assumed from the language.
      final jp = DictionaryStore.open('${tmp.path}/jp.db');
      jp.insertTerms([_t('勉強', 'bang'), _t('へ', 'e')]);
      expect(jp.hasDelimitedWords, isFalse);
      // Shrinking inside the run is what resolves a Japanese compound, and it
      // only reaches the headword from a tap the headword covers — the run has
      // to shrink to a length that still spans the tap.
      for (final i in [0, 1]) {
        expect(LookupEngine(jp).resolve('勉強しています', i)
            ?.primary.expression, '勉強', reason: 'tap @$i');
      }
      expect(LookupEngine(jp).resolve('本質的に', 1), isNull,
          reason: 'and nothing is invented from a longer word');
      jp.close();
    });
  });

  group('the real dictionary', () {
    test('capitalised text resolves against the shipped ru-en zip', () {
      final zip = 'assets/packs/ru-en/dictionaries/en-ru.zip';
      if (!File(zip).existsSync()) {
        markTestSkipped('bundled ru-en dictionary not present');
        return;
      }
      final fresh = DictionaryStore.open('${tmp.path}/ru.db');
      importDictionaryZip(zip, fresh);
      final e = LookupEngine(fresh);
      // Every headword in this dictionary is lowercase, so these four only
      // resolve if case genuinely stopped mattering.
      expect(e.resolve('What', 1)?.primary.expression, 'what');
      expect(e.resolve('THIS IS A TEST', 10)?.primary.expression, 'test');
      expect(e.resolve('Hello', 0)?.primary.expression, 'hello');
      expect(e.resolve('I', 0)?.primary.expression, 'i');
      // A word that is not in it must not answer with something from INSIDE it.
      // "athelete" does get answered, but by "athlete" — one edit away and a real
      // entry — which is a near match rather than a fragment, and is labelled as
      // such so the learner can see it is a guess.
      final near = e.resolve('athelete', 0);
      expect(near?.isNearMatch, isTrue);
      expect(near?.primary.expression, 'athlete');
      expect(near?.nearMatch?.distance, 1);
      // Nothing close at all stays silent.
      expect(e.resolve('Zorblax', 0), isNull);
      fresh.close();
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}

TermEntry _t(String expression, String gloss) => TermEntry(
      dictionary: 'test',
      expression: expression,
      reading: expression,
      definitionTags: '',
      rules: '',
      score: 0,
      glossary: [TextGloss(gloss)],
      sequence: 0,
      termTags: '',
    );