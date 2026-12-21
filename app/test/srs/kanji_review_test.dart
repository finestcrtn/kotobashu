// Kanji review: derived one-card-per-kanji review queue, shown only for a
// Japanese target pair. Each card's back is rebuilt from the Japanese deck
// (every word containing that kanji) and includes the ordinary lookup result
// for the kanji, with tap-to-lookup on the listed words.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/dictionary_data.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';
import 'package:kotoba/src/features/lookup/word_resolver.dart';
import 'package:kotoba/src/features/srs/deck_page.dart';
import 'package:kotoba/src/features/srs/kanji_cards.dart';
import 'package:kotoba/src/features/srs/srs_card.dart';
import 'package:kotoba/src/features/srs/srs_store.dart';
import 'package:kotoba/src/features/srs/study_page.dart';

class _FakeResolver implements WordResolver {
  _FakeResolver(this.glosses);
  final Map<String, String> glosses;

  LookupResult? _result(String text) {
    final gloss = glosses[text];
    if (gloss == null) return null;
    return LookupResult(
      source: text,
      start: 0,
      end: text.length,
      entries: [
        TermEntry(
          expression: text,
          reading: text,
          definitionTags: '',
          rules: '',
          score: 0,
          glossary: [TextGloss(gloss)],
          sequence: 1,
          termTags: '',
        ),
      ],
    );
  }

  @override
  LookupResult? resolveSync(String text, int tapIndex) => _result(text);

  @override
  Future<LookupResult?> resolveAsync(String text, int tapIndex) async =>
      _result(text);

  @override
  bool get showsLoadingCard => false;

  @override
  bool isKnownMiss(String text, int tapIndex) => false;

  @override
  TappedWord? tappedAt(String text, int tapIndex) => null;
}

void main() {
  late Directory tmp;
  late SrsStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kanji_review_test');
    store = SrsStore.open('${tmp.path}/srs.db');
  });

  tearDown(() {
    store.close();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void addCard(String expression, String languageCode, {int nowMs = 1000}) {
    store.insertCard(
      expression: expression,
      reading: expression,
      glossesJson: 'meaning',
      contextSentence: '',
      nowMs: nowMs,
      languageCode: languageCode,
    );
  }

  test('collects one card per distinct kanji and groups deck words', () {
    addCard('広角', 'ja', nowMs: 1000);
    addCard('広軌', 'ja', nowMs: 2000);
    addCard('鍋', 'ja', nowMs: 3000);
    addCard('pentola', 'it', nowMs: 4000);
    store.insertCard(
      expression: '広い',
      reading: 'ひろい',
      glossesJson: 'wide',
      contextSentence: '',
      nowMs: 5000,
      languageCode: 'ja',
      category: SrsCardCategory.howToSay,
    );

    final map = collectKanjiWords(store.allCards());
    expect(map.keys, containsAll(<String>['広', '角', '軌', '鍋']));
    expect(map.containsKey('p'), isFalse);
    expect(map['広'], unorderedEquals(<String>['広角', '広軌']));
    expect(map['角'], <String>['広角']);
    expect(map['軌'], <String>['広軌']);
    expect(map['鍋'], <String>['鍋']);
    // The how-to-say phrase is a review-only category, never a vocabulary word.
    expect(map.values.expand((w) => w), isNot(contains('広い')));

    final cards = buildKanjiCards(store);
    expect(cards.map((c) => c.expression).toSet(), {'広', '角', '軌', '鍋'});
    expect(cards.every((c) => c.languageCode == 'ja'), isTrue);
    expect(cards.map((c) => c.id).toSet().length, cards.length);
  });

  test('duplicate deck expressions appear once on a kanji back', () {
    addCard('広角', 'ja', nowMs: 1000);
    addCard('広角', 'ja', nowMs: 2000);
    addCard('広軌', 'ja', nowMs: 3000);
    final map = collectKanjiWords(store.allCards());
    expect(map['広'], unorderedEquals(<String>['広角', '広軌']));
  });

  testWidgets('kanji review button is only shown for a Japanese target', (
    tester,
  ) async {
    addCard('広角', 'ja', nowMs: 1000);
    addCard('広軌', 'ja', nowMs: 2000);

    await tester.pumpWidget(
      MaterialApp(
        home: DeckPage(store: store, languageCode: 'it'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kanji-review-button')), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: DeckPage(store: store, languageCode: 'ja'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Review kanji (3)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('kanji-review-button')));
    await tester.pumpAndSettle();
    expect(find.byType(StudyPage), findsOneWidget);
    expect(find.text('Review 1 / 3'), findsOneWidget);
  });

  testWidgets(
    'kanji back lists deck words dynamically and shows the kanji lookup',
    (tester) async {
      addCard('広角', 'ja', nowMs: 1000);
      addCard('広軌', 'ja', nowMs: 2000);
      final resolver = _FakeResolver({
        '広': 'wide, broad',
        '広角': 'wide angle',
        '広軌': 'broad gauge',
      });

      await tester.pumpWidget(
        MaterialApp(
          home: StudyPage(
            store: store,
            kanjiMode: true,
            lookupResolver: resolver,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Review 1 / 3'), findsOneWidget);
      expect(find.text('広'), findsOneWidget);
      expect(find.text('Words in your deck'), findsNothing);

      // A word added while the review is open appears on the back, and the
      // kanji is still the same card (derived data, no stale snapshot).
      addCard('広告', 'ja', nowMs: 3000);
      await tester.tap(find.text('Reveal'));
      await tester.pumpAndSettle();

      expect(find.text('Words in your deck'), findsOneWidget);
      expect(find.text('広角'), findsOneWidget);
      expect(find.text('広軌'), findsOneWidget);
      expect(find.text('広告'), findsOneWidget);
      expect(find.text('wide, broad'), findsOneWidget);

      // Tapping a listed word opens the normal lookup popup for that word.
      await tester.tap(find.byKey(const ValueKey('kanji-word-広角')));
      await tester.pumpAndSettle();
      expect(find.text('wide angle'), findsOneWidget);
      expect(find.text('In deck ✓'), findsOneWidget);

      // Tapping outside closes the word popup.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('wide angle'), findsNothing);
    },
  );

  testWidgets('kanji review has the four rating buttons and advances', (
    tester,
  ) async {
    addCard('広角', 'ja', nowMs: 1000);
    addCard('広軌', 'ja', nowMs: 2000);
    await tester.pumpWidget(
      MaterialApp(
        home: StudyPage(
          store: store,
          kanjiMode: true,
          lookupResolver: _FakeResolver({'広': 'wide'}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Review 1 / 3'), findsOneWidget);

    await tester.tap(find.text('Reveal'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Again'), findsOneWidget);
    expect(find.textContaining('Hard'), findsOneWidget);
    expect(find.textContaining('Good'), findsOneWidget);
    expect(find.textContaining('Easy'), findsOneWidget);

    await tester.tap(find.textContaining('Good'));
    await tester.pumpAndSettle();
    expect(find.text('Review 2 / 3'), findsOneWidget);
    expect(find.text('軌'), findsOneWidget);
    // Derived kanji cards never touch the stored vocabulary deck.
    expect(store.totalCount, 2);
    expect(store.findByExpression('広'), isNull);
  });
}
