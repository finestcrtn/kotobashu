import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/mistake_store.dart';
import 'package:kotoba/src/features/chat/mistakes_page.dart';

void main() {
  // NOTE: widget-test bodies run in a FakeAsync zone where real file IO
  // never completes — seed an in-memory store (no file touches at all).
  Future<MistakeStore> seededStore() async {
    final store = MistakeStore('', inMemory: true);
    await store.load();
    await store.addOrBump(
        original: '寿司を好きです。',
        corrected: '寿司が好きです。',
        explanations: 'が with 好き.',
        timestamp: 1);
    await store.addOrBump(
        original: '見ますた',
        corrected: '見ました',
        explanations: 'Tense.',
        timestamp: 2);
    return store;
  }

  testWidgets('lists banked mistakes with diff + explanation + count',
      (tester) async {
    final store = await seededStore();
    await tester.pumpWidget(
        MaterialApp(home: MistakesPage(pair: null, store: store)));
    await tester.pumpAndSettle();

    expect(find.textContaining('寿司', findRichText: true), findsWidgets);
    expect(find.text('が with 好き.'), findsOneWidget);
    expect(find.text('Tense.'), findsOneWidget);
    expect(find.text('×1'), findsNWidgets(2));
  });

  testWidgets('delete removes the entry after confirm', (tester) async {
    final store = await seededStore();
    await tester.pumpWidget(
        MaterialApp(home: MistakesPage(pair: null, store: store)));
    await tester.pumpAndSettle();
    expect(store.entries, hasLength(2));

    await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Delete mistake?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(store.entries, hasLength(1));
  });

  testWidgets('empty deck shows the nice-work placeholder', (tester) async {
    final store = MistakeStore('', inMemory: true);
    await store.load();
    await tester.pumpWidget(
        MaterialApp(home: MistakesPage(pair: null, store: store)));
    await tester.pumpAndSettle();
    expect(find.textContaining('No mistakes yet'), findsOneWidget);
  });

  testWidgets('a multi-mistake entry lists EVERY explanation', (tester) async {
    final store = MistakeStore('', inMemory: true);
    await store.load();
    await store.addOrBump(
      original: '昨日 cinema 行く。',
      corrected: '昨日映画館に行きます。',
      explanations: 'cinema should be 映画館.\n行く needs 行きます.\nAlso a period.',
      timestamp: 3,
    );
    await tester.pumpWidget(
        MaterialApp(home: MistakesPage(pair: null, store: store)));
    await tester.pumpAndSettle();

    expect(find.text('cinema should be 映画館.'), findsOneWidget);
    expect(find.text('行く needs 行きます.'), findsOneWidget);
    expect(find.text('Also a period.'), findsOneWidget);
  });

  testWidgets('repeat count badge shows ×N and dedup bumps instead of duplicating',
      (tester) async {
    final store = MistakeStore('', inMemory: true);
    await store.load();
    for (var i = 0; i < 3; i++) {
      await store.addOrBump(
        original: '寿司を好きです。',
        corrected: '寿司が好きです。',
        explanations: 'が with 好き.',
        timestamp: 10 + i,
      );
    }
    await tester.pumpWidget(
        MaterialApp(home: MistakesPage(pair: null, store: store)));
    await tester.pumpAndSettle();

    expect(store.entries, hasLength(1));
    expect(find.text('×3'), findsOneWidget);
    expect(find.text('3 mistakes · 1 unique'), findsOneWidget);
  });

  testWidgets('clear-all empties the log after confirm', (tester) async {
    final store = await seededStore();
    await tester.pumpWidget(
        MaterialApp(home: MistakesPage(pair: null, store: store)));
    await tester.pumpAndSettle();
    expect(store.entries, hasLength(2));

    await tester.tap(find.byIcon(Icons.delete_sweep_outlined));
    await tester.pumpAndSettle();
    expect(find.textContaining('Clear all mistakes?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Clear all'));
    await tester.pumpAndSettle();

    expect(store.entries, isEmpty);
    expect(find.textContaining('No mistakes yet'), findsOneWidget);
  });
}
