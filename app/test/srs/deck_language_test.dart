// The deck offers Study All plus a picker listing only languages that actually
// have cards; choosing one opens a filtered study session.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/srs/deck_page.dart';
import 'package:kotoba/src/features/srs/study_page.dart';
import 'package:kotoba/src/features/srs/srs_store.dart';

void main() {
  late Directory tmp;
  late SrsStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('deck_lang_test');
    store = SrsStore.open('${tmp.path}/srs.db');
  });

  tearDown(() {
    store.close();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void addCard(String expression, String languageCode) {
    store.insertCard(
      expression: expression,
      reading: expression,
      glossesJson: 'meaning',
      contextSentence: '',
      nowMs: DateTime.now().millisecondsSinceEpoch,
      languageCode: languageCode,
    );
  }

  testWidgets('Study All and a per-language picker are offered', (
    tester,
  ) async {
    addCard('鍋', 'ja');
    addCard('pentola', 'it');
    await tester.pumpWidget(MaterialApp(home: DeckPage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('Study All (2)'), findsOneWidget);
    expect(find.byKey(const ValueKey('study-all-button')), findsOneWidget);

    final picker = find.byKey(const ValueKey('study-single-language-button'));
    expect(picker, findsOneWidget);
    await tester.tap(picker);
    await tester.pumpAndSettle();

    expect(find.text('Japanese cards'), findsOneWidget);
    expect(find.text('Italian cards'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('study-language-ja')));
    await tester.pumpAndSettle();

    expect(find.byType(StudyPage), findsOneWidget);
    expect(find.text('鍋'), findsOneWidget);
    expect(find.text('pentola'), findsNothing);
  });
}
