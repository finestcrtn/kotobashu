import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/srs/deck_page.dart';
import 'package:kotoba/src/features/srs/srs_card.dart';
import 'package:kotoba/src/features/srs/srs_store.dart';
import 'package:kotoba/src/features/srs/study_page.dart';

void main() {
  late Directory tmp;
  late SrsStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('custom_drill_cards_test');
    store = SrsStore.open('${tmp.path}/srs.db');
  });

  tearDown(() {
    store.close();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void addCard(
    String expression,
    String languageCode, {
    SrsCardCategory category = SrsCardCategory.vocabulary,
  }) {
    store.insertCard(
      expression: expression,
      reading: expression,
      glossesJson: 'meaning of $expression',
      contextSentence: '',
      nowMs: DateTime.now().millisecondsSinceEpoch,
      languageCode: languageCode,
      category: category,
    );
  }

  test('customDrill cards are in Study All and filterable by category', () {
    addCard('鍋', 'ja');
    addCard('水', 'ja', category: SrsCardCategory.customDrill);
    addCard('家', 'ja', category: SrsCardCategory.customDrill);
    addCard('house', 'en');
    store.insertCard(
      expression: 'I go home',
      reading: '',
      glossesJson: '家に帰る',
      contextSentence: '',
      nowMs: DateTime.now().millisecondsSinceEpoch,
      languageCode: 'ja',
      category: SrsCardCategory.howToSay,
    );

    expect(
      store.allCards().map((c) => c.expression),
      containsAll(['鍋', '水', '家']),
    );
    expect(store.totalCount, 4);
    final counts = store.counts(DateTime.now().millisecondsSinceEpoch);
    expect(counts.newCount, 4);
    expect(store.findByExpression('水')?.category, SrsCardCategory.customDrill);

    final jaCustom = store.cardsByCategory(
      SrsCardCategory.customDrill,
      languageCode: 'ja',
    );
    expect(jaCustom.map((c) => c.expression).toSet(), {'水', '家'});
    expect(
      store.cardsByCategory(SrsCardCategory.customDrill, languageCode: 'en'),
      isEmpty,
    );
  });

  testWidgets('deck shows Study CustomDrill cards and schedules normally', (
    tester,
  ) async {
    addCard('鍋', 'ja');
    addCard('水', 'ja', category: SrsCardCategory.customDrill);
    addCard('家', 'ja', category: SrsCardCategory.customDrill);

    await tester.pumpWidget(
      MaterialApp(
        home: DeckPage(store: store, languageCode: 'ja'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Study All (3)'), findsOneWidget);
    expect(find.text('Study CustomDrill cards (2)'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('custom-drill-cards-study-button')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(StudyPage), findsOneWidget);
    // Only the CustomDrill category cards are queued; one shows at a time.
    expect(find.text('水'), findsOneWidget);
    expect(find.text('鍋'), findsNothing);

    await tester.tap(find.text('Reveal'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Good'));
    await tester.pumpAndSettle();
    // The other CustomDrill card comes next, still not the vocabulary card.
    expect(find.text('家'), findsOneWidget);
    expect(find.text('鍋'), findsNothing);
    expect(store.findByExpression('水')!.lastRating, isNotNull);
  });

  testWidgets('button hidden when the active language has no custom cards', (
    tester,
  ) async {
    addCard('水', 'ja', category: SrsCardCategory.customDrill);
    await tester.pumpWidget(
      MaterialApp(
        home: DeckPage(store: store, languageCode: 'es'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('custom-drill-cards-study-button')),
      findsNothing,
    );
  });
}
