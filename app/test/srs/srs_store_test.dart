import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/srs/srs_card.dart';
import 'package:kotoba/src/features/srs/srs_scheduler.dart';
import 'package:kotoba/src/features/srs/srs_store.dart';

void main() {
  late Directory tmp;
  late SrsStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('srs_test');
    store = SrsStore.open('${tmp.path}/srs.db');
  });

  tearDown(() {
    store.close();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('insert and findByExpression', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    store.insertCard(
      expression: '古い',
      reading: 'ふるい',
      glossesJson: 'old',
      contextSentence: '机は古い。',
      nowMs: now,
    );
    expect(store.totalCount, 1);
    final found = store.findByExpression('古い');
    expect(found, isNotNull);
    expect(found!.reading, 'ふるい');
    expect(store.findByExpression('ない'), isNull);
  });

  test('counts new/learn/due', () {
    final now = 1000000;
    store.insertCard(
      expression: 'a',
      reading: 'a',
      glossesJson: '',
      contextSentence: '',
      nowMs: now,
    );
    store.insertCard(
      expression: 'b',
      reading: 'b',
      glossesJson: '',
      contextSentence: '',
      nowMs: now,
    );
    var c = store.counts(now);
    expect(c.newCount, 2);
    expect(c.learnCount, 0);
    expect(c.dueCount, 0);
    // move one to learning
    final card = store.findByExpression('a')!;
    store.updateCard(
      card.copyWith(
        state: SrsCardState.learning,
        due: now + 60000,
        remainingSteps: 1,
      ),
    );
    c = store.counts(now);
    expect(c.newCount, 1);
    expect(c.learnCount, 1);
    // make review due
    final cardB = store.findByExpression('b')!;
    store.updateCard(
      cardB.copyWith(state: SrsCardState.review, due: now, interval: 5),
    );
    c = store.counts(now);
    expect(c.dueCount, 1);
  });

  test('dueCards and newCards', () {
    final now = 1000000;
    store.insertCard(
      expression: 'x',
      reading: 'x',
      glossesJson: '',
      contextSentence: '',
      nowMs: now,
    );
    store.insertCard(
      expression: 'y',
      reading: 'y',
      glossesJson: '',
      contextSentence: '',
      nowMs: now,
    );
    expect(store.newCards(limit: 10).length, 2);
    expect(store.dueCards(now, limit: 10).length, 0); // new excluded
    final c = store.findByExpression('x')!;
    store.updateCard(
      c.copyWith(state: SrsCardState.review, due: now, interval: 3),
    );
    expect(store.dueCards(now, limit: 10).length, 1);
  });

  test('delete', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = store.insertCard(
      expression: 'del',
      reading: 'del',
      glossesJson: '',
      contextSentence: '',
      nowMs: now,
    );
    expect(store.totalCount, 1);
    store.deleteCard(id);
    expect(store.totalCount, 0);
  });

  test('updateCard persists EVERY editable field, not just the schedule', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = store.insertCard(
      expression: 'old front',
      reading: 'old reading',
      glossesJson: 'old back',
      contextSentence: 'old sentence',
      nowMs: now,
    );
    // Regression: updateCard used to write only scheduling columns, so an
    // editor that changed the front/reading silently lost the edit on reload.
    store.updateCard(
      store
          .cardById(id)!
          .copyWith(
            expression: 'new front',
            reading: 'new reading',
            glossesJson: 'new back',
            contextSentence: 'new sentence',
            notes: 'my own note',
            state: SrsCardState.review,
            due: now + 1000,
          ),
    );
    final reloaded = store.cardById(id)!;
    expect(reloaded.expression, 'new front');
    expect(reloaded.reading, 'new reading');
    expect(reloaded.glossesJson, 'new back');
    expect(reloaded.contextSentence, 'new sentence');
    expect(reloaded.notes, 'my own note');
    expect(reloaded.state, SrsCardState.review);
    expect(store.findByExpression('old front'), isNull);
    expect(store.findByExpression('new front')!.id, id);
  });

  test('notes are stored on insert and read back', () {
    final id = store.insertCard(
      expression: 'note card',
      reading: '',
      glossesJson: 'back',
      contextSentence: '',
      notes: 'remember this',
      nowMs: 1,
    );
    expect(store.cardById(id)!.notes, 'remember this');
    expect(store.allCards().single.notes, 'remember this');
  });

  test('cardById returns null for a missing id', () {
    expect(store.cardById(999), isNull);
  });

  test('last review rating persists for Learn from cards filters', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = store.insertCard(
      expression: '水',
      reading: 'みず',
      glossesJson: 'water',
      contextSentence: '',
      nowMs: now,
      languageCode: 'ja',
    );
    expect(store.cardById(id)!.lastRating, isNull);
    const scheduler = SrsScheduler();
    final answered = scheduler.answer(store.cardById(id)!, SrsRating.good, now);
    expect(answered.lastRating, SrsRating.good);
    store.updateCard(answered);
    expect(store.cardById(id)!.lastRating, SrsRating.good);
    expect(store.allCards().single.lastRating, SrsRating.good);

    final again = scheduler.answer(
      store.cardById(id)!,
      SrsRating.again,
      now + 1000,
    );
    store.updateCard(again);
    expect(store.cardById(id)!.lastRating, SrsRating.again);
  });

  test('the scheduler preserves content through an answer', () {
    // The editor and the scheduler both call updateCard; an answer must not
    // wipe a freshly edited front/back.
    final id = store.insertCard(
      expression: 'edited',
      reading: 'r',
      glossesJson: 'edited back',
      contextSentence: '',
      notes: 'note',
      nowMs: 1000000,
    );
    final card = store
        .cardById(id)!
        .copyWith(
          expression: 'edited',
          glossesJson: 'edited back',
          notes: 'note',
        );
    store.updateCard(card.copyWith(state: SrsCardState.learning));
    final reloaded = store.cardById(id)!;
    expect(reloaded.expression, 'edited');
    expect(reloaded.glossesJson, 'edited back');
    expect(reloaded.notes, 'note');
  });
}
