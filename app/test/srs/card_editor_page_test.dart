// Editor tests: deck cards are user-owned and fully editable, and those edits
// go only to the SRS store — never to the lookup cache or dictionary results.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/srs/card_editor_page.dart';
import 'package:kotoba/src/features/srs/srs_card.dart';
import 'package:kotoba/src/features/srs/srs_store.dart';

void main() {
  late Directory tmp;
  late SrsStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('card_editor_test');
    store = SrsStore.open('${tmp.path}/srs.db');
  });

  tearDown(() {
    store.close();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  MaterialApp host(void Function(SrsCard?) onResult, {SrsCard? card}) =>
      MaterialApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            key: const ValueKey('open-editor'),
            onPressed: () async {
              final result = await Navigator.of(context).push<SrsCard?>(
                MaterialPageRoute(
                  builder: (_) => CardEditorPage(store: store, card: card),
                ),
              );
              onResult(result);
            },
            child: const Text('open'),
          ),
        ),
      );

  Future<void> open(
    WidgetTester tester,
    void Function(SrsCard?) onResult, {
    SrsCard? card,
  }) async {
    await tester.pumpWidget(host(onResult, card: card));
    await tester.tap(find.byKey(const ValueKey('open-editor')));
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester, String key, String text) async {
    await tester.enterText(find.byKey(ValueKey(key)), text);
    await tester.pump();
  }

  testWidgets('a brand new card can be added from the editor', (tester) async {
    SrsCard? saved;
    await open(tester, (c) => saved = c);

    expect(find.text('New card'), findsOneWidget);
    await fill(tester, 'card-front-field', '新しい');
    await fill(tester, 'card-reading-field', 'あたらしい');
    await fill(tester, 'card-back-field', 'new');
    await fill(tester, 'card-notes-field', 'my note');
    await tester.tap(find.byKey(const ValueKey('card-save-button')));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    final result = saved!;
    expect(result.expression, '新しい');
    expect(result.notes, 'my note');
    expect(store.totalCount, 1);
    final persisted = store.allCards().single;
    expect(persisted.expression, '新しい');
    expect(persisted.reading, 'あたらしい');
    expect(persisted.glossesJson, 'new');
    expect(persisted.notes, 'my note');
  });

  testWidgets('an existing card is prefilled and edits persist', (
    tester,
  ) async {
    final id = store.insertCard(
      expression: '古い',
      reading: 'ふるい',
      glossesJson: 'old',
      contextSentence: '机は古い。',
      notes: 'old note',
      nowMs: 1,
    );
    final original = store.cardById(id)!;
    SrsCard? saved;
    await open(tester, (c) => saved = c, card: original);

    expect(find.text('Edit card'), findsOneWidget);
    expect(
      tester
          .widget<TextFormField>(find.byKey(const ValueKey('card-front-field')))
          .controller!
          .text,
      '古い',
    );
    await fill(tester, 'card-front-field', '古くなった');
    await fill(tester, 'card-back-field', 'old, worn');
    await fill(tester, 'card-notes-field', 'updated note');
    await tester.tap(find.byKey(const ValueKey('card-save-button')));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    final result = saved!;
    expect(result.id, id);
    expect(result.expression, '古くなった');
    final persisted = store.cardById(id)!;
    expect(persisted.expression, '古くなった');
    expect(persisted.glossesJson, 'old, worn');
    expect(persisted.notes, 'updated note');
    // Scheduling is untouched by a content edit.
    expect(persisted.state, original.state);
    expect(persisted.due, original.due);
  });

  testWidgets('front and back are required', (tester) async {
    SrsCard? saved;
    await open(tester, (c) => saved = c);
    await tester.tap(find.byKey(const ValueKey('card-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('Required'), findsNWidgets(2));
    expect(saved, isNull);
    expect(store.totalCount, 0);
  });

  testWidgets('a duplicate front is rejected but can be corrected in place', (
    tester,
  ) async {
    store.insertCard(
      expression: 'taken',
      reading: '',
      glossesJson: 'existing',
      contextSentence: '',
      nowMs: 1,
    );
    SrsCard? saved;
    await open(tester, (c) => saved = c);
    await fill(tester, 'card-front-field', 'taken');
    await fill(tester, 'card-back-field', 'duplicate');
    await tester.tap(find.byKey(const ValueKey('card-save-button')));
    await tester.pumpAndSettle();

    // The error sits at the bottom of the form; scroll it into view first.
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('A card with this front already exists.'), findsOneWidget);
    expect(saved, isNull);

    await tester.drag(find.byType(ListView), const Offset(0, 600));
    await tester.pumpAndSettle();
    await fill(tester, 'card-front-field', 'free');
    await tester.tap(find.byKey(const ValueKey('card-save-button')));
    await tester.pumpAndSettle();
    expect(saved?.expression, 'free');
    expect(store.totalCount, 2);
  });
}
