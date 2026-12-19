// A revealed card can be spoken in the language it was saved with; cards from
// older versions have no code and show no speaker. A language-filtered study
// session only queues cards carrying that code.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/srs/study_page.dart';
import 'package:kotoba/src/features/srs/srs_store.dart';

void main() {
  late Directory tmp;
  late SrsStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('study_speak_test');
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

  testWidgets('revealed card speaks in its own language', (tester) async {
    addCard('鍋', 'ja');
    final spoken = <(String, String)>[];
    final id = store.findByExpression('鍋')!.id;
    await tester.pumpWidget(
      MaterialApp(
        home: StudyPage(
          store: store,
          onSpeakWord: (word, lang) async {
            spoken.add((word, lang));
          },
        ),
      ),
    );
    await tester.pump();

    final speaker = find.byKey(ValueKey('speak-card-$id'));
    expect(speaker, findsNothing, reason: 'the front side stays quiet');

    await tester.tap(find.text('Reveal'));
    await tester.pumpAndSettle();
    expect(speaker, findsOneWidget);

    await tester.ensureVisible(speaker);
    await tester.pumpAndSettle();
    await tester.tap(speaker);
    expect(spoken, [('鍋', 'ja')]);
  });

  testWidgets('a card with no language code gets no speaker', (tester) async {
    addCard('古い', '');
    await tester.pumpWidget(
      MaterialApp(
        home: StudyPage(store: store, onSpeakWord: (_, __) async {}),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Reveal'));
    await tester.pump();
    expect(find.byIcon(Icons.volume_up_rounded), findsNothing);
  });

  testWidgets('single-language study queues only that language', (
    tester,
  ) async {
    addCard('鍋', 'ja');
    addCard('pentola', 'it');
    await tester.pumpWidget(
      MaterialApp(
        home: StudyPage(store: store, languageCode: 'it'),
      ),
    );
    await tester.pump();

    expect(find.text('pentola'), findsOneWidget);
    expect(find.text('鍋'), findsNothing);
  });
}
