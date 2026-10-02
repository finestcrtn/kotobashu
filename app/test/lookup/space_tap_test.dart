// Two bugs found by running a USER-CREATED pair, not by writing a test first.
//
// Both concern a tap on a SPACE. A tap lands on a character, and the character
// between two words is the gap — which is a natural thing to hit, and which the
// engine handled two different ways in two different places, both wrong in the
// same direction.
//
// The bug: a tap on a gap was resolved as if it belonged to the word BEFORE it.
// Every candidate span then began at that earlier word, so the only things tried
// were phrases anchored on it. In "Я читаю книгу", tapping the gap before "книгу"
// produced the candidate "читаю книгу" and nothing else: "книгу" itself was never
// looked up, so the word silently did not exist.
//
// It looked correct in testing, because the one space-tap test that existed used
// "ad hoc" — where the word before the gap is also the START of the phrase, so the
// right answer happened to be reachable. The bug only shows when the preceding
// word is not part of the phrase, which is the common case.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/dictionary_data.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

TermEntry _t(String expression, {String gloss = 'g'}) => TermEntry(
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

void main() {
  late Directory tmp;
  late DictionaryStore store;
  late LookupEngine engine;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_space');
    store = DictionaryStore.open('${tmp.path}/s.db');
    store.insertTerms([
      _t('книга'), _t('читаю'), _t('русский'), _t('язык'),
      _t('ad'), _t('hoc'),
      // One multi-word entry, so the dictionary is recognised as delimiting its
      // words — which is what makes a space a boundary at all.
      _t('pro machina'),
    ]);
    engine = LookupEngine(store);
  });

  tearDown(() {
    try {
      store.close();
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('a tap on the gap before a word reaches THAT word', () {
    // "Я читаю книгу" — index 7 is the space before "книгу".
    final r = engine.resolve('Я читаю книгу', 7);
    expect(r, isNotNull, reason: 'the word after the gap must be found');
    expect(r!.primary.expression, 'книга');
  });

  test('and it is the word after the gap, not the one before', () {
    // Explicitly not "читаю": the candidate that used to be produced, and the
    // reason the word was never reached.
    expect(engine.resolve('Я читаю книгу', 7)?.primary.expression,
        isNot('читаю'));
  });

  test('a phrase still wins when it spans the gap', () {
    // The behaviour the existing test covered, which is why the bug survived: here
    // the word before the gap IS the start of the phrase.
    expect(engine.resolve('by pro machina', 4)?.primary.expression,
        'pro machina');
  });

  test('tapping inside the word behaves as before', () {
    expect(engine.resolve('Я читаю книгу', 9)?.primary.expression, 'книга');
    expect(engine.resolve('pro machina', 5)?.primary.expression, 'pro machina');
  });

  test('a gap at the end of a run falls back to the word before it', () {
    // A TRAILING gap has no word after it, so the word before is the answer.
    expect(engine.resolve('книга ', 5)?.primary.expression, 'книга');
  });
}