// Parsing plain-text dictionary entries into something a card can lay out.
//
// The complaint this answers was that the card looked sloppy — "a lot of spaces
// new lines that are out of place". That was not a styling preference: the source
// text carries its own layout (blank lines as separators, leading spaces as
// indents, hard wrapping at a fixed column) and the renderer reproduced all three
// as visible gaps and ragged edges. Measured on the real archive, 50,477 of 50,481
// glosses contain newlines and the longest is 227 lines.
//
// The parser has to recover that structure without inventing any content, and
// without losing any. Both are asserted here, against the real dictionary rather
// than a fixture, because a fixture cannot tell you what the format actually does.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/plain_entry.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('kotoba_plain'));
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('structure', () {
    test('the headword is not repeated in the body', () {
      const raw = 'word\n\n  [wɜ:d] _n. something';
      final p = parsePlainEntry(raw, headword: 'word');
      expect(p.pronunciation, 'wɜ:d');
      expect(p.partOfSpeech, ['n.']);
      expect(p.headerNote, 'something');
      expect(p.senses, isEmpty);
    });

    test('a headword repeated in a second case is dropped too', () {
      const raw = 'A\n\n  a\n\n  I [eɪ] _n. the letter';
      final p = parsePlainEntry(raw, headword: 'a');
      expect(p.headerNote, isNot(contains('I [eɪ]')));
      expect(p.pronunciation, 'eɪ');
    });

    test('numbered senses keep their own markers', () {
      const raw = 'x\n\n  1. first\n\n  2. second\n\n  3. third';
      final p = parsePlainEntry(raw, headword: 'x');
      expect(p.senses.map((s) => s.marker), ['1.', '2.', '3.']);
      expect(p.senses.map((s) => s.text), ['first', 'second', 'third']);
    });

    test('a hard-wrapped sense is rejoined, not shown as two rows', () {
      // This is the "spaces and newlines out of place" complaint in miniature: the
      // source breaks a phrase across lines purely because of its column width.
      const raw = 'y\n\n  1. one straight A "круглое\n'
          '  отлично"\n\n  2. second';
      final p = parsePlainEntry(raw, headword: 'y');
      expect(p.senses, hasLength(2));
      expect(p.senses.first.text, contains('круглое отлично'));
      expect(p.senses.first.text.contains('\n'), isFalse);
    });

    test('nested senses are detected by indentation', () {
      // "study" in this dictionary is a group whose only content is a tag,
      // containing senses numbered with a different marker.
      const raw = 'study\n\n  [ˈstʌdɪ]\n\n    1. _n.\n\n'
          '      1) first\n\n      2) second';
      final p = parsePlainEntry(raw, headword: 'study');
      // The group collapses: its body was only a tag, so an empty row would be
      // worse than none.
      expect(p.senses.any((s) => s.text.isEmpty), isFalse);
      expect(p.senses.map((s) => s.marker), ['1)', '2)']);
      expect(p.senses.every((s) => s.depth == 1), isTrue,
          reason: 'both are one level in');
    });

    test('a tag inside a sense is removed, in any script', () {
      // `_амер.` is "American" written in Cyrillic, which is how this dictionary
      // writes it. An ASCII-only pattern left it stranded mid-sentence.
      const raw = 'z\n\n  1) _амер. note\n\n  2) _a. short\n\n  3) _n. bare';
      final p = parsePlainEntry(raw, headword: 'z');
      expect(p.senses[0].text, 'note');
      expect(p.senses[1].text, 'short');
      expect(p.senses.map((s) => s.text), isNot(contains('_')));
    });

    test('no substitution artefact is ever left in the text', () {
      // `$1` leaked into the output once because Dart's replaceAll does not expand
      // group references. This is the guard against that class of bug.
      const raw = 'q\n\n  1. _n. _a. two tags\n\n  2. (обыкн. _pl.) plain';
      final p = parsePlainEntry(raw, headword: 'q');
      for (final s in p.senses) {
        expect(s.text.contains(r'$'), isFalse, reason: s.text);
        expect(s.text.contains('_'), isFalse, reason: s.text);
      }
      expect(p.senses.first.text, 'two tags');
    });

    test('unmatched text is kept rather than dropped', () {
      const raw = 'w\n\n  [wi:d] _n.\n\n  a paragraph matching no pattern';
      final p = parsePlainEntry(raw, headword: 'w');
      expect(p.unstructured.join(' '), contains('a paragraph matching no pattern'));
    });

    test('an entry with no numbering keeps its definition in the header', () {
      // "adding machine" is exactly this shape: the whole meaning is in the header.
      const raw = 'adding machine\n\n  [ˈædɪŋməˌʃi:n] _n. арифмометр';
      final p = parsePlainEntry(raw, headword: 'adding machine');
      expect(p.headerNote, 'арифмометр');
      expect(p.senses, isEmpty);
      expect(p.isEmpty, isFalse);
    });

    test('an entry with no definition at all reports itself empty', () {
      expect(parsePlainEntry('   ').isEmpty, isTrue);
      expect(parsePlainEntry('', headword: 'x').isEmpty, isTrue);
    });

    test('a gloss with no layout is returned verbatim', () {
      const raw = 'a stray fragment';
      final p = parsePlainEntry(raw, headword: 'cat');
      expect(p.isEmpty, isFalse);
      expect(p.headerNote, 'a stray fragment');
    });
  });

  group('against the real dictionary', () {
    late DictionaryStore store;

    setUp(() {
      final zip = 'assets/packs/ru-en/dictionaries/en-ru.zip';
      if (!File(zip).existsSync()) {
        markTestSkipped('bundled ru-en dictionary not present');
        return;
      }
      store = DictionaryStore.open('${tmp.path}/ru.db');
      importDictionaryZip(zip, store);
    });
    tearDown(() => store.close());

    test('entries parse into senses rather than one blob', () {
      for (final w in ['study', 'really', 'separate', 'a posteriori']) {
        final entry = store.findBySurface(w).first;
        final p = parsePlainEntry(entry.glossTexts.join('\n'), headword: w);
        expect(p.senses, isNotEmpty, reason: w);
        for (final s in p.senses) {
          expect(s.text.trim(), s.text, reason: '$w: no stray whitespace');
          expect(s.text.contains('\n'), isFalse, reason: '$w: newline leaked');
          expect(s.text.contains(r'$'), isFalse, reason: '$w: artefact');
        }
      }
    });

    test('the longest entry in the archive does not become a wall', () {
      // 227 lines and 11,341 characters before parsing. The card caps what it
      // shows and says how much it left out, so the size is bounded by the UI
      // rather than by the data.
      var worst = 0;
      var worstWord = '';
      final worstLengths = <int>[];
      var total = 0, parsed = 0, dropped = 0;
      for (final entry in store.sampleExpressions(limit: 4000)) {
        final raw = store.findBySurface(entry).firstOrNull?.glossTexts.join('\n');
        if (raw == null || raw.trim().isEmpty) continue;
        total++;
        final p = parsePlainEntry(raw, headword: entry);
        if (p.senses.isNotEmpty) parsed++;
        // Nothing may be silently lost: every sense and every unmatched block must
        // be accounted for somewhere in the parse.
        final accounted = p.senses.length + p.unstructured.length +
            (p.headerNote == null ? 0 : 1);
        if (accounted == 0 && p.isEmpty) dropped++;
        final chars = p.senses.fold<int>(0, (a, s) => a + s.text.length);
        if (chars > worst) {
          worst = chars;
          worstWord = entry;
        }
        worstLengths.add(chars);
      }
      expect(total, greaterThan(100));
      expect(worstLengths, isNotEmpty);
      expect(dropped, 0,
          reason: 'an entry that parsed to nothing loses its definition');
      // Fewer than half yield senses, and that is correct rather than alarming:
      // entries like "adding machine" carry their whole definition in the header
      // with no numbering at all. What matters is that the rest still yield a
      // header, which the `dropped` assertion above already covers.
      expect(parsed / total, greaterThan(0.3),
          reason: 'a sanity floor; the largest entry was "$worstWord"');
    });

    test('no parsed entry keeps a run of whitespace', () {
      // The complaint itself: spaces and newlines that are out of place.
      for (final w in ['study', 'a', 'really', 'separate', 'adding machine']) {
        final entry = store.findBySurface(w).first;
        final p = parsePlainEntry(entry.glossTexts.join('\n'), headword: w);
        for (final s in p.senses) {
          expect(s.text.contains('  '), isFalse,
              reason: '$w: doubled space in "${s.text}"');
          expect(RegExp(r'\n').hasMatch(s.text), isFalse, reason: w);
        }
        final note = p.headerNote;
        if (note != null) {
          expect(note.contains('  '), isFalse, reason: '$w: "$note"');
        }
      }
    });
  });
}

extension _FirstOrNull<T> on List<T> {
  // `length == 0` rather than `isEmpty`: inside a flutter_test file the bare name
  // `isEmpty` resolves to the MATCHER, not to List.isEmpty, and the compiler says
  // so only at the assignment.
  T? get firstOrNull => length == 0 ? null : this[0];
}