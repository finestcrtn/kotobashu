// Stage 6 gate: the mistake bank is scoped to a language pair, without losing a
// single existing record.
//
// The design choice under test is "a `pair` field on each record, one file" over
// "a mistake bank per pair". The field wins because it needs no migration and
// keeps the history — but it introduces a failure the per-file version cannot
// have: `original` is the dedup key, and keyed on `original` alone two pairs'
// corrections of the same string merge into one card carrying both explanations.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/mistake_store.dart';

void main() {
  late Directory tmp;
  late MistakeStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mistake_pair');
    store = MistakeStore('${tmp.path}/mistakes_log.jsonl');
    await store.load();
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('dedup is scoped to the pair', () {
    test('the same string in two pairs is two cards', () async {
      await store.addOrBump(
        original: '私は学校に行きます',
        corrected: '学校に行きます',
        explanations: 'particles: に',
        pair: 'ja-en',
      );
      await store.addOrBump(
        original: 'Я иду в школу',
        corrected: 'Я иду в школу',
        explanations: 'nothing wrong',
        pair: 'ru-en',
      );
      // Different strings would pass even with a broken key, so use the SAME
      // text in both pairs: the case that must not merge.
      await store.addOrBump(
        original: 'same text',
        corrected: 'corrected one way',
        explanations: 'the ja explanation',
        pair: 'ja-en',
      );
      await store.addOrBump(
        original: 'same text',
        corrected: 'corrected another way',
        explanations: 'the ru explanation',
        pair: 'ru-en',
      );
      expect(store.entriesFor('ja-en'), hasLength(2));
      expect(store.entriesFor('ru-en'), hasLength(2));

      final ja = store.entriesFor('ja-en').firstWhere((e) => e.original == 'same text');
      final ru = store.entriesFor('ru-en').firstWhere((e) => e.original == 'same text');
      expect(ja.explanations, 'the ja explanation');
      expect(ru.explanations, 'the ru explanation');
      expect(ja.count, 1);
      expect(ru.count, 1);
    });

    test('a repeat in the SAME pair still bumps rather than duplicating',
        () async {
      // The other half: scoping the key must not break the bump.
      await store.addOrBump(
          original: 'x', corrected: 'y', explanations: 'e', pair: 'ja-en');
      await store.addOrBump(
          original: 'x', corrected: 'y2', explanations: 'e2', pair: 'ja-en');
      expect(store.entriesFor('ja-en'), hasLength(1));
      expect(store.entriesFor('ja-en').single.count, 2);
      expect(store.entriesFor('ja-en').single.explanations, 'e2');
    });

    test('a repeat with no pair still behaves exactly as it always did', () async {
      // Untagged records match untagged records, so the pre-Phase-21 behaviour
      // is preserved for anything written before the field existed.
      await store.addOrBump(original: 'x', corrected: 'y', explanations: 'e');
      await store.addOrBump(original: 'x', corrected: 'y2', explanations: 'e2');
      expect(store.entries, hasLength(1));
      expect(store.entries.single.count, 2);
      expect(store.entries.single.pair, isNull);
    });

    test('a tagged record does not swallow an untagged one', () async {
      await store.addOrBump(original: 'x', corrected: 'y', explanations: 'old');
      await store.addOrBump(
          original: 'x', corrected: 'y', explanations: 'new', pair: 'ja-en');
      expect(store.entries, hasLength(2),
          reason: 'the new tagged record must not bump the legacy one');
    });
  });

  group('existing history is never hidden', () {
    test('an untagged record shows for EVERY pair', () async {
      // The failure that would be far worse than a wrong card: a user's history
      // vanishing the moment they switch language.
      await store.addOrBump(original: 'old', corrected: 'c', explanations: 'e');
      expect(store.entriesFor('ja-en'), hasLength(1));
      expect(store.entriesFor('ru-en'), hasLength(1));
      expect(store.entriesFor('de-en'), hasLength(1));
      expect(store.entriesFor(null), hasLength(1));
    });

    test('a tagged record shows for its pair and no other', () async {
      await store.addOrBump(
          original: 'x', corrected: 'c', explanations: 'e', pair: 'ja-en');
      expect(store.entriesFor('ja-en'), hasLength(1));
      expect(store.entriesFor('ru-en'), isEmpty);
    });

    test('belongsTo states the rule directly', () {
      const untagged = MistakeEntry(
        original: 'a', corrected: 'b', explanations: 'c', timestamp: 0);
      const tagged = MistakeEntry(
          original: 'a',
          corrected: 'b',
          explanations: 'c',
          timestamp: 0,
          pair: 'ja-en');
      expect(untagged.belongsTo('ja-en'), isTrue);
      expect(untagged.belongsTo('ru-en'), isTrue);
      expect(untagged.belongsTo(null), isTrue);
      expect(tagged.belongsTo('ja-en'), isTrue);
      expect(tagged.belongsTo('ru-en'), isFalse);
      expect(tagged.belongsTo(null), isTrue, reason: 'no pair = no filter');
    });

    test('the summary count matches the list it describes', () async {
      await store.addOrBump(
          original: 'a', corrected: 'x', explanations: 'e', pair: 'ja-en');
      await store.addOrBump(
          original: 'a', corrected: 'y', explanations: 'e', pair: 'ja-en');
      await store.addOrBump(
          original: 'b', corrected: 'z', explanations: 'e', pair: 'ru-en');
      expect(store.entriesFor('ja-en'), hasLength(1));
      expect(store.totalCountFor('ja-en'), 2,
          reason: 'one card, two occurrences — the two must agree');
      expect(store.entriesFor('ru-en'), hasLength(1));
      expect(store.totalCountFor('ru-en'), 1);
    });
  });

  group('it round-trips on disk', () {
    test('the pair survives a save and a reload', () async {
      await store.addOrBump(
          original: 'x',
          corrected: 'y',
          explanations: 'e',
          pair: 'ru-en',
          timestamp: 1000);
      final reread = MistakeStore(store.path);
      await reread.load();
      expect(reread.entries.single.pair, 'ru-en');
      expect(reread.entriesFor('ru-en'), hasLength(1));
    });

    test('the pair is written into the JSONL', () async {
      await store.addOrBump(
          original: 'x',
          corrected: 'y',
          explanations: 'e',
          pair: 'ru-en',
          timestamp: 1000);
      final line = (await File(store.path).readAsLines()).first;
      expect(line, contains('"pair":"ru-en"'));
    });

    test('a record with no pair writes no key at all', () async {
      // Every existing record has no pair, so writing `"pair":null` would add a
      // key to the whole file that says nothing. The same applies to `id`.
      await store.addOrBump(
          original: 'x', corrected: 'y', explanations: 'e', timestamp: 1000);
      final line = (await File(store.path).readAsLines()).first;
      expect(line, isNot(contains('"pair"')));
      expect(line, isNot(contains('"id"')));
      // And the fields that DO have values are all still there.
      expect(line, contains('"original":"x"'));
      expect(line, contains('"count":1'));
    });

    test('a garbage pair value reads as untagged rather than poisoning', () {
      for (final bad in [42, true, '', '   ', null, ['a']]) {
        final e = MistakeEntry.tryParse({
          'original': 'x',
          'corrected': 'y',
          'explanations': 'e',
          'timestamp': 1,
          'pair': bad,
        });
        expect(e, isNotNull);
        expect(e!.pair, isNull, reason: 'a bad pair of type ${bad.runtimeType}');
      }
    });

    test('a real file written before Phase 21 still loads', () async {
      // Exactly the format the old app wrote, with no `pair` key at all.
      final f = File('${tmp.path}/mistakes_log.jsonl');
      await f.writeAsString(
        '{"original":"私は学校に行きます","corrected":"学校に行きます",'
        '"explanations":"particles","timestamp":1700000000000,"count":3,'
        '"id":"abc"}\n'
        '{"original":"こんにちは","corrected":"こんにちは","explanations":"ok",'
        '"timestamp":1700000001000,"count":1,"id":"def"}\n',
      );
      final s = MistakeStore(f.path);
      await s.load();
      expect(s.entries, hasLength(2));
      expect(s.entries.every((e) => e.pair == null), isTrue);
      expect(s.entriesFor('ja-en'), hasLength(2));
      expect(s.totalCountFor('ja-en'), 4);
      // And rewriting the file must not lose either record.
      await s.addOrBump(
          original: 'third', corrected: 'third', explanations: 'e');
      final again = MistakeStore(f.path);
      await again.load();
      expect(again.entries, hasLength(3));
    });
  });

  group('delete is scoped like everything else', () {
    test('deleting in a pair leaves the other pair alone', () async {
      await store.addOrBump(
          original: 'same', corrected: 'a', explanations: 'e', pair: 'ja-en');
      await store.addOrBump(
          original: 'same', corrected: 'b', explanations: 'e', pair: 'ru-en');
      await store.delete('same', pair: 'ja-en');
      expect(store.entriesFor('ja-en'), isEmpty);
      expect(store.entriesFor('ru-en'), hasLength(1),
          reason: 'a delete must not reach across pairs');
    });
  });
}
