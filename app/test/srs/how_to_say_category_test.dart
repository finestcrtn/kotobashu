// "How to say" results are saved as a separate review-only card category.
// They must never leak into Study All, language pickers or deck counts, and
// the deck must offer a dedicated "Review how to say it" queue.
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
    tmp = Directory.systemTemp.createTempSync('how_to_say_category_test');
    store = SrsStore.open('${tmp.path}/srs.db');
  });

  tearDown(() {
    store.close();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void addVocabulary(String expression, String languageCode) {
    store.insertCard(
      expression: expression,
      reading: expression,
      glossesJson: 'meaning',
      contextSentence: '',
      nowMs: DateTime.now().millisecondsSinceEpoch,
      languageCode: languageCode,
    );
  }

  void addHowToSay(String nativePhrase, String translation) {
    store.insertCard(
      expression: nativePhrase,
      reading: '',
      glossesJson: translation,
      contextSentence: '',
      nowMs: DateTime.now().millisecondsSinceEpoch,
      languageCode: 'ja',
      category: SrsCardCategory.howToSay,
    );
  }

  test('how-to-say cards stay out of normal deck queries', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    addVocabulary('鍋', 'ja');
    addHowToSay('I go home', '家に帰る');

    expect(store.allCards().map((c) => c.expression), ['鍋']);
    expect(store.totalCount, 1);
    expect(store.distinctLanguageCodes(), ['ja']);
    expect(store.counts(now).newCount, 1);
    expect(store.findByExpression('I go home'), isNull);
    expect(
      store
          .findByExpressionAndCategory('I go home', SrsCardCategory.howToSay)
          ?.glossesJson,
      '家に帰る',
    );
    final phrases = store.cardsByCategory(SrsCardCategory.howToSay);
    expect(phrases.length, 1);
    expect(phrases.single.expression, 'I go home');
    expect(phrases.single.glossesJson, '家に帰る');
    expect(phrases.single.category, SrsCardCategory.howToSay);
  });

  test('a phrase and a word with the same text do not collide', () {
    addVocabulary('家に帰る', 'ja');
    addHowToSay('家に帰る', 'going home');
    expect(store.allCards().length, 1);
    expect(store.cardsByCategory(SrsCardCategory.howToSay).length, 1);
  });

  testWidgets('deck offers a separate review-how-to-say queue', (tester) async {
    addVocabulary('鍋', 'ja');
    addHowToSay('I go home', '家に帰る');
    addHowToSay('good morning', 'おはよう');

    await tester.pumpWidget(MaterialApp(home: DeckPage(store: store)));
    await tester.pumpAndSettle();

    // Regular counts only include the vocabulary card.
    expect(find.text('Study All (1)'), findsOneWidget);
    expect(find.text('Review how to say it (2)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('how-to-say-review-button')));
    await tester.pumpAndSettle();
    expect(find.byType(StudyPage), findsOneWidget);
    // The category queue shows only the phrase cards.
    expect(find.text('Review 1 / 2'), findsOneWidget);
  });

  testWidgets('how-to-say review shows front then translation on reveal', (
    tester,
  ) async {
    addHowToSay('I go home', '家に帰る');
    await tester.pumpWidget(
      MaterialApp(
        home: StudyPage(store: store, category: SrsCardCategory.howToSay),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('I go home'), findsOneWidget);
    expect(find.text('家に帰る'), findsNothing);
    await tester.tap(find.text('Reveal'));
    await tester.pumpAndSettle();
    expect(find.text('家に帰る'), findsOneWidget);
  });

  testWidgets('how-to-say speaker voices the target back with target lang', (
    tester,
  ) async {
    addHowToSay('I go home', '家に帰る');
    final said = <(String, String)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: StudyPage(
          store: store,
          category: SrsCardCategory.howToSay,
          onSpeakWord: (word, lang) async => said.add((word, lang)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reveal'));
    await tester.pumpAndSettle();
    final speak = find.byIcon(Icons.volume_up_rounded);
    expect(speak, findsOneWidget);
    await tester.tap(speak);
    await tester.pumpAndSettle();
    expect(said.single.$1, '家に帰る');
    expect(said.single.$2, 'ja');
  });
}
