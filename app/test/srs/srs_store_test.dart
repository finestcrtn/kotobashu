import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/srs/srs_card.dart';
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
    store.insertCard(expression: '古い', reading: 'ふるい', glossesJson: 'old', contextSentence: '机は古い。', nowMs: now);
    expect(store.totalCount, 1);
    final found = store.findByExpression('古い');
    expect(found, isNotNull);
    expect(found!.reading, 'ふるい');
    expect(store.findByExpression('ない'), isNull);
  });

  test('counts new/learn/due', () {
    final now = 1000000;
    store.insertCard(expression: 'a', reading: 'a', glossesJson: '', contextSentence: '', nowMs: now);
    store.insertCard(expression: 'b', reading: 'b', glossesJson: '', contextSentence: '', nowMs: now);
    var c = store.counts(now);
    expect(c.newCount, 2);
    expect(c.learnCount, 0);
    expect(c.dueCount, 0);
    // move one to learning
    final card = store.findByExpression('a')!;
    store.updateCard(card.copyWith(state: SrsCardState.learning, due: now + 60000, remainingSteps: 1));
    c = store.counts(now);
    expect(c.newCount, 1);
    expect(c.learnCount, 1);
    // make review due
    final cardB = store.findByExpression('b')!;
    store.updateCard(cardB.copyWith(state: SrsCardState.review, due: now, interval: 5));
    c = store.counts(now);
    expect(c.dueCount, 1);
  });

  test('dueCards and newCards', () {
    final now = 1000000;
    store.insertCard(expression: 'x', reading: 'x', glossesJson: '', contextSentence: '', nowMs: now);
    store.insertCard(expression: 'y', reading: 'y', glossesJson: '', contextSentence: '', nowMs: now);
    expect(store.newCards(limit: 10).length, 2);
    expect(store.dueCards(now, limit: 10).length, 0); // new excluded
    final c = store.findByExpression('x')!;
    store.updateCard(c.copyWith(state: SrsCardState.review, due: now, interval: 3));
    expect(store.dueCards(now, limit: 10).length, 1);
  });

  test('delete', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = store.insertCard(expression: 'del', reading: 'del', glossesJson: '', contextSentence: '', nowMs: now);
    expect(store.totalCount, 1);
    store.deleteCard(id);
    expect(store.totalCount, 0);
  });
}
