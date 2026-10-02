// Near matching: when nothing matches, show the closest entry if it is close
// enough — and say that it is a guess.
//
// This is the difference between a dictionary that is usable and one that is not.
// "recieve" is one transposition from "receive"; "langauge" from "language". No
// suffix rule will ever produce either, because a typo is not morphology.
//
// Three things are pinned here, and the first is the dangerous one:
//
//  * a near match is LABELLED, because a confident-looking card that is quietly a
//    guess is worse than no card at all;
//  * the threshold is a plain ratio with no special case for short words, so a
//    three-letter typo is either found or not found depending only on its length;
//  * it is off for a dictionary whose words are not space-delimited, which is read
//    off the dictionary and never from the language — Japanese keeps the
//    rule-based path it already had.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/dictionary_data.dart';
import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/fuzzy.dart';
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

  setUp(() => tmp = Directory.systemTemp.createTempSync('kotoba_fuzzy'));
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('distance', () {
    test('a transposition is ONE edit, which is the whole point', () {
      // Plain Levenshtein scores all of these as 2 and would miss every one of
      // them at any threshold anyone would call strict.
      expect(editDistance('recieve', 'receive', 5), 1);
      expect(editDistance('freind', 'friend', 5), 1);
      expect(editDistance('adn', 'and', 5), 1);
    });

    test('ordinary edits still count as one', () {
      expect(editDistance('seperate', 'separate', 5), 1);
      expect(editDistance('langauge', 'language', 5), 1);
      expect(editDistance('english', 'englsh', 5), 1);
      expect(editDistance('abc', 'abc', 5), 0);
      expect(editDistance('kitten', 'sitting', 5), 3);
    });

    test('the early exits never change the answer', () {
      // The function abandons a search as soon as it knows the distance exceeds
      // the limit, and returning limit+1 instead of the true value is what makes
      // that safe. Removing those exits changed NO test, which means nothing was
      // checking them — so they are checked here, against an independent
      // brute-force implementation written to be obviously correct and slow.
      int brute(String a, String b) {
        final d = List.generate(
            a.length + 1, (i) => List.generate(b.length + 1, (j) => 0));
        for (var i = 0; i <= a.length; i++) {
          d[i][0] = i;
        }
        for (var j = 0; j <= b.length; j++) {
          d[0][j] = j;
        }
        for (var i = 1; i <= a.length; i++) {
          for (var j = 1; j <= b.length; j++) {
            final cost = a[i - 1] == b[j - 1] ? 0 : 1;
            var v = d[i - 1][j] + 1;
            if (d[i][j - 1] + 1 < v) v = d[i][j - 1] + 1;
            if (d[i - 1][j - 1] + cost < v) v = d[i - 1][j - 1] + cost;
            if (i > 1 &&
                j > 1 &&
                a[i - 1] == b[j - 2] &&
                a[i - 2] == b[j - 1] &&
                d[i - 2][j - 2] + 1 < v) {
              v = d[i - 2][j - 2] + 1;
            }
            d[i][j] = v;
          }
        }
        return d[a.length][b.length];
      }

      const words = [
        'cat', 'hat', 'at', 'cart', 'acts', 'cats', 'the', 'teh', 'tech',
        'receive', 'recieve', 'language', 'langauge', 'friend', 'freind',
        'study', 'studies', 'studied', 'a', 'ab', 'abc', 'abcd', '',
      ];
      var checked = 0;
      for (final a in words) {
        for (final b in words) {
          final truth = brute(a, b);
          // With no limit the answer must be exact, whatever the exits do.
          expect(editDistance(a, b, 1 << 20), truth, reason: '"$a" vs "$b"');
          // With a limit it is either the truth or a clean "too far".
          for (final limit in [1, 2, 3]) {
            final got = editDistance(a, b, limit);
            expect(
                got == truth || got == limit + 1, isTrue,
                reason: '"$a" vs "\$b" limit \$limit gave \$got, '
                    'truth \$truth');
            if (truth <= limit) {
              expect(got, truth, reason: '"$a" vs "\$b" limit \$limit');
            }
          }
          checked++;
        }
      }
      expect(checked, 529, reason: '23 words, every pair');
    });

    test('it gives up once the limit is passed rather than lying', () {
      // The return is limit+1, so a caller can never mistake "too far" for a
      // distance and accept it.
      expect(editDistance('abcdefgh', 'zzzzzzzz', 2), 3);
      expect(editDistance('short', 'a', 1), greaterThan(1));
    });
  });

  group('the threshold is a plain ratio', () {
    test('one typo in a long enough word is accepted', () {
      // 1 - 1/7 = 0.857
      expect(similarity('recieve', 'receive', 3), closeTo(6 / 7, 1e-9));
      expect(acceptMatch(score: 0.857, threshold: kDefaultFuzzyThreshold),
          isTrue);
    });

    test('one typo in a short word is not, and that is deliberate', () {
      // One edit in "teh" is 0.67. "the", "tech" and "ted" are all one edit away
      // and cannot be told apart without frequency data this dictionary lacks, so
      // short words must simply be spelled correctly. A rule that rescued them
      // would be picking one of three at random.
      expect(similarity('teh', 'the', 3), closeTo(0.667, 0.01));
      expect(acceptMatch(score: 0.667, threshold: kDefaultFuzzyThreshold),
          isFalse);
    });

    test('1.0 switches the mechanism off', () {
      final store = DictionaryStore.open('${tmp.path}/off.db');
      store.insertTerms([_t('receive'), _t('adding machine')]);
      final engine = LookupEngine(store, fuzzyThreshold: 1.0);
      expect(engine.resolve('recieve', 0), isNull);
      expect(engine.resolve('receive', 0), isNotNull,
          reason: 'exact hits are unaffected by the threshold');
      store.close();
    });
  });

  group('a near match is labelled', () {
    late DictionaryStore store;
    late LookupEngine engine;

    setUp(() {
      store = DictionaryStore.open('${tmp.path}/n.db');
      store.insertTerms([_t('receive'), _t('language'), _t('adding machine')]);
      engine = LookupEngine(store);
    });
    tearDown(() => store.close());

    test('the result says it is a guess and how close', () {
      final r = engine.resolve('recieve', 0);
      expect(r, isNotNull);
      expect(r!.isNearMatch, isTrue);
      expect(r.nearMatch!.expression, 'receive');
      expect(r.nearMatch!.distance, 1);
      expect(r.nearMatch!.score, greaterThanOrEqualTo(kDefaultFuzzyThreshold));
      // The anchor still covers what was tapped, not what matched it.
      expect(r.source, 'recieve');
    });

    test('an exact hit is not labelled', () {
      final r = engine.resolve('receive', 0);
      expect(r!.isNearMatch, isFalse);
      expect(r.nearMatch, isNull);
    });

    test('nothing close stays silent', () {
      expect(engine.resolve('xkcdbr', 0), isNull);
      expect(engine.resolve('Zorblax', 0), isNull);
    });
  });

  group('it does not run for a dictionary that does not delimit words', () {
    test('a dictionary without spaces in its headwords never near-matches', () {
      // The gate is `hasDelimitedWords`, read off the dictionary. Jitendex has no
      // space in any of its 435,448 expressions, so Japanese is excluded without a
      // single word about Japanese appearing in the lookup path.
      final jp = DictionaryStore.open('${tmp.path}/jp.db');
      jp.insertTerms([_t('勉強'), _t('する'), _t('本'), _t('質')]);
      expect(jp.hasDelimitedWords, isFalse);
      final engine = LookupEngine(jp);
      expect(engine.fuzzyEnabled, isFalse);
      // Japanese still resolves — through the rule-based path, which is the whole
      // point of leaving it alone. "勉強し" conjugates to 勉強. What must not
      // happen is a NEAR match, and that is asserted directly rather than inferred
      // from a null.
      expect(engine.resolve('勉強し', 0)?.isNearMatch, isFalse);
      expect(engine.resolve('勉強し', 0)?.primary.expression, '勉強');
      jp.close();
    });

    test('a dictionary with phrases does near-match', () {
      final en = DictionaryStore.open('${tmp.path}/en.db');
      en.insertTerms([_t('receive'), _t('adding machine')]);
      expect(en.hasDelimitedWords, isTrue);
      expect(LookupEngine(en).fuzzyEnabled, isTrue);
      en.close();
    });

    test('an explicit setting overrides the dictionary', () {
      final jp = DictionaryStore.open('${tmp.path}/jp2.db');
      jp.insertTerms([_t('勉強'), _t('本'), _t('質')]);
      expect(LookupEngine(jp, fuzzyEnabled: true).fuzzyEnabled, isTrue);
      jp.close();
    });
  });

  group('inflection and near matching do not compete', () {
    late DictionaryStore store;
    late LookupEngine engine;

    setUp(() {
      store = DictionaryStore.open('${tmp.path}/c.db');
      // "study" and "studied" are BOTH entries, which is what makes this the
      // interesting case.
      store.insertTerms([_t('study'), _t('studied'), _t('beginning'),
                        _t('adding machine')]);
      engine = LookupEngine(store);
    });
    tearDown(() => store.close());

    test('a suffix rule wins even when a nearer word exists', () {
      // "studies" is two edits from "study" and one edit from "studied". Distance
      // prefers "studied"; the rule knows better. Letting the two compete was
      // tried and answered this wrongly.
      final r = engine.resolve('studies', 0);
      expect(r?.primary.expression, 'study');
      expect(r?.isNearMatch, isFalse);
    });

    test('near matching still speaks when no rule applies', () {
      expect(engine.resolve('begining', 0)?.isNearMatch, isTrue);
    });
  });

  group('the real dictionary', () {
    test('typos resolve, and the threshold decides how far', () {
      final zip = 'assets/packs/ru-en/dictionaries/en-ru.zip';
      if (!File(zip).existsSync()) {
        markTestSkipped('bundled ru-en dictionary not present');
        return;
      }
      final store = DictionaryStore.open('${tmp.path}/ru.db');
      importDictionaryZip(zip, store);

      final near = LookupEngine(store);
      expect(near.resolve('recieve', 0)?.primary.expression, 'receive');
      expect(near.resolve('langauge', 0)?.primary.expression, 'language');
      expect(near.resolve('recieve', 0)?.isNearMatch, isTrue);
      expect(near.resolve('xkcdbr', 0), isNull);

      // And the same word at the threshold this started at: nothing under ten
      // characters qualifies, which is why the default is lower.
      final strict = LookupEngine(store, fuzzyThreshold: 0.90);
      expect(strict.resolve('recieve', 0), isNull,
          reason: 'one edit in a seven-letter word is 0.86');
      store.close();
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}